---#LIBRARY('JIT', true)
---@meta jit.util

---@alias Lua.JITTrace integer
---@class Lua.JITProto: unknown

---@class Lua.JITUtilLib
local util = {}

---@class Lua.JITLuaFuncInfo
---@field proto Lua.JITProto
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
}

---@class Lua.JITCFuncInfo
---@field ffid integer|nil
local funcinfo2 = {
    addr = 0,
    upvalues = 0,
}


---@param func function|Lua.JITProto
---@param pc? integer
---@return Lua.JITCFuncInfo|Lua.JITLuaFuncInfo info
function util.funcinfo(func, pc) end

---@param func function|Lua.JITProto
---@param pc integer
---@return ...([integer, integer] | [])
function util.funcbc(func, pc) end

---@param func function|Lua.JITProto
---@param idx integer
---@return any? k
function util.funck(func, idx) end

---@param func function|Lua.JITProto
---@param idx integer
---@return string? name
function util.funcuvname(func, idx) end

---@class Lua.JITTraceInfo
local traceinfo = {
    nins = 0,
    nk = 0,
    link = 0,
    nexit = 0,
    linktype = ""
}

---@param tr Lua.JITTrace
---@return Lua.JITTraceInfo? info
function util.traceinfo(tr) end

---@param tr Lua.JITTrace
---@param ref integer
---@return ...([integer, integer, integer, integer, integer] | [])
function util.traceir(tr, ref) end

---@param tr Lua.JITTrace
---@param idx integer
---@return ...([any, integer] | [any, integer, integer] | [])
function util.tracek(tr, idx) end

---@class Lua.JITSnap : integer[]

---@param tr Lua.JITTrace
---@param sn integer
---@return Lua.JITSnap? snap
function util.tracesnap(tr, sn) end

---@param tr Lua.JITTrace
---@return ...([string, integer, integer] | [])
function util.tracemc(tr) end

---@overload fun(exitno: integer): integer
---@param tr Lua.JITTrace
---@param exitno integer
---@return integer? addr
function util.traceexitstub(tr, exitno) end

---@param idx integer
---@return integer? addr
function util.ircalladdr(idx) end

return util
