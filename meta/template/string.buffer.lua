---#LIBRARY('JIT', true)
---@meta string.buffer

---#if not AVAILABLE('ffi', 'JIT', true) then
---@class Lua.FfiCData: cdata
---#end

---@version JIT
---#DES('string.buffer', false)
---@class Lua.StringBufferLib
local buffer = {}

---#DES('string.buffer.object', false)
---@version JIT
---@class Lua.StringBuffer: userdata
local buf = {}

---#DES('string.buffer.data', false)
---@alias Lua.StringBufferData string|number|table


---#DES('string.buffer:put', false)
---@param (readonly) data Lua.StringBufferData|Lua.StringBuffer
---@param (readonly) ...? Lua.StringBufferData|Lua.StringBuffer
---@return Lua.StringBuffer
function buf:put(data, ...) end


---#DES('string.buffer:putf', false)
---@param format string
---@param (readonly) ...    Lua.StringBufferData|Lua.StringBuffer
---@return Lua.StringBuffer
function buf:putf(format, ...) end


---#DES('string.buffer:putcdata', false)
---@param cdata Lua.FfiCData
---@param len   integer
---@return Lua.StringBuffer
function buf:putcdata(cdata, len) end


---#DES('string.buffer:set', false)
---@param (readonly) str Lua.StringBufferData
---@return Lua.StringBuffer
---@overload fun(self:Lua.StringBuffer, cdata:Lua.FfiCData, len:integer):Lua.StringBuffer
function buf:set(str) end

---#DES('string.buffer:reset', false)
---@return Lua.StringBuffer
function buf:reset() end


---#DES('string.buffer:free', false)
function buf:free() end


---#DES('string.buffer:reserve', false)
---@param size integer
---@return Lua.FfiCData ptr # ---#DESTAIL 'string.buffer:reserve.ptr'
---@return integer len    # ---#DESTAIL 'string.buffer:reserve.len'
function buf:reserve(size) end


---#DES('string.buffer:commit', false)
---@param used integer
---@return Lua.StringBuffer
function buf:commit(used) end


---#DES('string.buffer:skip', false)
---@param len integer
---@return Lua.StringBuffer
function buf:skip(len) end

---#DES('string.buffer:get', false)
---@param len? integer
---@param ... integer|nil
---@return ... string
function buf:get(len, ...) end

---#DES('string.buffer:tostring', false)
---@return string
function buf:tostring() end


---#DES('string.buffer:ref', false)
---@return Lua.FfiCData ptr # ---#DESTAIL 'string.buffer:ref.ptr'
---@return integer len # ---#DESTAIL 'string.buffer:ref.len'
function buf:ref() end

---#DES('string.buffer:encode', false)
---@param (readonly) obj Lua.StringBufferData
---@return Lua.StringBuffer
function buf:encode(obj) end


---#DES('string.buffer:decode', false)
---@return Lua.StringBufferData|nil obj
function buf:decode() end


---#DES('string.buffer.encode', false)
---@param (readonly) obj Lua.StringBufferData
---@return string
function buffer.encode(obj) end

---#DES('string.buffer.decode', false)
---@param str string
---@return Lua.StringBufferData|nil obj
function buffer.decode(str) end




---#DES('string.buffer.new', false)
---@param size? integer
---@param (readonly) options? Lua.StringBufferOptions
---@return Lua.StringBuffer
function buffer.new(size, options) end

---#DES('string.buffer.serialization.opts', false)
---@class Lua.StringBufferOptions
---@field dict string[]
---@field metatable table[]


return buffer
