local guide = require 'parser.guide'
local prepareGraph = require 'feature.diagnostic.prepare-graph'
local typed = require 'metaprogram.typed-calls'

---@class Feature.ModuleLoad
---@field name string
---@field target Uri
---@field argument integer

---@alias Feature.ModuleFiles table<Uri, Feature.ModuleLoad[]>

---@alias Feature.ModuleScan { worker?: Feature.Diagnostic.Parallel }

---@class Feature.ModuleLoads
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
---@return Feature.ModuleLoads?
local function getIndex(scope)
    local vm = scope.vm
    local declarations = vm:getAliasDeclarations('Lua.RequireName')
    if not declarations then return nil end
    local index = indexes[scope]
    if index and index.generation == vm.generation and index.values == vm.valueGeneration
    and index.epoch == vm.metaEpoch and index.revision == scope.configRevision
    and index.paths == scope.visiblePathCache then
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
    }
    if previous and previous.generation ~= index.generation
    and previous.modules == index.modules and previous.epoch == index.epoch
    and previous.paths == index.paths and previous.revision == index.revision then
        for uri, loads in pairs(previous.files) do
            local version = previous.versions[uri]
            if vm.files[uri] and version == vm:diagnosticRevision(uri) then
                index.versions[uri], index.files[uri] = version, loads
                for _, load in ipairs(loads) do group(index, load) end
            end
        end
    end
    indexes[scope] = index
    return index
end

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
    local loads = {}
    typed.each(scope.vm, uri, ast, index.aliases, function (_, _, argument)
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
    local pending, remote = {}, {}
    for uri, ast in pairs(scope.vm.files) do
        checkpoint()
        if not index.files[uri] and scope:findRoot(uri)?.kind ~= 'builtin' then
            if scan.worker?.versions[uri] then
                remote[#remote+1] = uri
            else
                local calls = typed.collect(ast)
                if #calls > 0 and not prepareGraph(scope.vm, uri, ast) then return false end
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
    local files = worker.modulePreview?:await()
    if not files or getIndex(scope) ~= index then return false end
    for _, uri in ipairs(remote) do
        checkpoint()
        if not index.files[uri] and (not files[uri] or not worker:currentDocument(scope, uri)) then
            return false
        end
    end
    if getIndex(scope) ~= index then return false end
    for _, uri in ipairs(remote) do
        if not index.files[uri] then
            for _, load in ipairs(files[uri]) do group(index, load) end
        end
    end
    return true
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
        if scope:findRoot(uri)?.kind ~= 'builtin' then
            local ast = vm.files[uri]
            if not ast then return nil end
            collect(scope, index, uri, ast, typed.collect(ast))
        end
        afterFile(i, uri)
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
    if #loads == 0 or not files and not complete(scope, index) then return end
    for _, load in ipairs(loads) do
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
            local kept = 0
            for _, item in ipairs(items) do
                local target = item.moduleTarget
                if not target or index.conflicts[target] then
                    if target then item.moduleTarget = nil end
                    kept = kept + 1
                    items[kept] = item
                end
            end
            for i = kept + 1, #items do items[i] = nil end
        end
    end
    return true
end

return { finish = finish, waiting = waiting, preview = preview }
