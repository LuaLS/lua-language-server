local guide = require 'parser.guide'

--- 读取数字字面量或局部变量在起点处的确定值。
---@async
---@param ast LuaParser.Ast
---@param node? integer
---@param param? Feature.Diagnostic.Param
---@return number?
local function literalNumber(ast, node, param)
    local kind = ast.kind[node]
    local negative = false
    while kind == 'paren' or kind == 'unary' and ast.data[node] == '-' do
        if kind == 'unary' then
            negative = not negative
        end
        node = ast.first[node]
        kind = ast.kind[node]
    end
    local value
    if kind == 'integer' or kind == 'float' then
        value = ast.data[node]
    elseif param and kind == 'read' and param.scope.vm:getGraph(param.uri)?.definitions[node] then
        local result, complete = param.scope.vm:evaluate(param.uri, node)
        if complete then value = result end
    end
    if type(value) ~= 'number' then return nil end
    return negative and -value or value
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function countDownLoopProvider(param, callback)
    local ast, text = param.ast, param.text
    local checkpoint = ls.await.step(500)
    for _, node in ipairs(param.nodes['for-numeric'] or {}) do
        checkpoint()
        local name = ast.first[node]
        local init = name and ast.next[name]
        local max = init and ast.next[init]
        if init and max then
            local maxNumber = literalNumber(ast, max)
            if maxNumber then
                local initNumber = literalNumber(ast, init, maxNumber == 1 and param or nil)
                local countingDown = initNumber and initNumber > maxNumber
                               or not initNumber and maxNumber == 1
                if countingDown then
                    local initStart = guide.getRange(ast, init)
                    local _, maxFinish = guide.getRange(ast, max)
                    local step = ast.next[max]
                    if step and ast.kind[step] ~= 'block' then
                        local stepNumber = literalNumber(ast, step)
                        if stepNumber and stepNumber > 0 then
                            local stepStart, stepFinish = guide.getRange(ast, step)
                            callback {
                                code    = 'count-down-loop',
                                level   = 0,
                                start   = initStart,
                                finish  = stepFinish,
                                message = ~'Do you mean `{}, -{}` ?' % {
                                    text:sub(initStart + 1, maxFinish),
                                    text:sub(stepStart + 1, stepFinish),
                                },
                            }
                        end
                    else
                        callback {
                            code    = 'count-down-loop',
                            level   = 0,
                            start   = initStart,
                            finish  = maxFinish,
                            message = ~'Do you mean `{}, -1` ?' % {
                                text:sub(initStart + 1, maxFinish),
                            },
                        }
                    end
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(countDownLoopProvider)
