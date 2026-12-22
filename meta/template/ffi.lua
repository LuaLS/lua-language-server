---#LIBRARY('JIT', true)
---@meta ffi

---@class Lua.FfiNamespace: userdata
---@field [string] function

---@class Lua.FfiCType: cdata
---@overload fun(init?: any, ...): Lua.FfiCData
---@overload fun(nelem?: integer, init?: any, ...): Lua.FfiCData
local ctype

---@class Lua.FfiCDecl: string
---@class Lua.FfiCData: cdata
---@alias Lua.FfiType     Lua.FfiCType|Lua.FfiCDecl|Lua.FfiCData
---@class Lua.FfiCallback:    Lua.FfiCData
local cb
---@class Lua.FfiVLA:   cdata
---@class Lua.FfiVLS:   cdata

---@version JIT
---@class Lua.FfiLib
---@field C    Lua.FfiNamespace
---@field os   string
---@field arch string
local ffi = {}

---@param def     string
---@param params? any
function ffi.cdef(def, params, ...) end

---@param name    string
---@param global? boolean
---@return Lua.FfiNamespace clib
---@nodiscard
function ffi.load(name, global) end

---@overload fun(ct: Lua.FfiType, init: any, ...): Lua.FfiCData
---@param ct     Lua.FfiType
---@param nelem? integer
---@param init?  any
---@return Lua.FfiCData cdata
---@nodiscard
function ffi.new(ct, nelem, init, ...) end

---@param ct      Lua.FfiType
---@param params? any
---@return Lua.FfiCType ctype
---@nodiscard
function ffi.typeof(ct, params, ...) end

---@param ct   Lua.FfiType
---@param init any
---@return Lua.FfiCData cdata
---@nodiscard
function ffi.cast(ct, init) end

---@param ct        Lua.FfiType
---@param metatable table
---@return Lua.FfiCType ctype
function ffi.metatype(ct, metatable) end

---@param cdata     Lua.FfiCData
---@param finalizer? function
---@return Lua.FfiCData cdata
function ffi.gc(cdata, finalizer) end

---@param ct     Lua.FfiType
---@param nelem? integer
---@return integer|nil size
---@nodiscard
function ffi.sizeof(ct, nelem) end

---@param ct Lua.FfiType
---@return integer align
---@nodiscard
function ffi.alignof(ct) end

---@param ct    Lua.FfiType
---@param field string
---@return integer  ofs
---@return integer? bpos
---@return integer? bsize
---@nodiscard
function ffi.offsetof(ct, field) end

---@param ct  Lua.FfiType
---@param obj any
---@return boolean status
---@nodiscard
function ffi.istype(ct, obj) end

---@param newerr? integer
---@return integer err
---@nodiscard
function ffi.errno(newerr) end

---@param ptr  any
---@param len? integer
---@return string str
function ffi.string(ptr, len) end

---@overload fun(dst: any, str: string)
---@param dst any
---@param src any
---@param len integer
function ffi.copy(dst, src, len) end

---@param dst any
---@param len integer
---@param c?  any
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
