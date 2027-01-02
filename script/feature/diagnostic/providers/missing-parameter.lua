local guide = require 'parser.guide'
local info = require 'feature.diagnostic.signature-info'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function missingParameterProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    local checkpoint = ls.await.step(500)
    for _, node in ipairs(param.nodes.calls) do
        checkpoint()
        local callee = ast.first[node]
        local value = callee and info.forArguments(param, callee)
        local method = info.isMethodCall(ast, node)
        local minParameters
        ---@async
        ---@param signature VM.Signature
        local function collectMinimum(signature)
            local min = info.minParameters(signature, vm)
            if min > 0 then
                min = min - info.parameterOffset(vm, signature, method)
            end
            if not minParameters or min < minParameters then
                minParameters = min
            end
        end
        local found = info.each(value, collectMinimum)
        if found and minParameters and minParameters > 0 then
            local arguments = info.arguments(ast, node)
            local callArgs = #arguments
            local last = arguments[#arguments]
            local known = ast.kind[last] ~= 'varargs'
            if last and known then
                local expanded = info.expandedReturns(vm, uri, ast, last)
                if expanded then
                    callArgs = callArgs - 1 + expanded
                else
                    known = false
                end
            end
            if known and callArgs < minParameters then
                local start, finish = guide.getRange(ast, node)
                callback {
                    code    = 'missing-parameter',
                    level   = 0,
                    start   = start,
                    finish  = finish,
                    message = ~'This function requires {} argument(s) but instead it is receiving {}.'
                        % { minParameters, callArgs },
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(missingParameterProvider, 'missing-parameter')
