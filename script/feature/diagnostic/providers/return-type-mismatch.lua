local guide = require 'parser.guide'
local info = require 'feature.diagnostic.signature-info'

--- 判断签名是否接受该返回槽的值。
---@param signature VM.Signature
---@param index integer
---@param actual VM.Value?
---@return boolean accepted
---@return string? expectedView
local function accepts(signature, index, actual)
    if signature.canInferReturns then
        return true
    end
    local entry = signature.returns[index]
    if not entry then
        return true
    end
    local expect, view = info.expectedOf(entry)
    if not expect then
        return true
    end
    if ls.vm.canCast(actual, expect) == false then
        return false, view
    end
    return true
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function returnTypeMismatchProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    for node, kind in ipairs(ast.kind) do
        if kind == 'function' then
            local value = vm:evaluate(uri, node)
            local signatures = {}
            info.each(value, function (signature)
                signatures[#signatures+1] = signature
            end)
            if #signatures > 0 then
                local parameters = ast.first[node]
                local body = parameters and ast.next[parameters]
                local statement = body and ast.first[body]
                while statement do
                    if ast.kind[statement] == 'return' then
                        local values = info.returnValues(ast, statement)
                        for index, expression in ipairs(values) do
                            local expressionKind = ast.kind[expression]
                            local actual, complete
                            if  expressionKind ~= 'call'
                            and expressionKind ~= 'safe-call'
                            and expressionKind ~= 'varargs' then
                                actual, complete = vm:evaluate(uri, expression)
                            end
                            if complete then
                                local rejected = true
                                local expectedView
                                for _, signature in ipairs(signatures) do
                                    local accepted, view = accepts(signature, index, actual)
                                    if accepted then
                                        rejected = false
                                        break
                                    end
                                    expectedView = expectedView or view
                                end
                                if rejected and expectedView then
                                    local start, finish = guide.getRange(ast, expression)
                                    callback {
                                        code    = 'return-type-mismatch',
                                        level   = 0,
                                        start   = start,
                                        finish  = finish,
                                        message = 'Annotations specify that return value #{} has a type of `{}`, returning value of type `{}` here instead.'
                                            % { index, expectedView, ls.vm.viewValue(actual) },
                                    }
                                end
                            end
                        end
                    end
                    statement = ast.next[statement]
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(returnTypeMismatchProvider)
