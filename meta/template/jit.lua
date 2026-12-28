---#LIBRARY 'JIT'
---@meta jit

---@version JIT
---@class Lua.JitLib
---@field version     string
---@field version_num number
---@field os          'Windows'|'Linux'|'OSX'|'BSD'|'POSIX'|'Other'
---@field arch        'x86'|'x64'|'arm'|'arm64'|'arm64be'|'ppc'|'ppc64'|'ppc64le'|'mips'|'mipsel'|'mips64'|'mips64el'|string
jit = {}

---@overload fun(...):...
---@param func       function|boolean
---@param recursive? boolean
function jit.on(func, recursive) end

---@overload fun(...):...
---@param func       function|boolean
---@param recursive? boolean
function jit.off(func, recursive) end

---@overload fun(...):...
---@overload fun(tr: number)
---@param func       function|boolean
---@param recursive? boolean
function jit.flush(func, recursive) end

---@return boolean status
---@return ... string
---@nodiscard
function jit.status() end

---#DES 'jit.attach'
---@param callback function
---@param event? string
function jit.attach(callback, event) end

---#DES 'jit.security'
---@param option 'strhash'|'strid'|'mcode'|'prng'
---@return integer
function jit.security(option) end

---#DES 'jit.prngstate'
---@param state? nil
---@return integer[]
---@nodiscard
function jit.prngstate(state) end

---#DES 'jit.prngstate'
---@param (readonly) state integer[]
---@return integer[]
function jit.prngstate(state) end

---#if not DISABLED 'jit.opt' then
jit.opt = {}

---@param (readonly) ... any flags
function jit.opt.start(...) end
---#end

return jit
