local guide = require 'parser.guide'
local globalScope = require 'feature.diagnostic.global-scope'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function globalElementProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local scope = param.scope
    local vm = scope.vm

    local globalsSet = {}
    for _, name in ipairs(scope.config:get(uri, 'Lua.diagnostics.globals') or {}) do
        globalsSet[name] = true
    end
    local globalsRegex = scope.config:get(uri, 'Lua.diagnostics.globalsRegex') or {}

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
                    and not globalsSet[name] then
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
                                code    = 'global-element',
                                level   = 0,
                                start   = start,
                                finish  = finish,
                                message = 'Create a new global variable.',
                            }
                        end
                    end
                end
                target = ast.next[target]
            end
        end
    end
end

ls.feature.provider.diagnostic(globalElementProvider)
