---@meta debug

---#DES 'debug'
---@class Lua.DebugLib
debug = {}

---#DES 'debug.debug'
function debug.debug() end

---@version 5.1, JIT
---#DES 'debug.getfenv'
---@param (readonly) o any
---@return table
---@nodiscard
function debug.getfenv(o) end

---#DES 'debug.gethook'
---@param co? thread
---#if VERSION >= 5.4 then
---@return ...([function | 'external hook', string, integer] | [nil])
---#else
---@return function | 'external hook' | nil hook
---@return string mask
---@return integer count
---#end
---@nodiscard
function debug.gethook(co) end

---@alias Lua.InfoWhat string
---|+"n"     # ---#DESTAIL 'infowhat.n'
---|+"S"     # ---#DESTAIL 'infowhat.S'
---|+"l"     # ---#DESTAIL 'infowhat.l'
---#if VERSION >= 5.2 then
---|+"t"     # ---#DESTAIL 'infowhat.t'
---#end
---#if VERSION <= 5.1 and not JIT then
---|+"u" # ---#DESTAIL 'infowhat.u<5.1'
---#else
---|+"u" # ---#DESTAIL 'infowhat.u>5.2'
---#end
---|+"f"     # ---#DESTAIL 'infowhat.f'
---#if VERSION >= 5.4 then
---|+"r"     # ---#DESTAIL 'infowhat.r'
---#end
---|+"L"     # ---#DESTAIL 'infowhat.L'

---#DES 'debug.getinfo'
---#if VERSION >= 5.4 then
---@generic W: Lua.InfoWhat = 'flnSrtu'
---#elseif VERSION >= 5.2 then
---@generic W: Lua.InfoWhat = 'flnStu'
---#else
---@generic W: Lua.InfoWhat = 'flnSu'
---#end
---@overload fun(f: function, what?: W): Lua.DebugInfoFor<W>
---@overload fun(level: 0|1, what?: W): Lua.DebugInfoFor<W>
---@overload fun(level: integer, what?: W): Lua.DebugInfoFor<W>?
---@overload fun(thread: thread, f: function, what?: W): Lua.DebugInfoFor<W>
---@param thread thread
---@param level  integer
---@param what?  W
---@return Lua.DebugInfoFor<W>?
---@nodiscard
function debug.getinfo(thread, level, what) end

---@alias Lua.LocalValue [string, any] | [nil]

---#if VERSION <= 5.1 and not JIT then
---#DES 'debug.getlocal<5.1'
---#else
---#DES 'debug.getlocal>5.2'
---@overload fun(f: function, index: integer): string?
---@overload fun(thread: thread, f: function, index: integer): string?
---#end
---@overload fun(level: integer, index: integer): (...Lua.LocalValue)
---@param thread thread
---@param level  integer
---@param index  integer
---@return ...Lua.LocalValue
---@nodiscard
function debug.getlocal(thread, level, index) end

---#DES 'debug.getmetatable'
---@generic T
---@param (readonly) object T
---@return Lua.MetatableOf<T, true> metatable
---@nodiscard
function debug.getmetatable(object) end

---#DES 'debug.getregistry'
---@return table
---@nodiscard
function debug.getregistry() end

---#DES 'debug.getupvalue'
---@param f  async fun(...):...
---@param up integer
---@return ...([string, any] | [])
---@nodiscard
function debug.getupvalue(f, up) end

---#if VERSION >= 5.4 then
---#DES 'debug.getuservalue>5.4'
---@param u  userdata
---@param n? integer
---@return ...([any, true] | [nil])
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
---@param (readonly) env    table
---@return T object
function debug.setfenv(object, env) end

---@alias Lua.HookMask string
---|+"c" # ---#DESTAIL 'hookmask.c'
---|+"r" # ---#DESTAIL 'hookmask.r'
---|+"l" # ---#DESTAIL 'hookmask.l'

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
---@overload fun(level: integer, index: integer, (readonly) value: any):string
---@param thread thread
---@param level  integer
---@param index  integer
---@param (readonly) value  any
---@return string name
function debug.setlocal(thread, level, index, value) end

---#if VERSION == 5.1 then
---#DES 'debug.setmetatable<5.1'
---#else
---#DES 'debug.setmetatable'
---#end
---#if VERSION == 5.1 then
---@param value any
---@param (readonly) meta table|nil
---@return boolean
---#else
---@generic T, MT: table|nil
---@overload fun(value: T): T
---@param value T
---@param (readonly) meta MT
---@return Lua.WithMetatable<T, MT>
---#end
function debug.setmetatable(value, meta) end

---#DES 'debug.setupvalue'
---@param f     async fun(...):...
---@param up    integer
---@param (readonly) value any
---@return ...([string] | [])
function debug.setupvalue(f, up, value) end

---#if VERSION >= 5.4 then
---#DES 'debug.setuservalue>5.4'
---@param udata userdata
---@param (readonly) value any
---@param n?    integer
---@return userdata? udata
function debug.setuservalue(udata, value, n) end
---#else
---@version 5.2, 5.3
---#DES 'debug.setuservalue<5.3'
---@param udata userdata
---@param (readonly) value any
---@return userdata udata
function debug.setuservalue(udata, value) end
---#end

---@alias Lua.TracebackObject table|boolean|function|userdata|lightuserdata
---#if JIT then
---| cdata
---#end

---#DES 'debug.traceback'
---@overload fun(): string
---@overload fun(thread: thread): string
---@overload fun(message: string|number, level?: integer): string
---@overload fun(thread: thread, message: string|number, level?: integer): string
---#if VERSION == 5.1 then
---@overload fun(message: nil, level?: integer): nil
---@overload fun(thread: thread, message: nil, level?: integer): nil
---#else
---@overload fun(message: nil, level?: integer): string
---@overload fun(thread: thread, message: nil, level?: integer): string
---#end
---@overload fun<T: Lua.TracebackObject>((readonly) message: T, level?: integer): T
---@overload fun<T: Lua.TracebackObject|thread>(thread: thread, (readonly) message: T, level?: integer): T
---@nodiscard
function debug.traceback(...) end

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
