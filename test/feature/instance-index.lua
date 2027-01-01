local declarations = [[
---@class Entry
---@field name string
local Entry = {}
---@param n integer
function Entry:<!show!>(n) end
---@class Registry
local Registry = {}
function Registry:init(register)
    self.clients = {}
    register(function()
        ---@type integer
        local k
        ---@type Entry
        local item
        self.clients[k] = item
    end)
end
---@param key integer
function Registry:remove(key)
    self.clients[key] = nil
end
]]

local helpers = [[
---@generic K, V
---@param map table<K, V>
---@return K, V
local function unpackMap(map) end

---@generic T: table
---@param map T
---@return fun<K,V>(map: table<K,V>, key?: K): (K, V - nil)
---@return T
---@return nil
local function each(map) end
]]

TEST_FRAME([[
---@type Registry
local registry
---@type number | 0
local key
local map = registry.entries
---@type number
local id
local <?byId?> = map[id]
local <?byZero?> = map[0]
local <?row?> = map[key]
local name = row.name
]], function (marks, uri, scope)
    local source = scope.uri / 'registry-dict.lua'
    local parse = require 'parser'.parse
    local code = [[
---@class Registry
local Registry = {}
function Registry:init()
    self.entries = {}
end
---@param key number | 0
function Registry:add(key)
    ---@type { [string]: any }
    local value = { name = '' }
    self.entries[key] = value
end
]]
    scope.vm:publish(source, parse(code))
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'type-need-check-nil', diag.code)
    end
    for i, name in ipairs { 'byId', 'byZero', 'row' } do
        local h = assert(ls.feature.hover(uri, marks['?'][i][1]))
        lt.assertEquals(h.items[1].label, 'local ' .. name .. ': ({ [string]: any }?)~')
    end
    scope.vm:publish(source, parse((code:gsub('self.entries%[key%] = value', 'self.entries[key] = unknown()'))))
    local h = assert(ls.feature.hover(uri, marks['?'][3][1]))
    lt.assertEquals(h.items[1].label, 'local row: any | nil')
    for _, registration in ipairs { code, (code:gsub('self.entries%[key%] = value', '')) } do
        scope.vm:publish(source, parse(registration))
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            assert(diag.code ~= 'type-need-check-nil', diag.message)
        end
    end
    scope.vm:publish(source, nil)
end)

local registry = declarations .. helpers
local exported, sourceMarks = test.catch(declarations, '!?')
TEST_FRAME(helpers .. [[
---@type Registry
local registry
---@type integer
local key
local <?map?> = registry.<?clients?>
local <?alias?> = map
local <?one?> = registry.clients[key]
local <?two?> = alias[key]
local <?k?>, <?v?> = unpackMap(alias)
for <?id?>, <?item?> in each(registry.clients) do
    item:<?show?>(false)
end
local <?first?> = alias[1]
local <?wrong?> = alias['other']
alias[key] = true
local <?after?> = alias[key]
]], function (marks, uri, scope)
    local source = scope.uri / 'registry-source.lua'
    local parse = require 'parser'.parse
    scope.vm:publish(source, parse(exported))
    local function expect(index, expected) ---@async
        local h = assert(ls.feature.hover(uri, marks['?'][index][1]))
        lt.assertEquals(h.items[1].label, expected, index)
    end
    expect(4, 'local one: (Entry?)~')
    expect(5, 'local two: (Entry?)~')
    expect(1, 'local map: { [integer]: Entry }~')
    expect(2, '(field) registry.clients: { [integer]: Entry }~')
    expect(3, 'local alias: { [integer]: Entry }~')
    expect(6, 'local k: integer~')
    expect(7, 'local v: Entry~')
    expect(8, 'local id: integer~')
    expect(9, 'local item: Entry~')
    expect(11, 'local first: (Entry?)~')
    expect(12, 'local wrong: any')
    expect(13, 'local after: true')
    local document = assert(scope:getDocument(uri))
    local field = assert(document:findSnapshotNode(marks['?'][2][1] + 1, 'field'))
    local original, ready = scope.vm:evaluate(uri, field)
    assert(ready and type(original) == 'table', 'registry field')
    local info = scope.vm.tableSources[original]
    lt.assertEquals(info?.uri, source, ls.vm.viewValue(original))
    assert(info and info.exposedField, 'exposed field')
    local locations = ls.feature.definition(uri, marks['?'][10][1])
    lt.assertEquals(#locations, 1)
    lt.assertEquals(locations[1].uri, source)
    lt.assertEquals(locations[1].range, sourceMarks['!'][1])
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(not diag.code:match('^type%-'), diag.code)
    end
    scope.vm:publish(source, parse((exported:gsub('self.clients%[k%] = item', 'self.clients[k] = nil'))))
    expect(1, 'local map: {}')
    expect(4, 'local one: any')
    scope.vm:publish(source, parse(exported))
    expect(4, 'local one: (Entry?)~')
    scope.vm:publish(source, nil)
end)

TEST_FRAME(helpers .. [[
---@type Registry
local registry
---@type integer
local id
local <?row?> = registry.entries[id]
if row then
    local <?n?> = row.<?count?>
end
local map = registry.entries
local <?k?>, value = unpackMap(map)
local <?size?> = value.count
for <?i?>, item in each(map) do
    local <?total?> = item.<?count?>
end
]], function (marks, uri, scope)
    local source = scope.uri / 'registry-records.lua'
    local code, at = test.catch([[
---@class Registry
local Registry = {}
function Registry:init()
    self.entries = {}
end
---@param key integer
function Registry:add(key)
    local values = { 1, 2 }
    self.entries[key] = { <!count!> = 2, values = values, other = missing().field }
end
]], '!?')
    local parse = require 'parser'.parse
    scope.vm:publish(source, parse(code))
    local row = assert(ls.feature.hover(uri, marks['?'][1][1])).items[1].label
    assert(row:find('count', 1, true) and row:find('~', 1, true), row)
    local function checkDefinition(shift) ---@async
        local locations = ls.feature.definition(uri, marks['?'][3][1])
        lt.assertEquals(#locations, 1)
        lt.assertEquals(locations[1].uri, source)
        lt.assertEquals(locations[1].range, { at['!'][1][1] + shift, at['!'][1][2] + shift })
    end
    checkDefinition(0)
    for i, name in ipairs { 'k', 'size', 'i', 'total' } do
        local h = assert(ls.feature.hover(uri, marks['?'][3 + i][1]))
        local expected = i % 2 == 1 and 'integer~' or '2~'
        lt.assertEquals(h.items[1].label, 'local ' .. name .. ': ' .. expected)
    end
    local fields = ls.feature.definition(uri, marks['?'][8][1])
    lt.assertEquals(#fields, 1)
    lt.assertEquals(fields[1].range, at['!'][1])
    scope.vm:publish(source, parse('\n' .. code))
    checkDefinition(1)
    scope.vm:publish(source, nil)
end)

TEST_FRAME(helpers .. [[
---@type Registry
local registry
---@type integer
local id
local map = registry.entries
local <?row?> = map[id]
local <?size?> = row.<?count?>
local <?score?> = row.<?rank?>
local unknown = row.detail
for index, item in each(map) do
    local <?number?> = item.<?rank?>
end
]], function (marks, uri, scope)
    local source = scope.uri / 'registered-local.lua'
    local code, points = test.catch([[
---@class Registry
local Registry = {}
function Registry:init()
    self.entries = {}
end
---@param key integer
function Registry:add(key)
    local record = { <!count!> = 2, detail = missing() }
    local copy
    copy = record
    copy.<!rank!> = 8
    local entries = self.entries
    entries[key] = record
end
]], '!?')
    local parse = require 'parser'.parse
    scope.vm:publish(source, parse(code))
    local function label(i) ---@async
        return assert(ls.feature.hover(uri, marks['?'][i][1])).items[1].label
    end
    local function expect(index, target) ---@async
        local locations = ls.feature.definition(uri, marks['?'][index][1])
        lt.assertEquals(#locations, 1)
        lt.assertEquals(locations[1].uri, source)
        lt.assertEquals(locations[1].range, points['!'][target])
    end
    lt.assertEquals(label(2), 'local size: 2~')
    lt.assertEquals(label(4), 'local score: 8~')
    lt.assertEquals(label(6), 'local number: 8~')
    expect(3, 1)
    expect(5, 2)
    expect(7, 2)
    local names = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][3][1])) do
        if item.kind ~= ls.spec.CompletionItemKind.Text then names[item.label] = true end
    end
    assert(names.count and names.rank, 'missing registered fields')
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(not diag.code:find('^type%-'), diag.code)
    end
    scope.vm:publish(source, parse((code:gsub('rank = 8', 'rank = 9'))))
    lt.assertEquals(label(6), 'local number: 9~')
    lt.assertEquals(label(4), 'local score: 9~')
    scope.vm:publish(source, parse((code:gsub('entries%[key%] = record', 'entries[key] = nil'))))
    lt.assertEquals(label(1), 'local row: any')
    lt.assertEquals(#ls.feature.definition(uri, marks['?'][5][1]), 0)
    scope.vm:publish(source, parse(code))
    expect(5, 2)
    scope.vm:publish(source, nil)
end)

---@async
local function check(source, labels)
    TEST_FRAME(source, function (marks, uri)
        lt.assertEquals(#marks['?'], #labels)
        for i, range in ipairs(marks['?']) do
            local h = assert(ls.feature.hover(uri, range[1]))
            lt.assertEquals(h.items[1].label, labels[i], i)
        end
    end)
end

do
    local writes = {}
    for i = 1, 160 do
        writes[i] = 'other[{}] = true' % { i }
    end
    local noise = table.concat(writes, '\n') .. '\n'
    TEST_FRAME(helpers .. 'local other = {}\n' .. noise .. [[
---@type Registry
local registry
local <?clients?> = registry.clients
for <?id?>, <?client?> in each(clients) do
    client:<?show?>(1)
end
local alias = clients
alias[1] = 'override'
for _, <?changed?> in each(clients) do end
]], function (marks, uri, scope)
        local source = scope.uri / 'crowded-registry.lua'
        scope.vm:publish(source, require 'parser'.parse(exported))
        local function expect(index, expected) ---@async
            local h = assert(ls.feature.hover(uri, marks['?'][index][1]))
            lt.assertEquals(h.items[1].label, expected, index)
        end
        expect(1, 'local clients: { [integer]: Entry }~')
        expect(2, 'local id: integer~')
        expect(3, 'local client: Entry~')
        expect(5, 'local changed: string')
        local locations = ls.feature.definition(uri, marks['?'][4][1])
        lt.assertEquals(#locations, 1)
        lt.assertEquals(locations[1].uri, source)
        lt.assertEquals(locations[1].range, sourceMarks['!'][1])
        scope.vm:publish(source, require 'parser'.parse((exported:gsub('self.clients%[k%] = item', 'self.clients[k] = nil'))))
        expect(1, 'local clients: {}')
        expect(5, 'local changed: string')
        scope.vm:publish(source, nil)
    end)

    check(helpers .. 'local other = {}\n' .. noise .. [[
local mine = {}
mine[1] = false
for _, <?before?> in each(mine) do end
mine[1] = 'new'
for _, <?after?> in each(mine) do end
]], { 'local before: boolean', 'local after: string' })

    check(registry .. [[
function Registry:visit(ready)
    local map = self.clients
    local other = {}
]] .. noise .. [[
    if ready then map[1] = false end
    for _, <?value?> in each(map) do end
end
]], { 'local value: unknown' })

    check(registry .. 'local function fill(other)\n' .. noise .. [[
end
function Registry:visit()
    for _, <?item?> in each(self.clients) do end
end
]], { 'local item: Entry~' })

    check(registry .. [[
function Registry:visit()
    local other = self.clients
]] .. noise .. [[
    for _, <?item?> in each(other) do end
end
]], { 'local item: unknown' })
end

for _, body in ipairs {
    'self.clients[k] = item; self.clients = {}',
    'local old = self.clients; old[k] = item; self.clients = {}',
    'local old = self.clients; self.clients = {}; old[k] = item',
} do
    check(helpers .. [[
---@class Entry
local Entry = {}
---@class Registry
local Registry = {}
---@param k integer
---@param item Entry
function Registry:reset(k, item)
    ]] .. body .. [[

end
function Registry:visit(key)
    local <?clients?> = self.clients
    local <?found?> = clients[key]
    for _, <?value?> in each(clients) do end
end
]], {
        'local clients: {}',
        'local found: any',
        'local value: unknown',
    })
end

check(helpers .. [[
---@class Registry
local Registry = {}
---@param k integer
function Registry:add(k)
    local entries = self.clients
    entries[k] = 7
end
---@param k integer
function Registry:reset(k)
    self.clients[k] = false
    self.clients = {}
end
function Registry:visit()
    for _, <?value?> in each(self.clients) do end
end
]], { 'local value: 7~' })

local field = '(field) self.clients: { [integer]: Entry }~'
check(registry:gsub('self.clients', 'self.<?clients?>') .. [[
function Registry:visit(key)
    local <?clients?> = self.<?clients?>
    local <?alias?> = <?clients?>
    local <?lookup?> = alias[key]
    local <?k?>, <?v?> = unpackMap(alias)
    for <?id?>, <?item?> in each(alias) do end
    for <?id2?>, <?item2?> in each(self.clients) do end
end
]], {
    field, field, field,
    'local clients: { [integer]: Entry }~', field,
    'local alias: { [integer]: Entry }~', 'local clients: { [integer]: Entry }~',
    'local lookup: (Entry?)~',
    'local k: integer~', 'local v: Entry~',
    'local id: integer~', 'local item: Entry~',
    'local id2: integer~', 'local item2: Entry~',
})

TEST_FRAME(registry .. [[
function Registry:visit()
    for _, item in each(self.clients) do
        item:<?show?>(false)
    end
    local map = self.clients
    map[1] = 'override'
    local <?known?> = map[1]
    for _, <?value?> in each(map) do end
end
]], function (marks, uri)
    local locations = ls.feature.definition(uri, marks['?'][1][1])
    lt.assertEquals(#locations, 1)
    lt.assertEquals(locations[1].range, marks['!'][1])
    lt.assertEquals(assert(ls.feature.hover(uri, marks['?'][2][1])).items[1].label, "local known: 'override'")
    lt.assertEquals(assert(ls.feature.hover(uri, marks['?'][3][1])).items[1].label, 'local value: string')
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(not diag.code:match('^type%-'), diag.code)
    end
end)

check(registry:gsub('class Registry', 'class Registry\n---@field clients table<string, integer>') .. [[
function Registry:visit()
    local <?clients?> = self.clients
    for <?id?>, <?value?> in each(clients) do end
end
]], { 'local clients: { [string]: integer }', 'local id: string', 'local value: integer' })

check(registry .. [[
function Registry:reset()
    self.clients = {}
end
function Registry:visit()
    local <?clients?> = self.clients
end
]], { 'local clients: {}' })

check(registry:gsub('type integer', 'type any') .. [[
function Registry:visit()
    local <?clients?> = self.clients
end
]], { 'local clients: {}' })

check(registry .. [[
function Registry:visit(key)
    local map = self.clients
    map[key] = true
    local <?direct?> = map[key]
    local _, <?value?> = unpackMap(map)
end
]], { 'local direct: true', 'local value: any' })

check(registry:gsub('type Entry', 'type Entry?') .. [[
function Registry:visit()
    local <?clients?> = self.clients
    local <?id?>, <?item?> = unpackMap(clients)
end
]], { 'local clients: { [integer]: Entry }~', 'local id: integer~', 'local item: Entry~' })

check(registry .. [[
---@param key integer
function Registry:mark(key)
    self.clients[key] = false
end
function Registry:visit()
    local <?clients?> = self.clients
end
]], { 'local clients: { [integer]: Entry | false }~' })

check(registry:gsub('self.clients%[k%] = item', [[
        local _, <?before?> = unpackMap(self.clients)
        self.clients[k] = item
]]), { 'local before: any' })

check(registry:gsub('self.clients%[k%] = item', 'self.clients[k] = self.clients[k]') .. [[
function Registry:visit()
    local <?clients?> = self.clients
end
]], { 'local clients: {}' })
