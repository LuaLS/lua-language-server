---@meta string

---@class string: Lua.StringLib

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
---@tag Lua.Format s
---@param s string|number
---@param (readonly) ... any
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
---@param (readonly) repl    string|number|table|fun(...Lua.PatternCaptures<P, 'replace'>): ...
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

---@version 5.3, 5.4, 5.5
---#DES 'string.pack'
---@tag Lua.Pack fmt
---@param fmt string
---@param (readonly) ... any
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
