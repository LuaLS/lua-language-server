local guide = require 'parser.guide'
local unusedNameFilter = require 'feature.diagnostic.unused-name'
local meta = require 'feature.diagnostic.meta'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unusedFunctionProvider(param, callback)
    if meta.isFile(param.scope, param.uri) then return end
    local ast = param.ast
    local graph = param.scope.vm:getGraph(param.uri)
    local checkpoint = ls.await.step(500)
    local exclude = unusedNameFilter(param)
    local used = {}
    if graph then
        for _, declaration in pairs(graph.definitions) do
            used[declaration] = true
        end
    end
    for _, node in ipairs(param.nodes['local-function'] or {}) do
        checkpoint()
        local name = ast.first[node]
        if  name
        and ast.kind[name] == 'name'
        and ast.data[name] ~= '_'
        and not used[name]
        and not exclude?:check(ast.data[name])
        then
            local start, finish = guide.getRange(ast, node)
            callback {
                code    = 'unused-function',
                level   = 0,
                start   = start,
                finish  = finish,
                tags    = { ls.spec.DiagnosticTag.Unnecessary },
                message = ~'Unused function `{}`.' % { ast.data[name] },
            }
        end
    end
end

ls.feature.provider.diagnostic(unusedFunctionProvider)
