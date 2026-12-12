local guide = require 'parser.guide'
local info = require 'feature.diagnostic.signature-info'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function redundantParameterProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    local checkpoint = newCheckpoint(500)
    local beforeQuery = newCheckpoint(1)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'call' or kind == 'safe-call' then
            local arguments = info.arguments(ast, node)
            if arguments[1] then
                beforeQuery()
                local callee = ast.first[node]
                local value = callee and vm:evaluate(uri, callee)
                local method = info.isMethodCall(ast, node)
                local maxParameters
                local unbounded = false
                ---@async
                ---@param signature VM.Signature
                local function collectMaximum(signature)
                    local max = info.maxParameters(signature)
                    if max then
                        if method and not info.hasDeclaredReceiverParameter(vm, signature) then
                            max = max + 1
                        end
                        if not maxParameters or max > maxParameters then
                            maxParameters = max
                        end
                    else
                        unbounded = true
                    end
                end
                local found = info.each(value, collectMaximum)
                if found and not unbounded and maxParameters and maxParameters > 0 then
                    local callArgs = #arguments
                    if method then
                        callArgs = callArgs + 1
                    end
                    if callArgs > maxParameters then
                        local startIndex = method and maxParameters or (maxParameters + 1)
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
