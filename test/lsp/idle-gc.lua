local now, since, loop = 0, 0, 0
local heap, collections = 128, 0
local compacted = 0
local loading = {
    ready = false,
    vm = {
        compactIdle = function ()
            compacted = compacted + 1
        end,
    },
}
local server = { status = 'initialized', scopes = { { ready = true }, loading }, pendingFullGC = true }
local check
local env = setmetatable({
    Class = function () return server end,
    require = function (name)
        assert(name == 'bee.time')
        return { monotonic = function () return now end }
    end,
    ls = {
        task = { idleSince = function () return since end },
        eventLoop = { idleSince = function () return loop end },
        timer = { loop = function (_, callback) check = callback end },
    },
    collectgarbage = function (option)
        if option == 'count' then
            return heap * 1024
        end
        assert(option == 'collect')
        collections = collections + 1
        return 0
    end,
    log = { info = function () end },
}, { __index = _ENV })
assert(loadfile('script/language-server/idle.lua', 't', env))()
server:startIdleGC()

now = 5000
assert(server:getIdleTime() == 0)
check()
loading.ready = true
since = nil
assert(server:getIdleTime() == 0)
check()
since = now
loop = nil
assert(server:getIdleTime() == 0)
loop = 0
now = 9999
assert(server:getIdleTime() == 4.999)
check()
now, loop = 10000, 6000
assert(server:getIdleTime() == 4)
check()
assert(collections == 0 and server.pendingFullGC)
now = 11000
assert(server:getIdleTime() == 5)
check()
assert(collections == 1 and compacted == 1 and not server.pendingFullGC)

-- 同一次空闲不反复触发。堆增长须同时达到绝对和相对门槛。
now, heap = 30000, 512
check()
assert(collections == 1)
since, heap = 20000, 191
check()
assert(collections == 1)
since, heap = 21000, 512
check()
assert(collections == 2)
since, heap = 22000, 639
check()
assert(collections == 2)
since, heap = 23000, 640
check()
assert(collections == 3)
assert(compacted == 3)
server.status = 'shutdown'
server.pendingFullGC = true
since = 24000
check()
assert(collections == 3)
