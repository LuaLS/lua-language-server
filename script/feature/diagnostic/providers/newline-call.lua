local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'
local textUtil = require 'feature.diagnostic.text'

--- 判断节点种类是否为字段访问。
---@param kind? string
---@return boolean
local function isAccess(kind)
    return kind == 'field' or kind == 'method'
        or kind == 'safe-field' or kind == 'safe-method'
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function newlineCallProvider(param, callback)
    local ast, text = param.ast, param.text
    local accessBases = {}
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if isAccess(kind) then
            local base = ast.first[node]
            if base then
                accessBases[base] = true
            end
        end
    end
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if (kind == 'call' or kind == 'safe-call') and accessBases[node] then
            local callee = ast.first[node]
            local argument = callee and ast.next[callee]
            if callee and argument and not ast.next[argument] then
                local calleeStart, calleeFinish = guide.getRange(ast, callee)
                local position = textUtil.nextCode(text, calleeFinish)
                if  position
                and text:sub(position + 1, position + 1) == '('
                and textUtil.rowOf(param, calleeFinish) ~= textUtil.rowOf(param, position) then
                    local _, callFinish = guide.getRange(ast, node)
                    callback {
                        code    = 'newline-call',
                        level   = 0,
                        start   = calleeStart,
                        finish  = callFinish,
                        message = 'Will be interpreted as `{}{}`. It may be necessary to add a `,`.'
                            % {
                                text:sub(calleeStart + 1, calleeFinish),
                                text:sub(position + 1, callFinish),
                            },
                    }
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(newlineCallProvider)
