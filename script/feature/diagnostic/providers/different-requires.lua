local nodeCount = require 'parser.shared-snapshot'.nodeCount
local valueCache = require 'vm.value-cache'
local guide = require 'parser.guide'
local prepareGraph = require 'feature.diagnostic.prepare-graph'
local typed = require 'metaprogram.typed-calls'

---@class Feature.ModuleLoad
---@field name string
---@field target Uri
---@field argument integer

---@alias Feature.ModuleFiles table<Uri, Feature.ModuleLoad[]>

---@alias Feature.ModuleScan { worker?: Feature.Diagnostic.Parallel, dispatch?: Task }

---@class Feature.ModuleReport
---@field items Feature.Diagnostic[]
---@field targets table<integer, Uri>
---@field conflicts table<Uri, boolean>
---@field results Feature.Diagnostic[]

---@class Feature.ModuleLoads
---@field reports table<Uri, Feature.ModuleReport>
---@field generation integer
---@field revision integer
---@field modules integer
---@field epoch integer
---@field versions table<Uri, integer>
---@field values integer
---@field paths Scope.VisiblePathCache
---@field aliases table<Uri, table<integer, boolean>>
---@field files Feature.ModuleFiles
---@field names table<Uri, string>
---@field conflicts table<Uri, boolean>
---@field complete? boolean
---@field scan? Feature.ModuleScan

---@type table<Scope, Feature.ModuleLoads>
local indexes = setmetatable({}, { __mode = 'k' })

local function group(index, load)
    if index.names[load.target] and index.names[load.target] ~= load.name then
        index.conflicts[load.target] = true
    end
    index.names[load.target] = load.name
end

---@param scope Scope
---@param index Feature.ModuleLoads
---@return boolean
local function current(scope, index)
    local vm = scope.vm
    return index.generation == vm.generation and index.values == vm.valueGeneration
       and index.epoch == vm.metaEpoch and index.revision == scope.configRevision
       and index.paths == scope.visiblePathCache
end

---@param scope Scope
---@return Feature.ModuleLoads?
local function getIndex(scope)
    local vm = scope.vm
    local declarations = vm:getAliasDeclarations('Lua.RequireName')
    if not declarations then return nil end
    local index = indexes[scope]
    if index and current(scope, index) then
        return index
    end
    local aliases = {}
    for source, nodes in pairs(declarations) do
        if scope:findRoot(source)?.kind == 'builtin' then
            aliases[source] = ls.util.arrayToHash(nodes)
        end
    end
    if not next(aliases) then return nil end
    local previous = index
    index = {
        generation = vm.generation,
        versions = {},
        modules = vm.moduleGeneration,
        epoch = vm.metaEpoch,
        values = vm.valueGeneration,
        revision = scope.configRevision,
        paths = scope.visiblePathCache,
        aliases = aliases,
        files = {},
        names = {},
        conflicts = {},
        reports = {},
    }
    if previous and previous.generation ~= index.generation
    and previous.modules == index.modules and previous.epoch == index.epoch
    and previous.paths == index.paths and previous.revision == index.revision then
        for uri, loads in pairs(previous.files) do
            local version = previous.versions[uri]
            if vm.files[uri] and version == vm:diagnosticRevision(uri) then
                index.versions[uri], index.files[uri] = version, loads
                -- 中间一代可能未完成。报告自带上次交付的冲突表，等新清单完整后再逐项核对。
                index.reports[uri] = previous.reports[uri]
                for _, load in ipairs(loads) do group(index, load) end
            end
        end
    end
    indexes[scope] = index
    return index
end

---@async
---@param scope Scope
---@param uri Uri
---@param loads Feature.ModuleLoad[]
---@param argument integer
local function record(scope, uri, loads, argument)
    local name, complete = scope.vm:evaluate(uri, argument)
    if not complete or type(name) ~= 'string' then return end
    local target = scope:searchFiles(name, uri)[1]
    if not target then return end
    loads[#loads+1] = { name = name, target = target, argument = argument }
end

---@param vm VM
---@param index Feature.ModuleLoads
---@param uri Uri
---@param loads Feature.ModuleLoad[]
local function store(vm, index, uri, loads)
    index.files[uri] = loads
    index.versions[uri] = vm:diagnosticRevision(uri)
    vm.moduleConsumers[uri] = #loads > 0 or nil
    for _, load in ipairs(loads) do group(index, load) end
end

---@async
---@param scope Scope
---@param index Feature.ModuleLoads
---@param uri Uri
---@param ast LuaParser.Ast
---@param calls integer[]
---@param getCallable? async fun(node: integer): VM.Value?
---@return Feature.ModuleLoad[]
local function collect(scope, index, uri, ast, calls, getCallable)
    if index.files[uri] then return index.files[uri] end
    local guard <close> = valueCache.beginDiagnostic(scope.vm)
    local loads = {}
    typed.each(scope.vm, uri, ast, index.aliases, function (_, _, argument) ---@async
        if argument then record(scope, uri, loads, argument) end
    end, getCallable, calls)
    store(scope.vm, index, uri, loads)
    return loads
end

---@async
---@param scope Scope
---@param index Feature.ModuleLoads
---@param scan Feature.ModuleScan
---@return boolean
local function scanFiles(scope, index, scan)
    local checkpoint = ls.await.step(10)
    local beforeBuild = ls.await.step(1)
    local pending, remote = {}, {}
    for uri, ast in pairs(scope.vm.files) do
        checkpoint()
        if not scan.worker then scope.diagnosticDispatch?:await() end
        if not index.files[uri] and scope:findRoot(uri)?.kind ~= 'builtin' then
            if scan.worker?.versions[uri] then
                remote[#remote+1] = uri
            else
                local calls = typed.collect(ast)
                if #calls > 0 and not scope.vm.graphs[uri]?.flowReady then
                    beforeBuild()
                    if not prepareGraph(scope.vm, uri, ast) then return false end
                end
                pending[#pending+1] = { uri = uri, ast = ast, calls = calls }
            end
        end
    end
    for i, file in ipairs(pending) do
        checkpoint()
        collect(scope, index, file.uri, file.ast, file.calls)
        scope.vm:compactGraph(file.uri)
        if i % 96 == 0 and scope.vm:releaseValues() then
            collectgarbage('step', 128)
        end
    end
    local worker = scan.worker
    if not worker or #remote == 0 then return true end
    ---@type Feature.ModuleFiles?
    local files = worker:awaitModules(scope.vm)
    if not files or getIndex(scope) ~= index then return false end
    for _, uri in ipairs(remote) do
        checkpoint()
        if not index.files[uri] then
            if files[uri] and worker:acceptModule(scope, uri) then
                if worker.onlyModules then
                    store(scope.vm, index, uri, files[uri])
                else
                    for _, load in ipairs(files[uri]) do group(index, load) end
                end
            else
                -- 交付前被编辑器接管，或该文件没有运行这条规则。只补查这一份。
                local ast = scope.vm.files[uri]
                if not ast then return false end
                local calls = typed.collect(ast)
                if #calls > 0 and not prepareGraph(scope.vm, uri, ast) then return false end
                collect(scope, index, uri, ast, calls)
            end
        end
    end
    return getIndex(scope) == index
end

--- 单文件请求先到时只分派缺失的模块引用。同一轮并发读取共享分派和结果。
---@async
---@param scope Scope
---@param index Feature.ModuleLoads
---@param scan Feature.ModuleScan
local function scanModules(scope, index, scan)
    if scan.dispatch then
        scan.dispatch:await()
        return
    end
    local task = ls.task.getCurrentTask()
    if not task or scope.diagnosticInput then return end
    local missing = {}
    for uri in pairs(scope.vm.files) do
        if not index.files[uri] then missing[#missing+1] = uri end
    end
    if #missing <= 256 then return end
    local dispatch = ls.task.create()
    scan.dispatch = dispatch
    local finish <close> = ls.gc.node(function ()
        scan.dispatch = nil
        dispatch:resolve()
    end)
    local worker = require 'feature.diagnostic.parallel'.start(scope, missing, task, nil, true)
    if worker then scan.worker = worker end
end

---@async
---@param scope Scope
---@param index Feature.ModuleLoads
---@return boolean
local function complete(scope, index)
    if index.complete then return true end
    local scan = index.scan or {}
    index.scan = scan
    local release <close> = ls.gc.node(function ()
        if index.scan == scan then index.scan = nil end
    end)
    scope.graphBatch?.task?:await()
    scope.diagnosticDispatch?:await()
    scan.worker = scan.worker or scope.diagnosticWorker
    if not scan.worker and scope.diagnosticPlan then
        scanModules(scope, index, scan)
    end
    if not scanFiles(scope, index, scan) then
        if not scan.worker or getIndex(scope) ~= index or not scanFiles(scope, index, {}) then return false end
    end
    index.complete = true
    return true
end

--- 仅在单文件请求已开始补查全局引用时接入首诊分工。
---@param scope Scope
---@return Feature.ModuleScan?
local function waiting(scope)
    local index = indexes[scope]
    if index?.scan and not index.complete and getIndex(scope) == index then
        return index.scan
    end
end

--- 辅助线程先交付本批引用，随后在常规诊断中复用同一份结果。
---@async
---@param scope Scope
---@param jobs Uri[]
---@param afterFile fun(i: integer, uri: Uri)
---@return Feature.ModuleFiles?
local function preview(scope, jobs, afterFile)
    local index = getIndex(scope)
    if not index then return nil end
    local vm = scope.vm
    for i, uri in ipairs(jobs) do
        local scan <close> = ls.watch.begin('module-scan', uri)
        if scope:findRoot(uri)?.kind ~= 'builtin' then
            local ast = vm.files[uri]
            if not ast then return nil end
            collect(scope, index, uri, ast, typed.collect(ast))
        end
        afterFile(i, uri)
        scan?:finish()
    end
    return index.files
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function differentRequires(param, callback)
    local scope = param.scope
    local index = getIndex(scope)
    if not index then return end
    local loads = collect(scope, index, param.uri, param.ast, param.nodes.calls, param.getCallable)
    local files = param.moduleFiles
    if files then files[param.uri] = loads end
    for _, load in ipairs(loads) do
        if not files and not index.conflicts[load.target] and not complete(scope, index) then return end
        if files or index.conflicts[load.target] then
            local start, finish = guide.getRange(param.ast, load.argument)
            callback {
                code = 'different-requires',
                moduleTarget = files and load.target or nil,
                start = start,
                finish = finish,
                level = 0,
                message = ~'Module `{}` is also loaded under a different name.' % { load.name },
            }
        end
    end
end

ls.feature.provider.diagnostic(differentRequires, 'different-requires')

---@param items Feature.Diagnostic[]
---@param conflicts table<Uri, boolean>
---@return Feature.ModuleReport
---@return boolean
local function splitTargets(items, conflicts)
    local targets = {}
    local unresolved = false
    for i, item in ipairs(items) do
        local target = item.moduleTarget
        if target then
            targets[i] = target
            if not conflicts[target] then unresolved = true end
            item.moduleTarget = nil
        end
    end
    return { items = items, targets = targets, conflicts = conflicts, results = items }, unresolved
end

--- 保留已通过配置、行内抑制和去重的候选。重新过滤时保持其他规则的原始顺序。
---@param report Feature.ModuleReport
---@param conflicts table<Uri, boolean>
---@return Feature.Diagnostic[]
local function selectResults(report, conflicts)
    local results = {}
    for i, item in ipairs(report.items) do
        local target = report.targets[i]
        if not target or conflicts[target] then
            results[#results+1] = item
        end
    end
    report.conflicts = conflicts
    report.results = results
    return results
end

--- 少数文件失效时先补齐引用清单。大量失效继续交给常规并行检查。
---@async
---@param scope Scope
local function refresh(scope)
    local vm = scope.vm
    local previous = indexes[scope]
    if not previous or previous.generation < vm.diagnosticBase then return end
    local index = getIndex(scope)
    if not index or not next(index.reports) then return end
    if not index.complete then
        local nodes = 0
        for uri, ast in pairs(vm.files) do
            if not index.files[uri] and scope:findRoot(uri)?.kind ~= 'builtin' then
                nodes = nodes + nodeCount(ast)
                if nodes > 16384 then return end
            end
        end
        -- 前台单文件可能已经开始补查。两边共享清单，在设置分派等待点之前完成。
        if not complete(scope, index) then return end
    end
    local checkpoint = ls.await.step(64)
    for uri, report in pairs(index.reports) do
        checkpoint()
        if not current(scope, index) then return end
        local doc = scope.documents[uri]
        local file = doc?.diagnostic
        if doc and file and file.workspaceGeneration ~= index.generation and not file.opened
        and file.fullResults == report.results and file:matchesDocument(doc) and file:canCollect()
        and vm:getCurrentSnapshot(uri) then
            for _, target in pairs(report.targets) do
                if report.conflicts[target] ~= index.conflicts[target] then
                    file:acceptResults(doc, selectResults(report, index.conflicts))
                    break
                end
            end
            report.conflicts = index.conflicts
            file.workspaceGeneration = index.generation
        end
    end
end

--- 合并各文件已解析的模块实参，补齐未参与诊断的文件后再提交跨文件冲突。
---@async
---@param scope Scope
---@param files Feature.ModuleFiles
---@param results table<Uri, Feature.Diagnostic[]>
---@return boolean
local function finish(scope, files, results)
    local index = getIndex(scope)
    if not index then return not next(files) end
    local any = false
    for uri, loads in pairs(files) do
        if not index.files[uri] then store(scope.vm, index, uri, loads) end
        if #loads > 0 then any = true end
    end
    if not any then return true end
    if not complete(scope, index) then return false end
    for uri, loads in pairs(files) do
        local items = results[uri]
        if #loads > 0 and items then
            ---@type Feature.ModuleReport
            local report = splitTargets(items, index.conflicts)
            index.reports[uri] = report
            results[uri] = selectResults(report, index.conflicts)
        end
    end
    return true
end

--- 先交付已确认的诊断，只有仍可能产生冲突的引用才等待工作区补查。
---@async
---@param scope Scope
---@param items Feature.Diagnostic[]
---@param pending fun(items: Feature.Diagnostic[])
---@return Feature.Diagnostic[]?
local function resolveFile(scope, items, pending)
    local index = getIndex(scope)
    if not index then return nil end
    local report, unresolved = splitTargets(items, index.conflicts)
    if not unresolved then return items end
    if not index.complete then
        pending(selectResults(report, index.conflicts))
        if not complete(scope, index) or not current(scope, index) then return nil end
    end
    return selectResults(report, index.conflicts)
end

return { refresh = refresh, finish = finish, waiting = waiting, preview = preview, resolveFile = resolveFile }
