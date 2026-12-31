---#LIBRARY('JIT', true)
---@meta ffi

---@class Lua.FFINamespace: userdata
---@field [string] any

---@class Lua.FFICType: cdata
---@overload fun((readonly) init?: any, (readonly) ...): Lua.FFICData
---@overload fun(nelem?: integer, (readonly) init?: any, (readonly) ...): Lua.FFICData
local ctype

---@class Lua.FFICDecl: string
---@class Lua.FFICData: cdata
---@alias Lua.FFIType     Lua.FFICType|Lua.FFICDecl|Lua.FFICData
---@class Lua.FFICallback:    Lua.FFICData
local cb
---@class Lua.FFIVLA:   cdata
---@class Lua.FFIVLS:   cdata

---@version JIT
---@class Lua.FFILib
---@field C    Lua.FFINamespace
---@field os   string
---@field arch string
local ffi = {}

---@param def     string
---@param (readonly) params? any
---@param (readonly) ... any
function ffi.cdef(def, params, ...) end

---@param name    string
---@param global? boolean
---@return Lua.FFINamespace clib
---@nodiscard
function ffi.load(name, global) end

---@overload fun(ct: Lua.FFIType, (readonly) init: any, (readonly) ...): Lua.FFICData
---@param ct     Lua.FFIType
---@param nelem? integer
---@param (readonly) init?  any
---@param (readonly) ... any
---@return Lua.FFICData cdata
---@nodiscard
function ffi.new(ct, nelem, init, ...) end

---@param ct      Lua.FFIType
---@param (readonly) params? any
---@param (readonly) ... any
---@return Lua.FFICType ctype
---@nodiscard
function ffi.typeof(ct, params, ...) end

---@param ct   Lua.FFIType
---@param (readonly) init any
---@return Lua.FFICData cdata
---@nodiscard
function ffi.cast(ct, init) end

---@param ct        Lua.FFIType
---@param (readonly) metatable table
---@return Lua.FFICType ctype
function ffi.metatype(ct, metatable) end

---@param cdata     Lua.FFICData
---@param finalizer? function
---@return Lua.FFICData cdata
function ffi.gc(cdata, finalizer) end

---@param ct     Lua.FFIType
---@param nelem? integer
---@return integer|nil size
---@nodiscard
function ffi.sizeof(ct, nelem) end

---@param ct Lua.FFIType
---@return integer align
---@nodiscard
function ffi.alignof(ct) end

---@param ct    Lua.FFIType
---@param field string
---@return ...([integer] | [integer, integer, integer] | [])
---@nodiscard
function ffi.offsetof(ct, field) end

---@param ct  Lua.FFIType
---@param (readonly) obj any
---@return boolean status
---@nodiscard
function ffi.istype(ct, obj) end

---@return integer err
---@nodiscard
function ffi.errno() end

---@param newerr integer
---@return integer err
function ffi.errno(newerr) end

---@param (readonly) ptr  any
---@param len? integer
---@return string str
function ffi.string(ptr, len) end

---@overload fun(dst: any, str: string)
---@param dst any
---@param (readonly) src any
---@param len integer
function ffi.copy(dst, src, len) end

---@param dst any
---@param len integer
---@param (readonly) c?  any
function ffi.fill(dst, len, c) end

---#DES 'ffi.typeinfo'
---@param id integer
---@return table?
function ffi.typeinfo(id) end

---@param param string
---@return boolean status
function ffi.abi(param) end

function cb:free() end

---@param func function
function cb:set(func) end

return ffi
