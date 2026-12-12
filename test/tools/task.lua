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
    for i = 1, 1001 do
        checks = i
        counter:delay()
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
