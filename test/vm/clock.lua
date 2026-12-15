local clock = require 'luals.native'
local thread = require 'bee.thread'
local worker = thread.create [[
    local clock = require 'luals.native'
    assert(math.type(clock.cpu()) == 'integer')
    assert(math.type(clock.wall()) == 'integer')
]]
thread.wait(worker)
lt.assertEquals(thread.errlog(), nil)
for _, name in ipairs { 'cpu', 'wall' } do
    local read = clock[name]
    local count = 200000
    local start = clock.wall()
    local previous, step = read(), math.huge
    lt.assertEquals(math.type(previous), 'integer')
    for _ = 1, count do
        local current = read()
        if current > previous then
            step = math.min(step, current - previous)
        end
        assert(current >= previous)
        previous = current
    end
    local elapsed = clock.wall() - start
    print('{} 时钟最小非零步长 {} μs，含循环平均 {%.3f} μs' % { name, step, elapsed / count })
end

local performance = require 'metaprogram.performance'
local function counters()
    return { count = 0, cpu = 0, wall = 0, slow = 0, peak = 0 }
end
local entry = {
    block = { start = 3, bodyStart = 9, finish = 50 },
    callback = counters(),
}
local function busy(duration)
    local deadline = clock.cpu() + duration
    while clock.cpu() < deadline do end
end

local co = coroutine.running()
local waiting = performance.start(entry, 'callback')
performance.pause(co)
busy(63000)
performance.resume(co)
performance.finish(waiting)
lt.assertEquals(entry.callback.slow, 0)
assert(entry.callback.wall > 45000)
for _, cost in ipairs { 60000, 110000, 60000, 0 } do
    local frame = performance.start(entry, 'callback')
    busy(cost)
    performance.finish(frame)
end
local initial = performance.start(entry, 'initialization')
busy(60000)
performance.finish(initial)
lt.assertEquals(entry.callback.slow, 3)
lt.assertEquals(entry.callback.count, 5)
assert(entry.callback.peak >= 110000)
local diagnostics = {}
performance.diagnostics(entry, function (diag)
    diagnostics[#diagnostics+1] = diag
end)
lt.assertEquals(#diagnostics, 2)
lt.assertEquals(diagnostics[1].start, 3)
lt.assertEquals(diagnostics[2].start, 9)
assert(diagnostics[2].message:find('共 3 次', 1, true))

local split = { block = entry.block, callback = counters() }
local frame = performance.start(split, 'callback')
for _ = 1, 3 do
    busy(20000)
    performance.pause(co)
    performance.resume(co)
end
performance.finish(frame)
lt.assertEquals(split.callback.slow, 1)
lt.assertEquals(split.callback.count, 1)
lt.assertEquals(entry.callback.slow, 3)
