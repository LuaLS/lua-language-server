---#LIBRARY '5.3, 5.4, 5.5'
---@meta utf8

---@version 5.3, 5.4, 5.5
---#DES 'utf8'
---@class Lua.Utf8Lib
---#DES 'utf8.charpattern'
---@field charpattern string
utf8 = {}

---#DES 'utf8.char'
---@param ... integer
---@return string
---@nodiscard
function utf8.char(...) end

---#DES 'utf8.codes'
---#if VERSION <= 5.3 then
---@param s    string
---@return fun(s: string, p: integer): (integer, integer)
---@return string
---@return integer
function utf8.codes(s) end
---#else
---@param s    string
---@param lax? boolean
---@return fun(s: string, p: integer): (integer, integer)
---@return string
---@return integer
function utf8.codes(s, lax) end
---#end

--[[@@@ alias(transparent) Lua.Utf8Results<S, I, J, Lax, Count>
local text = c.args.S:literal()
local first = math.tointeger(c.args.I:literal())
local last = math.tointeger(c.args.J:literal())
local counting = c.args.Count:literal()
local function fallback()
    local int = c.type 'integer'
    if counting then return c.tuple { int } | c.tuple { c.value(nil), int } end
    return int:array()
end
if type(text) ~= 'string' or not first or not last then return fallback() end
if first < 0 then first = #text + first + 1 end
if last < 0 then last = #text + last + 1 end
if first < 1 or last > #text or counting and first > #text + 1 then return fallback() end
if first > last then
    if counting then return c.tuple { c.value(0) } end
    return c.tuple {}
end
if last - first >= 4096 then return fallback() end
---#if VERSION <= 5.3 then
local lax = true
---#else
local lax = c.args.Lax:literal()
---#end
local n, invalid = utf8.len(text, first, last, lax)
---#if VERSION <= 5.3 then
local slice = text:sub(first, last + 1)
local outside = math.min(slice:find('[\245-\255]') or math.huge, slice:find('\244[\144-\191]') or math.huge)
if outside <= last - first + 1 and (not invalid or first + outside - 1 < invalid) then
    invalid = first + outside - 1
end
---#end
if invalid then
    if not counting then return fallback() end
    if lax == nil then
        local _, other = utf8.len(text, first, last, true)
        if other ~= invalid then return fallback() end
    end
    return c.tuple { c.value(nil), c.value(invalid) }
end
if counting then return c.tuple { c.value(n) } end
if n > 256 then return fallback() end
local points = { utf8.codepoint(text, first, last, lax) }
for i = 1, n do points[i] = c.value(points[i]) end
return c.tuple(points)
]]

---#DES 'utf8.codepoint'
---#if VERSION <= 5.3 then
---@generic S: string, I: integer = 1, J: integer = I
---@param s    S
---@param i?   I
---@param j?   J
---@return ...Lua.Utf8Results<S, I, J, false, false>
---@nodiscard
function utf8.codepoint(s, i, j) end
---#else
---@generic S: string, I: integer = 1, J: integer = I, L: boolean = false
---@param s    S
---@param i?   I
---@param j?   J
---@param lax? L
---@return ...Lua.Utf8Results<S, I, J, L, false>
---@nodiscard
function utf8.codepoint(s, i, j, lax) end
---#end

---#DES 'utf8.len'
---#if VERSION <= 5.3 then
---@generic S: string, I: integer = 1, J: integer = -1
---@param s    S
---@param i?   I
---@param j?   J
---@return ...Lua.Utf8Results<S, I, J, false, true>
---@nodiscard
function utf8.len(s, i, j) end
---#else
---@generic S: string, I: integer = 1, J: integer = -1, L: boolean = false
---@param s    S
---@param i?   I
---@param j?   J
---@param lax? L
---@return ...Lua.Utf8Results<S, I, J, L, true>
---@nodiscard
function utf8.len(s, i, j, lax) end
---#end

---#if VERSION >= 5.5 then
---#DES 'utf8.offset>5.5'
---#else
---#DES 'utf8.offset'
---#end
---#if VERSION >= 5.5 then
---@overload fun(s: string, n: integer, i?: integer): (integer, integer)
---#else
---@overload fun(s: string, n: integer, i?: integer): integer
---#end
---@overload fun(s: string, n: integer, i?: integer): nil
---@nodiscard
function utf8.offset(s, n, i) end

return utf8
