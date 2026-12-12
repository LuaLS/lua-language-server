local M = {}

--- 跳过空白与注释，返回下一个代码字符的偏移。
---@param text string
---@param offset integer
---@return integer?
function M.nextCode(text, offset)
    local index = offset + 1
    while true do
        local char = text:sub(index, index)
        if char == '' then
            return nil
        end
        if char == ' ' or char == '\t' or char == '\r' or char == '\n'
        or char == '\v' or char == '\f' then
            index = index + 1
        elseif char == '-' and text:sub(index + 1, index + 1) == '-' then
            local equals = text:match('^%[(=*)%[', index + 2)
            if equals then
                local closing = ']' .. equals .. ']'
                local found = text:find(closing, index + 2, true)
                if not found then
                    return nil
                end
                index = found + #closing
            else
                local newline = text:find('[\r\n]', index + 2)
                if not newline then
                    return nil
                end
                index = newline
            end
        elseif char == '/' and text:sub(index + 1, index + 1) == '*' then
            local found = text:find('*/', index + 2, true)
            if not found then
                return nil
            end
            index = found + 2
        elseif char == '/' and text:sub(index + 1, index + 1) == '/' then
            local newline = text:find('[\r\n]', index + 2)
            if not newline then
                return nil
            end
            index = newline
        else
            return index - 1
        end
    end
end

--- 只取诊断开始时对应文本的行号。
---@param param Feature.Diagnostic.Param
---@param offset integer
---@return integer
function M.rowOf(param, offset)
    return (param.positionConverter:offsetToPosition(offset))
end

return M
