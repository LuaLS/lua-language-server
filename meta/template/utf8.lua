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
