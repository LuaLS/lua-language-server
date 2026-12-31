local guide = require 'parser.guide'
local info = require 'feature.diagnostic.signature-info'
local returnVisitor = require 'feature.diagnostic.return-visitor'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function redundantReturnValueProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    local checkpoint = ls.await.step(500)
    local beforeQuery = ls.await.step(1)
    for _, node in ipairs(param.nodes['function'] or {}) do
        checkpoint()
        beforeQuery()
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
            local maximum = slots
            local parameters = ast.first[node]
            local body = parameters and ast.next[parameters]
            if body then
                ---@async
                ---@param statement integer
                local function checkReturn(statement)
                    local values = info.returnValues(ast, statement)
                    if #values > maximum then
                        local message = ~'This function can only return up to {} value(s) but instead it is returning {}.'
                            % { maximum, #values }
                        for index = maximum + 1, #values do
                            checkpoint()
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
                returnVisitor.each(ast, body, checkReturn)
            end
        end
    end
end

ls.feature.provider.diagnostic(redundantReturnValueProvider, 'redundant-return-value')
