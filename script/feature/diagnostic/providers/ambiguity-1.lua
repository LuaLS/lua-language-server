local guide = require 'parser.guide'
local defaultOperation = require 'feature.default-operation'

---@async
---@param param Feature.Diagnostic.Param
---@param accept fun(diag: Feature.Diagnostic)
local function provide(param, accept)
    local ast = param.ast
    local checkpoint = ls.await.step(500)
    for _, node in ipairs(param.nodes['binary'] or {}) do
        checkpoint()
        if ast.data[node] == 'or' then
            local part = defaultOperation(ast, node, true)
            if part then
                local start, finish = guide.getRange(ast, node)
                local first, last = guide.getRange(ast, part)
                accept {
                    code = 'ambiguity-1',
                    start = start, finish = finish, level = 0,
                    message = ~'Lua groups `{}` before `or`. Use parentheses to make the intended grouping explicit.' % {
                        param.text:sub(first + 1, last),
                    },
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(provide, 'ambiguity-1')
