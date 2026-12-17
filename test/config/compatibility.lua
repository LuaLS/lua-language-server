require 'config'

local compatibility = require 'config.compatibility'
local template = require 'config.template'
local root = test.rootUri
local child = root / 'child'
local file = child / 'main.lua'
local rc = root / '.luarc.json'
local current = 'Lua.diagnostics.workspaceDelay'
local first = 'Lua.fixture.first'
local second = 'Lua.fixture.second'

do
    local config = ls.config.create(root)
    local keys = compatibility.keys
    keys[first] = second
    keys[second] = current
    local cleanup <close> = function ()
        keys[first] = nil
        keys[second] = nil
    end
    assert(template[first] == template[current])
    assert(rawget(template, first) == nil)
    assert(template['Lua.type.inferParamType'].deprecated)

    config:applyClientConfig { fixture = { first = 3.5 } }
    assert(config:get(file, current) == 3)
    config:applyClientConfig { [current] = 4, [second] = 5, [first] = 6 }
    assert(config:get(file, first) == 4)
    config:setClient(first, 7)
    assert(config:get(file, current) == 7)

    local override = ls.env.ROOT_URI / 'tmp' / ('config-{}-{}.json' % { os.time(), math.random(10000, 99999) })
    assert(ls.fs.write(override, '{"fixture.first":8}'))
    local remove <close> = function ()
        ls.fs.remove(override)
    end
    config:loadOverride(override)
    assert(config:get(file, current) == 8)
    assert(ls.fs.write(override, '{"fixture.first":9,"diagnostics.workspaceDelay":10}'))
    config:loadOverride(override)
    assert(config:get(file, current) == 10)

    assert(config:applyRC(rc, { [current] = 11, [first] = 12, ['[child]'] = { [second] = 13 } }))
    assert(config:get(root, current) == 11)
    assert(config:get(file, current) == 13)
    assert(config:applyRC(rc, { [first] = 14 }))
    assert(config:get(file, current) == 14)
    config:set(child, 'fixture.first', 15)
    assert(config:getRaw(child, second) == 15)
    assert(config:get(file, current) == 15)
    config:set(child, current, nil)
    assert(config:get(file, current) == 14)
    assert(config:removeRC(rc))
    assert(config:get(file, current) == 10)
end

do
    local config = ls.config.create(root)
    local severity = 'Lua.diagnostics.severity'
    local status = 'Lua.diagnostics.neededFileStatus'
    local disable = 'Lua.diagnostics.disable'
    local old = 'no-unknown'
    local id = 'cannot-infer-type'
    config:applyClientConfig {
        [severity] = { [id] = 'Error', [old] = 'Hint' },
        [status] = { [id] = 'Any' },
        [disable] = { id, old, 'code-after-break' },
    }
    assert(config:get(file, severity)[id] == 'Error')
    lt.assertEquals(config:get(file, disable), { id, 'unreachable-code' })
    config:applyRC(rc, {
        [severity] = { [old] = 'Information!' },
        [status] = { [old] = 'None!' },
        [disable] = { '- no-unknown', '- unreachable-code' },
    })
    assert(config:get(file, severity)[id] == 'Information!')
    assert(config:get(file, status)[id] == 'None!')
    lt.assertEquals(config:get(file, disable), {})
    config:applyRC(child / '.luarc.json', {
        [severity] = { [id] = ls.json.null, [old] = 'Error' },
        [status] = { [old] = ls.json.null },
        [disable] = { '+ no-unknown', 'cannot-infer-type' },
    })
    lt.assertEquals(config:get(file, severity), {})
    lt.assertEquals(config:get(file, status), {})
    lt.assertEquals(config:get(file, disable), { id })
    assert(config:get(root, severity)[id] == 'Information!')
end
