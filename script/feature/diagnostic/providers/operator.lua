local guide = require 'parser.guide'
local invalidOperator = 'cats-invalid-operator'

---@async
---@param param Feature.Diagnostic.Param
---@param node integer
---@return string? code
---@return integer? target
---@return string? message
local function check(param, node)
    local ast = param.ast
    local info = ls.vm.operatorInfo(ast, node)
    if info.invalid == 'unknown-operator' then
        return 'cats-unknown-operator', ast.first[node], ~'Unknown operator `{}`.' % { info.name }
    end
    if info.invalid then
        if info.missing < 0 then
            return invalidOperator, node, ~'Too many operands for `{}`.' % { info.name }
        end
        return invalidOperator, node, ~'Operator `{}` requires an enclosing class or explicit operands.' % { info.name }
    end
    if info.result and (info.name == 'eq' or info.name == 'lt' or info.name == 'le') then
        local value, complete = ls.vm.evaluateType(param.scope.vm, param.uri, info.result)
        if complete and ls.vm.isSubtype(value, ls.vm.typeValue('boolean')) == false then
            return invalidOperator, info.result, ~'Comparison operators must return `boolean`.'
        end
    end
end

---@async
---@param param Feature.Diagnostic.Param
---@param accept fun(diag: Feature.Diagnostic)
local function provide(param, accept)
    local checkpoint = ls.await.step(500)
    for _, node in ipairs(param.nodes['cat-operator'] or {}) do
        checkpoint()
        if param.ast.data[node] then
            local code, target, message = check(param, node)
            if code and target and message then
                local start, finish = guide.getRange(param.ast, target)
                accept { code = code, start = start, finish = finish, level = 0, message = message }
            end
        end
    end
end

ls.feature.provider.diagnostic(provide)
