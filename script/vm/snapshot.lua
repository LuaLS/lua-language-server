---@alias VM.Snapshot.ParseInput { text: string, version: integer, configRevision: integer, options?: LuaParser.CompileOptions }
---@alias VM.Snapshot.Declarations table<Uri, integer[]>
---@alias VM.Snapshot.Evaluation { vm: VM.Snapshot, thread: thread, active: table<Uri, table<integer, true>> }

---@class VM.Snapshot
---@field files table<Uri, LuaParser.AstSnapshot?>
---@field declarations table<string, VM.Snapshot.Declarations?>
local M = Class 'VM.Snapshot'

--- 创建独立的快照 VM。
---@return VM.Snapshot
function ls.vm.createSnapshot()
    return New 'VM.Snapshot' ()
end

function M:__init()
    self.files = {}
    self.fileStates = {}
    self.graphs = {}
    self.values = {}
    self.pending = {}
    self.parseRequests = {}
    self.parseStates = {}
    self.evaluations = {}
    self.declarations = {}
    self.fileDeclarations = {}
    self.environment = {}
end

--- 应用待发布的快照，并在快照变化时清除绑定和求值缓存。
function M:flushPublications()
    if next(self.pending) == nil then
        return
    end
    local changed = false
    for uri, change in pairs(self.pending) do
        local current = not change.request or self.parseRequests[uri] == change.request
        if current and change.request then
            self.parseRequests[uri] = nil
        end
        if current and self.files[uri] ~= change.ast then
            local previous = self.fileDeclarations[uri]
            if previous then
                for name in pairs(previous) do
                    local files = self.declarations[name]
                    ---@cast files VM.Snapshot.Declarations
                    files[uri] = nil
                    if next(files) == nil then
                        self.declarations[name] = nil
                    end
                end
            end
            if change.declarations then
                for name, nodes in pairs(change.declarations) do
                    local files = self.declarations[name] or {}
                    files[uri] = nodes
                    self.declarations[name] = files
                end
            end
            self.fileDeclarations[uri] = change.declarations
            self.files[uri] = change.ast
            self.fileStates[uri] = change.request and self.parseStates[uri] or nil
            changed = true
        end
    end
    self.pending = {}
    if changed then
        self.graphs = {}
        self.values = {}
    end
end

---@param self VM.Snapshot
---@param uri Uri
---@param ast? LuaParser.AstSnapshot
---@param request? table
local function queuePublication(self, uri, ast, request)
    if not self.pending[uri] and self.files[uri] == ast then
        return
    end
    self.pending[uri] = { ast = ast, declarations = ast and self:collectDeclarations(ast), request = request }
    if next(self.evaluations) == nil then
        self:flushPublications()
    end
end

--- 发布或移除文件快照，求值期间延后生效。
---@param uri Uri
---@param ast? LuaParser.AstSnapshot # nil 表示移除
function M:publish(uri, ast)
    self.parseRequests[uri] = nil
    if not ast then
        self.parseStates[uri] = nil
    end
    queuePublication(self, uri, ast)
end

--- 登记当前文档版本和解析配置修订号，作废旧请求。
---@param uri Uri
---@param version integer
---@param configRevision integer
function M:setParseState(uri, version, configRevision)
    local state = self.parseStates[uri]
    if state?.version == version and state?.configRevision == configRevision then
        return
    end
    self.parseStates[uri] = { version = version, configRevision = configRevision }
    self.parseRequests[uri] = nil
end

--- 请求解析快照，并将仍对应当前版本的结果排入发布队列。
---@async
---@param worker Async.Master|{ awaitRequest: fun(self: table, method: 'parse', input: VM.Snapshot.ParseInput): LuaParser.AstSnapshot? }
---@param uri Uri
---@param input VM.Snapshot.ParseInput
---@return boolean queued # 是否接受解析结果进入发布队列
function M:parseSnapshot(worker, uri, input)
    local state = self.parseStates[uri]
    if  not state
    or  state.version ~= input.version
    or  state.configRevision ~= input.configRevision then
        return false
    end
    local request = {}
    self.parseRequests[uri] = request
    local ast = worker:awaitRequest('parse', input)
    if self.parseRequests[uri] ~= request then
        return false
    end
    if not ast or self.files[uri] == ast and not self.pending[uri] then
        self.parseRequests[uri] = nil
        return false
    end
    queuePublication(self, uri, ast, request)
    return true
end

--- 按文件查询指定名称的声明节点。
---@param name string
---@return VM.Snapshot.Declarations?
function M:getDeclarations(name)
    return self.declarations[name]
end

--- 获取与当前文档版本和解析配置相符的已发布快照。
---@param uri Uri
---@return LuaParser.AstSnapshot?
function M:getCurrentSnapshot(uri)
    local state = self.parseStates[uri]
    if state and self.fileStates[uri] == state then
        return self.files[uri]
    end
    return nil
end

--- 按文件查询指定类名的声明节点。
---@param name string
---@return VM.Snapshot.Declarations?
function M:getClassDeclarations(name)
    return self.declarations['class:' .. name]
end

--- 按文件查询指定全局别名的声明节点。
---@param name string
---@return VM.Snapshot.Declarations?
function M:getAliasDeclarations(name)
    return self.declarations['alias:' .. name]
end

local evaluationGuard = {
    ---@param context VM.Snapshot.Evaluation
    __close = function (context)
        local vm = context.vm
        vm.evaluations[context.thread] = nil
        if next(vm.evaluations) == nil then
            vm:flushPublications()
        end
    end,
}

---@param vm VM.Snapshot
---@param thread thread
---@param callback fun(context: VM.Snapshot.Evaluation, ...: any): ...any
---@param ... any
---@return boolean ok
---@return ... any
local function runEvaluation(vm, thread, callback, ...)
    local context <close> = setmetatable({ vm = vm, thread = thread, active = {} }, evaluationGuard)
    vm.evaluations[thread] = context
    return pcall(callback, context, ...)
end

---@param ok boolean
---@param ... any
---@return ... any
local function unwrapEvaluation(ok, ...)
    if not ok then
        error((...), 0)
    end
    return ...
end

--- 在当前求值上下文中执行回调，并原样返回回调的结果。
---@param callback fun(context: VM.Snapshot.Evaluation, ...: any): ...any
---@param ... any
---@return ... any
function M:withEvaluation(callback, ...)
    local thread = coroutine.running()
    local current = self.evaluations[thread]
    if current then
        return callback(current, ...)
    end
    return unwrapEvaluation(runEvaluation(self, thread, callback, ...))
end
