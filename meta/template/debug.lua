---@meta debug

---#DES 'debug'
---@class Lua.DebugLib
debug = {}

---@class Lua.DebugInfo
---@field name            string
---@field namewhat        string
---@field source          string
---@field short_src       string
---@field linedefined     integer
---@field lastlinedefined integer
---@field what            string
---@field currentline     integer
---#if VERSION >= 5.2 then
---@field istailcall      boolean
---#end
---@field nups            integer
---#if VERSION >= 5.2 or JIT then
---@field nparams         integer
---@field isvararg        boolean
---#end
---@field func            function
---#if VERSION >= 5.4 then
---@field ftransfer       integer
---@field ntransfer       integer
---#end
---#if VERSION >= 5.5 then
---@field extraargs       integer
---#end
---@field activelines     table

---#DES 'debug.debug'
function debug.debug() end

---@version 5.1, JIT
---#DES 'debug.getfenv'
---@param o any
---@return table
---@nodiscard
function debug.getfenv(o) end

---#DES 'debug.gethook'
---@param co? thread
---@return function? hook
---#if VERSION >= 5.4 then
---@return string? mask
---@return integer? count
---#else
---@return string mask
---@return integer count
---#end
---@nodiscard
function debug.gethook(co) end

---@alias Lua.InfoWhat string
---| "n"     # ---#DESTAIL 'infowhat.n'
---| "S"     # ---#DESTAIL 'infowhat.S'
---| "l"     # ---#DESTAIL 'infowhat.l'
---#if VERSION >= 5.2 then
---| "t"     # ---#DESTAIL 'infowhat.t'
---#end
---#if VERSION <= 5.1 and not JIT then
---| "u" # ---#DESTAIL 'infowhat.u<5.1'
---#else
---| "u" # ---#DESTAIL 'infowhat.u>5.2'
---#end
---| "f"     # ---#DESTAIL 'infowhat.f'
---#if VERSION >= 5.4 then
---| "r"     # ---#DESTAIL 'infowhat.r'
---#end
---| "L"     # ---#DESTAIL 'infowhat.L'

---#DES 'debug.getinfo'
---@overload fun(f: integer|function, what?: Lua.InfoWhat):Lua.DebugInfo
---@param thread thread
---@param f      integer|async fun(...):...
---@param what?  Lua.InfoWhat
---@return Lua.DebugInfo
---@nodiscard
function debug.getinfo(thread, f, what) end

---#if VERSION <= 5.1 and not JIT then
---#DES 'debug.getlocal<5.1'
---@overload fun(level: integer, index: integer):string, any
---@param thread  thread
---@param level   integer
---@param index   integer
---@return string name
---@return any    value
---@nodiscard
function debug.getlocal(thread, level, index) end
---#else
---#DES 'debug.getlocal>5.2'
---@overload fun(f: integer|async fun(...):..., index: integer):string, any
---@param thread  thread
---@param f       integer|async fun(...):...
---@param index   integer
---@return string name
---@return any    value
---@nodiscard
function debug.getlocal(thread, f, index) end
---#end

---#DES 'debug.getmetatable'
---@param object any
---@return table? metatable
---@nodiscard
function debug.getmetatable(object) end

---#DES 'debug.getregistry'
---@return table
---@nodiscard
function debug.getregistry() end

---#DES 'debug.getupvalue'
---@param f  async fun(...):...
---@param up integer
---@return string name
---@return any    value
---@nodiscard
function debug.getupvalue(f, up) end

---#if VERSION >= 5.4 then
---#DES 'debug.getuservalue>5.4'
---@param u  userdata
---@param n? integer
---@return any
---@return boolean
---@nodiscard
function debug.getuservalue(u, n) end
---#else
---@version 5.2, 5.3
---#DES 'debug.getuservalue<5.3'
---@param u userdata
---@return any
---@nodiscard
function debug.getuservalue(u) end
---#end

---@version 5.4
---#DES 'debug.setcstacklimit'
---@deprecated
---@param limit integer
---@return integer|boolean
function debug.setcstacklimit(limit) end

---#DES 'debug.setfenv'
---@version 5.1, JIT
---@generic T
---@param object T
---@param env    table
---@return T object
function debug.setfenv(object, env) end

---@alias Lua.HookMask string
---| "c" # ---#DESTAIL 'hookmask.c'
---| "r" # ---#DESTAIL 'hookmask.r'
---| "l" # ---#DESTAIL 'hookmask.l'

---#DES 'debug.sethook'
---@overload fun(hook: (async fun(...):...), mask: Lua.HookMask, count?: integer)
---@overload fun(thread: thread):...
---@overload fun(...):...
---@param thread thread
---@param hook   async fun(...):...
---@param mask   Lua.HookMask
---@param count? integer
function debug.sethook(thread, hook, mask, count) end

---#DES 'debug.setlocal'
---@overload fun(level: integer, index: integer, value: any):string
---@param thread thread
---@param level  integer
---@param index  integer
---@param value  any
---@return string name
function debug.setlocal(thread, level, index, value) end

---#if VERSION == 5.1 then
---#DES 'debug.setmetatable<5.1'
---#else
---#DES 'debug.setmetatable'
---#end
---#if VERSION == 5.1 then
---@param value any
---@param meta table|nil
---@return boolean
---#else
---@generic T, MT: table|nil
---@overload fun(value: T): T
---@param value T
---@param meta MT
---@return Lua.WithFallback<T, MT['__index']>
---#end
function debug.setmetatable(value, meta) end

---#DES 'debug.setupvalue'
---@param f     async fun(...):...
---@param up    integer
---@param value any
---@return string name
function debug.setupvalue(f, up, value) end

---#if VERSION >= 5.4 then
---#DES 'debug.setuservalue>5.4'
---@param udata userdata
---@param value any
---@param n?    integer
---@return userdata? udata
function debug.setuservalue(udata, value, n) end
---#else
---@version 5.2, 5.3
---#DES 'debug.setuservalue<5.3'
---@param udata userdata
---@param value any
---@return userdata udata
function debug.setuservalue(udata, value) end
---#end

---#DES 'debug.traceback'
---@overload fun(message?: any, level?: integer): string
---@param thread   thread
---@param message? any
---@param level?   integer
---@return string  message
---@nodiscard
function debug.traceback(thread, message, level) end

---@version 5.2, 5.3, 5.4, 5.5, JIT
---#DES 'debug.upvalueid'
---@param f async fun(...):...
---@param n integer
---@return lightuserdata id
---@nodiscard
function debug.upvalueid(f, n) end

---@version 5.2, 5.3, 5.4, 5.5, JIT
---#DES 'debug.upvaluejoin'
---@param f1 async fun(...):...
---@param n1 integer
---@param f2 async fun(...):...
---@param n2 integer
function debug.upvaluejoin(f1, n1, f2, n2) end

return debug
