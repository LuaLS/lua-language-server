--- 判断 ASCII 标识符字符。
---@param ch string
---@return boolean
local function isIdentChar(ch)
    return ch == '_'
        or (ch >= 'a' and ch <= 'z')
        or (ch >= 'A' and ch <= 'Z')
        or (ch >= '0' and ch <= '9')
end

--- 匹配忽略大小写的补全词前缀或子序列。
---@param name string
---@param prefix string
---@return boolean
local function matchesWord(name, prefix)
    name = name:lower()
    prefix = prefix:lower()
    if prefix == '' or name:sub(1, #prefix) == prefix then
        return true
    end
    local index = 1
    for i = 1, #prefix do
        local char = prefix:sub(i, i)
        local found = name:find(char, index, true)
        if not found then
            return false
        end
        index = found + 1
    end
    return true
end

return {
    isIdentChar = isIdentChar,
    matchesWord = matchesWord,
}
