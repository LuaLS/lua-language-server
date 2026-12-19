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

local sliceMS = 4
local stepInterval = 0.008

---@param server LanguageServer
---@return fun(): boolean
local function collector(server)
    local deadline = 0
    ---@async
    local function checkpoint()
        if time.monotonic() >= deadline then
            coroutine.yield(false)
        end
    end
    local resume = coroutine.wrap(function () ---@async
        for _, scope in ipairs(server.scopes) do
            scope.vm?:compactIdle(checkpoint)
            checkpoint()
        end
        for _ = 1, 2 do
            repeat
                local finished = collectgarbage('step', 0)
                checkpoint()
            until finished
        end
        native.trimHeap?()
        return true
    end)
    return function ()
        deadline = time.monotonic() + sliceMS
        return resume()
    end
end

--- 合并各工作区的回收请求，只有同一段空闲才继续上一轮压缩和回收。
function M:startIdleGC()
    local baseline = collectgarbage('count')
    local checked
    local start, before, last = 0, 0, 0
    ---@type (fun(): boolean)?
    local advance

    local function poll()
        if self.status == 'shutdown' then return end
        local seconds, since = self:getIdleTime()
        if advance and since ~= checked then
            advance = nil
        end
        if seconds >= idleSeconds and since ~= checked then
            checked = since
            before = collectgarbage('count')
            if self.pendingFullGC or before - baseline >= math.max(minGrowthKB, baseline / 4) then
                self.pendingFullGC = true
                start = time.monotonic()
                last = 0
                advance = collector(self)
            end
        end
        local step = advance
        if step and time.monotonic() > last then
            local finished = step()
            last = time.monotonic()
            if finished then
                advance = nil
                self.pendingFullGC = nil
                baseline = collectgarbage('count')
                log.info('[Idle GC] {%.2f} -> {%.2f} MiB in {} ms' % { before / 1024, baseline / 1024, last - start })
            end
        end
        self.idleGCTimer = ls.timer.wait(advance and stepInterval or 1, poll)
    end
    self.idleGCTimer = ls.timer.wait(1, poll)
end
