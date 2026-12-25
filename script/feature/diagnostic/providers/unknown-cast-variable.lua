local guide = require 'parser.guide'
local globalScope = require 'feature.diagnostic.global-scope'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unknownCastVariableProvider(param, callback)
    local ast = param.ast
    local checkpoint = ls.await.step(500)
    for _, node in ipairs(param.nodes['cat-cast'] or {}) do
        checkpoint()
        local source = ast.first[node]
        if source then
            local target = globalScope.missingCastTarget(param, source)
            if target then
                local start, finish = guide.getRange(ast, target)
                callback {
                    code    = 'cats-unknown-cast-variable',
                    level   = 0,
                    start   = start,
                    finish  = finish,
                    message = ~'Undefined variable `{}`.' % { ast.data[target] },
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(unknownCastVariableProvider)
