local interrupt = rawget(debug, 'interrupt')
if not interrupt then return end
local runtime = require 'metaprogram.runtime'
local vm = ls.vm.create(true)

do
    local fn = assert(load('for i = 1, 100000 do end return 42', '=meta'))
    local co = coroutine.create(function ()
        interrupt(true)
        return fn()
    end)
    local result = table.pack(coroutine.resume(co))
    assert(interrupt(co))
    while interrupt(co) do
        assert(result[1] and result.n == 1)
        result = table.pack(coroutine.resume(co))
    end
    assert(result[1] and result.n == 2 and result[2] == 42)
end

---@async
local function execute(source)
    local fn = assert(load('return function(_ENV) ' .. source .. ' end', '=meta', 't', {}))()
    local entry = { uri = test.fileUri, fn = fn, cache = {} }
    local ok, result = runtime.run(vm, entry, test.fileUri, {})
    return ok, result, entry
end

---@async
local function expect(code)
    local marker
    local task = ls.task.create():executeSync(function () ---@async
        local ok, result = execute(code)
        assert(ok and result == 100000)
        return true
    end)
    assert(not task.resolved)
    ls.task.create():executeAsync(function () marker = true end)
    assert(task:await())
    assert(marker)
end

expect('local n = 0 for i = 1, 100000 do n = n + 1 end return n')
expect('local n = 0 repeat n = n + 1 until n == 100000 return n')
expect('local n = 0 ::again:: n = n + 1 if n < 100000 then goto again end return n')
expect('local function f(n) if n == 100000 then return n end return f(n + 1) end return f(0)')
expect('local function iter(_, n) if n < 100000 then return n + 1 end end local n for i in iter, nil, 0 do n = i end return n')

local first
local background = ls.task.create { background = true }:executeSync(function () ---@async
    local ok, result = execute('local n = 0 for i = 1, 100000 do n = i end return n')
    assert(ok and result == 100000)
    first = first or 'background'
    return true
end)
assert(not background.resolved)
local foreground = ls.task.create():executeAsync(function (task)
    task:delay()
    first = first or 'foreground'
    return true
end)
assert(background:await() and foreground:await())
assert(first == 'foreground')

local hookCount = 0
local worker = ls.task.create():executeSync(function () ---@async
    local saved, mask, count = debug.gethook()
    local function hook() hookCount = hookCount + 1 end
    debug.sethook(hook, '', 500)
    local ok, n = execute('local i = 0 while i < 100000 do i = i + 1 end return i')
    assert(ok and n == 100000 and hookCount > 0 and debug.gethook() == hook)
    debug.sethook(saved, mask, count)
    return true
end)
assert(worker:await())
local budget, _, failed = execute('while true do end')
assert(not budget and failed?.runtimeError)
local stopped = ls.task.create():executeSync(function () ---@async
    execute('while true do end')
    error('cancelled callback resumed')
end)
assert(not stopped.resolved)
stopped:cancel()
ls.await.sleep(0)
assert(stopped.err == ls.task.CANCELED)
