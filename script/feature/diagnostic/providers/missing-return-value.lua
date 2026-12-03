local guide = require 'parser.guide'
local info = require 'feature.diagnostic.signature-info'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function missingReturnValueProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    for node, kind in ipairs(ast.kind) do
        if kind == 'function' then
            local required
            local uncertain = false
            local found = info.each(vm:evaluate(uri, node), function (signature)
                local count = info.requiredReturns(signature)
                if count == nil then
                    uncertain = true
                    return
                end
                if not required or count < required then
                    required = count
                end
            end)
            if found and not uncertain and required and required > 0 then
                local parameters = ast.first[node]
                local body = parameters and ast.next[parameters]
                local statement = body and ast.first[body]
                while statement do
                    if ast.kind[statement] == 'return' then
                        local values = info.returnValues(ast, statement)
                        local returned
                        if #values == 0 then
                            returned = 0
                        else
                            local expanded = info.expandedReturns(vm, uri, ast, values[#values])
                            if expanded then
                                returned = #values - 1 + expanded
                            end
                        end
                        if returned and returned < required then
                            local start = guide.getRange(ast, statement)
                            callback {
                                code    = 'missing-return-value',
                                level   = 0,
                                start   = start,
                                finish  = start + #'return',
                                message = 'This function must return {} value(s) but instead it is returning {}.'
                                    % { required, returned },
                            }
                        end
                    end
                    statement = ast.next[statement]
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(missingReturnValueProvider)
