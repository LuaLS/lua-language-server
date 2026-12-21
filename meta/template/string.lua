---@meta string

---@class string: Lua.StringLib

---@class Lua.DigitString: string

---#DES 'string'
---@class Lua.StringLib
string = {}

---#DES 'string.byte'
---@generic S: string|number, I: integer = 1, J: integer = I
---@param s  S
---@param i? I
---@param j? J
---@return ...Lua.StringBytes<S, I, J>
---@nodiscard
function string.byte(s, i, j) end

---#DES 'string.char'
---@param ... integer
---@return string
---@nodiscard
function string.char(...) end

---#DES 'string.dump'
---#if VERSION >= 5.3 or JIT then
---@param f      async fun(...):...
---@param strip? boolean
---@return string
---@nodiscard
function string.dump(f, strip) end
---#else
---@param f      async fun(...):...
---@return string
---@nodiscard
function string.dump(f) end
---#end

--[[@@@ alias(transparent) Lua.PatternCaptures<P, Mode, Plain = false, Init = 1>
local pattern = c.args.P:literal()
local mode = c.args.Mode:literal()
local text = c.type 'string'
local position = c.type 'integer'
local plain = c.args.Plain:literal()
local function findResult(captures, tail)
    local pair = c.tuple { position, position }
    local found = pair
    if captures and #captures > 0 then
        local all = { position, position }
        for i = 1, #captures do all[i+2] = captures[i] end
        found = c.tuple(all)
        if plain ~= false then found = found | pair end
    end
    local missing = tail and c.tuple { c.value(nil), c.value(nil) } or c.tuple { c.value(nil) }
    return c.table {
        results = found | missing,
        tail = tail or c.tuple {},
    }
end
local function dynamic()
    if mode == 'iterate' then return (text | position):array() end
    if mode == 'find' then return findResult(nil, c.type('any'):array()) end
    return c.type('any'):array()
end
if mode == 'find' and plain == true then return findResult() end
if type(pattern) ~= 'string' or #pattern > 4096 then return dynamic() end

local digits
local function capture(start, group)
    local stop
    if pattern:sub(start, start + 1) == '%d' then
        stop = start + 2
    elseif pattern:sub(start, start + 4) == '[0-9]' then
        stop = start + 5
    else
        return text
    end
    if pattern:sub(stop, stop) == '+' then stop = stop + 1 end
    if group then
        if pattern:sub(stop, stop) ~= ')' then return text end
    elseif stop <= #pattern and (stop ~= #pattern or pattern:sub(stop) ~= '$') then
        return text
    end
    digits = digits or c.type 'Lua.DigitString'
    return digits
end
local fields = {}
local depth = 0
local anchored = pattern:sub(1, 1) == '^'
local nullable = true
local coversAll = false
local i = anchored and 2 or 1
while i <= #pattern do
    local ch = pattern:sub(i, i)
    i = i + 1
    local item = true
    if ch == '%' then
        local escape = pattern:sub(i, i)
        if escape == '' then return dynamic() end
        i = i + 1
        if escape == 'b' then
            if i + 1 > #pattern then return dynamic() end
            i = i + 2
            nullable = false
        elseif escape == 'f' then
            if pattern:sub(i, i) ~= '[' then return dynamic() end
            nullable = false
        elseif escape >= '0' and escape <= '9' then
            nullable = false
        end
    elseif ch == '[' then
        if pattern:sub(i, i) == '^' then i = i + 1 end
        repeat
            i = i + (pattern:sub(i, i) == '%' and 2 or 1)
            if i > #pattern then return dynamic() end
        until pattern:sub(i, i) == ']'
        i = i + 1
    elseif ch == '(' then
        item = false
        if #fields == 32 then return dynamic() end
        if pattern:sub(i, i) == ')' then
            fields[#fields+1] = position
            i = i + 1
        else
            fields[#fields+1] = capture(i, true)
            depth = depth + 1
        end
    elseif ch == ')' then
        item = false
        if depth == 0 then return dynamic() end
        depth = depth - 1
    elseif ch == '$' and i > #pattern then
        item = false
        if anchored and not coversAll then nullable = false end
    end
    if item then
        local suffix = pattern:sub(i, i)
        if suffix == '*' or suffix == '-' or suffix == '?' then
            if ch == '.' and suffix ~= '?' then coversAll = true end
            i = i + 1
        else
            nullable = false
            if suffix == '+' then i = i + 1 end
        end
    end
end
if depth ~= 0 then return dynamic() end
if mode == 'find' then return findResult(fields) end
if #fields == 0 then
    fields[1] = capture(anchored and mode ~= 'iterate' and 2 or 1, false)
end
local result = c.tuple(fields)
if mode == 'match' then
    local init = c.args.Init:literal()
    if nullable and type(init) == 'number' and init <= 1 then return result end
    return result | c.tuple { c.value(nil) }
end
return result
]]

---#DES 'string.find'
---@generic P: string|number, B: boolean = false, R = Lua.PatternCaptures<P, 'find', B>
---@param s       string|number
---@param pattern P
---@param init?   integer
---@param plain?  B
---@return ...R['results']
---@return ...R['tail']
---@nodiscard
function string.find(s, pattern, init, plain) end

---#DES 'string.format'
---@tag $Format s
---@param s string|number
---@param ... any
---@return string
---@nodiscard
function string.format(s, ...) end

---@version 5.1
---#DES 'string.gfind'
---@deprecated
---@generic P: string|number
---@param s string|number
---@param pattern P
---@return fun(): (...Lua.PatternCaptures<P, 'iterate'>)
---@nodiscard
function string.gfind(s, pattern) end

---#DES 'string.gmatch'
---#if VERSION <= 5.3 then
---@generic P: string|number
---@param s       string|number
---@param pattern P
---@return fun(): (...Lua.PatternCaptures<P, 'iterate'>)
---@nodiscard
function string.gmatch(s, pattern) end
---#else
---@generic P: string|number
---@param s       string|number
---@param pattern P
---@param init?   integer
---@return fun(): (...Lua.PatternCaptures<P, 'iterate'>)
function string.gmatch(s, pattern, init) end
---#end

---#DES 'string.gsub'
---@generic P: string|number
---@param s       string|number
---@param pattern P
---@param repl    string|number|table|fun(...Lua.PatternCaptures<P, 'replace'>): ...
---@param n?      integer
---@return string
---@return integer count
---@nodiscard
function string.gsub(s, pattern, repl, n) end

---#DES 'string.len'
---@generic S: string|number
---@param s S
---@return Lua.ByteLength<S>
---@nodiscard
function string.len(s) end

---#DES 'string.lower'
---@param s string|number
---@return string
---@nodiscard
function string.lower(s) end

---#DES 'string.match'
---@generic P: string|number, I: integer = 1
---@param s       string|number
---@param pattern P
---@param init?   I
---@return ...Lua.PatternCaptures<P, 'match', false, I>
---@nodiscard
function string.match(s, pattern, init) end

---#if AVAILABLE('string.pack', '5.3, 5.4, 5.5') or AVAILABLE('string.unpack', '5.3, 5.4, 5.5') then
--[[@@@function luaPackFormat(fmt: string)
if type(fmt) ~= 'string' or #fmt > 4096 then return nil end
local items = {}
local maxAlign = 1
local i = 1
while i <= #fmt and fmt:byte(i) ~= 0 do
    local first = i
    local option = fmt:sub(i, i)
    local align = option == 'X'
    if align then
        i = i + 1
        option = fmt:sub(i, i)
        if not option:find('[bBhHlLjJTiIfdnxs]') then
            local last = fmt:match('^c%d*()', i)
            return nil, first, last and last - 1 or math.min(#fmt, i), "Invalid alignment option after 'X'."
        end
    end
    i = i + 1
    local width
    if option:find('[iIcs!]') then
        local digits = fmt:match('^%d*', i)
        i = i + #digits
        width = tonumber(digits)
        if option == 'c' then
            if not width then return nil, first, i - 1, "Missing width for 'c'." end
        elseif width and (width < 1 or width > 16) then
            return nil, first, i - 1, 'Width must be between 1 and 16.'
        end
    elseif option == 'b' or option == 'B' then
        width = 1
    end
    local kind
    if option:find('[bBhHlLjJTiI]') then
        kind = 'integer'
    elseif option:find('[fdn]') then
        kind = 'number'
    elseif option:find('[czs]') then
        kind = 'string'
    elseif option == '!' then
        maxAlign = width
    elseif not option:find('[<>=x ]') then
        return nil, first, i - 1, 'Unknown pack format option.'
    end
    if width and maxAlign and option ~= '!' and option ~= 'c' then
        local size = math.min(width, maxAlign)
        if size & (size - 1) ~= 0 then
            return nil, first, i - 1, 'Alignment must be a power of two.'
        end
    end
    if kind and not align then
        if #items >= 256 then return nil end
        items[#items+1] = { kind = kind, option = option, width = width, first = first, last = i - 1 }
    end
end
return items
]]
---#end

---@version 5.3, 5.4, 5.5
---#DES 'string.pack'
---@tag $Pack fmt
---@param fmt string
---@param ... any
---@return string binary
---@nodiscard
function string.pack(fmt, ...) end

---@version 5.3, 5.4, 5.5
---#DES 'string.packsize'
---@param fmt string
---@return integer
---@nodiscard
function string.packsize(fmt) end

---#if VERSION <= 5.1 and not JIT then
---#DES 'string.rep<5.1'
---@param s    string|number
---@param n    integer
---@return string
---@nodiscard
function string.rep(s, n) end
---#else
---#DES 'string.rep>5.2'
---@param s    string|number
---@param n    integer
---@param sep? string|number
---@return string
---@nodiscard
function string.rep(s, n, sep) end
---#end

---#DES 'string.reverse'
---@param s string|number
---@return string
---@nodiscard
function string.reverse(s) end

---#DES 'string.sub'
---@param s  string|number
---@param i  integer
---@param j? integer
---@return string
---@nodiscard
function string.sub(s, i, j) end

---#if AVAILABLE('string.unpack', '5.3, 5.4, 5.5') then
--[[@@@ alias(transparent) Lua.UnpackResults<F>
local items = luaPackFormat(c.args.F:literal())
if not items then return c.type('any'):array() end
local fields = {}
for i, item in ipairs(items) do
    fields[i] = c.type(item.kind)
end
fields[#fields+1] = c.type 'integer'
return c.tuple(fields)
]]
---#end

---@version 5.3, 5.4, 5.5
---#DES 'string.unpack'
---@generic F: string
---@param fmt  F
---@param s    string
---@param pos? integer
---@return ...Lua.UnpackResults<F>
---@nodiscard
function string.unpack(fmt, s, pos) end

---#DES 'string.upper'
---@param s string|number
---@return string
---@nodiscard
function string.upper(s) end

--[[@@@ alias(transparent) Lua.StringBytes<S, I, J>
local text = c.args.S:literal()
local first = math.tointeger(c.args.I:literal())
local last = math.tointeger(c.args.J:literal())
if type(text) ~= 'string' or not first or not last then return c.type('integer'):array() end
if first < 0 then first = #text + first + 1 end
if last < 0 then last = #text + last + 1 end
first = math.max(first, 1)
last = math.min(last, #text)
if last < first then return c.tuple {} end
if last - first >= 256 then return c.type('integer'):array() end
local bytes = {}
for i = first, last do
    bytes[#bytes+1] = c.value(text:byte(i))
end
return c.tuple(bytes)
]]

return string
