local native = require 'luals.native'
local transfer = require 'vm.graph-transfer'

---@class Scope
---@field graphBatch? Scope.GraphBatch
---@field diagnosticInput? Scope.GraphBatch

---@class Scope.GraphFile
---@field ast LuaParser.Ast
---@field owner string
---@field snapshot? integer
---@field graph? integer

---@class Scope.GraphBatch
---@field task? Task
---@field generation? integer
---@field closed? boolean
---@field files table<Uri, Scope.GraphFile>
---@field shared? boolean
---@field expiry? Timer
---@field released? boolean
local Batch = Class 'Scope.GraphBatch'

---@param scope Scope
---@param pool Async.Master
function Batch:__init(scope, pool)
    self.scope = scope
    self.pool = pool
    self.revision = scope.configRevision
    self.id = native.beginGraphTransfer()
    self.files = {}
    self.published = 0
    for _, worker in ipairs(pool.workers) do
        worker:notify('beginGraphs', { batch = self.id })
    end
end

--- 记录实际解析线程，后续任务只传文件名和声明摘要。
---@async
---@param method string
---@param input VM.ParseInput
---@return LuaParser.Ast?
---@return LuaParser.PackedColumns?
function Batch:awaitRequest(method, input)
    input.batch = self.id
    input.shared = self.shared
    local ast, packed, owner = self.pool:awaitRequest(method, input)
    local key
    if type(ast) == 'number' then
        key = ast
        ast = require 'parser.shared-snapshot'.read(self.id, key)
        if not ast then
            input.shared = nil
            input.batch = nil
            return self.pool:awaitRequest(method, input)
        end
    end
    if owner and ast and input.uri and not self.closed and not self.task then
        self.files[input.uri] = { ast = ast, owner = owner, snapshot = key }
    end
    return ast, packed
end

--- 释放工作区未领取的共享输入，已取得的只读列持有独立引用。
function Batch:release()
    if self.released then return end
    self.released = true
    self.expiry?:remove()
    if self.scope.diagnosticInput == self then self.scope.diagnosticInput = nil end
    native.endGraphTransfer(self.id)
    self.files = {}
end

--- 结束解析线程的暂存，允许第一轮诊断接手数据。
function Batch:close()
    if self.closed then return end
    self.closed = true
    if self.scope.graphBatch == self then self.scope.graphBatch = nil end
    if self.scope.diagnosticInput ~= self then self:release() end
    for _, worker in ipairs(self.pool.workers) do
        worker:notify('endGraphs', { batch = self.id })
    end
end

--- 取消工作区重载、移除或语义代次变化前的后台建图。
function Batch:cancel()
    self:close()
    self.task?:cancel()
end

---@param self Scope.GraphBatch
---@param uri Uri
---@return boolean
local function current(self, uri)
    local scope = self.scope
    local vm = scope.vm
    return not self.closed
       and scope.graphBatch == self
       and scope.configRevision == self.revision
       and vm.generation == self.generation
       and not vm.graphs[uri]
       and not vm.pending[uri]
       and not vm.parseRequests[uri]
       and vm:getCurrentSnapshot(uri) == self.files[uri].ast
       and not scope.documents[uri]?.file:isOpenedByClient()
end

---@async
---@param self Scope.GraphBatch
---@param worker Async.Worker
---@param uris Uri[]
---@param shapes VM.WriteEffect[]
---@param aliases table<string, VM.Declarations>
local function process(self, worker, uris, shapes, aliases)
    ls.await.background()
    local vm = self.scope.vm
    local pos = 1
    ---@type LuaParser.GraphInput
    local input = { batch = self.id, shapes = shapes, aliases = aliases }
    while pos <= #uris and not self.closed do
        local group = {}
        local size = 0
        while pos <= #uris and #group < 8 and size < 8192 do
            local uri = uris[pos]
            pos = pos + 1
            if current(self, uri) then
                group[#group+1] = uri
                size = size + #self.files[uri].ast.kind
            end
        end
        if #group == 0 then break end
        input.shared = self.shared
        input.uris = group
        ---@type table<Uri, string|integer>?
        local results = ls.await.yield(function (resume)
            worker:request('buildGraphs', input, resume)
            ls.eventLoop.markBusy()
        end)
        if self.closed or not results then return end
        input = { batch = self.id }
        for _, uri in ipairs(group) do
            if results[uri] and current(self, uri) and not next(vm.evaluations) then
                local data = results[uri]
                local shared = type(data) == 'number'
                if type(data) == 'number' then
                    self.files[uri].graph = data
                    data = native.readGraphData(self.id, data)
                    if not data then return end
                end
                local graph = transfer.receive(data, self.id, shared)
                if graph and graph.flowReady then
                    vm.previousFlows[uri] = nil
                    vm.graphs[uri] = graph
                    self.published = self.published + 1
                end
            end
        end
    end
end

--- 同一轮声明发布完毕后并行构造文件内流图，前台仍可随时按需建图。
---@param uris Uri[]
function Batch:start(uris)
    if self.closed or self.task then return end
    local vm = self.scope.vm
    self.generation = vm.generation
    self.task = ls.task.create { background = true }
    ---@async
    self.task:executeSync(function ()
        local cleanup <close> = ls.gc.node(function () self:close() end)
        local unsubscribe <close> = ls.gc.node(vm.onGenerationChanged:on(function ()
            self:cancel()
        end))
        local shapes, aliases = ls.vm.graphWriteInputs(vm)
        local groups = {}
        for _, uri in ipairs(uris) do
            local file = self.files[uri]
            if file and current(self, uri) then
                local list = groups[file.owner] or {}
                groups[file.owner] = list
                list[#list+1] = uri
            end
        end
        local jobs = {}
        for _, worker in ipairs(self.pool.workers) do
            local group = groups[worker.name]
            if group then
                ---@async
                jobs[#jobs+1] = function ()
                    process(self, worker, group, shapes, aliases)
                end
            end
        end
        ls.await.waitAll(jobs)
        if self.shared and self.published > 0 and not self.closed then
            self.scope.diagnosticInput = self
            local delay = self.scope.config:get(self.scope.uri, 'Lua.diagnostics.workspaceDelay')
            self.expiry = ls.timer.wait(5 + math.max(0, delay / 1000), function ()
                self:release()
            end)
        end
        log.info('[Scope] Published {} parallel flow graphs in {} (shared={}).' % {
            self.published, self.scope.name, self.shared == true,
        })
    end)
end

return Batch
