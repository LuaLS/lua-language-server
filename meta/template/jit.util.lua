---#LIBRARY('JIT', true)
---@meta jit.util

---@class Lua.JitTrace
---@class Lua.JitProto

---@class Lua.JitUtilLib
local util = {}

---@class Lua.JitLuaFuncInfo
local funcinfo = {
    linedefined = 0,
    lastlinedefined = 0,
    stackslots = 0,
    params = 0,
    bytecodes = 0,
    gcconsts = 0,
    nconsts = 0,
    upvalues = 0,
    currentline = 0,
    isvararg = false,
    children = false,
    source = "",
    loc = "",
    ---@type Lua.JitProto[]
    proto = {}
}

---@class Lua.JitCFuncInfo
---@field ffid integer|nil
local funcinfo2 = {
    addr = 0,
    upvalues = 0,
}


---@param func function
---@param pc? integer
---@return Lua.JitCFuncInfo|Lua.JitLuaFuncInfo info
function util.funcinfo(func, pc) end

---@param func function
---@param pc integer
---@return integer? ins
---@return integer? m
function util.funcbc(func, pc) end

---@param func function
---@param idx integer
---@return any? k
function util.funck(func, idx) end

---@param func function
---@param idx integer
---@return string? name
function util.funcuvname(func, idx) end

---@class Lua.JitTraceInfo
local traceinfo = {
    nins = 0,
    nk = 0,
    link = 0,
    nexit = 0,
    linktype = ""
}

---@param tr Lua.JitTrace
---@return Lua.JitTraceInfo? info
function util.traceinfo(tr) end

---@param tr Lua.JitTrace
---@param ref integer
---@return integer? m
---@return integer? ot
---@return integer? op1
---@return integer? op2
---@return integer? prev
function util.traceir(tr, ref) end

---@param tr Lua.JitTrace
---@param idx integer
---@return any? k
---@return integer? t
---@return integer? slot
function util.tracek(tr, idx) end

---@class Lua.JitSnap : integer[]

---@param tr Lua.JitTrace
---@param sn integer
---@return Lua.JitSnap? snap
function util.tracesnap(tr, sn) end

---@param tr Lua.JitTrace
---@return string? mcode
---@return integer? addr
---@return integer? loop
function util.tracemc(tr) end

---@overload fun(exitno: integer): integer
---@param tr Lua.JitTrace
---@param exitno integer
---@return integer? addr
function util.traceexitstub(tr, exitno) end

---@param idx integer
---@return integer? addr
function util.ircalladdr(idx) end

return util
