local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

--- 读取字面量数字值。
---@param ast LuaParser.Ast
---@param node? integer
---@return number?
local function literalNumber(ast, node)
    local kind = ast.kind[node]
    if kind == 'integer' or kind == 'float' then
        return ast.data[node]
    end
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function countDownLoopProvider(param, callback)
    local ast, text = param.ast, param.text
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'for-numeric' then
            local name = ast.first[node]
            local init = name and ast.next[name]
            local max = init and ast.next[init]
            if init and max then
                local maxNumber = literalNumber(ast, max)
                if maxNumber then
                    local initNumber = literalNumber(ast, init)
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
                                    message = 'Do you mean `{}, -{}` ?' % {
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
                                message = 'Do you mean `{}, -1` ?' % {
                                    text:sub(initStart + 1, maxFinish),
                                },
                            }
                        end
                    end
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(countDownLoopProvider)
