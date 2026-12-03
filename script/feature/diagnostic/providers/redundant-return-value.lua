local guide = require 'parser.guide'
local info = require 'feature.diagnostic.signature-info'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function redundantReturnValueProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    for node, kind in ipairs(ast.kind) do
        if kind == 'function' then
            local slots
            local unbounded = false
            info.each(vm:evaluate(uri, node), function (signature)
                local count = info.returnSlots(signature)
                if not count then
                    unbounded = true
                elseif not slots or count > slots then
                    slots = count
                end
            end)
            if slots and not unbounded then
                local parameters = ast.first[node]
                local body = parameters and ast.next[parameters]
                local statement = body and ast.first[body]
                while statement do
                    if ast.kind[statement] == 'return' then
                        local values = info.returnValues(ast, statement)
                        if #values > slots then
                            local message = 'This function can only return up to {} value(s) but instead it is returning {}.'
                                % { slots, #values }
                            for index = slots + 1, #values do
                                local start, finish = guide.getRange(ast, values[index])
                                callback {
                                    code    = 'redundant-return-value',
                                    level   = 0,
                                    start   = start,
                                    finish  = finish,
                                    message = message,
                                }
                            end
                        end
                    end
                    statement = ast.next[statement]
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(redundantReturnValueProvider)
