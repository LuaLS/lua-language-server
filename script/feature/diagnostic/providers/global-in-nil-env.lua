local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function globalInNilEnvProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local graph = param.scope.vm:getGraph(uri)
    if not graph then
        return
    end
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'read' and not graph.definitions[node] then
            local environment = graph.environments[node]
            if type(environment) == 'number' and ast.kind[environment] == 'nil' then
                local start, finish = guide.getRange(ast, node)
                local environmentStart, environmentFinish = guide.getRange(ast, environment)
                callback {
                    code    = 'global-in-nil-env',
                    level   = 0,
                    start   = start,
                    finish  = finish,
                    message = 'Invalid global (`_ENV` is `nil`).',
                    related = {
                        {
                            uri     = uri,
                            start   = environmentStart,
                            finish  = environmentFinish,
                            message = 'The `_ENV` is set to `nil` here.',
                        },
                    },
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(globalInNilEnvProvider)
