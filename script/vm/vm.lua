---@alias VM.ParseInput { text: string, version: integer, configRevision: integer, options?: LuaParser.CompileOptions }
---@alias VM.Declarations table<Uri, integer[]>
---@alias VM.TableSource { uri: Uri, node: integer, fields: table<any, integer>, returns?: integer[] }
---@alias VM.ModuleResolver fun(name: string, callUri: Uri): Uri?
---@alias VM.Evaluation { vm: VM, thread: thread, active: table<Uri, table<integer, true>>, activeModules: table<Uri, true> }

---@class VM
---@field files table<Uri, LuaParser.Ast?>
---@field declarations table<string, VM.Declarations?>
local M = Class 'VM'

--- 判断节点种类是否为调用。
---@param kind? string
---@return boolean
function ls.vm.isCall(kind)
    return kind == 'call' or kind == 'safe-call'
end

--- 判断连续访问或调用链中是否含有安全操作。
---@param ast LuaParser.Ast
---@param node? integer
---@return boolean
function ls.vm.hasSafeChain(ast, node)
    while node do
        local kind = ast.kind[node]
        if kind == 'safe-field' or kind == 'safe-method' or kind == 'safe-call' then
            return true
        end
        if kind ~= 'field' and kind ~= 'method' and kind ~= 'call' then
            return false
        end
        node = ast.first[node]
    end
    return false
end

--- 创建独立的 VM；仅在调用方显式启用时执行自定义别名求值体。
---@param enableCustomAliases? boolean
---@param resolveModule? VM.ModuleResolver
---@return VM
function ls.vm.create(enableCustomAliases, resolveModule)
    return New 'VM' (enableCustomAliases, resolveModule)
end

---@param enableCustomAliases? boolean
---@param resolveModule? VM.ModuleResolver
function M:__init(enableCustomAliases, resolveModule)
    self.enableCustomAliases = enableCustomAliases == true
    self.trustedCustomSnapshots = setmetatable({}, { __mode = 'k' }) ---@type table<LuaParser.Ast, true>
    self.resolveModule = resolveModule
    self.files = {}
    self.fileStates = {}
    self.generation = 0
    self.onGenerationChanged = ls.sevent.create()
    self.graphs = {}
    self.values = {}
    self.tableSources = setmetatable({}, { __mode = 'k' }) ---@type table<table, VM.TableSource>
    self.pending = {}
    self.parseRequests = {}
    self.parseStates = {}
    self.evaluations = {}
    self.declarations = {}
    self.fileDeclarations = {}
    self.environment = {}
end

--- 收集当前位置可见的类和别名名称。
---@param uri Uri
---@return table<string, true>
function M:getTypeCompletionNames(uri)
    local names = {}
    for key in pairs(self.declarations) do
        local kind, name = key:match('^(class):(.*)$')
        if not kind then
            kind, name = key:match('^(alias):(.*)$')
        end
        if kind and name then
            names[name] = true
        end
    end
    local graph = self:getGraph(uri)
    for name in pairs(graph?.localTypes or {}) do
        names[name] = true
    end
    return names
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
                    ---@cast files VM.Declarations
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
        self.generation = self.generation + 1
        self.graphs = {}
        self.values = {}
        self.tableSources = setmetatable({}, { __mode = 'k' })
        self.onGenerationChanged:fire(self.generation)
    end
end

---@param self VM
---@param uri Uri
---@param ast? LuaParser.Ast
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
---@param ast? LuaParser.Ast # nil 表示移除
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
---@param worker Async.Master|{ awaitRequest: fun(self: table, method: 'parse', input: VM.ParseInput): LuaParser.Ast? }
---@param uri Uri
---@param input VM.ParseInput
---@param trustCustomAliases? boolean # 仅由宿主根据解析输入的来源授权
---@return boolean queued # 是否接受解析结果进入发布队列
function M:parseSnapshot(worker, uri, input, trustCustomAliases)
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
    if trustCustomAliases then
        self.trustedCustomSnapshots[ast] = true
    end
    queuePublication(self, uri, ast, request)
    return true
end

--- 按文件查询指定名称的声明节点。
---@param name string
---@return VM.Declarations?
function M:getDeclarations(name)
    return self.declarations[name]
end

--- 获取与当前文档版本和解析配置相符的已发布快照。
---@param uri Uri
---@return LuaParser.Ast?
function M:getCurrentSnapshot(uri)
    local state = self.parseStates[uri]
    if state and self.fileStates[uri] == state then
        return self.files[uri]
    end
    return nil
end

--- 按文件查询指定类名的声明节点。
---@param name string
---@return VM.Declarations?
function M:getClassDeclarations(name)
    return self.declarations['class:' .. name]
end

--- 按文件查询指定全局别名的声明节点。
---@param name string
---@return VM.Declarations?
function M:getAliasDeclarations(name)
    return self.declarations['alias:' .. name]
end

--- 查询已索引的全局声明名。
---@return table<string, true>
function M:getGlobalCompletionNames()
    local names = {}
    for key in pairs(self.declarations) do
        if key:sub(1, 7) == 'global:' then
            names[key:sub(8)] = true
        end
    end
    return names
end

local evaluationGuard = {
    ---@param context VM.Evaluation
    __close = function (context)
        local vm = context.vm
        vm.evaluations[context.thread] = nil
        if next(vm.evaluations) == nil then
            vm:flushPublications()
        end
    end,
}

---@param vm VM
---@param thread thread
---@param callback fun(context: VM.Evaluation, ...: any): ...any
---@param ... any
---@return boolean ok
---@return ... any
local function runEvaluation(vm, thread, callback, ...)
    local context <close> = setmetatable({ vm = vm, thread = thread, active = {}, activeModules = {} }, evaluationGuard)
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
---@param callback fun(context: VM.Evaluation, ...: any): ...any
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
