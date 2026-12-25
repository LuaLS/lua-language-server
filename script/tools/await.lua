local observer
local time = require 'bee.time'

---@class Await
local M = {}

---@type fun(traceback: string)
local errorHandler = function () end

---@type fun(time: number, callback: fun(), background?: boolean)?
local waker

---@class Await.API
local API = {}

---@type fun(elapsed: integer)?
local slowStep
local sliceStart = 0
local nextStack = 0

--- 设置长时间未让出的协程在计步点使用的现场记录器。
---@param callback? fun(elapsed: integer)
function API.observeSlowSteps(callback)
    slowStep = callback
end

--- 标记诊断线程自行恢复协程的时间片起点。
function API.beginSlice()
    sliceStart = time.monotonic()
    nextStack = sliceStart + 500
end

local slowStepCount = 0
local background = setmetatable({}, { __mode = 'k' })
local interrupt = rawget(debug, 'interrupt')

local function presume(co, ...)
    local previous = slowStepCount
    local started = time.monotonic()
    local hooks = observer
    local caller = coroutine.running()
    if hooks then
        hooks.pause(caller)
        hooks.resume(co)
    end
    local previousStart, previousStack = sliceStart, nextStack
    sliceStart, nextStack = started, started + 500
    local suc, err = coroutine.resume(co, ...)
    sliceStart, nextStack = previousStart, previousStack
    if hooks then
        hooks.pause(co)
        hooks.resume(caller)
    end
    if suc and interrupt and interrupt(co) then
        local wake = assert(waker)
        wake(0, function ()
            if coroutine.status(co) == 'suspended' then presume(co) end
        end, background[co])
    end
    local elapsed = time.monotonic() - started
    if elapsed > 100 and previous == slowStepCount then
        slowStepCount = slowStepCount + 1
        local message = ('Coroutine ran for %.0f ms without yielding.'):format(elapsed)
        if coroutine.status(co) == 'suspended' then
            log.warn(debug.traceback(co, message, 0))
        else
            log.warn(debug.traceback(message, 2))
        end
    end
    if not suc then
        errorHandler(debug.traceback(co, err))
        coroutine.close(co)
    end
end

--- 注册协程恢复与暂停时的计时钩子。
---@param hooks { resume: fun(co: thread), pause: fun(co: thread) }
function API.observeExecution(hooks)
    observer = hooks
end

--- 将当前任务后续的唤醒放入后台队列。
function API.background()
    background[coroutine.running()] = true
end

local function resumeReady(co, ...)
    local wake = waker
    if background[co] and wake then
        local args = table.pack(...)
        wake(0, function ()
            if coroutine.status(co) == 'suspended' then
                presume(co, table.unpack(args, 1, args.n))
            end
        end, true)
    else
        presume(co, ...)
    end
end

--当前协程休眠一会儿
---@async
---@param time number
function API.sleep(time)
    local sleepWaker = waker
    if not sleepWaker then
        error('需要先试用 setSleepWaker 设置唤醒器')
        return
    end
    if not coroutine.isyieldable() then
        errorHandler(debug.traceback('当前协程无法让出！'))
        return
    end
    local co = coroutine.running()
    sleepWaker(time, function ()
        if coroutine.status(co) ~= 'suspended' then
            return
        end
        if time > 0 then
            resumeReady(co)
        else
            presume(co)
        end
    end, background[co])
    coroutine.yield()
end

local budgets = setmetatable({}, { __mode = 'k' })

--- 当前诊断协程仅在用完时间片且没有活动求值时让出，显式等待不受影响。
---@param evaluations table
function API.diagnosticBudget(evaluations)
    budgets[coroutine.running()] = { deadline = 0, evaluations = evaluations }
end

---@async
---@param steps? integer
local function yieldStep(steps)
    if (not steps or steps > 0) and coroutine.isyieldable() then
        local budget = budgets[coroutine.running()]
        if slowStep or budget then
            local now = time.monotonic()
            if slowStep and now >= nextStack then
                nextStack = now + 5000
                slowStep(now - sliceStart)
            end
            if budget and (now < budget.deadline or next(budget.evaluations)) then return end
        end
        API.sleep(0)
        if budget then budget.deadline = time.monotonic() + 2 end
    end
end

--- 创建计步闭包，达到间隔时让出一轮并保留余数。
---@param interval integer
---@return async fun(steps?: integer)
function API.step(interval)
    if interval <= 1 then
        return yieldStep
    end
    local remaining = interval
    return function (steps) ---@async
        if steps and steps <= 0 then
            return
        end
        remaining = remaining - (steps or 1)
        if remaining <= 0 then
            remaining = interval - (-remaining % interval)
            yieldStep()
        end
    end
end

--当前协程让出
---@async
---@param callback fun(resume: fun(...)) # 当前协程让出，直到 resume 被调用。调用 resume 传入的参数将作为当前协程的返回值。
---@return ...
function API.yield(callback)
    local co = coroutine.running()
    local resolved, yielded, fastResults
    local function resume(...)
        if resolved then
            return
        end
        resolved = true
        if yielded then
            if coroutine.status(co) ~= 'suspended' then
                return
            end
            resumeReady(co, ...)
        else
            fastResults = table.pack(...)
        end
    end
    callback(resume)
    if resolved then
        return table.unpack(fastResults, 1, fastResults.n)
    else
        yielded = true
        return coroutine.yield()
    end
end

---@param callback async fun()
---@return thread
function API.call(callback)
    local co = coroutine.create(callback)
    presume(co)
    return co
end

---当前协程等待多个异步函数执行完毕
---@async
---@param callbacks async fun()[]
---@return [boolean, ...][]
function API.waitAll(callbacks)
    local cur = coroutine.running()
    local cos = {}
    local results = {}
    local count = #callbacks
    for i = 1, count do
        local callback = callbacks[i]
        local co = coroutine.create(function () ---@async
            results[i] = { xpcall(callback, errorHandler) }
            count = count - 1
            if count == 0 and coroutine.status(cur) == 'suspended' then
                resumeReady(cur)
            end
        end)
        cos[i] = co
    end
    for i = 1, count do
        local co = cos[i]
        presume(co)
    end
    if count > 0 then
        coroutine.yield()
    end
    return results
end

--设置错误处理器
---@param handler fun(traceback: string) # 当有错误发生时，会以错误堆栈为参数调用该函数
function API.setErrorHandler(handler)
    errorHandler = handler
end

--设置唤醒器
---@param f fun(time: number, callback: fun(), background?: boolean) # 需要传入一个计时器实现函数。当时间到达时，实现函数需要调用 callback。
function API.setSleepWaker(f)
    waker = f
end

return API
