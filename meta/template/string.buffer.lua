---#if not JIT then DISABLE() end
---@meta string.buffer

---@version JIT
---#DES('string.buffer', false)
local buffer = {}

---#DES('string.buffer.object', false)
---@version JIT
---@class string.buffer : table
local buf = {}

---#DES('string.buffer.data', false)
---@alias string.buffer.data string|number|table


---#DES('string.buffer:put', false)
---@param data string.buffer.data
---@param ...? string.buffer.data
---@return string.buffer
function buf:put(data, ...) end


---#DES('string.buffer:putf', false)
---@param format string
---@param ...    string.buffer.data
---@return string.buffer
function buf:putf(format, ...) end


---#DES('string.buffer:putcdata', false)
---@param cdata ffi.cdata*
---@param len   integer
---@return string.buffer
function buf:putcdata(cdata, len) end


---#DES('string.buffer:set', false)
---@param str string.buffer.data
---@return string.buffer
---@overload fun(self:string.buffer, cdata:ffi.cdata*, len:integer):string.buffer
function buf:set(str) end

---#DES('string.buffer:reset', false)
---@return string.buffer
function buf:reset() end


---#DES('string.buffer:free', false)
function buf:free() end


---#DES('string.buffer:reserve', false)
---@param size integer
---@return ffi.cdata* ptr # ---#DESTAIL 'string.buffer:reserve.ptr'
---@return integer len    # ---#DESTAIL 'string.buffer:reserve.len'
function buf:reserve(size) end


---#DES('string.buffer:commit', false)
---@param used integer
---@return string.buffer
function buf:commit(used) end


---#DES('string.buffer:skip', false)
---@param len integer
---@return string.buffer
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
---@return ffi.cdata* ptr # ---#DESTAIL 'string.buffer:ref.ptr'
---@return integer len # ---#DESTAIL 'string.buffer:ref.len'
function buf:ref() end

---#DES('string.buffer:encode', false)
---@param obj string.buffer.data
---@return string.buffer
function buf:encode(obj) end


---#DES('string.buffer:decode', false)
---@return string.buffer.data|nil obj
function buf:decode() end


---#DES('string.buffer.encode', false)
---@param obj string.buffer.data
---@return string
function buffer.encode(obj) end

---#DES('string.buffer.decode', false)
---@param str string
---@return string.buffer.data|nil obj
function buffer.decode(str) end




---#DES('string.buffer.new', false)
---@param size? integer
---@param options? string.buffer.serialization.opts
---@return string.buffer
function buffer.new(size, options) end

---#DES('string.buffer.serialization.opts', false)
---@class string.buffer.serialization.opts
---@field dict string[]
---@field metatable table[]


return buffer
