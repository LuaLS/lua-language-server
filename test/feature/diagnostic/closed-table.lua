---@async
local function check(text, expected, settings)
    local config = settings or {}
    config['Lua.diagnostics.neededFileStatus'] = {
        ['type-assign-mismatch'] = 'Any',
        ['type-param-mismatch'] = 'Any',
        ['type-return-mismatch'] = 'Any',
    }
    TEST_FRAME(text, function (_, uri, scope)
        local found = {}
        local source = scope:getDocument(uri).text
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
]], { 'type-assign-mismatch/timout', "type-assign-mismatch/'other'", 'type-assign-mismatch/timeout' })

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
    'type-assign-mismatch/a', 'type-param-mismatch/wrong',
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
]], { 'type-assign-mismatch/c', 'type-param-mismatch/wrong', 'type-param-mismatch/{ f = 2 }', 'type-return-mismatch/wrong' })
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
    list[1] = 'bad'
    list[i] = 'bad'
    names.id = 'bad'
    names[k] = 'bad'
    record.id = 'bad'
    record.label = true
    storage.entries[2] = 'bad'
    storage.names[k] = 'bad'
    storage.config.id = 'bad'
    list[unknown] = 'uncertain'
    record[k] = 'uncertain'
    names[unknown] = 'uncertain'
    record.id = 3
    list[i] = 5
    names[k] = 9
end
]], {
    'type-assign-mismatch/1', 'type-assign-mismatch/i', 'type-assign-mismatch/id',
    'type-assign-mismatch/k', 'type-assign-mismatch/id', 'type-assign-mismatch/label',
    'type-assign-mismatch/2', 'type-assign-mismatch/k', 'type-assign-mismatch/id',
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
    'type-assign-mismatch/2', 'type-assign-mismatch/3', 'type-assign-mismatch/name',
    'type-assign-mismatch/i', 'type-assign-mismatch/key',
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
]], { 'type-assign-mismatch/2', 'type-assign-mismatch/wrong' })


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
    local text = scope:getDocument(uri).text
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
        lt.assertEquals(ls.feature.hover(uri, n).value, first)
    end
end, {
    ['Lua.type.castNumberToInteger'] = true,
    ['Lua.diagnostics.neededFileStatus'] = { ['type-param-mismatch'] = 'Any' },
})
