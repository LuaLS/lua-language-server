---@async
local function check(text, expected, settings)
    local config = settings or {}
    config['Lua.diagnostics.neededFileStatus'] = config['Lua.diagnostics.neededFileStatus'] or {
        ['type-assign-mismatch'] = 'Any',
        ['type-param-mismatch'] = 'Any',
        ['type-return-mismatch'] = 'Any',
    }
    TEST_FRAME(text, function (_, uri, scope)
        local found = {}
        local source = assert(scope:getDocument(uri)).text
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if config['Lua.diagnostics.neededFileStatus'][d.code] then
                found[#found+1] = d.code .. '/' .. source:sub(d.start+1, d.finish)
            end
        end
        table.sort(found)
        table.sort(expected)
        lt.assertEquals(found, expected)
    end, config)
end

check([[
---@type { timeout?: integer, [any]: never }
local opts = {}
opts.timeout = 3
opts.timout = 4
opts['other'] = true
opts.timeout = 'bad'
opts.timout = nil
local open = {}
open.extra = true
]], { 'type-assign-mismatch/timout', "type-assign-mismatch/'other'", "type-assign-mismatch/'bad'" })

check([[
---@alias Options { timeout?: integer, [any]: never }
---@param opts Options
local function use(opts) end
local wrong = { timeout = 5, debug = true }
---@type Options
local a = wrong
---@type Options
local b = { timeout = 4 }
use(wrong)
use({ timeout = 5, debug = true })
---@return Options
local function get() return wrong end
---@param opts { timeout: integer }
---@return Options
local function pass(opts)
    use(opts)
    return opts
end
]], {
    'type-assign-mismatch/wrong', 'type-param-mismatch/wrong',
    'type-param-mismatch/{ timeout = 5, debug = true }', 'type-return-mismatch/wrong',
})

for _, field in ipairs { 'f?: integer', 'f: integer?', 'f: integer | nil' } do
    check('---@alias Options { name: string, ' .. field .. ' }\n' .. [[
---@param options Options
local function use(options) end
local missing = { name = 'ok' }
local cleared = { name = 'ok', f = nil }
local wrong = { name = 'ok', f = 'x' }
---@type Options
local a = missing
---@type Options
local b = { name = 'ok', f = nil }
---@type Options
local c = wrong
use({ name = 'ok' })
use({ name = 'ok', f = 3 })
use(missing)
use(cleared)
use(wrong)
use({ f = 2 })
---@return Options
local function get() return missing end
---@return Options
local function bad() return wrong end
]], { 'type-assign-mismatch/wrong', 'type-param-mismatch/wrong', 'type-param-mismatch/{ f = 2 }', 'type-return-mismatch/wrong' })
end

check([[
---@class Dialog
local Dialog = {}
function Dialog:RequestRemove() end
---@alias Removable { RequestRemove: fun() }
---@param item Removable
local function remove(item) end
---@param item Dialog
---@return Removable
local function open(item)
    remove(item)
    ---@type Removable
    local result = item
    return item
end
]], {})


check([[
---@class Storage
---@field entries integer[]
---@field names table<string, integer>
---@field config { id: integer }
---@param storage Storage
---@param list integer[]
---@param names table<string, integer>
---@param record { id: integer, label?: string }
---@param i integer
---@param k string
---@param unknown any
local function edit(storage, list, names, record, i, k, unknown)
    list[1] = 'fixed'
    list[i] = 'dynamic'
    names.id = 'named'
    names[k] = 'keyed'
    record.id = 'record'
    record.label = true
    storage.entries[2] = 'array'
    storage.names[k] = 'map'
    storage.config.id = 'config'
    list[unknown] = 'uncertain'
    record[k] = 'uncertain'
    names[unknown] = 'uncertain'
    record.id = 3
    list[i] = 5
    names[k] = 9
end
]], {
    "type-assign-mismatch/'fixed'", "type-assign-mismatch/'dynamic'", "type-assign-mismatch/'named'",
    "type-assign-mismatch/'keyed'", "type-assign-mismatch/'record'", 'type-assign-mismatch/true',
    "type-assign-mismatch/'array'", "type-assign-mismatch/'map'", "type-assign-mismatch/'config'",
})

check([[
---@type { id?: integer }
Record = {}
Record.id = 1
Record.id = 'record'
Record = {}
Record.id = 'free'
---@type table<string, integer>
Map = {}
Map.key = 1
Map.other = 'map'
---@type integer[]
List = {}
List[1] = 1
List[2] = 'list'
---@type { id?: integer, [any]: never }
Closed = {}
Closed.id = 1
Closed.extra = true
]], {
    "type-assign-mismatch/'record'", "type-assign-mismatch/'map'",
    "type-assign-mismatch/'list'", 'type-assign-mismatch/extra',
})

local extensions = [[
---@type table
Direct = {}
function Direct:first() end
function Direct:second() end
Direct.value = 1
---@type table
Fallback = Fallback or {}
function Fallback:first() end
function Fallback:second() end
Fallback.value = 1
]]
for _, prefix in ipairs { '---@meta\n', '' } do
    check(prefix .. extensions, {}, {
        ['Lua.diagnostics.neededFileStatus'] = { ['type-inject-field'] = 'Any' },
    })
end

check([[
Catalog = {}
---@type { id?: integer }
Catalog.Tools = {}
Catalog.Tools.id = function () end
]], { 'type-assign-mismatch/function () end' })

check([[
Catalog = {}
---@type { id?: integer }
Catalog.Tools = {}
Catalog.Tools.id = 1
Catalog.Tools.id = 2
Catalog.Tools.id = nil
Catalog.Tools['id'] = 'bad'
Catalog.Tools.extra = 1
Catalog.Tools.extra = 'ok'
Catalog.Tools = {}
Catalog.Tools.id = 'ok'
]], { "type-assign-mismatch/'bad'" })

check([[
Catalog = {}
---@type integer[]
Catalog.List = {}
Catalog.List[1] = 1
Catalog.List[1] = nil
Catalog.List[2] = 'array'
---@type table<string, integer>
Catalog.Map = {}
Catalog.Map.key = 1
Catalog.Map.other = 'map'
]], { "type-assign-mismatch/'array'", "type-assign-mismatch/'map'" })

check([[
---@class ScoreBase
---@field score integer
---@field optional? integer
---@field nullable integer?
---@class Scores: ScoreBase
---@field [string] integer
---@param player Scores
---@param record { score: integer, optional?: integer, nullable: integer?, [string]: integer }
---@param key string
---@param list integer[]
---@param map table<string, integer>
local function clear(player, record, key, list, map)
    local empty = nil
    player.score = nil
    player['score'] = empty
    player.optional = nil
    player.nullable = nil
    player.other = nil
    player[key] = nil
    record.score = nil
    record['score'] = empty
    record.optional = nil
    record.nullable = nil
    record.other = nil
    record[key] = nil
    list[1] = nil
    map.name = nil
end
---@type ScoreBase
local placeholder = nil
---@type integer
placeholder.score = nil
---@type ScoreBase
local initial = { score = nil }
---@type integer
local n = 1
n = nil
local flexible = { score = 1 }
flexible.score = nil
]], {
    'type-assign-mismatch/nil', 'type-assign-mismatch/empty',
    'type-assign-mismatch/nil', 'type-assign-mismatch/empty',
})

check([[
---@type integer[]
local list = { 1, 2, 3 }
list[1] = nil
list[2] = nil
list[3] = nil
list[2] = 'bad'
---@type table<integer, integer>
local dict = {}
dict[1] = nil
dict[3] = true
---@type { name: integer }
local record = { name = 1 }
record.name = false
---@param items integer[]
---@param values integer?[]
---@param map { [string]: integer }
---@param key string
---@param i integer
local function clear(items, values, map, key, i)
    items[2] = nil
    items[#items] = nil
    items[i] = nil
    values[i] = nil
    values[i] = false
    for j = #items, 1, -1 do
        items[j] = nil
    end
    map[key] = nil
    map[key] = 'bad'
end
local flexible = { name = 1, 33 }
flexible.name = false
flexible[1] = 'ok'
]], {
    "type-assign-mismatch/'bad'", 'type-assign-mismatch/true', 'type-assign-mismatch/false',
    'type-assign-mismatch/false', "type-assign-mismatch/'bad'",
})


check([[
---@param list integer[]
---@param names table<string, integer>
---@param value integer?
---@param bad string?
local function update(list, names, value, bad)
    list[1] = value
    names.good = value
    list[2] = bad
    names.wrong = bad
end
]], { 'type-assign-mismatch/bad', 'type-assign-mismatch/bad' })


check([[
---@param rows { [string]: integer }[]
local function update(rows) end
---@type { [string]: string }[]
local rows
update(rows)
---@type table<string, integer>[]
local compatible
update(compatible)
---@type table<string, any>[]
local dynamic
update(dynamic)
---@type table<string, number>[]
local numbers = compatible
---@type table<string, integer>[]
local assigned = rows
---@return { [string]: integer }[]
local function get() return rows end
]], { 'type-param-mismatch/rows', 'type-assign-mismatch/rows', 'type-return-mismatch/rows' })

check([[
---@alias Key string
---@alias Values<T> table<Key, T>
---@param dict table<string, integer>
local function take(dict) end
---@type Values<string>
local wrong
take(wrong)
---@type Values<integer>
local same
take(same)
---@param groups table<integer, Values<integer>[]>
local function grouped(groups) end
---@type table<integer, Values<string>[]>
local nested
grouped(nested)
]], { 'type-param-mismatch/wrong', 'type-param-mismatch/nested' })

check([[
---@param rows { [string | integer]: number }[]
local function read(rows) end
---@type { [integer | string]: boolean }[]
local reversed
read(reversed)
---@type { [integer | string]: integer }[]
local narrower
read(narrower)
---@param item { tag: string, [integer]: number }
local function tagged(item) end
---@type { tag: string, [integer]: boolean }
local badIndex
tagged(badIndex)
---@type { tag: boolean, [integer]: number }
local badField
tagged(badField)
---@type { tag: string, [integer]: integer }
local good
tagged(good)
]], { 'type-param-mismatch/reversed', 'type-param-mismatch/badIndex', 'type-param-mismatch/badField' })

local number = [[
---@param i integer
local function take(i) return i end
---@param n number
local function f(n) return take(n) end
]]
check(number, {}, { ['Lua.type.castNumberToInteger'] = true })
check(number, { 'type-param-mismatch/n' }, { ['Lua.type.castNumberToInteger'] = false })

local union = [[
---@param n integer
local function take(n) end
---@param maybe integer?
---@param mixed integer|string
local function use(maybe, mixed)
    take(maybe)
    take(mixed)
end
]]
check(union, { 'type-param-mismatch/maybe', 'type-param-mismatch/mixed' })
check(union, { 'type-param-mismatch/mixed' }, { ['Lua.type.weakNilCheck'] = true })
check(union, {}, { ['Lua.type.weakUnionCheck'] = true })

TEST_FRAME(number, function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local n = assert(text:find('return take(n)', 1, true)) + 11
    local first = assert(ls.feature.hover(uri, n)).value
    assert(first:find('number', 1, true))
    for _, allow in ipairs { true, false, true } do
        scope.config:set(scope.uri, 'Lua.type.castNumberToInteger', allow)
        local mismatch = false
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code == 'type-param-mismatch' then mismatch = true end
        end
        lt.assertEquals(mismatch, not allow)
        lt.assertEquals(assert(ls.feature.hover(uri, n)).value, first)
    end
end, {
    ['Lua.type.castNumberToInteger'] = true,
    ['Lua.diagnostics.neededFileStatus'] = { ['type-param-mismatch'] = 'Any' },
})

local entries = [[
---@class Entry
---@field id integer
---@class Store
---@field entries table<integer, Entry>
---@field ordered Entry[]
---@param store Store
---@param id integer
---@param unknown any
local function write(store, id, unknown)
    local entry = { id = id }
    store.entries[id] = entry
    store.ordered[id] = entry
    store.entries[unknown] = entry
    store.ordered[unknown] = entry
    store.entries[id] = { id = id }
    store.ordered[id] = { id = id }
end
]]
check(entries, {})
check(entries, { 'type-assign-mismatch/entry' }, { ['Lua.type.strictClassCheck'] = true })

check([[
---@param nums integer[]
---@param map table<string, integer>
---@param records table<string, { data: { count: integer } }>
local function update(nums, map, records)
    nums[1], map.key = 'first', 'second'
    records.item = { data = { count = 'nested' } }
end
]], {
    "type-assign-mismatch/'first'", "type-assign-mismatch/'second'", "type-assign-mismatch/'nested'",
})

check([[
---@alias Options { timeout?: integer, [any]: never }
---@type Options
local first = { timeout = 1, extra = true, later = false }
---@type Options
local second = { ['unknown'] = 'bad' }
---@type { options: { timeout?: integer, [any]: never } }
local nested = { options = { typo = 3 } }
]], { 'type-assign-mismatch/extra', "type-assign-mismatch/'unknown'", 'type-assign-mismatch/typo' })

check([[
---@alias Options { timeout?: integer, [any]: never }
---@alias Config { options: Options }
---@type Config
local direct = { options = { typo = 3 } }
---@type Config
local valid = { options = { timeout = 3 } }
local saved = { timeout = 1, extra = true }
---@type Config
local assigned = { options = saved }
---@type { options?: Options }
local optional = { options = { timeout = 'slow' } }
---@type { options?: Options }
local missing = {}
---@param cfg Config
local function apply(cfg) end
apply({ options = { timeout = false } })
---@return Config
local function build() return { options = { timeout = 'bad' } } end
]], {
    'type-assign-mismatch/typo', 'type-assign-mismatch/saved', "type-assign-mismatch/'slow'",
    'type-param-mismatch/false', "type-return-mismatch/'bad'",
})

check([[
---@alias Mode 'fast' | 'safe'
---@alias Settings { mode: Mode }
---@type Settings
local ok = { mode = 'safe' }
---@type Settings
local bad = { mode = 'slow' }
---@param settings Settings
local function read(settings)
    ---@type { mode: integer }
    local wrong = settings
end
]], { "type-assign-mismatch/'slow'", 'type-assign-mismatch/settings' })

check([[
Weather = {}
Weather.days = {}
---@type { high?: integer }
Weather.days[1] = {}
Weather.days[1].high = 1
Weather.days[1].high = 'hot'
---@type integer[]
Weather.days[2] = {}
Weather.days[2][1] = 10
Weather.days[2][2] = 'cold'
]], { "type-assign-mismatch/'hot'", "type-assign-mismatch/'cold'" })

check([[
---@class BaseOptions
---@field id? integer
---@class (exact) Options: BaseOptions
---@field name string
---@field [integer] boolean
---@param value Options
local function use(value) end
use({ name = 'ok', id = 1, [3] = true })
use({ name = 'ok', bad = 1 })
---@type Options
local value = { name = 'ok', ['other'] = true }
---@return Options
local function make() return { name = 'ok', extra = true } end
---@type { opts: Options }
local nested = { opts = { name = 'ok', unexpected = 1 } }
---@type BaseOptions
local open = { id = 1, allowed = true }
]], {
    'type-param-mismatch/bad',
    "type-assign-mismatch/'other'",
    'type-return-mismatch/extra',
    'type-assign-mismatch/unexpected',
})

check([[
---@class (exact) First
---@field tag 'a'
---@field x number
---@class (exact) Second
---@field tag 'b'
---@field y string
---@alias Either First | Second
---@type Either
local ok = { tag = 'a', x = 1 }
---@type Either
local mixed = { tag = 'b', y = 'yes', x = 1 }
---@param value Either
local function take(value) end
take({ tag = 'b', y = 'yes' })
take({ tag = 'a', x = 1, y = 'no' })
]], {
    "type-assign-mismatch/{ tag = 'b', y = 'yes', x = 1 }",
    "type-param-mismatch/{ tag = 'a', x = 1, y = 'no' }",
})

check([[
---@class Lua.Global
_G = _ENV
---@class Settings
---@field enabled? boolean
_G.Options = {
    ---@type integer
    count = 1,
    tag = 'open',
}
Options.count = 2
Options.count = 'first'
_G.Options.count = 'second'
local current = Options
current.count = 'third'
current.enabled = 'fourth'
current.tag = false
local copy = current
copy.enabled = 5
copy.enabled = true
local other = Options
other = {}
other.count = 'free'
]], {
    "type-assign-mismatch/'first'",
    "type-assign-mismatch/'second'",
    "type-assign-mismatch/'third'",
    "type-assign-mismatch/'fourth'",
    'type-assign-mismatch/5',
})

check([[
---@class Original
---@field enabled? boolean
local original = {}
local copy = (original)
copy.enabled = 'bad'
---@type { enabled?: string }
local typed = {}
typed.enabled = 'ok'
local separate = {}
separate.enabled = 1
]], { "type-assign-mismatch/'bad'" })

check([[
---@class Lua.Global
_G = _ENV
---@class Config
---@field enabled? boolean
_G.Config = {}
local _G = { Config = {} }
local config = _G.Config
config.enabled = 1
]], {})

TEST_FRAME([[
local current = SharedOptions
current.enabled = 'off'
]], function (_, uri, scope)
    scope:buildRoots({})
    local root = scope.roots[1]
    local source = root.uri / 'settings-declaration.lua'
    root.uriSet[uri] = true
    root.uriSet[source] = true
    local text = [[
SharedEnv = _ENV
---@class SharedOptionsType
---@field enabled? boolean
SharedEnv.SharedOptions = {}
]]
    local file <close> = ls.file.setServerText(source, text)
    ---@async
    local function count()
        assert(scope:awaitSnapshot(source))
        local hits = 0
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'type-assign-mismatch' then hits = hits + 1 end
        end
        return hits
    end
    lt.assertEquals(count(), 1)
    local changed = text:gsub('boolean', 'string')
    file:setServerText(changed)
    lt.assertEquals(count(), 0)
    file:setServerText(text)
    lt.assertEquals(count(), 1)
    file:setServerText(text .. 'SharedEnv.SharedOptions = {}')
    lt.assertEquals(count(), 0)
    root.uriSet[uri] = nil
    root.uriSet[source] = nil
    scope.vm:publish(source, nil)
end, { ['Lua.diagnostics.neededFileStatus'] = { ['type-assign-mismatch'] = 'Any' } })

for _, declaration in ipairs {
    '---@alias Scores { label?: string, [integer]: number, [any]: never }',
    '---@class (exact) Scores\n---@field label? string\n---@field [integer] number',
} do
    check(declaration .. [[

---@param scores Scores
local function use(scores) end
---@type Scores
local scores = { label = 'ok', [1] = 42 }
scores = { [2] = 'oops' }
use { [3] = false }
use { label = 'ok', [4] = 100 }
---@return Scores
local function invalid() return { [5] = 'wrong' } end
---@return Scores
local function valid() return { [6] = 1 } end
]], { "type-assign-mismatch/'oops'", 'type-param-mismatch/false', "type-return-mismatch/'wrong'" })
end

check([[
---@enum State
local State = { READY = 1, RUNNING = 2 }
---@class BaseState
local BaseState = {}
---@alias States { [State]: BaseState, [any]: never }
---@param states States
local function use(states) end
use { [State.READY] = {} }
use { [State.RUNNING] = 69 }
use { ['kek'] = {} }
local saved = { [State.READY] = true }
use(saved)
]], { 'type-param-mismatch/69', "type-param-mismatch/{ ['kek'] = {} }", 'type-param-mismatch/saved' })

check([[
---@class (exact) Counts
---@field [string] integer
---@field label string
---@param counts Counts
local function use(counts) end
use { label = 'good', total = 4 }
use { label = 'good', total = 'bad' }
]], { "type-param-mismatch/'bad'" })

check([[
---@class (exact) Words: string[]
---@type Words
local data = { 'x' }
data = { [0] = 'zero' }
data = { [-1] = 'other' }
data = { [2] = false }
]], { 'type-assign-mismatch/0', 'type-assign-mismatch/-1', 'type-assign-mismatch/false' })

check([[
---@class (exact) Box<T>
---@field [string] T
---@param data Box<integer>|Box<string>
local function use(data) end
use { x = 1 }
use { x = 'a' }
use { x = true }
]], { 'type-param-mismatch/{ x = true }' })

check([[
---@class IndexBase<T>
---@field [string] T
---@class (exact) Inventory: IndexBase<{ size: integer }>
---@param items Inventory
local function use(items) end
use { title = { size = 'bad' } }
use { title = { size = 1 } }
use { title = 42 }
]], { "type-param-mismatch/'bad'", 'type-param-mismatch/42' })

check([[
---@alias State 'ready' | 'running'
---@alias Scores { [State]: number, [any]: never }
---@type Scores
local scores = { ready = 1 }
scores = {}
scores = { running = false }
scores = { other = 2 }
scores.ready = nil
]], { 'type-assign-mismatch/false', 'type-assign-mismatch/other' })

check([[
---@alias Audience { [0]: 'SELECT', peer_ids: string | string[] }
---@param audience Audience
local function send(audience) end
send({})
send({ [0] = 'SELECT' })
send({ [0] = 'SELECT', peer_ids = 4 })
send({ [0] = 'OTHER', peer_ids = 'me' })
send({ [0] = 'SELECT', peer_ids = 'me' })
send({ [0] = 'SELECT', peer_ids = { 'me' } })
local missing = { [0] = 'SELECT' }
---@type Audience
local a = missing
missing.peer_ids = 'ok'
send(missing)
missing.peer_ids = 1
send(missing)
---@return Audience
local function make() return { [0] = 'SELECT' } end
]], {
    'type-param-mismatch/{}',
    "type-param-mismatch/{ [0] = 'SELECT' }",
    'type-param-mismatch/4',
    "type-param-mismatch/'OTHER'",
    'type-assign-mismatch/missing',
    'type-param-mismatch/missing',
    "type-return-mismatch/{ [0] = 'SELECT' }",
})

check([[
---@param opts { id: integer, label?: string, [string]: boolean }
local function use(opts) end
use({ id = 1, debug = false })
use({ id = 1, label = 'ok', debug = true })
use({ debug = true })
use({ id = false })
use({ id = 1, label = false })
use({ id = 1, debug = 'wrong' })
]], {
    'type-param-mismatch/{ debug = true }',
    'type-param-mismatch/false',
    'type-param-mismatch/false',
    "type-param-mismatch/'wrong'",
})
