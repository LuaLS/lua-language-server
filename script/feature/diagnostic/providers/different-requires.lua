local guide = require 'parser.guide'
local prepareGraph = require 'feature.diagnostic.prepare-graph'
local typed = require 'metaprogram.typed-calls'

---@class Feature.ModuleLoad
---@field name string
---@field target Uri
---@field argument integer

---@class Feature.ModuleLoads
---@field generation integer
---@field revision integer
---@field modules integer
---@field epoch integer
---@field versions table<Uri, integer>
---@field values integer
---@field paths Scope.VisiblePathCache
---@field aliases table<Uri, table<integer, boolean>>
---@field files table<Uri, Feature.ModuleLoad[]>
---@field names table<Uri, string>
---@field conflicts table<Uri, boolean>
---@field complete? boolean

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
---@param index Feature.ModuleLoads
---@param uri Uri
---@param loads Feature.ModuleLoad[]
---@param argument integer
local function record(scope, index, uri, loads, argument)
    local name, complete = scope.vm:evaluate(uri, argument)
    if not complete or type(name) ~= 'string' then return end
    local target = scope:searchFiles(name, uri)[1]
    if not target then return end
    loads[#loads+1] = { name = name, target = target, argument = argument }
    group(index, loads[#loads])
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
        if argument then record(scope, index, uri, loads, argument) end
    end, getCallable, calls)
    index.files[uri] = loads
    index.versions[uri] = scope.vm:diagnosticRevision(uri)
    scope.vm.moduleConsumers[uri] = #loads > 0 or nil
    return loads
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function differentRequires(param, callback)
    local scope = param.scope
    local index = getIndex(scope)
    if not index then return end
    local loads = collect(scope, index, param.uri, param.ast, param.nodes.calls, param.getCallable)
    if #loads == 0 then return end
    if not index.complete then
        local checkpoint = ls.await.step(10)
        local pending = {}
        for uri, ast in pairs(scope.vm.files) do
            checkpoint()
            if not index.files[uri] and scope:findRoot(uri)?.kind ~= 'builtin' then
                local calls = typed.collect(ast)
                if #calls > 0 and not prepareGraph(scope.vm, uri, ast) then return end
                pending[#pending+1] = { uri = uri, ast = ast, calls = calls }
            end
        end
        for _, file in ipairs(pending) do
            checkpoint()
            collect(scope, index, file.uri, file.ast, file.calls)
        end
        index.complete = true
    end
    for _, load in ipairs(loads) do
        if index.conflicts[load.target] then
            local start, finish = guide.getRange(param.ast, load.argument)
            callback {
                code = 'different-requires',
                start = start,
                finish = finish,
                level = 0,
                message = ~'Module `{}` is also loaded under a different name.' % { load.name },
            }
        end
    end
end

ls.feature.provider.diagnostic(differentRequires, 'different-requires')
