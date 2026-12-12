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
end

local api = ls.task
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
    local counter = api.newThrottledDelayer(500)
    local checkpoint = counter.delay
    for i = 1, 500 do
        checks = i
        counter:delay()
    end
    for i = 501, 1001 do
        checks = i
        checkpoint()
    end
end)
assert(checks == 500)
ls.await.sleep(0)
assert(checks == 1000)
scanning:cancel()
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
