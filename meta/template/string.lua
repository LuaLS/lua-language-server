---@meta string

---@class string: Lua.StringLib

---#DES 'string'
---@class Lua.StringLib
string = {}

---#DES 'string.byte'
---@param s  string|number
---@param i? integer
---@param j? integer
---@return ... integer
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

---#DES 'string.find'
---@param s       string|number
---@param pattern string|number
---@param init?   integer
---@param plain?  boolean
---@return integer|nil start
---@return integer|nil end
---@return any|nil ... captured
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
---@param s string|number
---@param pattern string|number
---@return fun(): (string|integer, ...: string|integer)
---@nodiscard
function string.gfind(s, pattern) end

---#DES 'string.gmatch'
---#if VERSION <= 5.3 then
---@param s       string|number
---@param pattern string|number
---@return fun(): (string|integer, ...: string|integer)
---@nodiscard
function string.gmatch(s, pattern) end
---#else
---@param s       string|number
---@param pattern string|number
---@param init?   integer
---@return fun(): (string|integer, ...: string|integer)
function string.gmatch(s, pattern, init) end
---#end

---#DES 'string.gsub'
---@param s       string|number
---@param pattern string|number
---@param repl    string|number|table|function
---@param n?      integer
---@return string
---@return integer count
---@nodiscard
function string.gsub(s, pattern, repl, n) end

---#DES 'string.len'
---@param s string|number
---@return integer
---@nodiscard
function string.len(s) end

---#DES 'string.lower'
---@param s string|number
---@return string
---@nodiscard
function string.lower(s) end

---#DES 'string.match'
---@param s       string|number
---@param pattern string|number
---@param init?   integer
---@return ... any
---@nodiscard
function string.match(s, pattern, init) end

---@version 5.3, 5.4, 5.5
---#DES 'string.pack'
---@param fmt string
---@param ... string|number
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
local fmt = c.literal(c.args.F)
if type(fmt) ~= 'string' then return c.array(c.type 'any') end
local fields = {}
local align = false
for option in fmt:gmatch('(.)%d*') do
    if align then
        align = false
    elseif option == 'X' then
        align = true
    elseif option:match('[bBhHlLjJTiI]') then
        fields[#fields+1] = c.type 'integer'
    elseif option:match('[fdn]') then
        fields[#fields+1] = c.type 'number'
    elseif option:match('[czs]') then
        fields[#fields+1] = c.type 'string'
    elseif not option:match('[<>=!x ]') then
        return c.array(c.type 'any')
    end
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

return string
