assert(type(package.preload['luals.native']) == 'function')
local clock = require 'luals.native'
local thread = require 'bee.thread'
local worker = thread.create [[
    assert(type(package.preload['luals.native']) == 'function')
    local clock = require 'luals.native'
    local start = clock.wall()
    assert(math.type(start) == 'integer')
    assert(clock.wall() >= start)
]]
thread.wait(worker)
lt.assertEquals(thread.errlog(), nil)
do
    local count = 200000
    local start = clock.wall()
    local previous, step = start, math.huge
    lt.assertEquals(math.type(previous), 'integer')
    for _ = 1, count do
        local current = clock.wall()
        if current > previous then
            step = math.min(step, current - previous)
        end
        assert(current >= previous)
        previous = current
    end
    local elapsed = clock.wall() - start
    print(test.message('Wall clock: smallest nonzero step {} μs, average including the loop {%.3f} μs') % { step, elapsed / count })
end

local performance = require 'metaprogram.performance'
local function newEntry()
    return {
        block = { start = 3, bodyStart = 9, finish = 50 },
        callback = { count = 0, running = 0, wall = 0, slow = 0, peak = 0 },
    }
end

do
    local entry = newEntry()
    local function empty() end
    local count = 10000
    local start = clock.wall()
    for _ = 1, count do
        local frame = performance.start(entry, 'callback')
        pcall(empty)
        performance.finish(frame)
    end
    local elapsed = clock.wall() - start
    lt.assertEquals(entry.callback.count, count)
    lt.assertEquals(entry.callback.running, entry.callback.wall)
    assert(entry.callback.running >= 0 and entry.callback.running <= elapsed)
    print(test.message('Empty callback: average recorded {%.3f} μs, average including timing and loop {%.3f} μs') % {
        entry.callback.running / count, elapsed / count,
    })
end

local wall = clock.wall
local restore <close> = ls.gc.node(function () clock.wall = wall end)
local now = 0
clock.wall = function () return now end

-- 单独捕获子协程的异常，不改变测试进程的错误处理器。
do
    local scheduler = assert(loadfile('script/tools/await.lua'))()
    scheduler.observeExecution(performance)
    local failure
    scheduler.setErrorHandler(function (err) failure = err end)
    for _, exit in ipairs { 'yield', 'return', 'error' } do
        local entry = newEntry()
        local frame = performance.start(entry, 'callback')
        now = now + 2000
        ---@async
        local child = scheduler.call(function ()
            now = now + 10000
            if exit == 'yield' then coroutine.yield() end
            if exit == 'error' then error('child failed') end
        end)
        now = now + 3000
        performance.finish(frame)
        lt.assertEquals(entry.callback.running, 5000)
        lt.assertEquals(entry.callback.wall, 15000)
        if exit == 'yield' then
            lt.assertEquals(coroutine.status(child), 'suspended')
            coroutine.close(child)
        else
            lt.assertEquals(coroutine.status(child), 'dead')
        end
    end
    assert(failure:find('child failed', 1, true))
end

do
    local outer, inner = newEntry(), newEntry()
    local frame = performance.start(outer, 'callback')
    now = now + 125
    local nested = performance.start(inner, 'callback')
    ls.await.yield(function (resume)
        now = now + 250
        resume()
        now = now + 125
    end)
    ls.await.call(function () now = now + 800000 end)
    now = now + 375
    performance.finish(nested)
    now = now + 125
    performance.finish(frame)
    lt.assertEquals(inner.callback.running, 750)
    lt.assertEquals(inner.callback.wall, 800750)
    lt.assertEquals(outer.callback.running, 1000)
    lt.assertEquals(outer.callback.wall, 801000)
    lt.assertEquals(outer.callback.slow, 0)
end

local entry = newEntry()

---@param phase string
---@param duration integer
local function measure(phase, duration)
    local frame = performance.start(entry, phase)
    now = now + duration
    performance.finish(frame)
end

local function diagnostics()
    local results = {}
    performance.diagnostics(entry, function (diag)
        results[#results+1] = diag
    end)
    return results
end

measure('initialization', 500000)
for _ = 1, 7 do
    measure('callback', 120784)
end
measure('callback', 500000)
lt.assertEquals(entry.callback.running, 1345488)
lt.assertEquals(entry.callback.count, 8)
lt.assertEquals(diagnostics(), {})

measure('initialization', 500001)
for _, cost in ipairs { 600000, 1100000, 600000 } do
    measure('callback', cost)
    lt.assertEquals(#diagnostics(), 2)
end
local results = diagnostics()
lt.assertEquals(results[1].start, 3)
lt.assertEquals(results[1].message, 'Initialization peak CPU time was 500.001 ms. Executions over 500 ms: 1.')
lt.assertEquals(results[2].start, 9)
lt.assertEquals(results[2].message, 'Callback peak CPU time was 1100.000 ms. Executions over 500 ms: 3.')
measure('callback', 0)
lt.assertEquals(diagnostics(), results)

do
    local locale = ls.args.LOCALE
    local restoreLocale <close> = ls.gc.node(function ()
        ls.args.LOCALE = locale
        ls.locale.select()
    end)
    ls.args.LOCALE = 'zh-cn'
    ls.locale.select()
    local translated = diagnostics()
    lt.assertEquals(translated[1].message, '初始化单次 CPU 耗时最高 500.001 ms，超过 500 ms 共 1 次。')
    lt.assertEquals(translated[2].message, '回调单次 CPU 耗时最高 1100.000 ms，超过 500 ms 共 3 次。')
end

do
    local split = newEntry()
    local wake
    local co = ls.await.call(function ()
        local frame = performance.start(split, 'callback')
        for _ = 1, 3 do
            now = now + 166667
            ls.await.yield(function (resume) wake = resume end)
        end
        performance.finish(frame)
    end)
    for _ = 1, 3 do
        now = now + 100000
        wake()
    end
    lt.assertEquals(coroutine.status(co), 'dead')
    lt.assertEquals(split.callback, { count = 1, running = 500001, wall = 800001, slow = 1, peak = 500001 })
    lt.assertEquals(entry.callback.slow, 3)
end
