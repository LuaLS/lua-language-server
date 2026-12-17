local keywords = {
    'and', 'break', 'do', 'else', 'elseif', 'end', 'false', 'for',
    'function', 'goto', 'if', 'in', 'local', 'nil', 'not', 'or',
    'repeat', 'return', 'then', 'true', 'until', 'while',
}

---@param name string
---@param version string
---@param unicodeName boolean?
---@return boolean
local function isBareFieldName(name, version, unicodeName)
    if not (unicodeName and name:match('^[%a_\128-\255][%w_\128-\255]*$')
         or name:match('^[%a_][%w_]*$')) then
        return false
    end
    for _, keyword in ipairs(keywords) do
        if name == keyword and (name ~= 'goto' or version ~= 'Lua 5.1') then
            return false
        end
    end
    return true
end

return { keywords = keywords, valid = isBareFieldName }
