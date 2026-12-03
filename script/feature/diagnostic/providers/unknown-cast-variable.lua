local guide = require 'parser.guide'
local globalScope = require 'feature.diagnostic.global-scope'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unknownCastVariableProvider(param, callback)
    local ast = param.ast
    local graph = param.scope.vm:getGraph(param.uri)
    local scope = globalScope.build(ast)
    for node, kind in ipairs(ast.kind) do
        if kind == 'cat-cast' then
            local target = ast.first[node]
            if target and ast.kind[target] == 'read' then
                local name = ast.data[target]
                if  name ~= '_ENV'
                and not (graph and graph.definitions[target])
                and globalScope.isNewGlobal(ast, scope, graph?.definitions, target, name) then
                    local start, finish = guide.getRange(ast, target)
                    callback {
                        code    = 'unknown-cast-variable',
                        level   = 0,
                        start   = start,
                        finish  = finish,
                        message = 'Undefined variable `{}`.' % { name },
                    }
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(unknownCastVariableProvider)
