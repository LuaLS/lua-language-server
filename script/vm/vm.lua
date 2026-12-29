local declarationArchive = require 'vm.declaration-archive'
local declarationIndex = require 'vm.declarations'
local memberNames = require 'vm.member-names'
local relocateWhitespace = require 'parser.whitespace'
local valueCache = require 'vm.value-cache'
local diagnosticEdit = require 'vm.diagnostic-edit'
local registry = require 'metaprogram.registry'
local native = require 'luals.native'

---@alias VM.ParseInput { text: string, version: integer, configRevision: integer, options?: LuaParser.CompileOptions, batch?: integer, shared?: boolean, uri?: Uri, patterns?: string }
---@alias VM.ParseState { version: integer, configRevision: integer, prefix?: integer, session?: integer, edit?: VM.DiagnosticEdit }
---@alias VM.ParseWorker Async.Master|Scope.GraphBatch|{ awaitRequest: fun(self: table, method: 'parse', input: VM.ParseInput): (LuaParser.Ast?, LuaParser.PackedColumns?, VM.SnapshotDeclarations?) }
---@alias VM.Declarations table<Uri, integer[]>
---@alias VM.TableSource {
---    uri: Uri,
---    node: integer,
---    fields: table<any, integer>,
---    fieldTypes?: table<any, integer>,
---    exposedField?: integer,
---    sharedType?: VM.Type|false,
---    sharedFields?: table<VM.FlowKey, VM.RecordField>,
---    partialFields?: boolean,
---    fieldLiterals?: table<integer, table>,
---    returns?: integer[],
---    returnedBase?: table,
---    instance?: VM.ReturnedInstance,
---    iterationIndex?: VM.Type,
---    iterationArray?: VM.Type,
---    arrayScalars?: VM.Value[],
---}
---@alias VM.ModuleResolver fun(name: string, callUri: Uri): Uri?
---@alias VM.FieldQuery {
---    uri: Uri,
---    shared?: table<string, VM.SharedFieldCache>,
---    optionalSteps?: VM.OptionalSteps,
---    globalRoot?: integer,
---    values: table<Uri, table<integer, VM.Value>>,
---    literals: table<integer, table>,
---}
---@alias VM.Evaluation { vm: VM, thread: thread, fieldQuery?: VM.FieldQuery, callReceivers?: table<VM.FieldWrite, { value?: VM.Value }>, active: table<Uri, table<integer, true>>, activeModules: table<Uri, true>, recursionCount?: integer, forwarding?: table<VM.Signature, true>, genericCallbacks?: table<VM.Signature|VM.OverloadSet, true>, callbacks?: table<VM.UniqueCall|VM.CallbackContext, VM.Signature|false>, inferring: table<Uri, table<integer, true>> }

---@class VM
---@field parseStates table<Uri, VM.ParseState?>
---@field previousFlows table<Uri, VM.PreviousFlow?>
---@field optionalSteps? VM.OptionalSteps
---@field fileStates table<Uri, VM.ParseState?>
---@field files table<Uri, LuaParser.Ast?>
---@field indexAliases? table<string, table<Uri, boolean>>
---@field diagnosticGraphs? table<Uri, userdata>
---@field metaScope? Scope
---@field memberPermissions table<Uri, VM.MemberPermissions?>
---@field resolveEnvironment? fun(context: VM.Evaluation, uri: Uri, node: integer, name: string): VM.Value?, boolean?
---@field metaFaults? { origin: table, paths: table[][], message: string }[]
---@field meta? { files: table<Uri, table[]>, registry?: table, names?: table<string, table[]>, editor?: { vm: VM } }
---@field resources? table<Uri, Meta.Resource>
---@field metaAliases? table<LuaParser.Ast, table<string, table>>
---@field pendingTypeReset? boolean
---@field declarations table<string, VM.Declarations?>
---@field declarationLists table<integer, integer[]>
---@field latestGlobalWrites table<string, table<Uri, integer>>
---@field directGlobalWrites table<string, VM.Declarations>
---@field preferredGlobals table<string, VM.GlobalPreference|false>
---@field classWriteSources? table<Uri, table<Uri, true>>
---@field sharedClassPaths? table<string, VM.ClassFieldPath>
---@field fieldOrders? table<integer, string[]>
---@field sharedFieldValues table<string, VM.SharedFieldCache>
---@field aliasBodies? table<Uri, table<integer, VM.Value>>
---@field recentFieldPlans? VM.SharedFieldPlanEntry[]
---@field partialQuery? VM.FieldQuery
---@field externalFieldPlans table<string, VM.ExternalFieldPlan>
---@field namespaceFields table<string, VM.NamespaceField|false>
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
    self.typeQueries = {}
    self.typeReaders = {}
    self.fileQueries = {}
    self.fileReaders = {}
    self.diagnosticVersions = {}
    self.diagnosticBase = 0
    if resolveModule then
        self.resolveModule = function (name, caller)
            local uri = resolveModule(name, caller)
            if uri and caller then self:observeFile(caller, uri) end
            return uri
        end
    end
    self.files = {}
    self.fileStates = {}
    self.generation = 0
    self.inputRevision = 0
    self.metaEpoch = 0
    self.moduleGeneration = 0
    self.moduleConsumers = {} ---@type table<Uri, true>
    self.valueGeneration = 0
    -- true 只表示模块已被读取；完整的导出类与其他求值结果同代失效。
    self.observedModules = {} ---@type table<Uri, true|VM.Type>
    self.onGenerationChanged = ls.sevent.create()
    self.onPositionsChanged = ls.sevent.create()
    self.graphs = {}
    self.previousFlows = {}
    self.values = {}
    self.tableSources = setmetatable({}, { __mode = 'k' }) ---@type table<table, VM.TableSource>
    self.pending = {}
    self.parseRequests = {}
    self.parseStates = {}
    self.evaluations = {}
    self.declarations = {}
    self.declarationLists = ls.util.weakVTable()
    self.fileDeclarations = {}
    self.memberPermissions = {}
    self.directGlobalWrites = {}
    self.preferredGlobals = {}
    self.latestGlobalWrites = {}
    self.sharedFieldValues = {}
    self.externalFieldPlans = {}
    self.namespaceFields = {}
    self.environment = {}
end

--- 更换根目录后，已有快照中的类型名也需要重新绑定。
---@param resolve fun(uri: Uri): VM.TypeRoot
function M:setTypeRootResolver(resolve)
    self.resolveTypeRoot = resolve
    if next(self.files) then
        self:invalidateDiagnostics(true)
        self.generation = self.generation + 1
        self:resetValues()
        registry.invalidate(self)
        if self.resources then require 'metaprogram.resources'.clear(self, true) end
        if self.meta then self.meta.registry = nil end
        self.onGenerationChanged:fire(self.generation)
    end
end

---@param vm VM
local function clearValues(vm)
    vm.indexAliases = nil
    vm.classTables = nil
    vm.globalFactories = nil
    vm.preferredGlobals = {}
    vm.metaNamespaces = nil
    vm.receiverHints = nil
    vm.sharedFieldValues = {}
    vm.recentFieldPlans = nil
    vm.aliasBodies = nil
    vm.visibleClasses = nil
    vm.fieldOrders = nil
    vm.partialQuery = nil
    vm.externalFieldPlans = {}
    vm.namespaceFields = {}
    vm.values = {}
    vm.optionalSteps = nil
end

--- 仅释放可重算的值，保留当前代仍存活的表来源和已观察的模块。
---@return boolean released
function M:releaseValues()
    if next(self.evaluations) then return false end
    clearValues(self)
    return true
end

--- 清除依赖本代声明的求值结果。
function M:resetValues()
    clearValues(self)
    self.valueGeneration = self.generation
    self.observedModules = {}
    self.tableSources = setmetatable({}, { __mode = 'k' })
end

--- 文件内容或写入候选变化时，诊断线程暂存的图与主图一起失效。
---@param vm VM
---@param uri Uri
---@param graph? VM.Graph
local function replaceGraph(vm, uri, graph)
    vm.graphs[uri] = graph
    if vm.diagnosticGraphs then vm.diagnosticGraphs[uri] = nil end
end

--- 调用点只依赖写入别名是否存在。首次声明或移除最后一个来源时重新建图。
---@param vm VM
---@param key string
local function invalidateWriteAlias(vm, key)
    if not vm.writeShapes and not vm.diagnosticGraphs then return end
    if key:sub(1, 12) ~= 'write-alias:' or not vm.declarations['writes:declaration'] then return end
    for source in pairs(vm.declarations['name-use:' .. key:sub(13)] or {}) do
        replaceGraph(vm, source)
        vm.previousFlows[source] = nil
    end
end

---@param vm VM
---@param uri Uri
---@param previous? table<string, integer[]>
---@param current? table<string, integer[]>
local function updateDeclarations(vm, uri, previous, current)
    if previous then
        for name in pairs(previous) do
            local files = vm.declarations[name]
            ---@cast files VM.Declarations
            if not declarationArchive.update(files, uri) then
                vm.declarations[name] = nil
                if not current?[name] then invalidateWriteAlias(vm, name) end
            end
        end
    end
    if current then
        for name, nodes in pairs(current) do
            local files = vm.declarations[name]
            if not files then
                if not previous?[name] then invalidateWriteAlias(vm, name) end
                files = {}
                vm.declarations[name] = files
            end
            local shared = declarationIndex.share(vm.declarationLists, nodes)
            current[name] = shared
            declarationArchive.update(files, uri, shared)
        end
    end
    vm.fileDeclarations[uri] = current
end

--- 同批发布只推进一次文档代数。任一文件可能改变外部值时，整批求值缓存失效。
function M:flushPublications()
    if next(self.pending) == nil and not self.pendingTypeReset then
        return
    end
    local publishing = next(self.pending) ~= nil
    local changed = self.pendingTypeReset == true
    local reset = changed
    self:invalidateDiagnostics(reset)
    self.pendingTypeReset = nil
    for uri, change in pairs(self.pending) do
        local current = not change.request or self.parseRequests[uri] == change.request
        if current and change.request then
            self.parseRequests[uri] = nil
        end
        if current and self.files[uri] ~= change.ast then
            local previous = self.fileDeclarations[uri]
            if not previous or not change.declarations or previous['meta:module'] or change.declarations['meta:module'] then
                self.moduleGeneration = self.generation + 1
            end
            if previous?['writes:declaration'] or change.declarations?['writes:declaration'] then
                self.writeShapes = nil
                for source in pairs(self.declarations['writes:call'] or {}) do
                    replaceGraph(self, source)
                    self.previousFlows[source] = nil
                end
                reset = true
            end
            local state = self.parseStates[uri]
            local old = self.files[uri]
            local graph = self.graphs[uri]
            self.previousFlows[uri] = nil
            local keep
            if change.request and state?.prefix and old and change.ast
            and not old.environment and not change.ast.environment
            and old.version == change.ast.version and old.optionalChainFalsy == change.ast.optionalChainFalsy then
                local limit, before, after = ls.vm.unchangedStatements(old, change.ast, state.prefix)
                if limit > 0 and graph?.flowReady and next(graph.functionParents) then
                    self.previousFlows[uri] = { graph = graph, limit = limit }
                end
                if not reset and not old.metaBlocks and not change.ast.metaBlocks
                and not self.trustedCustomSnapshots[old] and not self.trustedCustomSnapshots[change.ast] then
                    keep = valueCache.keepThrough(self, uri, change.ast, change.declarations, limit, before, after)
                end
            end
            if keep then
                valueCache.discardAfter(self, uri, keep)
            else
                reset = true
            end
            updateDeclarations(self, uri, previous, change.declarations)
            self.memberPermissions[uri] = change.permissions
            replaceGraph(self, uri, change.request?.bindings)
            registry.update(self, uri, change.ast)
            self.files[uri] = change.ast
            self.fileStates[uri] = change.request and self.parseStates[uri] or nil
            changed = true
        end
    end
    self.pending = {}
    if changed then
        self.generation = self.generation + 1
        self.directGlobalWrites = {}
        self.preferredGlobals = {}
        self.classWriteSources = nil
        self.metaNamespaces = nil
        self.sharedClassPaths = nil
        self.latestGlobalWrites = {}
        self.sharedFieldValues = {}
        self.globalFactories = nil
        self.recentFieldPlans = nil
        self.aliasBodies = nil
        self.visibleClasses = nil
        self.fieldOrders = nil
        self.partialQuery = nil
        self.externalFieldPlans = {}
        self.namespaceFields = {}
        if self.meta or self.metaAliases then registry.invalidate(self) end
        if publishing and self.resources then
            require 'metaprogram.resources'.clear(self, reset)
        end
        if reset then
            self:resetValues()
        end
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
    local declarations, permissions
    if ast then
        local matchName, patterns = memberNames.forFile(self.metaScope?.config, uri)
        local prepared = request?.declarations
        if prepared and prepared.patterns == patterns then
            declarations, permissions = declarationIndex.openLists(prepared.lists), prepared.permissions
        else
            declarations, permissions = self:collectDeclarations(ast, matchName)
        end
    end
    self.pending[uri] = { ast = ast, declarations = declarations, permissions = permissions, request = request }
    if next(self.evaluations) == nil then
        self:flushPublications()
    end
end

--- 发布或移除文件快照，求值期间延后生效。
---@param uri Uri
---@param ast? LuaParser.Ast # nil 表示移除
function M:publish(uri, ast)
    self.parseRequests[uri] = nil
    if not ast and self.parseStates[uri] then
        self.inputRevision = self.inputRevision + 1
        self.parseStates[uri] = nil
    end
    queuePublication(self, uri, ast)
end

--- 登记当前文档版本和解析配置修订号，作废旧请求。
---@param uri Uri
---@param version integer
---@param configRevision integer
---@param prefix? integer # 本次增量编辑开始前未变的字节数
---@param session? integer
---@param edit? VM.DiagnosticEdit
function M:setParseState(uri, version, configRevision, prefix, session, edit)
    local state = self.parseStates[uri]
    if not state or state.configRevision ~= configRevision then
        prefix, edit = nil, nil
    elseif state.version == version then
        -- 同文本重开不会推进文档版本。新会话已确认当前快照后，下一次编辑可从它开始。
        if state == self.fileStates[uri] and not self.parseRequests[uri] then
            state.session = session
        end
        return
    elseif version ~= state.version + 1 or state.session ~= session then
        prefix, edit = nil, nil
    elseif state ~= self.fileStates[uri] then
        edit = diagnosticEdit.compose(state.edit, edit)
        prefix = prefix and state.prefix and math.min(prefix, state.prefix)
    end
    local updated = { version = version, configRevision = configRevision, prefix = prefix, session = session }
    if edit then updated.edit = edit end
    if state then self.inputRevision = self.inputRevision + 1 end
    self.parseStates[uri] = updated
    self.parseRequests[uri] = nil
end

--- 连续修改恢复了已发布快照的原文。位置和语义都未变，旧的解析请求仍须作废。
---@param uri Uri
---@param ast LuaParser.Ast
function M:restoreSnapshot(uri, ast)
    local previous = self.fileStates[uri]
    local state = self.parseStates[uri]
    if previous and state and previous.configRevision == state.configRevision
    and previous.session == state.session and self.files[uri] == ast
    and not self.pending[uri] and not self.parseRequests[uri] then
        self.fileStates[uri] = state
    end
end

--- 同一写入在按节点索引和流分析结果里可能被多次引用。只遍历各自的所有者。
---@param graph VM.Graph
---@param first integer
---@param delta integer
local function moveWrites(graph, first, delta)
    if delta == 0 then
        return
    end
    for _, write in pairs(graph.globalWrites or {}) do
        if write.finish > first then
            write.finish = write.finish + delta
            if write.flowWrite then
                write.flowWrite.finish = write.finish
            end
        end
    end
    local function move(writes)
        for _, write in ipairs(writes or {}) do
            if write.finish > first then
                write.finish = write.finish + delta
            end
        end
    end
    move(graph.fieldWrites)
    move(graph.globalFieldWrites)
    move(graph.rootFieldCallWrites)
end

--- 当前已发布版本上的单次空白编辑。求值期间不能原地移动图中写入的位置。
---@param uri Uri
---@param version integer
---@param configRevision integer
---@param text string
---@param first integer
---@param last integer
---@param inserted string
---@return boolean
function M:tryWhitespaceEdit(uri, version, configRevision, text, first, last, inserted)
    local ast = self:getCurrentSnapshot(uri)
    local state = self.fileStates[uri]
    if not ast or not state or state.configRevision ~= configRevision or state.version + 1 ~= version
    or ast.metaBlocks or ast.customOffsets
    or self.trustedCustomSnapshots[ast] or self.pending[uri] or self.parseRequests[uri]
    or next(self.evaluations) then
        return false
    end
    local zone <close> = ls.tracy and ls.tracy.zone('snapshot.whitespace')
    local updated = relocateWhitespace(ast, text, first, last, inserted)
    if not updated then
        return false
    end
    local graph = self.graphs[uri]
    if graph then
        moveWrites(graph, first, first + #inserted - last)
    end
    self:setParseState(uri, version, configRevision, nil, state.session)
    self.files[uri] = updated
    self.fileStates[uri] = self.parseStates[uri]
    self.onPositionsChanged:fire(uri)
    return true
end

--- 请求解析快照，并将仍对应当前版本的结果排入发布队列。
---@async
---@param worker VM.ParseWorker
---@param uri Uri
---@param input VM.ParseInput
---@param trustCustomAliases? boolean # 仅由宿主根据解析输入的来源授权
---@return boolean queued # 是否接受解析结果进入发布队列
function M:parseSnapshot(worker, uri, input, trustCustomAliases)
    return self:prepareSnapshot(worker, uri, input, trustCustomAliases) and self:publishPreparedSnapshot(uri)
end

--- 只接收当前版本的解析结果。连续输入时，语法诊断可先读新树，VM 仍保留旧语义。
---@async
---@param worker VM.ParseWorker
---@param uri Uri
---@param input VM.ParseInput
---@param trustCustomAliases? boolean
---@return boolean
function M:prepareSnapshot(worker, uri, input, trustCustomAliases)
    local state = self.parseStates[uri]
    if  not state
    or  state.version ~= input.version
    or  state.configRevision ~= input.configRevision then
        return false
    end
    local request = {}
    self.parseRequests[uri] = request
    local ast, packed, declarations = worker:awaitRequest('parse', input)
    if self.parseRequests[uri] ~= request then
        return false
    end
    if not ast or self.files[uri] == ast and not self.pending[uri] then
        self.parseRequests[uri] = nil
        return false
    end
    if packed then
        for name, data in pairs(packed) do
            local column = native.openIndices?(data, #ast.kind)
            if not column then
                self.parseRequests[uri] = nil
                return false
            end
            ast[name] = column
        end
    end
    if trustCustomAliases then
        self.trustedCustomSnapshots[ast] = true
    end
    request.declarations = declarations
    request.ast = ast
    return true
end

---@param uri Uri
---@return LuaParser.Ast?
function M:getSyntaxSnapshot(uri)
    return self.parseRequests[uri]?.ast or self:getCurrentSnapshot(uri)
end

---@param uri Uri
---@return boolean
function M:publishPreparedSnapshot(uri)
    local request = self.parseRequests[uri]
    if not request or not request.ast then
        return false
    end
    local zone <close> = ls.tracy and ls.tracy.zone('snapshot.publish')
    queuePublication(self, uri, request.ast, request)
    return true
end

--- 按文件查询指定名称的声明节点。
---@param name string
---@return VM.Declarations?
function M:getDeclarations(name)
    local sources = self.declarations[name]
    return sources and declarationArchive.open(sources)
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
    return self:getDeclarations('class:' .. name)
end

--- 按文件查询指定全局别名的声明节点。
---@param name string
---@return VM.Declarations?
function M:getAliasDeclarations(name)
    return self:getDeclarations('alias:' .. name)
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
---@async callback
---@param callback fun(context: VM.Evaluation, ...: any): ...any
---@param ... any
---@return boolean ok
---@return ... any
local function runEvaluation(vm, thread, callback, ...)
    local context <close> = setmetatable({ vm = vm, thread = thread, active = {}, activeModules = {}, inferring = {} }, evaluationGuard)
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
---@async callback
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
