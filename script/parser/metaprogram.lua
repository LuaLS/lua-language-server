local M = {}

---@class LuaParser.MetaBlock
---@field kind string
---@field name string
---@field start integer
---@field finish integer
---@field bodyStart integer
---@field bodyLine? integer
---@field body string
---@field private? boolean
---@field parameters? string[]
---@field signature? string
---@field signatureStart? integer
---@field returns? string
---@field returnsStart? integer
---@field parameterStarts? integer[]
---@field options? string
---@field optionsStart? integer
---@field problem? string

local kinds = { const = true, ['function'] = true, diagnostic = true, hover = true, definition = true }

local function closeOf(code, pos)
    local depth = 0
    while pos <= #code do
        local c = code:sub(pos, pos)
        local comment = code:sub(pos, pos + 1) == '--'
        local equals, first = code:match('^%[(=*)%[()', comment and pos + 2 or pos)
        if equals then
            local _, last = code:find(']' .. equals .. ']', first, true)
            if not last then return nil end
            pos = last
        elseif comment then
            pos = code:find('[\r\n]', pos) or #code
        elseif c == '"' or c == "'" then
            repeat
                pos = pos + 1
                local byte = code:sub(pos, pos)
                if byte == c then break end
                if byte == '\\' then pos = pos + 1 end
            until pos > #code
        elseif c == '(' or c == '{' then
            depth = depth + 1
        elseif c == ')' or c == '}' then
            depth = depth - 1
            if depth == 0 then return pos end
        end
        pos = pos + 1
    end
    return nil
end

---@param signature string
---@return string[]?
---@return integer[]?
local function parameters(signature)
    local result = {}
    local starts = {}
    local depth, first = 0, 1
    for i = 1, #signature + 1 do
        local c = signature:sub(i, i)
        if i > #signature or c == ',' and depth == 0 then
            local item = signature:sub(first, i - 1)
            local start = item:find('%S')
            if start or first > 1 then
                local name, rest = item:match('^%s*([%a_][%w_]*)%s*(.-)%s*$')
                if not start or not name or rest ~= '' and not rest:match('^%??:%s*%S') then return nil, nil end
                starts[#result+1] = first + start - 1
                result[#result+1] = name
            end
            first = i + 1
        elseif c:find('[({%[<]') then
            depth = depth + 1
        elseif c:find('[)}%]>]') then
            depth = depth - 1
        end
    end
    if depth == 0 then return result, starts end
    return nil, nil
end

--- 从长注释中提取注册块或共享声明，所有偏移相对原文。
---@param code string
---@param base integer
---@return LuaParser.MetaBlock?
function M.parse(code, base)
    local first, kind, pos = code:match('^[ \t]*()([%a_][%w_]*)()')
    if not kind or not kinds[kind] then return nil end
    local private = code:match('^%(local%)()', pos)
    ---@type LuaParser.MetaBlock
    local block = {
        kind = kind, name = '', start = base + first - 1, finish = base + pos - 1,
        bodyStart = base, body = '', private = private ~= nil,
    }
    local function invalid()
        block.problem = 'Invalid metaprogram header'
        return block
    end
    if private then
        if kind ~= 'function' and kind ~= 'const' then return invalid() end
        pos = private
    end
    if kind ~= 'const' then
        local start, name, after = code:match('^[ \t]+()([%a_][%w_%-]*)[ \t]*()', pos)
        if not name then return invalid() end
        block.name = name
        block.start = base + start - 1
        block.finish = block.start + #name
        pos = after
        local c = code:sub(pos, pos)
        if c == '(' or c == '{' then
            local close = closeOf(code, pos)
            if not close then return invalid() end
            if kind == 'function' then
                if c ~= '(' then return invalid() end
                local signature = code:sub(pos+1, close-1)
                block.signature = signature
                block.signatureStart = base + pos
                block.parameters, block.parameterStarts = parameters(signature)
                if not block.parameters then return invalid() end
            else
                block.optionsStart = base + pos - 1 + (c == '(' and 1 or 0)
                block.options = c == '(' and code:sub(pos+1, close-1) or code:sub(pos, close)
            end
            pos = close + 1
            if kind == 'function' then
                local at, returns, nextPos = code:match('^[ \t]*:[ \t]*()([^\r\n]+)()', pos)
                if at then
                    block.returnsStart = base + at - 1
                    block.returns = returns
                    pos = nextPos
                end
            end
        elseif kind == 'function' then
            return invalid()
        end
    end
    local nextLine = code:match('^[ \t]*\r?\n()', pos)
    if not nextLine and code:find('%S', pos) then return invalid() end
    block.bodyStart = base + (nextLine or #code+1) - 1
    block.body = code:sub(block.bodyStart - base + 1)
    return block
end

return M
