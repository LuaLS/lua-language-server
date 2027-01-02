local guide = require 'parser.guide'
local M = {}

---@class VM.ValueCache
---@field namedModules? table<Uri, table<string, VM.Type>>
---@field moduleLoad? { root: VM.ValueCache, uri: Uri, name: string }
---@field values table<Uri, table<integer, VM.Value?>?>
---@field observedModules table<Uri, true|VM.Type> # true 只表示模块已被读取，完整的导出类与其他求值结果同代失效。
---@field sharedFieldValues table<string, VM.SharedFieldCache>
---@field latestGlobalWrites table<string, table<Uri, integer>>
---@field preferredGlobals table<string, VM.GlobalPreference|false>
---@field externalFieldPlans table<string, VM.ExternalFieldPlan>
---@field recentFieldPlans? VM.SharedFieldPlanEntry[]
---@field optionalSteps? VM.OptionalSteps
---@field partialQuery? VM.FieldQuery
---@field classTables? table<VM.Graph, table<integer, VM.Type|false>>
---@field globalFactories? table<VM.GlobalWrite, VM.Type>

---@class VM.DiagnosticCache: VM.ValueCache
---@field confirmedWrites table<VM.FieldWrite, true>

---@class VM
---@field diagnosticThreads? table<thread, true?>
---@field diagnosticCache? VM.DiagnosticCache

--- 只在当前协程的诊断期间跳过自动推测。
---@param vm VM
---@return GCNode?
function M.beginDiagnostic(vm)
    local thread = coroutine.running()
    local threads = vm.diagnosticThreads or ls.util.weakKTable()
    if threads[thread] then return nil end
    vm.diagnosticThreads = threads
    threads[thread] = true
    return ls.gc.node(function ()
        threads[thread] = nil
        if not next(threads) then vm.diagnosticThreads = nil end
    end)
end

---@param cache VM.ValueCache
local function clearQueries(cache)
    cache.globalFactories = nil
    cache.environmentFields = nil
    cache.preferredGlobals = {}
    cache.sharedFieldValues = {}
    cache.recentFieldPlans = nil
    cache.partialQuery = nil
    cache.externalFieldPlans = {}
end

---@param cache VM.ValueCache
local function clearValues(cache)
    cache.namedModules = nil
    cache.classTables = nil
    cache.values = {}
    cache.optionalSteps = nil
end

---@param previous? VM.DiagnosticCache
---@param keepValues? boolean
---@return VM.DiagnosticCache
local function newIsolatedCache(previous, keepValues)
    ---@type VM.DiagnosticCache
    local cache = {
        observedModules = previous?.observedModules or {},
        latestGlobalWrites = {},
        confirmedWrites = {},
    }
    if previous and keepValues then
        cache.values = previous.values
        cache.optionalSteps = previous.optionalSteps
    else
        clearValues(cache)
    end
    clearQueries(cache)
    return cache
end

--- 按协程识别诊断请求。嵌套查询沿用最外层求值确定的模式。
---@param vm VM
---@param thread? thread # 最外层求值已确认当前协程没有活动上下文。
---@return VM.ValueCache cache
---@return VM.DiagnosticCache? diagnostic
function M.current(vm, thread)
    local threads = vm.diagnosticThreads
    if not thread then
        thread = coroutine.running()
        local context = vm.evaluations[thread]
        if context then return context.cache, context.diagnostic end
    end
    if not threads?[thread] then return vm end
    local diagnostic = vm.diagnosticCache
    if not diagnostic then
        diagnostic = newIsolatedCache()
        vm.diagnosticCache = diagnostic
    end
    return diagnostic, diagnostic
end

--- 隔离按加载名求值的中间结果。嵌套的普通模块仍使用当前模式的主缓存。
---@param context VM.Evaluation
---@param uri Uri
---@param name? string
---@return GCNode?
function M.enterModule(context, uri, name)
    local previous = context.cache
    if not name and not previous.moduleLoad then return nil end
    local root = previous.moduleLoad?.root or previous
    local diagnostic = context.diagnostic
    local query, projection = context.fieldQuery, context.fieldProjection
    if name then
        local cache = newIsolatedCache()
        cache.moduleLoad = { root = root, uri = uri, name = name }
        context.cache = cache
        if diagnostic then context.diagnostic = cache end
    else
        context.cache = root
        if diagnostic then context.diagnostic = context.vm.diagnosticCache end
    end
    context.fieldQuery, context.fieldProjection = nil, nil
    return ls.gc.node(function ()
        local exported = context.cache.observedModules[uri]
        context.cache, context.diagnostic = previous, diagnostic
        context.fieldQuery, context.fieldProjection = query, projection
        if name and exported and exported ~= true then
            local modules = root.namedModules or {}
            local results = modules[uri] or {}
            results[name] = exported
            modules[uri] = results
            root.namedModules = modules
        end
    end)
end

--- 返回诊断专用存储，普通编辑请求没有这一项。
---@param vm VM
---@return VM.DiagnosticCache?
function M.diagnostic(vm)
    local _, diagnostic = M.current(vm)
    return diagnostic
end

---@param vm VM
local function clearWriteIndexes(vm)
    vm.directGlobalWrites = {}
    vm.latestGlobalWrites = {}
    vm.classWriteSources = nil
    vm.sharedClassPaths = nil
end

---@param vm VM
local function clearEditorQueries(vm)
    clearQueries(vm)
    vm.methodResultHints = nil
    vm.metaNamespaces = nil
    vm.aliasBodies = nil
    vm.visibleClasses = nil
    vm.fieldOrders = nil
    vm.namespaceFields = {}
end

--- 在通知资源等待者之前撤回旧的跨文件索引和编辑器查询。
---@param vm VM
function M.preparePublication(vm)
    clearWriteIndexes(vm)
    clearEditorQueries(vm)
end

--- 按增量发布、内存回收或整代重置清理缓存，整代重置也撤回通知期间求出的值。
---@param vm VM
---@param mode 'edit'|'release'|'reset'
function M.invalidate(vm, mode)
    if mode ~= 'edit' then
        clearEditorQueries(vm)
        clearValues(vm)
        vm.indexAliases = nil
        vm.receiverHints = nil
        vm.ownerHints = nil
        vm.propertyOwners = nil
        vm.instanceFieldHints = nil
        vm.factoryRegistries = nil
    end
    if mode == 'reset' then
        vm.diagnosticCache = nil
        vm.valueGeneration = vm.generation
        vm.observedModules = {}
        vm.tableSources = setmetatable({}, { __mode = 'k' })
    elseif vm.diagnosticCache then
        vm.diagnosticCache = newIsolatedCache(vm.diagnosticCache, mode == 'edit')
    end
end

--- 初始化编辑器缓存，首次诊断时再分配独立存储。
---@param vm VM
function M.initialize(vm)
    clearWriteIndexes(vm)
    M.invalidate(vm, 'reset')
end

-- 这些错误可以出现在尚未打完的局部声明和成员访问中。
local incomplete = {
    ['expected-expression'] = true,
    ['expected-field-name'] = true,
    ['expected-call-arguments'] = true,
}

--- 末尾最多增加、移除或改写一条局部声明，只允许一个简单的读取链。
--- 直接检查节点布局，排除解析恢复产生的孤立节点、注解和额外表达式。
---@param ast LuaParser.Ast
---@param limit integer
---@param statement? integer
---@return boolean
---@return string? receiver
local function readTail(ast, limit, statement)
    if not statement then
        return #ast.kind == limit and #ast.errors == 0
    end
    if statement ~= #ast.kind or ast.kind[statement] ~= 'local' or ast.next[statement] then
        return false
    end
    local start = guide.getRange(ast, statement)
    for _, problem in ipairs(ast.errors) do
        if problem.start < start or not incomplete[problem.code] then
            return false
        end
    end
    local name = ast.first[statement]
    if not name or name ~= limit + 1 or ast.kind[name] ~= 'name' or ast.data[name] == '_ENV' then
        return false
    end
    local value = ast.next[name]
    if not value then
        return statement == name + 1
    end
    if ast.next[value] or value ~= statement - 1 then
        return false
    end
    while ast.kind[value] == 'field' or ast.kind[value] == 'method' do
        local receiver = ast.first[value]
        local key = ast.next[receiver]
        if key then
            if ast.kind[key] ~= 'field-name' or ast.next[key] or key ~= value - 1 or receiver ~= key - 1 then
                return false
            end
        elseif receiver ~= value - 1 then
            return false
        end
        value = receiver
    end
    if ast.kind[value] ~= 'read' or value ~= name + 1 or ast.data[value] == '_ENV' then
        return false
    end
    return true, ast.data[value]
end

--- 新增的局部函数或局部表读取可能改变闭包初始化证明和逃逸分析。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param locals table<string, integer>
---@param name? string
---@return boolean
local function stableReceiver(ast, graph, locals, name)
    local declaration = name and locals[name]
    if not declaration then
        return true
    end
    local initializer = graph.declaredInitializers[declaration]
    return not graph.reassignedLocals[declaration] and not graph.capturedWrites[declaration]
       and not graph.castTargets[declaration] and ast.kind[initializer] ~= 'function'
       and ast.kind[initializer] ~= 'table'
end

--- 局部名称和引用索引服务于查找位置，不参与其他文件的取值。
--- 文件私有类和别名也有自己的节点身份，保守地与公开声明一起失效。
---@param ast LuaParser.Ast
---@param declarations table<string, integer[]>
---@return boolean
local function privateFile(ast, declarations)
    for key in pairs(declarations) do
        if key:find(':', 1, true) and key:sub(1, 9) ~= 'name-use:' and key:sub(1, 9) ~= 'type-use:' then
            return false
        end
    end
    for _, kind in ipairs(ast.kind) do
        if kind == 'class' or kind == 'cat-alias' then
            return false
        end
    end
    return true
end

-- 前一语句不能是待绑定到新声明的注解、标签或控制流边界。
local boundary = {
    ['local'] = true,
    ['local-function'] = true,
    ['function-declaration'] = true,
    ['global-function'] = true,
    ['assign'] = true,
}

--- 返回可保留的最大节点号。0 仅清本文件，nil 清整个工作区。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param declarations table<string, integer[]>
---@param limit integer
---@param before? integer
---@param after? integer
---@return integer?
function M.keepThrough(vm, uri, ast, declarations, limit, before, after)
    local old = assert(vm.files[uri])
    if vm.observedModules[uri] then
        return nil
    end
    if limit > 0 and boundary[old.kind[limit]] and (before or after) then
        local left, removed = readTail(old, limit, before)
        local right, added = readTail(ast, limit, after)
        if left and right then
            local graph = vm:getBindings(uri)
            local _, finish = guide.getRange(old, limit)
            local locals = vm:getVisibleLocals(uri, finish + 1)
            if graph and not graph.fieldScopeHasJumps[old.root] and not locals._ENV
            and not next(graph.implicitEnvironmentWrites)
            and stableReceiver(old, graph, locals, removed)
            and stableReceiver(old, graph, locals, added) then
                return limit
            end
        end
    end
    local previous = vm.fileDeclarations[uri]
    if previous and privateFile(old, previous) and privateFile(ast, declarations) then
        return 0
    end
    return nil
end

---@param vm VM
---@param store VM.ValueCache
---@param uri Uri
---@param limit integer
local function discardAfter(vm, store, uri, limit)
    local steps = store.optionalSteps
    if steps and steps[uri] then
        if limit == 0 then
            steps[uri] = nil
        else
            for node in pairs(steps[uri]) do
                if node > limit then steps[uri][node] = nil end
            end
        end
    end
    local values = store.values[uri]
    if not values then
        return
    end
    for node, value in pairs(values) do
        if node > limit then
            local source = vm.tableSources[value]
            if source and source.uri == uri and source.node == node then
                vm.tableSources[value] = nil
            end
            values[node] = nil
        end
    end
    if limit == 0 then
        store.values[uri] = nil
    end
end

--- 同步撤回编辑位置之后的节点值和可选链状态。
---@param vm VM
---@param uri Uri
---@param limit integer
function M.discardAfter(vm, uri, limit)
    discardAfter(vm, vm, uri, limit)
    if vm.diagnosticCache then discardAfter(vm, vm.diagnosticCache, uri, limit) end
end

return M
