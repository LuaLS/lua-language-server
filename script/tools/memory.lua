local native = require 'luals.native'
local workers = {}
local M = {}

---@class Memory.Snapshot
---@field luaBytes integer
---@field threads table<string, integer>
---@field residentBytes? integer
---@field privateBytes? integer

--- 用线程最近一次上报的 Lua 堆大小更新记录，退出时移除。
---@param name string
---@param kilobytes? number
function M.report(name, kilobytes)
    workers[name] = kilobytes and math.floor(kilobytes * 1024) or nil
end

--- 读取当前主线程与各工作线程的 Lua 堆，并单列操作系统进程统计。
---@return Memory.Snapshot
function M.snapshot()
    local total = math.floor(collectgarbage('count') * 1024)
    local threads = { master = total }
    for name, bytes in pairs(workers) do
        threads[name] = bytes
        total = total + bytes
    end
    local resident, private = native.processMemory?()
    return { luaBytes = total, threads = threads, residentBytes = resident, privateBytes = private }
end

return M
