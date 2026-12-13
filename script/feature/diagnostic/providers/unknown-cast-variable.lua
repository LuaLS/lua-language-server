local guide = require 'parser.guide'
local globalScope = require 'feature.diagnostic.global-scope'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unknownCastVariableProvider(param, callback)
    local ast = param.ast
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        local source = ast.first[node]
        if kind == 'cat-cast' and source then
            local target = globalScope.missingCastTarget(param, source)
            if target then
                local start, finish = guide.getRange(ast, target)
                callback {
                    code    = 'unknown-cast-variable',
                    level   = 0,
                    start   = start,
                    finish  = finish,
                    message = 'Undefined variable `{}`.' % { ast.data[target] },
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(unknownCastVariableProvider)
