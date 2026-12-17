local thread = require 'bee.thread'
local time   = require 'bee.time'

---@class EventLoop
local M = {}

---@package
M.tasks = {}
---@package
M.highTasks = {}
---@package
M.started = false
---@package
M.busyTime = 0

---@param sleeper? fun(seconds: number)
---@param errorHandler? fun(err: string)
function M.start(sleeper, errorHandler)
    if not sleeper then
        sleeper = function (seconds)
            thread.sleep(math.floor(seconds * 1000))
        end
    end
    if not errorHandler then
        errorHandler = print
    end
    M.started = true
    while M.started do
        M.runTask(errorHandler)
        local busy = M.runDelayQueue(100, errorHandler)
        if busy then
            M.markBusy()
        end
        local idleTime = M.getIdleTime()
        if idleTime < 1 then
        elseif idleTime < 10 then
            sleeper(0.001)
        elseif idleTime < 60 then
            sleeper(0.01)
        else
            sleeper(0.1)
        end
    end
end

function M.stop()
    M.started = false
end

---@private
function M.runTask(errorHandler)
    for i = 1, #M.highTasks do
        xpcall(M.highTasks[i], errorHandler)
    end
    for i = 1, #M.tasks do
        xpcall(M.tasks[i], errorHandler)
    end
end

local normal = {}
local background = {}
local lastDispatch = 0

---@private
---@param max integer
---@param errorHandler fun(err: any)
---@return boolean # 是否还有剩余任务
function M.runDelayQueue(max, errorHandler)
    local front, back = 1, 1
    local deadline
    for _ = 1, max do
        local callback = normal[front]
        if callback then
            front = front + 1
        else
            callback = background[back]
            if not callback then
                break
            end
            if deadline and time.monotonic() >= deadline then break end
            deadline = deadline or time.monotonic() + 2
            back = back + 1
        end
        xpcall(callback, errorHandler)
        for j = 1, #M.highTasks do
            xpcall(M.highTasks[j], errorHandler)
        end
    end
    if front > 1 then
        normal = table.move(normal, front, #normal, 1, {})
    end
    if back > 1 then
        background = table.move(background, back, #background, 1, {})
    end
    if front > 1 or back > 1 then
        lastDispatch = time.monotonic()
    end
    return #normal > 0 or #background > 0
end

---@param callback fun()
function M.addTask(callback)
    M.tasks[#M.tasks+1] = callback
end

---@param callback fun()
function M.addHighTask(callback)
    M.highTasks[#M.highTasks+1] = callback
end

--- 在下一轮按优先级恢复任务。
---@param callback fun()
---@param low? boolean
function M.addDelayQueue(callback, low)
    local queue = low and background or normal
    queue[#queue+1] = callback
end

function M.markBusy()
    M.busyTime = time.monotonic()
end

--- 返回事件循环最近处理完工作的单调时钟毫秒数，队列未清空时返回空。
---@return integer?
function M.idleSince()
    if #normal > 0 or #background > 0 then
        return nil
    end
    return math.max(lastDispatch, M.busyTime)
end

function M.getIdleTime()
    return (time.monotonic() - M.busyTime) / 1000
end

return M
