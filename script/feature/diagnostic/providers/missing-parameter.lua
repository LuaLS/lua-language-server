local guide = require 'parser.guide'
local info = require 'feature.diagnostic.signature-info'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function missingParameterProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    for node, kind in ipairs(ast.kind) do
        if kind == 'call' or kind == 'safe-call' then
            local callee = ast.first[node]
            local value = callee and vm:evaluate(uri, callee)
            local method = info.isMethodCall(ast, node)
            local minParameters
            local found = info.each(value, function (signature)
                local min = info.minParameters(signature)
                if method and min > 0 then
                    min = min + 1
                end
                if not minParameters or min < minParameters then
                    minParameters = min
                end
            end)
            if found and minParameters and minParameters > 0 then
                local arguments = info.arguments(ast, node)
                local callArgs = #arguments
                if method then
                    callArgs = callArgs + 1
                end
                local last = arguments[#arguments]
                local known = true
                if last then
                    local expanded = info.expandedReturns(vm, uri, ast, last)
                    if expanded then
                        if expanded > 1 then
                            callArgs = callArgs + expanded - 1
                        end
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
                        message = 'This function requires {} argument(s) but instead it is receiving {}.'
                            % { minParameters, callArgs },
                    }
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(missingParameterProvider)
