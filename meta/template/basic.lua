---@meta _

---#DES 'arg'
---@type string[]
arg = {}

---#DES 'assert'
---@overload fun<T: truly, ...R>(v: T, ...R): (T, ...R)
---@overload fun(v: falsy, msg?: any, ...): never
---@narrow v
function assert(v, ...) end

---@alias Lua.GcOptions
---| "collect"      # ---#DESTAIL 'cgopt.collect'
---| "stop"         # ---#DESTAIL 'cgopt.stop'
---| "restart"      # ---#DESTAIL 'cgopt.restart'
---| "count"        # ---#DESTAIL 'cgopt.count'
---#if VERSION >= 5.5 then
---| "step"         # ---#DESTAIL 'cgopt.step>5.5'
---#else
---| "step"         # ---#DESTAIL 'cgopt.step'
---#end
---#if VERSION >= 5.2 or JIT then
---| "isrunning"    # ---#DESTAIL 'cgopt.isrunning'
---#end
---#if VERSION == 5.2 or VERSION >= 5.4 then
---| "incremental"  # ---#DESTAIL 'cgopt.incremental'
---| "generational" # ---#DESTAIL 'cgopt.generational'
---#end
---#if VERSION == 5.2 then
---| "setmajorinc"  # ---#DESTAIL 'cgopt.setmajorinc'
---#end
---#if VERSION < 5.5 then
---| "setpause"     # ---#DESTAIL 'cgopt.setpause'
---| "setstepmul"   # ---#DESTAIL 'cgopt.setstepmul'
---#else
---| "param"        # ---#DESTAIL 'cgopt.param'

---@alias Lua.GcParam 'minormul'|'majorminor'|'minormajor'|'pause'|'stepmul'|'stepsize'
---#end

---#if VERSION >= 5.5 then
---#DES 'collectgarbage>5.5'
---#else
---#DES 'collectgarbage'
---#end
---@overload fun(opt?: 'collect'|'stop'|'restart'): integer
---@overload fun(opt: 'step', size?: integer): boolean
---#if VERSION == 5.2 then
---@overload fun(opt: 'count'): (number, integer)
---@overload fun(opt: 'setmajorinc', value?: integer): integer
---@overload fun(opt: 'incremental'|'generational'): integer
---#else
---@overload fun(opt: 'count'): number
---#end
---#if VERSION >= 5.2 or JIT then
---@overload fun(opt: 'isrunning'): boolean
---#end
---#if VERSION < 5.5 then
---@overload fun(opt: 'setpause'|'setstepmul', value?: integer): integer
---#end
---#if VERSION == 5.4 then
---@overload fun(opt: 'incremental', pause?: integer, stepmul?: integer, stepsize?: integer): 'incremental'|'generational'
---@overload fun(opt: 'generational', minormul?: integer, majormul?: integer): 'incremental'|'generational'
---#elseif VERSION >= 5.5 then
---@overload fun(opt: 'incremental'|'generational'): 'incremental'|'generational'
---@overload fun(opt: 'param', name: Lua.GcParam, value?: integer): integer
---#end
function collectgarbage(opt, ...) end

---#DES 'dofile'
---@generic T: Lua.FilePath
---@param filename? T
---@return ...Lua.FileReturns<T>
function dofile(filename) end

---#DES 'error'
---@param message any
---@param level?  integer
---@return never
function error(message, level) end

---#DES '_G'
---@class Lua.Global
_G = _ENV

---@version 5.1, JIT
---#DES 'gcinfo'
---@deprecated
---@return integer
---@nodiscard
function gcinfo() end

---@version 5.1, JIT
---#DES 'getfenv'
---@param f? integer|async fun(...):...
---@return table
---@nodiscard
function getfenv(f) end

---#DES 'getmetatable'
---#if not DISABLED 'string' then
---@overload fun(object: string): table
---#end
---@param object any
---@return table? metatable
---@nodiscard
function getmetatable(object) end

---#DES 'ipairs'
---@generic T: table, V
---@param t T
---@return fun<V>(table: V[], i?: integer): (integer, V - nil)
---@return T
---@return integer i
function ipairs(t) end

---@alias Lua.LoadMode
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
---@param mode?      Lua.LoadMode
---@param env?       table
---@return function?
---@return string?   error_message
---@nodiscard
function load(chunk, chunkname, mode, env) end
---#end

---#if VERSION <= 5.1 and not JIT then
---#DES 'loadfile'
---@generic T: Lua.FilePath
---@param filename? T
---@return ...Lua.LoadResult<Lua.FileReturns<T>>
---@nodiscard
function loadfile(filename) end
---#else
---#DES 'loadfile'
---@generic T: Lua.FilePath, M: Lua.LoadMode = 'bt'
---@overload fun(filename: T?, mode: Lua.LoadMode?, env: table): (...Lua.LoadResult<any[]>)
---@param filename? T
---@param mode? M
---@param env? nil
---@return ...Lua.LoadResult<Lua.FileReturns<T, M>>
---@nodiscard
function loadfile(filename, mode, env) end
---#end

---@version 5.1, JIT
---#DES 'loadstring'
---@param text       string
---@param chunkname? string
---@return function?
---@return string?   error_message
---@nodiscard
function loadstring(text, chunkname) end

---@version 5.1, JIT
---@param proxy? boolean|table|userdata
---@return userdata
---@nodiscard
function newproxy(proxy) end

---@version 5.1, JIT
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
---@return nil
function pairs(t) end

---#DES 'pcall'
---#if VERSION == 5.1 and not JIT then
---@overload fun<...P, ...R>(f: fun(...P): (...R), ...P): (true, ...R)
---@overload fun<...P>(f: fun(...P), ...P): (false, any)
---@param f function
---@param ... any
---@return boolean success
---@return any result
---@return ... any
function pcall(f, ...) end
---#else
---@overload async[f] fun<...P, ...R>(f: async fun(...P): (...R), ...P): (true, ...R)
---@overload async[f] fun<...P>(f: async fun(...P), ...P): (false, any)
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

---#DES 'rawget'
---@generic T: table, K
---@param table T
---@param index K
---@reads table index
---@return Lua.RawMember<T, K>
---@nodiscard
function rawget(table, index) end

---@version 5.2, 5.3, 5.4, 5.5
---#DES 'rawlen'
---@generic T: table|string
---@param v T
---@return Lua.ByteLength<T> len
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

--[[@@@ alias(transparent) Lua.Select<I, T>
local index = math.tointeger(c.args.I:literal())
if index == 1 then return c.args.T end
if not index or index == 0 then return c.type('any'):array() end
return c.args.T:every(function (t)
    local n = t:len()
    if not n then
        if index > 0 and not t:get(2) then return t end
        local tail = index > 0 and t:get(index)
        if tail and not t:get(index + 1) then return tail:array() end
        return c.type('any'):array()
    end
    if index < -n then return c.type('any'):array() end
    local first = index < 0 and n + index + 1 or index
    local result = {}
    for i = first, n do
        result[#result+1] = t:get(i)
    end
    return c.tuple(result)
end)
]]

---#DES 'select'
---@generic I: integer
---@overload fun(index: "#", ...): integer
---@param index I
---@param ...T any
---@return ...Lua.Select<I, T>
---@nodiscard
function select(index, ...) end

---@version 5.1, JIT
---#DES 'setfenv'
---@param f     async fun(...):...|integer
---@param table table
---@return function
function setfenv(f, table) end


---@class Lua.Metatable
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
---#if VERSION >= 5.2 then
---@field __pairs (fun(t):(fun(t,k,v):any,any))|nil
---#end
---#if VERSION == 5.2 then
---@field __ipairs (fun(t):(fun(t,k,v):(integer|nil),any))|nil
---#end
---#if VERSION >= 5.4 then
---@field __close (fun(t,errobj):any)|nil
---#end

---#DES 'setmetatable'
---@generic T: table, MT: table|nil, V
---@overload fun<K>(table: T, metatable: { __index: fun(self: T, key: K): V }): Lua.WithFallback<T, { [K]: V }>
---@param table      T
---@param metatable  MT
---@return Lua.WithFallback<T, MT['__index']>
function setmetatable(table, metatable) end

--[[@@@ alias(transparent) Lua.NumberFromText<S, B = nil>
local text = c.args.S:literal()
local plain = c.args.B:valueType() == 'nil'
if plain and type(text) ~= 'string' then
    local kind = c.args.S:valueType()
    if kind == 'Lua.DigitString' then return c.type 'number' end
    if kind == 'integer' or kind == 'float' or kind == 'number' then return c.args.S end
    if kind == 'nil' or kind == 'boolean' or kind == 'table' or kind == 'function' or kind == 'thread' then
        return c.value(nil)
    end
end
local base = plain and 10 or math.tointeger(c.args.B:literal())
local function fallback()
    return c.type(plain and 'number' or 'integer') | c.value(nil)
end
if type(text) ~= 'string' or #text > 64 or not base or base < 2 or base > 36 then
    return fallback()
end
local sign, digits = text:match('^%s*([+-]?)([a-zA-Z0-9]+)%s*$')
if not digits then return fallback() end
local value = 0
for i = 1, #digits do
    local digit = tonumber(digits:sub(i, i), base)
    if not digit then return fallback() end
    value = value * base + digit
    if value > 0xffffff then return fallback() end
end
return c.value(sign == '-' and -value or value)
]]

---#DES 'tonumber'
---@generic S
---@overload fun<T: string, B: integer>(e: T, base: B):Lua.NumberFromText<T, B>
---@param e S
---@return Lua.NumberFromText<S>
---@nodiscard
function tonumber(e) end

---#DES 'tostring'
---@param v any
---@return string
---@nodiscard
function tostring(v) end

---@alias Lua.Type
---| "nil"
---| "number"
---| "string"
---| "boolean"
---| "table"
---| "function"
---| "thread"
---| "userdata"
---#if JIT then
---| "cdata"
---#end

---#DES 'type'
---@overload fun(v: nil): 'nil'
---@overload fun(v: boolean): 'boolean'
---@overload fun(v: number): 'number'
---@overload fun(v: string): 'string'
---@overload fun(v: table): 'table'
---@overload fun(v: function): 'function'
---@overload fun(v: thread): 'thread'
---@overload fun(v: userdata): 'userdata'
---#if JIT then
---@overload fun(v: cdata): 'cdata'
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

---@version 5.4, 5.5
---#DES 'warn'
---@param message string
---@param ...     string
function warn(message, ...) end

---#if VERSION == 5.1 and not JIT then
---#DES 'xpcall=5.1'
---@overload fun<...R>(f: fun(...): (...R), err: function): (true, ...R)
---@overload fun<H>(f: fun(), err: fun(err: any): H): (false, H)
---@param f   function
---@param err function
---@return boolean success
---@return any result
---@return ... any
function xpcall(f, err) end
---#else
---#DES 'xpcall>5.2'
---@overload async[f] fun<...P, ...R>(f: async fun(...P): (...R), msgh: function, ...P): (true, ...R)
---@overload async[f] fun<...P, H>(f: async fun(...P), msgh: fun(err: any): H, ...P): (false, H)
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

---@version 5.1, JIT
---#DES 'unpack'
---@generic T: any[], I: integer = 1, J: integer = nil
---@param list T
---@param i?   I
---@param j?   J
---@return ...Lua.Unpack<T, I, J>
---@nodiscard
function unpack(list, i, j) end
