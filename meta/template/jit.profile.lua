---#LIBRARY('JIT', true)
---@meta jit.profile

---@class Lua.JitProfileLib
local profile = {}

---@param mode string
---@param func fun(L: thread, samples: integer, vmst: string)
function profile.start(mode, func) end

function profile.stop() end

---@overload fun(th: thread, fmt: string, depth: integer): string
---@param fmt string
---@param depth integer
---@return string
function profile.dumpstack(fmt, depth) end

return profile
