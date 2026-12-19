local native = require 'bee.channel'
local channels = require 'tools.channel'

do
    local name = 'test-channel-retained'
    local existing = assert(channels.create(name))
    existing:push('first')
    local duplicate, err = channels.create(name)
    assert(not duplicate and err and err:find("Duplicate channel", 1, true))
    local found, value = assert(native.query(name)):pop()
    assert(found and value == 'first')
    native.destroy(name)
end

do
    local name = 'test-channel-pair'
    local original = assert(channels.create(name .. '-response'))
    original:push(42)
    local request, response, err = channels.openWorker(name)
    assert(not request and not response and err)
    assert(not native.query(name .. '-request'))
    local found, value = assert(native.query(name .. '-response')):pop()
    assert(found and value == 42)
    native.destroy(name .. '-response')
end

-- 模拟底层抛错后的 pcall 结果，无需令操作系统耗尽资源。
local function simulate(failures, exists, cause)
    local calls, queries, sleeps = 0, 0, 0
    local token = {}
    local mock = {
        create = native.create,
        query = function (name)
            assert(name == 'trial')
            queries = queries + 1
            if exists then return token end
        end,
    }
    local env = setmetatable({
        require = function (name)
            if name == 'bee.channel' then return mock end
            assert(name == 'bee.thread')
            return {
                sleep = function (ms)
                    assert(ms == 1)
                    sleeps = sleeps + 1
                end,
            }
        end,
        pcall = function (create, name)
            assert(create == native.create and name == 'trial')
            calls = calls + 1
            if calls <= failures then
                return false, cause or "source.lua:1: Duplicate channel 'trial'"
            end
            return true, token
        end,
    }, { __index = _ENV })
    local api = assert(loadfile('script/tools/channel.lua', 't', env))()
    local result, err = api.create('trial')
    return { result == token, calls, queries, sleeps, err }
end

lt.assertEquals(simulate(0), { true, 1, 0, 0 })
lt.assertEquals(simulate(1), { true, 2, 1, 1 })
lt.assertEquals(simulate(2), { true, 3, 2, 2 })
lt.assertEquals(simulate(3), {
    false, 3, 3, 2, "Cannot create notification event for channel 'trial' after 3 attempts",
})
lt.assertEquals(simulate(1, true), { false, 1, 1, 0, "source.lua:1: Duplicate channel 'trial'" })
lt.assertEquals(simulate(1, false, 'other failure'), { false, 1, 0, 0, 'other failure' })
lt.assertEquals(simulate(1, false, "Duplicate channel 'other'"), { false, 1, 0, 0, "Duplicate channel 'other'" })
