local M = {}

--- 区分普通说明之后的字面量候选和文档表格。
---@param text string
---@return boolean
function M.startsWithLiteral(text)
    local value = text:match('[\r\n][ \t]*|[ \t]*([^ \t\r\n]+)')
    if not value then return false end
    return value:find('^[>+"\'`%d%-]') ~= nil or value:find('^%.%d') ~= nil or value == 'true' or value == 'false'
end

--- 找到下一条联合候选，保留它前面的独立说明行。
---@param text string
---@param position integer
---@return integer? bar
---@return string? note
function M.following(text, position)
    local _, bar = text:find('[\r\n][ \t]*|', position + 1)
    if not bar then return nil end
    local note = text:sub(position + 1, bar - 1)
        : gsub('\r\n?', '\n')
        : gsub('\n[ \t]*', '\n')
        : gsub('^\n+', '')
        : gsub('\n+$', '')
    return bar - 1, note
end

--- 识别续行候选后面的说明，保留类型运算符和分隔符。
---@param text string
---@param tokens Lexer.Result
---@param leading? string
---@return string? note
---@return integer? ending
function M.description(text, tokens, leading)
    local token, kind, position = tokens:peek()
    local separator = token == '#' or token == '@' or token == ':' or token == '--'
    if position and (token == '#' or leading and (separator or kind == 'Word'
    or kind == 'Unknown' or kind == 'Num' or token == '`' or token == '"' or token == "'")) then
        local ending = (text:find('[\r\n]', position + 1) or #text + 1) - 1
        local start = separator and position + #token or position
        local tail = text:sub(start + 1, ending):match('^%s*(.-)%s*$')
        tokens:fastForward(ending)
        if leading and leading ~= '' then
            return tail == '' and leading or leading .. '\n' .. tail, ending
        end
        return tail, ending
    end
    if leading and leading ~= '' then return leading end
end

return M
