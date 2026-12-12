local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'
local textUtil = require 'feature.diagnostic.text'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function newfieldCallProvider(param, callback)
    local ast, text = param.ast, param.text
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'table' then
            local field = ast.first[node]
            while field do
                checkpoint()
                if ast.kind[field] == 'table-item' then
                    local value = ast.first[field]
                    local valueKind = value and ast.kind[value]
                    if value and (valueKind == 'call' or valueKind == 'safe-call') then
                        local callee = ast.first[value]
                        if callee then
                            local calleeStart, calleeFinish = guide.getRange(ast, callee)
                            local position = textUtil.nextCode(text, calleeFinish)
                            if  position
                            and textUtil.rowOf(param, calleeFinish) ~= textUtil.rowOf(param, position) then
                                local _, callFinish = guide.getRange(ast, value)
                                callback {
                                    code    = 'newfield-call',
                                    level   = 0,
                                    start   = calleeStart,
                                    finish  = callFinish,
                                    message = 'Will be interpreted as `{}{}`. It may be necessary to add a `,` or `;`.'
                                        % {
                                            text:sub(calleeStart + 1, calleeFinish),
                                            text:sub(position + 1, callFinish),
                                        },
                                }
                            end
                        end
                    end
                end
                field = ast.next[field]
            end
        end
    end
end

ls.feature.provider.diagnostic(newfieldCallProvider)
