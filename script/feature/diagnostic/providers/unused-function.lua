local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unusedFunctionProvider(param, callback)
    local ast = param.ast
    local graph = param.scope.vm:getGraph(param.uri)
    local checkpoint = newCheckpoint(500)
    local used = {}
    if graph then
        for _, declaration in pairs(graph.definitions) do
            used[declaration] = true
        end
    end
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'local-function' then
            local name = ast.first[node]
            if  name
            and ast.kind[name] == 'name'
            and ast.data[name] ~= '_'
            and not used[name] then
                local start, finish = guide.getRange(ast, name)
                callback {
                    code    = 'unused-function',
                    level   = 0,
                    start   = start,
                    finish  = finish,
                    message = 'Unused function `{}`.' % { ast.data[name] },
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(unusedFunctionProvider)
