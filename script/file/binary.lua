local lexer = require 'parser.lexer'.new()

local control = '[%z\1-\8\14-\31\127]'
local extensions = { ['`'] = true, ['//'] = true, ['/**/'] = true }

local function ignoreError() end
local function ignoreComment() return 0, 0 end

--- 判断解码后的正文是否含字节码头或 Lua 字符串和注释之外的二进制数据。
---@param text string
---@return boolean
local function isBinary(text)
    if text:sub(1, 4) == '\x1bLua' or text:sub(1, 3) == '\x1bLJ' then
        return true
    end
    local sample = text:sub(1, 4096)
    if not sample:find(control) then
        return false
    end
    local tokens = lexer:parse(sample)
    if sample:sub(1, 1) == '#' then
        tokens:fastForward((sample:find('[\r\n]') or #sample + 1) - 1)
    end
    local count = 0
    while true do
        local token, kind, start = tokens:peek()
        if not token or not start then
            return false
        end
        if token == '--' or token == '//' or token == '/*' then
            lexer:scanComment(sample, tokens, start, token, extensions, ignoreError, ignoreComment)
        elseif lexer:scanString(sample, tokens, token, start, 5, extensions, ignoreError) == nil then
            if kind == 'Unknown' then
                if token:find('\0', 1, true) then return true end
                local _, n = token:gsub(control, '')
                count = count + n
                if count >= 4 and count * 32 >= #sample then return true end
            end
            tokens:next()
        end
    end
end

return isBinary
