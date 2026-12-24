local nodeCount = require 'parser.shared-snapshot'.nodeCount
local native = require 'luals.native'
local transfer = require 'vm.graph-transfer'

---@class Scope
---@field graphBatch? Scope.GraphBatch
---@field diagnosticInput? Scope.GraphBatch
---@field diagnosticPlan? { revision: integer, threads: integer, onDemand?: boolean }

---@class Scope.GraphFile
---@field ast LuaParser.Ast
---@field owner string
---@field snapshot? integer
---@field source? integer
---@field graph? integer

---@class Scope.GraphBatch
---@field task? Task
---@field generation? integer
---@field closed? boolean
---@field files table<Uri, Scope.GraphFile>
---@field shared? boolean
---@field onDemand? boolean
---@field diagnosticThreads? integer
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
    self.deferred = 0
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
---@return VM.SnapshotDeclarations?
function Batch:awaitRequest(method, input)
    input.batch = self.id
    input.shared = self.shared
    local uri = input.uri
    if self.shared and uri then
        local _, patterns = require 'vm.member-names'.forFile(self.scope.config, uri)
        input.patterns = patterns
    end
    ---@type LuaParser.Ast|integer|nil, LuaParser.PackedColumns?, string?, VM.SnapshotDeclarations?
    local ast, packed, owner, declarations = self.pool:awaitRequest(method, input)
    local key, source
    if type(ast) == 'number' then
        key = ast
        local snapshot, _, textKey = require 'parser.shared-snapshot'.read(self.id, key, false, true)
        ast, source = snapshot, textKey
        if not ast then
            input.shared = nil
            input.batch = nil
            return self.pool:awaitRequest(method, input)
        end
    end
    if owner and ast and uri and not self.closed and not self.task then
        if source then
            local file = ls.file.get(uri)
            if file and not file:isOpenedByClient() and file:getTransferText() == input.text then
                local shared, ref = native.readGraphData(self.id, source, false, native.packColdData ~= nil)
                if shared == input.text then file:useSharedText(ref or shared) end
            end
        end
        self.files[uri] = { ast = ast, owner = owner, snapshot = key, source = source }
    end
    return ast, packed, declarations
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
    return not self.released
       and (self.closed or scope.graphBatch == self)
       and scope.configRevision == self.revision
       and vm.generation == self.generation
       and not vm.graphs[uri]
       and not vm.pending[uri]
       and not vm.parseRequests[uri]
       and vm:getCurrentSnapshot(uri) == self.files[uri].ast
       and not scope.documents[uri]?.file:isOpenedByClient()
end

---@param self Scope.GraphBatch
---@param uri Uri
---@param data string|integer
local function publish(self, uri, data)
    local bytes = type(data) == 'string' and data or native.readGraphData(self.id, data)
    if not bytes then return end
    local graph = transfer.receive(bytes, self.id, type(data) == 'number')
    if not graph or not graph.flowReady then return end
    local vm = self.scope.vm
    vm.previousFlows[uri] = nil
    vm.graphs[uri] = graph
    self.published = self.published + 1
end

--- 分配首诊任务后只为主线程展开尚未按需构建的小文件流图。
---@param uri Uri
function Batch:publishLocal(uri)
    local key = self.files[uri]?.graph
    if not key or not current(self, uri) or next(self.scope.vm.evaluations) then return end
    publish(self, uri, key)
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
                size = size + nodeCount(self.files[uri].ast)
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
                local file = self.files[uri]
                if type(data) == 'number' then file.graph = data end
                if file.graph and self.deferSmall and nodeCount(file.ast) < 2048 then
                    self.deferred = self.deferred + 1
                else
                    publish(self, uri, data)
                end
            end
        end
    end
end

--- 只对有足够工作的共享批次并行检查。工作线程仍需各自保留求值上下文。
---@param self Scope.GraphBatch
---@return integer?
local function diagnosticThreads(self)
    if not self.deferSmall then return nil end
    local vm = self.scope.vm
    local nodes = 0
    for uri, ast in pairs(vm.files) do
        if (ast.metaBlocks or ast.customOffsets) and not vm.trustedCustomSnapshots[ast]
        and self.scope:findRoot(uri)?.kind ~= 'builtin' then return nil end
        if self.files[uri]?.snapshot then nodes = nodes + nodeCount(ast) end
    end
    local count = math.min(self.pool.num, 6, nodes // 65536)
    if count >= 2 then return count end
end

--- 同一轮声明发布完毕后并行构造文件内流图，前台仍可随时按需建图。
---@param uris Uri[]
function Batch:start(uris)
    if self.closed or self.task then return end
    local vm = self.scope.vm
    self.generation = vm.generation
    self.deferSmall = self.shared and #uris > 256
    self.diagnosticThreads = diagnosticThreads(self)
    if self.diagnosticThreads then
        self.scope.diagnosticPlan = {
            revision = self.revision,
            threads = self.diagnosticThreads,
            onDemand = self.onDemand,
        }
    end
    -- 只读列已由各自的快照持有。按需模式无需保留传输批次或构造流图。
    if self.onDemand then
        self:close()
        return
    end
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
                if self.diagnosticThreads and file.snapshot and transfer.canDefer(file.ast) then
                    -- 小文件在负责检查它的线程中按需建图，避免先序列化再展开。
                    self.deferred = self.deferred + 1
                else
                    local list = groups[file.owner] or {}
                    groups[file.owner] = list
                    list[#list+1] = uri
                end
            end
        end
        local jobs = {}
        for _, worker in ipairs(self.pool.workers) do
            local group = groups[worker.name]
            if group then
                table.sort(group, function (a, b)
                    local left, right = nodeCount(self.files[a].ast), nodeCount(self.files[b].ast)
                    if left == right then return a < b end
                    return left > right
                end)
                ---@async
                jobs[#jobs+1] = function ()
                    process(self, worker, group, shapes, aliases)
                end
            end
        end
        ls.await.waitAll(jobs)
        if self.shared and self.published + self.deferred > 0 and not self.closed then
            self.scope.diagnosticInput = self
            local delay = self.scope.config:get(self.scope.uri, 'Lua.diagnostics.workspaceDelay')
            self.expiry = ls.timer.wait(5 + math.max(0, delay / 1000), function ()
                self:release()
            end)
        end
        log.info('[Scope] Published {} parallel flow graphs and deferred {} in {} (shared={}).' % {
            self.published, self.deferred, self.scope.name, self.shared == true,
        })
    end)
end

return Batch
