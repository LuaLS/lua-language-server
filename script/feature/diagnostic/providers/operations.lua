local guide = require 'parser.guide'
local ranges = require 'feature.keyword-ranges'
local check = require 'vm.operation-check'

---@async
---@param param Feature.Diagnostic.Param
---@param accept fun(diag: Feature.Diagnostic)
local function calls(param, accept)
    local vm, ast = param.scope.vm, param.ast
    local checkpoint = ls.await.step(16)
    for _, node in ipairs(param.nodes.calls) do
        checkpoint()
        local callee = ast.first[node]
        if not callee or param.getCallable(callee) then goto continue end
        local value = param.unresolvedCallees?[callee]
        if value == nil then goto continue end
        local bad, member = vm:withEvaluation(check.invalidCall, param.uri, ast, node, value, param.comparisons)
        if bad then
            local start, finish = guide.getRange(ast, callee)
            accept {
                code = 'type-not-callable',
                level = 0, start = start, finish = finish,
                message = ~'Cannot call a value of type `{}`.' % { ls.vm.viewValue(member) },
            }
        end
        ::continue::
    end
end

---@async
---@param param Feature.Diagnostic.Param
---@param accept fun(diag: Feature.Diagnostic)
local function operators(param, accept)
    local vm, ast = param.scope.vm, param.ast
    local checkpoint = ls.await.step(16)
    for _, kind in ipairs { 'binary', 'unary', 'assignment-operator' } do
        for _, node in ipairs(param.nodes[kind] or {}) do
            checkpoint()
            if not check.isOperator(kind, ast.data[node]) then goto continue end
            local bad, a, b = vm:withEvaluation(check.invalidOperator, param.uri, ast, node, param.comparisons)
            if not bad then goto continue end
            local symbol = ast.data[node]
            local start = guide.getRange(ast, node)
            if kind == 'binary' then
                local first = ast.first[node]
                if not first then goto continue end
                local _, left = guide.getRange(ast, first)
                start = ranges.afterTrivia(ast, param.text, left)
                if not start then goto continue end
            end
            local message
            if kind == 'unary' then
                message = ~'Operator `{}` does not support type `{}`.' % { symbol, ls.vm.viewValue(a) }
            else
                message = ~'Operator `{}` does not support types `{}` and `{}`.' % { symbol, ls.vm.viewValue(a), ls.vm.viewValue(b) }
            end
            accept {
                code = 'type-invalid-operator',
                level = 0, start = start, finish = start + #symbol,
                message = message,
            }
            ::continue::
        end
    end
end

ls.feature.provider.diagnostic(calls, 'type-not-callable')
ls.feature.provider.diagnostic(operators, 'type-invalid-operator')
