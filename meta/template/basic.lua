---@meta _

---#DES 'arg'
---@type string[]
arg = {}

---#DES 'assert'
---@overload fun<T: truly, ...R>(v: T, ...R): (T, ...R)
---@overload fun(v: falsy, msg?: any, ...): never
---@narrow v
function assert(v, ...) end

---@alias gcoptions
---| "collect"      # ---#DESTAIL 'cgopt.collect'
---| "stop"         # ---#DESTAIL 'cgopt.stop'
---| "restart"      # ---#DESTAIL 'cgopt.restart'
---| "count"        # ---#DESTAIL 'cgopt.count'
---| "step"         # ---#DESTAIL 'cgopt.step'
---| "isrunning"    # ---#DESTAIL 'cgopt.isrunning'
---#if VERSION >= 5.4 then
---| "incremental"  # ---#DESTAIL 'cgopt.incremental'
---| "generational" # ---#DESTAIL 'cgopt.generational'
---#end
---#if VERSION >= 5.5 then
---| "param"        # ---#DESTAIL 'cgopt.param'
---#end
---#if VERSION < 5.4 then
---| "setpause"     # ---#DESTAIL 'cgopt.setpause'
---| "setstepmul"   # ---#DESTAIL 'cgopt.setstepmul'
---#end

---#if VERSION >= 5.4 then
---#DES 'collectgarbage'
---@param opt? gcoptions
---@param ... any
---@return any
function collectgarbage(opt, ...) end
---#else
---#DES 'collectgarbage'
---@param opt? gcoptions
---@param arg? integer
---@return any
function collectgarbage(opt, arg) end
---#end

---#DES 'dofile'
---@param filename? string
---@return ... any
function dofile(filename) end

---#DES 'error'
---@param message any
---@param level?  integer
---@return never
function error(message, level) end

---#DES '_G'
---@class _G
_G = _ENV

---@version 5.1
---#DES 'getfenv'
---@param f? integer|async fun(...):...
---@return table
---@nodiscard
function getfenv(f) end

---#DES 'getmetatable'
---@param object any
---@return table metatable
---@nodiscard
function getmetatable(object) end

---#DES 'ipairs'
---@generic T: table, V
---@param t T
---@return fun<V>(table: V[], i?: integer): (integer, V - nil)
---@return T
---@return integer i
function ipairs(t) end

---@alias loadmode
---| "b"  # ---#DESTAIL 'loadmode.b'
---| "t"  # ---#DESTAIL 'loadmode.t'
---| "bt" # ---#DESTAIL 'loadmode.bt'

---#if VERSION <= 5.1 and not JIT then
---#DES 'load<5.1'
---@param func       function
---@param chunkname? string
---@return function?
---@return string?   error_message
---@nodiscard
function load(func, chunkname) end
---#else
---#DES 'load>5.2'
---@param chunk      string|function
---@param chunkname? string
---@param mode?      loadmode
---@param env?       table
---@return function?
---@return string?   error_message
---@nodiscard
function load(chunk, chunkname, mode, env) end
---#end

---#if VERSION <= 5.1 and not JIT then
---#DES 'loadfile'
---@param filename? string
---@return function?
---@return string?  error_message
---@nodiscard
function loadfile(filename) end
---#else
---#DES 'loadfile'
---@param filename? string
---@param mode?     loadmode
---@param env?      table
---@return function?
---@return string?  error_message
---@nodiscard
function loadfile(filename, mode, env) end
---#end

---@version 5.1
---#DES 'loadstring'
---@param text       string
---@param chunkname? string
---@return function?
---@return string?   error_message
---@nodiscard
function loadstring(text, chunkname) end

---@version 5.1
---@param proxy boolean|table|userdata
---@return userdata
---@nodiscard
function newproxy(proxy) end

---@version 5.1
---#DES 'module'
---@param name string
---@param ...  any
function module(name, ...) end

---#DES 'next'
---@generic K, V
---@param table table<K, V>
---@param index? K
---@return K?
---@return V?
---@nodiscard
function next(table, index) end

---#DES 'pairs'
---@generic T: table
---@param t T
---@return fun<K, V>(table: table<K, V>, index?: K): (K, V - nil)
---@return T
function pairs(t) end

---#DES 'pcall'
---#if VERSION == 5.1 and not JIT then
---@overload fun<...R>(f: fun(...): (...R)): (true, ...R)
---@overload fun(f: fun()):false, string
---@param f function
---@return boolean success
---@return any result
---@return ... any
function pcall(f) end
---#else
---@overload async[f] fun<...R>(f: async fun(...): (...R), ...any): (true, ...R)
---@overload async[f] fun(f: async fun(), ...any):false, string
---@async f
---@param f     async fun(...):...
---@param arg1? any
---@param ...   any
---@return boolean success
---@return any result
---@return ... any
function pcall(f, arg1, ...) end
---#end

---#DES 'print'
---@param ... any
function print(...) end

---#DES 'rawequal'
---@param v1 any
---@param v2 any
---@return boolean
---@nodiscard
function rawequal(v1, v2) end

--[[@@@ alias(transparent) RawMember<T, K>
local member, status = c.member(c.raw(c.args.T), c.args.K)
if member then return member end
if status == 'missing' then return c.value(nil) end
return c.type 'any'
]]

---#DES 'rawget'
---@generic T: table, K
---@param table T
---@param index K
---@return RawMember<T, K>
---@nodiscard
function rawget(table, index) end

---#DES 'rawlen'
---@param v table|string
---@return integer len
---@nodiscard
function rawlen(v) end

---#DES 'rawset'
---@generic T: table
---@param table T
---@param index any
---@param value any
---@return T
---@writes table index value
function rawset(table, index, value) end

---#DES 'select'
---@overload fun(index: "#"):integer
---@overload fun<T: any[]>(index: integer, ...T):...T
---@param index integer|"#"
---@param ...   any
---@return any
---@nodiscard
function select(index, ...) end

---@version 5.1
---#DES 'setfenv'
---@param f     async fun(...):...|integer
---@param table table
---@return function
function setfenv(f, table) end


---@class metatable
---@field __mode 'v'|'k'|'kv'|nil
---@field __metatable any|nil
---@field __tostring (fun(t):string)|nil
---@field __gc fun(t)|nil
---@field __add (fun(t1,t2):any)|nil
---@field __sub (fun(t1,t2):any)|nil
---@field __mul (fun(t1,t2):any)|nil
---@field __div (fun(t1,t2):any)|nil
---@field __mod (fun(t1,t2):any)|nil
---@field __pow (fun(t1,t2):any)|nil
---@field __unm (fun(t):any)|nil
---#if VERSION >= 5.3 then
---@field __idiv (fun(t1,t2):any)|nil
---@field __band (fun(t1,t2):any)|nil
---@field __bor (fun(t1,t2):any)|nil
---@field __bxor (fun(t1,t2):any)|nil
---@field __bnot (fun(t):any)|nil
---@field __shl (fun(t1,t2):any)|nil
---@field __shr (fun(t1,t2):any)|nil
---#end
---@field __concat (fun(t1,t2):any)|nil
---@field __len (fun(t):integer)|nil
---@field __eq (fun(t1,t2):boolean)|nil
---@field __lt (fun(t1,t2):boolean)|nil
---@field __le (fun(t1,t2):boolean)|nil
---@field __index table|(fun(t,k):any)|nil
---@field __newindex table|fun(t,k,v)|nil
---@field __call (fun(t,...):...)|nil
---#if VERSION > 5.1 or VERSION == JIT then
---@field __pairs (fun(t):(fun(t,k,v):any,any))|nil
---#end
---#if VERSION == JIT or VERSION == 5.2 then
---@field __ipairs (fun(t):(fun(t,k,v):(integer|nil),any))|nil
---#end
---#if VERSION >= 5.4 then
---@field __close (fun(t,errobj):any)|nil
---#end

--[[@@@ alias(transparent) WithFallback<T, F>
return c.fallback(c.args.T, c.args.F)
]]

---#DES 'setmetatable'
---@generic T: table, MT: table|nil, V
---@overload fun(table: T, metatable: { __index: fun(self: T, key: any): V }): WithFallback<T, { [any]: V }>
---@param table      T
---@param metatable  MT
---@return WithFallback<T, MT['__index']>
function setmetatable(table, metatable) end

---#DES 'tonumber'
---@overload fun<T: number>(e: T):T
---@overload fun(e: string):number?
---@overload fun(e: string, base: integer):integer?
---@nodiscard
function tonumber(e) end

---#DES 'tostring'
---@param v any
---@return string
---@nodiscard
function tostring(v) end

---@alias type
---| "nil"
---| "number"
---| "string"
---| "boolean"
---| "table"
---| "function"
---| "thread"
---| "userdata"
---#if VERSION == JIT then
---| "cdata"
---#end

---#DES 'type'
---#if VERSION == JIT then
---@param v any
---@return type type
---#else
---@overload fun(v: nil): 'nil'
---@overload fun(v: boolean): 'boolean'
---@overload fun(v: number): 'number'
---@overload fun(v: string): 'string'
---@overload fun(v: table): 'table'
---@overload fun(v: function): 'function'
---@overload fun(v: thread): 'thread'
---@overload fun(v: userdata): 'userdata'
---#end
---@nodiscard
function type(v) end

---#DES '_VERSION'
---#if VERSION == 5.1 then
_VERSION = "Lua 5.1"
---#elseif VERSION == 5.2 then
_VERSION = "Lua 5.2"
---#elseif VERSION == 5.3 then
_VERSION = "Lua 5.3"
---#elseif VERSION == 5.4 then
_VERSION = "Lua 5.4"
---#elseif VERSION == 5.5 then
_VERSION = "Lua 5.5"
---#end

---@version >5.4
---#DES 'warn'
---@param message string
---@param ...     any
function warn(message, ...) end

---#if VERSION == 5.1 and not JIT then
---#DES 'xpcall=5.1'
---@overload fun<...R>(f: fun(...): (...R), err: function): (true, ...R)
---@overload fun(f: fun(), err: function):false, string
---@param f   function
---@param err function
---@return boolean success
---@return any result
---@return ... any
function xpcall(f, err) end
---#else
---#DES 'xpcall>5.2'
---@overload async[f] fun<...R>(f: async fun(...): (...R), msgh: function, ...any): (true, ...R)
---@overload async[f] fun(f: async fun(), msgh: function, ...any):false, string
---@async f
---@param f     async fun(...):...
---@param msgh  function
---@param arg1? any
---@param ...   any
---@return boolean success
---@return any result
---@return ... any
function xpcall(f, msgh, arg1, ...) end
---#end

---@version 5.1
---#DES 'unpack'
---@generic T: any[]
---@param list T
---@param i?   integer
---@param j?   integer
---@return ...T
---@nodiscard
function unpack(list, i, j) end
