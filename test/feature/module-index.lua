---@async
---@param filename string
---@param action async fun(uri: Uri, scope: Scope, source: Uri)
local function moduleFrame(filename, action)
    TEST_FRAME('', function (_, uri, scope)
        scope:buildRoots({})
        local root, meta = scope.roots[1], scope.roots[2]
        local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
        local packageUri = meta.uri / 'package.lua'
        local library <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
        assert(scope:awaitSnapshot(packageUri))
        local source = root.uri / filename
        root.uriSet[source] = true
        root.uriSet[uri] = true
        action(uri, scope, source)
        root.uriSet[source] = nil
        root.uriSet[uri] = nil
        scope.vm:publish(source, nil)
        scope.vm:publish(uri, nil)
        scope.vm:publish(packageUri, nil)
    end)
end

moduleFrame('mixed_keys.lua', function (uri, scope, source) ---@async
    local text = [[
local Exports = {
    name = "ready",
    [0] = 8,
    [false] = { x = 7 },
    [1000000000] = "far",
    [1.5] = false,
    [3] = 12,
    items = { "old", 24 },
}
Exports[false].y = 9
Exports[-2] = true
Exports[3] = nil
Exports.items[1] = 14
---@param n number
---@return boolean
function Exports.check(n) end
return Exports
]]
    local code = [[
local api = require 'mixed_keys'
local state = api.name
local zero = api[0]
local first = api[false].x
local nextField = api[false].y
local sparse = api[1000000000]
local fraction = api[1.5]
local negative = api[-2]
local removed = api[3]
local changed = api.items[1]
local second = api.items[2]
local result = api.check('bad')
]]
    local module <close> = ls.file.setServerText(source, text)
    local user <close> = ls.file.setServerText(uri, code)
    assert(scope:awaitSnapshot(source))
    assert(scope:awaitSnapshot(uri))
    local function check(name, kind, key, target) ---@async
        local start = assert(code:find('local ' .. name .. ' =', 1, true)) + 6
        local label = assert(ls.feature.hover(uri, start)).value
        assert(label:find(name .. ': ' .. kind, 1, true), label)
        local pos = assert(code:find(key, start, true))
        local definitions = ls.feature.definition(uri, pos)
        lt.assertEquals(#definitions, 1, name)
        lt.assertEquals(definitions[1].uri, source, name)
        lt.assertEquals(definitions[1].range[1], assert(text:find(target, 1, true)) - 1, name)
    end
    local function checkFields() ---@async
        check('state', "'ready'", 'name', 'name =')
        check('zero', '8', '0]', '0] =')
        check('first', '7', 'false]', 'false] =')
        check('nextField', '9', 'y\n', 'y =')
        check('sparse', "'far'", '1000000000]', '1000000000]')
        check('fraction', 'false', '1.5]', '1.5]')
        check('negative', 'true', '2]', '-2]')
        check('removed', 'nil', '3]', '3] = nil')
        check('changed', '14', '1]', '1] =')
        check('second', '24', '2]', '24')
        check('result', 'boolean', 'check', 'check(n)')
        local labels = {}
        local position = assert(code:find('api.name', 1, true)) + 3
        for _, item in ipairs(ls.feature.completion(uri, position)) do
            labels[item.label] = item.textEdit?.newText or true
        end
        for _, key in ipairs { '0', '-2', '1.5', '1000000000' } do
            lt.assertEquals(labels[key], '[' .. key .. ']', key)
        end
        lt.assertEquals(labels['false'], nil)
        local errors = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code:find('^type%-') then errors[diag.start+1] = diag.code end
        end
        lt.assertEquals(errors, {
            [code:find("'bad'", 1, true)] = 'type-param-mismatch',
        })
    end
    checkFields()
    text = '---@type table\n' .. text
    module:setServerText(text)
    assert(scope:awaitSnapshot(source))
    checkFields()
    text = text:gsub('local Exports', 'Exports')
    module:setServerText(text)
    assert(scope:awaitSnapshot(source))
    checkFields()
end)

moduleFrame('dense_keys.lua', function (uri, scope, source) ---@async
    local text = [[
local mod = { 5, 6 }
mod[1] = 7
return mod
]]
    local code = [[
local api = require 'dense_keys'
local first = api[1]
local second = api[2]
]]
    local module <close> = ls.file.setServerText(source, text)
    local user <close> = ls.file.setServerText(uri, code)
    assert(scope:awaitSnapshot(source))
    assert(scope:awaitSnapshot(uri))
    local function check(name, kind, key, target) ---@async
        local pos = assert(code:find(name, 1, true))
        local label = assert(ls.feature.hover(uri, pos)).value
        assert(label:find(name .. ': ' .. kind, 1, true), label)
        local offset = assert(code:find(key, pos, true))
        local defs = ls.feature.definition(uri, offset)
        lt.assertEquals(#defs, 1, name)
        lt.assertEquals(defs[1].range[1], assert(text:find(target, 1, true)) - 1, name)
    end
    check('first', '7', '1]', '1] =')
    check('second', '6', '2]', '6 }')
    text = '---@class DenseKeys\n---@field [1] string\n' .. text
    module:setServerText(text)
    assert(scope:awaitSnapshot(source))
    check('first', 'string', '1]', '1] string')
    check('second', '6', '2]', '6 }')
end)

moduleFrame('flags.lua', function (uri, scope, source) ---@async
    local text = [[
---@class Flags
Flags = { [false] = { enabled = true } }
Flags[(false)].name = "saved"
return Flags
]]
    local code = [[
local flags = require "flags"
local value = flags[false].name
]]
    local module <close> = ls.file.setServerText(source, text)
    local user <close> = ls.file.setServerText(uri, code)
    assert(scope:awaitSnapshot(source))
    assert(scope:awaitSnapshot(uri))
    local function check(expected, target) ---@async
        local offset = assert(code:find('value', 1, true))
        local label = assert(ls.feature.hover(uri, offset)).value
        if expected then
            assert(label:find('value: ' .. expected, 1, true), label)
        else
            assert(not label:find("'saved'", 1, true), label)
        end
        local key = assert(code:find('name', 1, true))
        local definitions = ls.feature.definition(uri, key)
        lt.assertEquals(#definitions, target and 1 or 0)
        if target then
            lt.assertEquals(definitions[1].range[1], assert(text:find(target, 1, true)) - 1)
        end
    end
    check("'saved'", 'name =')
    local base = text
    text = base:gsub('return Flags', '---@type boolean\nlocal flag\nFlags[flag] = {}\nreturn Flags')
    module:setServerText(text)
    assert(scope:awaitSnapshot(source))
    check()
    text = base:gsub('Flags =', '---@field [false] { name: integer }\nFlags =')
    module:setServerText(text)
    assert(scope:awaitSnapshot(source))
    check('integer', 'name:')
end)

moduleFrame('partial_global.lua', function (uri, scope, source) ---@async
    local text = [[
---@meta
Services = {}
Services.codec = {}
---@param input string
---@return boolean
function Services.codec.check(input) end
---@return table<string>
function Services.codec.list() end
return Services.codec
]]
    local code = [[
local api = require 'partial_global'
local result = api.check(42)
local data = api.list()
]]
    local include <close> = assert(test.checkInclude(text, scope))
    assert(scope:awaitSnapshot(include.uri))
    local module <close> = ls.file.setServerText(source, text)
    local user <close> = ls.file.setServerText(uri, code)
    assert(scope:awaitSnapshot(source))
    assert(scope:awaitSnapshot(uri))
    local pos = assert(code:find('check', 1, true))
    local function check() ---@async
        local label = assert(ls.feature.hover(uri, (assert(code:find('result', 1, true))))).value
        assert(label:find('result: boolean', 1, true), label)
        local definitions = ls.feature.definition(uri, pos)
        lt.assertEquals(#definitions, 1)
        lt.assertEquals(definitions[1].uri, source)
        lt.assertEquals(definitions[1].range[1], assert(text:find('check', 1, true)) - 1)
        local pending = ls.feature.definition(uri, (assert(code:find('list', 1, true))))
        lt.assertEquals(#pending, 1, text)
        lt.assertEquals(pending[1].uri, source)
        lt.assertEquals(pending[1].range[1], assert(text:find('list', 1, true)) - 1)
        local labels = {}
        for _, item in ipairs(ls.feature.completion(uri, pos - 1)) do
            labels[item.label:match('^%w+')] = true
        end
        lt.assertEquals(labels, { check = true, list = true })
        local errors = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code:find('^type%-') then errors[diag.start+1] = diag.code end
        end
        lt.assertEquals(errors, { [code:find('42', 1, true)] = 'type-param-mismatch' })
    end
    check()
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(source)) do
        errors[#errors+1] = { diag.code, diag.start }
    end
    lt.assertEquals(errors, { { 'cats-type-argument-count', assert(text:find('table', 1, true)) - 1 } })
    local original = text
    for _, declaration in ipairs {
        'local Services = {}\nServices.codec = {}',
        'local Services = {}\n---@type table\nServices.codec = {}',
        '---@type table\nServices = {}\nServices.codec = {}',
        'Services = {}\n---@type table\nServices.codec = {}',
        'Services = {}\nServices.codec = {}',
    } do
        text = original:gsub('Services = {}\nServices.codec = {}', declaration)
        text = text:gsub('return Services.codec', 'local api = (Services.codec)\nlocal other = api\nreturn other')
        module:setServerText(text)
        assert(scope:awaitSnapshot(source))
        check()
    end
    text = original:gsub('table<string>', 'string[]')
    module:setServerText(text)
    assert(scope:awaitSnapshot(source))
    check()
    local label = assert(ls.feature.hover(uri, (assert(code:find('data', 1, true))))).value
    assert(label:find('data: string[]', 1, true), label)
end)

moduleFrame('open_children.lua', function (uri, scope, source) ---@async
    local text = [[
local function make()
    local api = {}
    ---@type table
    api.sub = {
        ---@type integer
        count = 1,
    }
    local alias = api.sub
    alias.first = 42
    return api
end
return make
]]
    local code = [[
local make = require 'open_children'
local x = make().sub
local y = make().sub
x.count = 'bad'
x.first = 8
local changed = x.first
local original = y.first
local unknown = y.new
]]
    local module <close> = ls.file.setServerText(source, text)
    local user <close> = ls.file.setServerText(uri, code)
    assert(scope:awaitSnapshot(source))
    assert(scope:awaitSnapshot(uri))
    local function check(name, expected, from, location) ---@async
        local start = assert(code:find(name, 1, true))
        local label = assert(ls.feature.hover(uri, start)).value
        assert(label:find(name .. ': ' .. expected, 1, true), label)
        local definitions = ls.feature.definition(uri, (assert(code:find('first', start, true))))
        lt.assertEquals(#definitions, 1)
        lt.assertEquals(definitions[1].uri, from)
        lt.assertEquals(definitions[1].range[1], location - 1)
    end
    check('changed', '8', uri, code:find('first', 1, true))
    check('original', '42', source, text:find('first', 1, true))
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code:find('^type%-') or diag.code == 'undefined-field' then errors[#errors+1] = diag.code end
    end
    lt.assertEquals(errors, { 'type-assign-mismatch' })
    module:setServerText((text:gsub('42', '64')))
    assert(scope:awaitSnapshot(source))
    check('original', '64', source, text:find('first', 1, true))
end)
