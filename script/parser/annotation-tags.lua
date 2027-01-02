local M = {}

M.suggested = {
    'alias', 'as', 'async', 'cast', 'class', 'declareclass', 'deprecated', 'diagnostic',
    'enum', 'field', 'generic', 'import', 'meta', 'nodiscard',
    'operator', 'overload', 'param', 'return', 'see', 'tag', 'type', 'vararg', 'version',
}

local supported = {
    narrow = true, reads = true, writes = true,
    package = true, private = true, protected = true, public = true,
}
for _, tag in ipairs(M.suggested) do
    if tag ~= 'as' then supported[tag] = true end
end

--- 识别长注释开头的普通 LuaCats 标签，返回名称及其零基字节偏移。
---@param text string
---@param start integer
---@return string? tag
---@return integer? offset
function M.long(text, start)
    local position, tag = text:match('^%[=*%[[ \t]*@()([%w_%-]+)', start + 3)
    if position and supported[tag] then
        return tag, position - 1
    end
    return nil, nil
end

return M
