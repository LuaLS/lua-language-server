local guide = require 'parser.guide'
local info = require 'feature.diagnostic.signature-info'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function redundantParameterProvider(param, callback)
    local ast = param.ast
    local vm = param.scope.vm
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'call' or kind == 'safe-call' then
            local arguments = info.arguments(ast, node)
            if arguments[1] then
                local callee = ast.first[node]
                local value = callee and param.getCallable(callee)
                local method = info.isMethodCall(ast, node)
                local maxParameters
                local unbounded = false
                ---@async
                ---@param signature VM.Signature
                local function collectMaximum(signature)
                    local max = info.maxParameters(signature)
                    if max then
                        max = math.max(0, max - info.parameterOffset(vm, signature, method))
                        if not maxParameters or max > maxParameters then
                            maxParameters = max
                        end
                    else
                        unbounded = true
                    end
                end
                local found = info.each(value, collectMaximum)
                if found and not unbounded and maxParameters then
                    local callArgs = #arguments
                    if callArgs > maxParameters then
                        local startIndex = maxParameters + 1
                        local message = 'This function expects a maximum of {} argument(s) but instead it is receiving {}.'
                            % { maxParameters, callArgs }
                        for index = startIndex, #arguments do
                            checkpoint()
                            local start, finish = guide.getRange(ast, arguments[index])
                            callback {
                                code    = 'redundant-parameter',
                                level   = 0,
                                start   = start,
                                finish  = finish,
                                message = message,
                            }
                        end
                    end
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(redundantParameterProvider)
