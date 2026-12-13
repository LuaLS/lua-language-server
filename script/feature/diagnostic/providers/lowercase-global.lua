local guide = require 'parser.guide'
local globalScope = require 'feature.diagnostic.global-scope'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function lowercaseGlobalProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local scope = param.scope
    local vm = scope.vm

    local globalsSet = {}
    for _, name in ipairs(scope.config:get(uri, 'Lua.diagnostics.globals') or {}) do
        globalsSet[name] = true
    end
    local globalsRegex = scope.config:get(uri, 'Lua.diagnostics.globalsRegex') or {}

    local metaUris = {}
    for _, root in ipairs(scope.roots) do
        if root.kind == 'builtin' then
            metaUris[root.uri] = true
        end
    end

    ---@param name string
    ---@return boolean
    local function isDefinedInMeta(name)
        local declarations = vm:getDeclarations('global:' .. name)
        if not declarations then
            return false
        end
        for source in pairs(declarations) do
            for metaUri in pairs(metaUris) do
                if source:sub(1, #metaUri) == metaUri then
                    return true
                end
            end
        end
        return false
    end

    local graph = vm:getGraph(uri)
    local globals = globalScope.get(param)
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'assign' then
            local target = ast.first[node]
            for _ = 1, ast.data[node] do
                checkpoint()
                if not target then
                    break
                end
                if ast.kind[target] == 'read' then
                    local name = ast.data[target]
                    if  globalScope.isNewGlobal(ast, globals, graph?.definitions, target, name)
                    and not globalsSet[name]
                    and not isDefinedInMeta(name) then
                        local first = name:match('%w')
                        if first and first:match('%l') then
                            local matched = false
                            for _, pattern in ipairs(globalsRegex) do
                                if name:match(pattern) then
                                    matched = true
                                    break
                                end
                            end
                            if not matched then
                                local start, finish = guide.getRange(ast, target)
                                callback {
                                    code    = 'lowercase-global',
                                    level   = 0,
                                    start   = start,
                                    finish  = finish,
                                    message = 'Global variable in lowercase initial, Did you miss `local` or misspell it?',
                                }
                            end
                        end
                    end
                end
                target = ast.next[target]
            end
        end
    end
end

ls.feature.provider.diagnostic(lowercaseGlobalProvider)
