-- 使用独立调度器和虚拟时钟，只统计 resume 内的耗时。
do
    local now, warnings = 0, {}
    local env = setmetatable({
        require = function (name)
            assert(name == 'bee.time')
            return { monotonic = function () return now end }
        end,
        log = { warn = function (message) warnings[#warnings+1] = message end },
    }, { __index = _ENV })
    local scheduler = assert(loadfile('script/tools/await.lua', 't', env))()
    local wake
    scheduler.setSleepWaker(function (_, resume)
        wake = resume
    end)
    scheduler.call(function ()
        now = 99
        scheduler.sleep(1)
        now = now + 101
        scheduler.sleep(1)
    end)
    now = now + 1000
    assert(wake)()
    assert(#warnings == 1 and warnings[1]:find('101 ms') and warnings[1]:find('task.lua'))
    now = now + 1000
    assert(wake)()
    assert(#warnings == 1)
    scheduler.call(function ()
        scheduler.call(function ()
            now = now + 120
        end)
    end)
    assert(#warnings == 2 and warnings[2]:find('120 ms'))

    local stage = 0
    scheduler.call(function ()
        local first = scheduler.step(5)
        local second = scheduler.step(5)
        first(4)
        second(4)
        first(0)
        first(-1)
        local each = scheduler.step(1)
        each(0)
        stage = 1
        first(13)
        stage = 2
        first(2)
        second()
        stage = 3
        first()
        stage = 4
        each(2)
        stage = 5
    end)
    for i = 1, 4 do
        assert(stage == i)
        assert(wake)()
    end
    assert(stage == 5)
end

do
    local now = 1000
    local env = setmetatable({
        require = function (name)
            if name == 'bee.time' then
                return { monotonic = function () return now end }
            end
            return require(name)
        end,
    }, { __index = _ENV })
    local loop = assert(loadfile('script/tools/event-loop.lua', 't', env))()
    loop.markBusy()
    assert(loop.idleSince() == 1000)
    loop.addDelayQueue(function () now = 2000 end)
    loop.addDelayQueue(function () now = 3000 end, true)
    assert(not loop.idleSince())
    assert(loop.runDelayQueue(1, log.error))
    assert(not loop.idleSince())
    assert(not loop.runDelayQueue(1, log.error))
    assert(loop.idleSince() == 3000)
    local order = {}
    loop.addDelayQueue(function () now = now + 2 end, true)
    loop.addDelayQueue(function () order[#order+1] = 2 end, true)
    assert(loop.runDelayQueue(100, log.error))
    loop.addDelayQueue(function () order[#order+1] = 1 end)
    assert(not loop.runDelayQueue(100, log.error))
    lt.assertEquals(order, { 1, 2 })
end

local api = ls.task
do
    local order = {}
    local function add(id)
        order[#order+1] = id
    end
    local low = api.create { background = true }:executeAsync(function (task)
        add(3)
        task:delay()
        add(4)
    end)
    assert(not api.idleSince())
    api.create():executeAsync(function (task)
        add(1)
        task:delay()
        add(2)
    end)
    low:await()
    assert(api.idleSince())
    assert(table.concat(order) == '1234')
    local wake
    local waiting = api.create { background = true }:executeSync(function ()
        local value = api.yield(function (resume)
            wake = resume
        end)
        add(value)
    end)
    wake(6)
    api.create():executeAsync(function ()
        add(5)
    end)
    waiting:await()
    assert(table.concat(order) == '123456')
end
local calls = 0
local function success(value)
    assert(value == 42)
    calls = calls + 1
end

local immediate = api.create():onResolved(success):executeSync(function ()
    return 42
end)
immediate:onResolved(success)
assert(calls == 2)

local continued = false
---@async
local failed = api.create():executeSync(function (task)
    task:reject('failed')
    task:delay()
    continued = true
end)
failed:onResolved(success)
local result, err = failed:await()
assert(result == nil and err == 'failed' and continued and calls == 2)

local checks = 0
---@async
local scanning = api.create():executeSync(function ()
    local checkpoint = ls.await.step(500)
    for i = 1, 1001 do
        checks = i
        checkpoint()
    end
end)
assert(checks == 500)
ls.await.sleep(0)
assert(checks == 1000)
scanning:cancel()
assert(api.idleSince())
ls.await.sleep(0)
assert(checks == 1000 and scanning.err == api.CANCELED)

local ran = false
local deferred = api.create():executeAsync(function ()
    ran = true
end)
deferred:cancel()
local pending = api.create()
pending:setTimeout(0)
local _, reason = pending:await()
assert(not ran and reason == api.TIMEOUT)
assert(api.idleSince())
