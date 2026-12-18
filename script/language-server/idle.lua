local time = require 'bee.time'
local native = require 'luals.native'

---@class LanguageServer
local M = Class 'LanguageServer'

local idleSeconds = 5
local minGrowthKB = 64 * 1024

--- 计算事件循环、任务和工作区都空闲的连续时长。
---@return number seconds
---@return integer? since # 本轮空闲开始时的单调时钟毫秒数
function M:getIdleTime()
    local tasks = ls.task.idleSince()
    local loop = ls.eventLoop.idleSince()
    if self.status ~= 'initialized' or not tasks or not loop then
        return 0, nil
    end
    for _, scope in ipairs(self.scopes) do
        if not scope.ready or scope.loadingProgress then
            return 0, nil
        end
    end
    local since = math.max(tasks, loop)
    return (time.monotonic() - since) / 1000, since
end

--- 每段空闲至多检查一次堆增长，合并各工作区的全量回收请求。
function M:startIdleGC()
    local baseline = collectgarbage('count')
    local checked
    self.idleGCTimer = ls.timer.loop(1, function ()
        local seconds, since = self:getIdleTime()
        if seconds < idleSeconds or since == checked then
            return
        end
        checked = since
        local before = collectgarbage('count')
        if not self.pendingFullGC and before - baseline < math.max(minGrowthKB, baseline / 4) then
            return
        end
        self.pendingFullGC = nil
        local start = time.monotonic()
        for _, scope in ipairs(self.scopes) do
            scope.vm?:compactIdle()
        end
        collectgarbage('collect')
        native.trimHeap?()
        local elapsed = time.monotonic() - start
        baseline = collectgarbage('count')
        log.info('[Idle GC] {%.2f} -> {%.2f} MiB in {} ms' % { before / 1024, baseline / 1024, elapsed })
    end)
end
