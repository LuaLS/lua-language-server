---@param text string
---@return string[]
local function splitLines(text)
    local lines = {}
    local first = 1
    while first <= #text do
        local last = text:find('[\r\n]', first) or #text
        if text:byte(last) == 13 and text:byte(last + 1) == 10 then
            last = last + 1
        end
        lines[#lines + 1] = text:sub(first, last)
        first = last + 1
    end
    return lines
end

---@param before string[]
---@param after string[]
---@param i integer
---@param j integer
---@return integer, integer
local function nextMatch(before, after, i, j)
    local oldRows = {}
    local newRows = {}
    while i <= #before or j <= #after do
        local a = before[i]
        local b = after[j]
        if a == b then
            return i, j
        end
        if a and newRows[a] then
            return i, newRows[a]
        end
        if b and oldRows[b] then
            return oldRows[b], j
        end
        if a then
            oldRows[a] = i
        end
        if b then
            newRows[b] = j
        end
        i = i + 1
        j = j + 1
    end
    return #before + 1, #after + 1
end

---@param text string
---@param offset integer
---@return boolean
local function splitsCharacter(text, offset)
    local byte = text:byte(offset + 1)
    return byte ~= nil and (byte >= 0x80 and byte < 0xC0 or byte == 10 and text:byte(offset) == 13)
end

---@param converter Document.LSPConverter
---@param offset integer
---@param before string
---@param after string
---@return LSP.TextEdit
local function trimmedEdit(converter, offset, before, after)
    local limit = math.min(#before, #after)
    local left, right = 0, 0
    local block = 1024
    while left + block <= limit and before:sub(left + 1, left + block) == after:sub(left + 1, left + block) do
        left = left + block
    end
    while left < limit and before:byte(left + 1) == after:byte(left + 1) do
        left = left + 1
    end
    while left > 0 and (splitsCharacter(before, left) or splitsCharacter(after, left)) do
        left = left - 1
    end
    while right + block <= limit - left
    and before:sub(#before - right - block + 1, #before - right) == after:sub(#after - right - block + 1, #after - right) do
        right = right + block
    end
    while right < limit - left and before:byte(#before - right) == after:byte(#after - right) do
        right = right + 1
    end
    while right > 0 and (splitsCharacter(before, #before - right) or splitsCharacter(after, #after - right)) do
        right = right - 1
    end
    return {
        range = converter:range(offset + left, offset + #before - right),
        newText = after:sub(left + 1, #after - right),
    }
end

--- 将格式化结果转换为按原文坐标排列的局部编辑，跳过相同的行。
---@param converter Document.LSPConverter
---@param start integer
---@param original string
---@param formatted string
---@return LSP.TextEdit[]?
return function (converter, start, original, formatted)
    if original == formatted then
        return nil
    end
    local before = splitLines(original)
    local after = splitLines(formatted)
    local edits = {}
    local i, j = 1, 1
    while i <= #before or j <= #after do
        if before[i] == after[j] then
            start = start + #before[i]
            i = i + 1
            j = j + 1
        else
            local x, y = nextMatch(before, after, i, j)
            local old = table.concat(before, '', i, x - 1)
            local new = table.concat(after, '', j, y - 1)
            edits[#edits + 1] = trimmedEdit(converter, start, old, new)
            start = start + #old
            i, j = x, y
        end
    end
    return edits
end
