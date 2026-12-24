---@meta coroutine

---#DES 'coroutine'
---@class Lua.CoroutineLib
coroutine = {}

---#DES 'coroutine.create'
---@param f async fun(...):...
---@return thread
---@nodiscard
function coroutine.create(f) end

---#if VERSION >= 5.4 then
---#DES 'coroutine.isyieldable>5.4'
---@param co? thread
---@return boolean
---@nodiscard
function coroutine.isyieldable(co) end
---#else
---@version 5.3, JIT
---#DES 'coroutine.isyieldable'
---@return boolean
---@nodiscard
function coroutine.isyieldable() end
---#end

---@version 5.4, 5.5
---#DES 'coroutine.close'
---@param co thread
---@return ...([true] | [false, any])
function coroutine.close(co) end

---#DES 'coroutine.resume'
---@overload fun(co: thread, val1?: any, ...: any): (true, ...any[])
---@overload fun(co: thread, val1?: any, ...: any): (false, any)
function coroutine.resume(co, val1, ...) end

---#if VERSION == 5.1 then
---#DES 'coroutine.running<5.1'
---@return thread? running
---#else
---#DES 'coroutine.running'
---@return thread running
---@return boolean ismain
---#end
---@nodiscard
function coroutine.running() end

---#DES 'coroutine.status'
---@param co thread
---@return
---| "running"   # ---#DESTAIL 'costatus.running'
---| "suspended" # ---#DESTAIL 'costatus.suspended'
---| "normal"    # ---#DESTAIL 'costatus.normal'
---| "dead"      # ---#DESTAIL 'costatus.dead'
---@nodiscard
function coroutine.status(co) end

---#DES 'coroutine.wrap'
---@generic ...P, ...R
---@param f async fun(...P): (...R)
---@return async fun(...P): (...R)
---@nodiscard
function coroutine.wrap(f) end

---#DES 'coroutine.yield'
---@async
---@return ... any
function coroutine.yield(...) end

return coroutine
