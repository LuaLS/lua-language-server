local scheduler = require 'tools.await'

---@class Task.API
local API = {
    CLOSED   = 'closed',
    CANCELED = 'canceled',
    TIMEOUT  = 'timeout',
    call     = scheduler.call,
    sleep    = scheduler.sleep,
    yield    = scheduler.yield,
    waitAll  = scheduler.waitAll,
}
API.REJECT_CLOSED   = API.CLOSED
API.REJECT_CANCELED = API.CANCELED
API.REJECT_TIMEOUT  = API.TIMEOUT

---@type fun(time: number, callback: fun())
local wake
---@type fun(time: number, callback: fun()): table|function
local timer
---@type fun(err: any)
local handleError

--- 设置休眠和下一轮调度的唤醒器。
---@param callback fun(time: number, callback: fun(), background?: boolean)
function API.setSleepWaker(callback)
    wake = callback
    scheduler.setSleepWaker(callback)
end

--- 设置随任务回收的计时器。
---@param callback fun(time: number, callback: fun()): table|function
function API.setTimer(callback)
    timer = callback
end

--- 设置执行体和协程的错误处理器。
---@param callback fun(err: any)
function API.setErrorHandler(callback)
    handleError = callback
    scheduler.setErrorHandler(callback)
end

--- 在下一轮恢复等待者。
---@param callback fun()
function API.wake(callback)
    wake(0, callback)
end

---@class Task: GCHost
---@field private thread? thread
---@field private awaitings fun(result: any, err: any)[]
local M = Class 'Task'

Extends('Task', 'GCHost')

M.resolved = false

---@alias Task.OnResolved fun(result: any)
---@alias Task.OnRejected fun(err: any)

---@param context? table
function M:__init(context)
    self.context = context or {}
    self.success = {} ---@type Task.OnResolved[]
    self.failure = {} ---@type Task.OnRejected[]
    self.awaitings = {}
end

function M:__del()
    if not self.resolved then
        self.resolved = true
        self.err = API.CLOSED
    end
    local co = self.thread
    if co and coroutine.status(co) == 'suspended' then
        coroutine.close(co)
    end
    if self.err ~= nil then
        for _, callback in ipairs(self.failure) do
            xpcall(callback, handleError, self.err)
        end
    else
        for _, callback in ipairs(self.success) do
            xpcall(callback, handleError, self.result)
        end
    end
    self:resolveAwaitings()
    self.success, self.failure, self.awaitings = {}, {}, {}
end

function M:__close(err)
    self:cancel(err or API.CLOSED)
end

--- 注册成功回调，已收口时直接交付成功结果。
---@param callback Task.OnResolved
---@return Task
function M:onResolved(callback)
    if IsValid(self) then
        self.success[#self.success+1] = callback
    elseif self.err == nil then
        callback(self.result)
    end
    return self
end

--- 注册失败或取消回调。
---@param callback Task.OnRejected
---@return Task
function M:onRejected(callback)
    if IsValid(self) then
        self.failure[#self.failure+1] = callback
    elseif self.err ~= nil then
        callback(self.err)
    end
    return self
end

--- 记录成功结果，有执行体时待其返回后交付。
---@param result? any
function M:resolve(result)
    if self.resolved then
        return
    end
    self.resolved = true
    self.result = result

    if not self.thread then
        Delete(self)
    end
end

--- 记录失败，不中断执行体。
---@param err any
function M:reject(err)
    if self.resolved then
        return
    end
    self.resolved = true
    self.err = err

    if not self.thread then
        Delete(self)
    end
end

--- 终止未收口的任务，取消优先于尚未交付的结果。
---@param err? any
function M:cancel(err)
    if not IsValid(self) then
        return
    end
    self.resolved = true
    self.result = nil
    self.err = err or API.CANCELED
    Delete(self)
    local co = self.thread
    if co and coroutine.status(co) ~= 'dead' then
        API.wake(function ()
            if coroutine.status(co) == 'suspended' then
                coroutine.close(co)
            end
        end)
        if co == coroutine.running() and coroutine.isyieldable() then
            ---@diagnostic disable-next-line: await-in-sync
            coroutine.yield()
        end
    end
end

--- 到期时取消任务。
---@param timeout number
function M:setTimeout(timeout)
    local handle = timer(timeout, function ()
        self:cancel(API.TIMEOUT)
    end)
    if type(handle) == 'function' then
        handle = New 'GCNode' (handle)
    end
    self:bindGC(handle)
end

---@private
function M:resolveAwaitings()
    for _, resume in ipairs(self.awaitings) do
        API.wake(function ()
            resume(self.result, self.err)
        end)
    end
end

---@type table<thread, Task>
local taskMap = setmetatable({}, { __mode = 'k' })

--- 立即启动，返回时自动收口。
---@param func async fun(task: Task): any
---@return Task
function M:executeSync(func)
    if self.thread or not IsValid(self) then
        return self
    end
    ---@async
    API.call(function ()
        local co = coroutine.running()
        taskMap[co] = self
        self.thread = co
        if self.context.background then
            scheduler.background()
        end
        local ok, result = xpcall(func, function (err)
            local trace = debug.traceback(err, 2)
            self:reject(trace)
            handleError(trace)
        end, self)
        if ok then
            self:resolve(result)
        end
        Delete(self)
    end)
    return self
end

M.execute = M.executeSync

--- 下一轮启动执行体。
---@param func async fun(task: Task): any
---@return Task
function M:executeAsync(func)
    ---@async
    return self:executeSync(function (task)
        task:delay()
        return func(task)
    end)
end

---@async
local function yieldDelay()
    if not coroutine.isyieldable() then
        return
    end
    API.sleep(0)
end

--- 让出一轮调度。
---@async
function M:delay()
    yieldDelay()
end

--- 等待任务收口。
---@async
---@return any result
---@return any err
function M:await()
    if not IsValid(self) then
        return self.result, self.err
    end

    return API.yield(function (resume)
        self.awaitings[#self.awaitings+1] = resume
    end)
end

--- 等待独占子任务，父任务提前退出时一并取消。
---@async
---@return any result
---@return any err
function M:awaitChild()
    local cleanup <close> = New 'GCNode' (function ()
        if self.thread ~= coroutine.running() then
            self:cancel()
        end
    end)
    return self:await()
end

--- 创建未启动的任务。
---@param context? table
---@return Task
function API.create(context)
    return New 'Task' (context)
end

--- 获取当前协程所属的任务。
---@return Task?
function API.getCurrentTask()
    return taskMap[coroutine.running()]
end

---@class Task.ThrottledDelayer
---@field delay async fun(self?: Task.ThrottledDelayer)

--- 创建独立的计数让出器。扫描循环可直接保存 delay 函数。
---@param factor integer
---@return Task.ThrottledDelayer
function API.newThrottledDelayer(factor)
    if factor == 1 then
        return { delay = yieldDelay }
    end
    local remaining = factor
    ---@async
    local function delay()
        remaining = remaining - 1
        if remaining == 0 then
            remaining = factor
            yieldDelay()
        end
    end
    return { delay = delay }
end

return API
