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

--- 只在语义提供器全部没有候选时补全普通标识符。
---@param param Feature.Completion.Param
---@param items CompletionItem[]
local function fallback(param, items)
    if param.inComment or param.inString or param.scanner:getFieldTriggerBack() then
        return
    end
    local prefix, start = param.scanner:getWordBack()
    if not prefix:find('^[%a_]') or param.scope.config:get(param.uri, 'Lua.completion.showWord') == 'Disable' then
        return
    end
    local finish = param.offset
    local text = param.document.text
    while isIdentChar(text:sub(finish + 1, finish + 1)) do
        finish = finish + 1
    end
    local function append(name)
        if name == prefix or param.privateEnvironment and param.vm:getDeclarations('global:' .. name) then return end
        items[#items+1] = {
            label = name,
            kind = ls.spec.CompletionItemKind.Text,
            textEdit = { start = start - 1, finish = finish, newText = name },
        }
    end
    if not param.privateEnvironment and param.scope.config:get(param.uri, 'Lua.completion.workspaceWord') then
        for _, name in ipairs(param.scope.wordIndex:match(prefix)) do
            append(name)
        end
    else
        local lower = prefix:lower()
        for name in pairs(param.document.words) do
            if name:sub(1, #prefix):lower() == lower then
                append(name)
            end
        end
    end
end

return {
    fallback = fallback,
    isIdentChar = isIdentChar,
    matchesWord = matchesWord,
}
