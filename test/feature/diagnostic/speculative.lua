local guide = require 'parser.guide'

---@async
local function check(text, expected, views, config)
    TEST_FRAME(text, function (_, uri, scope)
        scope:buildRoots({})
        local dir = scope.roots[2].uri
        local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
        local tools <close> = test.openBuiltin(scope, dir / 'tools-lua.lua')
        local strings <close> = test.openBuiltin(scope, dir / 'string.lua')
        local tables <close> = test.openBuiltin(scope, dir / 'table.lua')
        local found = {}
        local source = assert(scope:getDocument(uri)).text
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code:match('^type%-') then
                found[#found+1] = d.code .. '/' .. source:sub(d.start+1, d.finish)
            end
        end
        table.sort(found)
        table.sort(expected)
        lt.assertEquals(found, expected, text)
        local vm = scope.vm
        local ast = assert(vm.files[uri])
        local graph = assert(vm:getGraph(uri))
        local seen = {}
        for node, kind in ipairs(ast.kind) do
            if kind == 'read' and views?[ast.data[node]] and not graph.localWriteTargets[node] then
                local value, complete = vm:evaluate(uri, node)
                assert(complete, text)
                local view = ls.vm.viewValue(value)
                seen[ast.data[node]] = view
                local hover = assert(ls.feature.hover(uri, guide.getRange(ast, node) + 1))
                assert(hover.value:find(view, 1, true), hover.value)
            end
        end
        lt.assertEquals(seen, views or {}, text)
        scope.roots = {}
    end, config)
end

check([[
local rows = {}
for i = 1, 10000 do
    rows[i] = {}
    for j = 1, 3 do rows[i][j] = j end
end
---@param t table
local function register(t) end
register(rows)
rows[9000].x = -1
local row = rows[9000]
register(row)
]], {})

check([[
local rows = {}
for i = 1, 10 do rows[i] = 42 end
local entry = rows[1]
print(entry)
]], {}, { entry = '42?~' })

check([[
---@param row integer
local function consume(row) end
local rows = {}
for i = 1, 10 do rows[i] = 'wrong' end
local item = rows[1]
consume(item)
if clear then rows[1] = nil end
local cleared = rows[1]
print(cleared.name)
]], { 'type-param-mismatch/item', 'type-need-check-nil/cleared' })

TEST_FRAME([[
---@class Unit
local Unit = {}
---@return string
function Unit:getOwner() end
---@param id integer
function Unit:getAbility(id) end
function Unit:attack() end

local function solo(obj)
    obj:getAbility(false)
end

local function guess(obj)
    obj:getAbility(false)
    local owner = obj:getOwner()
    return owner
end

---@param obj Unit
local function strict(obj)
    obj:getAbility(false)
    return obj:getOwner()
end
]], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local text = doc.text
    local offset = assert(text:find('obj:getAbility', 1, true))
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, offset + 3)) do
        if item.label == 'attack' or item.label:match('^attack%(') then found = true end
    end
    assert(found, 'attack completion')
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), text, offset + #'obj:getAbility'))
    local label = help.signatures[1].label
    assert(label:find('id: integer', 1, true), label)
    local hover = assert(ls.feature.hover(uri, offset))
    assert(hover.value:find('Unit~', 1, true), hover.value)
    local second = assert(text:find('obj:getAbility', offset + 1, true))
    local combined = assert(ls.feature.hover(uri, second))
    assert(combined.value:find('Unit~', 1, true), combined.value)
    local owner = assert(ls.feature.hover(uri, assert(text:find('owner =', 1, true))))
    assert(owner.value:find('string~', 1, true), owner.value)
    local foundMismatch = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code:match('^type%-') then
            foundMismatch[#foundMismatch+1] = { diag.code, diag.start }
        end
    end
    local strict = assert(text:find('function strict', 1, true))
    lt.assertEquals(foundMismatch, { { 'type-param-mismatch', assert(text:find('false', strict, true)) - 1 } })
end)

TEST_FRAME([[
---@class Record
local Record = {}
---@param version integer
---@return boolean
function Record:<!isCurrent!>(version) end
function Record:refresh() end

---@return any
local function lookup() end
local <?item?> = lookup()
if item then
    local <?ok?> = <?item?>:<?isCurrent?>(false)
end
local <?unrelated?> = lookup()
]], function (marks, uri, scope)
    for i, expected in pairs {
        [1] = 'local item: Record~',
        [2] = 'local ok: boolean~',
        [3] = 'local item: Record~',
        [5] = 'local unrelated: any',
    } do
        local hover = assert(ls.feature.hover(uri, marks['?'][i][1]))
        lt.assertEquals(hover.items[1].label, expected)
    end
    local method = marks['?'][4][1]
    local definitions = ls.feature.definition(uri, method)
    lt.assertEquals(#definitions, 1)
    lt.assertEquals(definitions[1].range, marks['!'][1])
    local declaration = marks['!'][1][1]
    lt.assertEquals(#ls.feature.references(uri, declaration, false), 0)
    local doc = assert(scope:getDocument(uri))
    local target = assert(ls.feature.rename.target(scope, assert(doc.ast), doc.text, declaration))
    local edits = assert(ls.feature.rename.locations(scope, uri, target, 'changed', ls.task.create()))
    lt.assertEquals(#edits, 1)
    lt.assertEquals(edits[1].range, marks['!'][1])
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, method)) do
        if item.label == 'refresh' or item.label:match('^refresh%(') then found = true end
    end
    assert(found, 'refresh completion')
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(not diag.code:find('^type%-'), diag.code)
    end
end)

TEST_FRAME([[
local function hex(s)
    return s:gsub('%x%x', function (b)
        local n = tonumber(b, 16)
        return string.char(n)
    end)
end
hex(record.text)
hex('af')
]], function (_, uri, scope)
    scope:buildRoots({})
    local dir = scope.roots[2].uri
    local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
    local tools <close> = test.openBuiltin(scope, dir / 'tools-lua.lua')
    local strings <close> = test.openBuiltin(scope, dir / 'string.lua')
    local doc = assert(scope:getDocument(uri))
    local text = doc.text
    local offset = assert(text:find('s:gsub', 1, true))
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, offset + 1)) do
        if item.label == 'gsub' or item.label:match('^gsub%(') then found = true end
    end
    assert(found, 'gsub completion')
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), text, offset + 6))
    local label = help.signatures[1].label
    assert(label:find('pattern', 1, true) and not label:find('~', 1, true), label)
    ---@async
    local function hover(key, expected)
        local result = assert(ls.feature.hover(uri, assert(text:find(key, 1, true))))
        assert(result.value:find(expected, 1, true), result.value)
    end
    hover('s:gsub', 'string~')
    hover('b, 16', 'string~')
    hover('n)', 'integer?~')
    scope.roots = {}
end)

check([[
local function hex(s)
    return (s:gsub('%x%x', function (b)
        local n = tonumber(b, 16)
        return string.char(n)
    end))
end
]], {}, { s = 'string~', b = 'string~', n = 'integer?~' })

check([[
local a, b
a = function () b() end
b = function () a() end
]], {}, { a = 'function', b = 'function' })

check([[
local a, b
a = function () b() end
a()
b = function () a() end
]], { 'type-need-check-nil/b' })

local initialization = { ['Lua.diagnostics.neededFileStatus'] = { ['type-assumed-initialized'] = 'Any' } }
check([[
local callback
register(function () callback() end)
callback = function () end
]], { 'type-assumed-initialized/callback' }, { callback = 'function?~' }, initialization)

check([[
local item
register(function ()
    if item == nil then
        local missing = item
        print(missing)
    else
        local ready = item
        print(ready)
    end
end)
---@return string
local function create() end
item = create()
print(item)
]], { 'type-assumed-initialized/item' }, { missing = 'nil', ready = 'string', item = 'string' }, initialization)

check([[
---@class Cache
local Cache = {}
---@param value string?
---@param guess string?~
function Cache:load(value, guess)
    self.text = value
    self.maybe = guess
    local inside = self.text
    print(inside)
end
function Cache:read()
    local outside = self.text
    local soft = self.maybe
    print(outside, soft)
end
]], { 'type-assumed-initialized/text' }, { inside = 'string | nil', outside = 'string?~', soft = 'string?~' }, initialization)

check([[
---@param now fun(): string
---@param (deferred) later fun()
local function run(now, later) end
---@param value string
local function use(value) end
---@param value integer
local function count(value) end
---@param session { name?: string }
---@param name string?
local function show(session, name)
    if not session.name or not name then return end
    run(function()
        local inferred = session['name']
        local stable = name
        use(inferred)
        count(session.name)
        use(stable)
        if session.name == nil then
            local missing = session.name
            print(missing)
            return ''
        end
        local checked = session.name
        use(checked)
        return inferred
    end, function()
        local delayed = session.name
        use(delayed)
    end)
    local outside = session.name
    use(outside)
end
]], { 'type-param-mismatch/delayed', 'type-param-mismatch/session.name' }, {
    inferred = 'string?~', stable = 'string', missing = 'nil', checked = 'string',
    delayed = 'string | nil', outside = 'string',
}, initialization)

check([[
---@param cb fun()
local function run(cb) end
---@alias Label string?
---@class State
---@field text Label
---@field flag? boolean
---@field value? integer
---@field key integer | string
State = {}
---@param name string
local function start(name)
    State.text = name
    if State.flag and State.key then
        run(function()
            local assigned = State.text
            local guarded = State.flag
            local unguarded = State.value
            local required = State.key
            print(assigned, guarded, unguarded, required)
            State.text = name
            local written = State.text
            print(written)
        end)
    end
end
]], {}, {
    assigned = 'string?~', guarded = 'boolean?~', unguarded = 'integer | nil',
    required = 'integer | string', written = 'string',
}, initialization)

local optional = { ['Lua.runtime.nonstandardSymbol'] = { '?.', '?:', '?(', '?[' } }

check([[
---@class Owner
local Owner = {}
function Owner:init(text)
    self.value = text
end
function Owner:use()
    if type(self.value) == 'string' then
        self.value:sub(1)
    end
    local outside = self.value
    return outside
end
]], {}, { outside = 'any' })

check([[
---@alias Slots table<string, integer[]>
---@class Store
local Store = {}
---@return Slots?
function Store:getSlots() end

local function guess(obj)
    local guessed = obj:getSlots()?['a']
    return guessed[1]
end

---@param obj Store
local function strict(obj)
    local declared = obj:getSlots()?['a']
    return declared[1]
end
]], { 'type-need-check-nil/declared' }, { guessed = '(integer[]?)~', declared = 'integer[] | nil' }, optional)

check([[
---@param f (fun(): string) | nil~
---@param g (fun(): string) | nil
local function run(f, g)
    local soft = f?()
    local hard = g?()
    return soft:sub(1), hard:sub(1)
end
]], { 'type-need-check-nil/hard' }, { soft = 'string?~', hard = 'string | nil' }, optional)

check([[
local function inferred(s)
    return s:sub(false)
end
---@param text string
local function declared(text)
    return text:sub(false)
end
]], { 'type-param-mismatch/false' })

check([[
---@param value integer | nil~
---@return integer
local function f(value)
    local ok = value ---@type integer
    local bad = value ---@type string
    string.char(value)
    return value
end
---@param value integer | nil~
---@return string
local function invalid(value)
    return value
end
]], { 'type-assign-mismatch/value', 'type-return-mismatch/value' })

check([[
---@param s string | nil~
local function f(s)
    return s:sub(2)
end
---@param s string~?
local function strict(s)
    return s:sub(2)
end
]], { 'type-need-check-nil/s' })

check([[
---@param value integer | nil~
local function f(value)
    if value == nil then
        string.char(value)
    end
end
---@param hard integer | nil~ | nil
local function strict(hard)
    string.char(hard)
end
]], { 'type-param-mismatch/value', 'type-param-mismatch/hard' })

check([[
---@param value integer | nil~
---@param clear boolean
local function f(value, clear)
    if clear then value = nil end
    string.char(value)
end
]], { 'type-param-mismatch/value' })

check([[
---@param value integer | nil~
---@param clear boolean
local function f(value, clear)
    if clear then
        value = nil
        return
    end
    string.char(value)
end
]], {})

check([[
local function f(s)
    s:sub(1)
    if type(s) == 'table' then
        local narrowed = s
        return narrowed
    end
end
]], {}, { narrowed = 'table' })

check([[
---@return any
local function lookup() end
local value = lookup()
value:sub(1)
if type(value) == 'table' then
    local known = value
    return known
end
]], {}, { known = 'table' })

check([[
---@class Item
local Item = {}
---@param amount integer
function Item:add(amount) end
---@class Owner
---@field count integer
local Owner = {}
---@return Item
function Owner:item() end
---@return any
local function lookup() end
local obj = lookup()
obj:item():add(false)
obj.count = false
obj.extra = true
---@type Owner
local known
known:item():add('bad')
known.count = 'bad'
known.other = true
]], { "type-param-mismatch/'bad'", "type-assign-mismatch/'bad'", 'type-inject-field/other' })

check([[
---@param values table<integer, any>
local function parse(values)
    local payload = values[1]
    if type(payload) ~= 'string' then return end
    local text = payload
    return text, payload:match('abc')
end
]], {}, { text = 'string' })

check([[
---@class Data
---@field entries table<integer, any>
---@param name string
local function accept(name) end
---@param data Data
---@param i integer
local function read(data, i)
    local name = data.entries[i]
    local match = type(name) == 'string' and name:match('^abc$')
    if match then
        local narrowed = name
        return narrowed
    end
    accept(name)
end
]], {}, { narrowed = 'string' })

check([[
---@return any | nil
local function input() end
local value = input()
if type(value) == 'string' then
    value:match('abc')
end
local outside = value
return outside
]], {}, { outside = 'any | nil' })

check([[
---@return any
local function lookup() end
---@param s string
local function accept(s) end
local key = lookup()
local kind, name = key:match('^([^:]+):(.+)$')
if kind == 'class' then
    accept(name)
end
]], {})

check([[
---@param x string | number
local function format(x)
    x = tostring(x)
    local text = x
    string.sub(text, 1)
    x = 1
end
---@type string | number
local value
value = tostring(value)
value = 1
value = false
]], { 'type-assign-mismatch/false' }, { text = 'string' })

check([[
---@param raw integer | string | table
---@return integer
local function resolve(raw) end
---@param id integer
local function consume(id) end
---@generic ID: integer | string | table
---@param id ID
local function send(id)
    id = resolve(id)
    local normalized = id
    consume(normalized)
end
]], {}, { normalized = 'integer' })

check([[
---@class Store
local Store = {}
function Store:entries()
    return { first = { id = 1 }, second = { id = 2 }, enabled = false }
end
---@return any
local function lookup() end
---@param key 'first' | 'second'
local function read(key)
    local store = lookup()
    local entries = store:entries()
    local enabled = entries.enabled
    local id = entries.first.id
    local selected = entries[key].id
    return enabled, id, selected, entries.absent
end
]], {}, { enabled = 'false~', id = '1~', selected = '1~ | 2~' })

check([[
---@class Reader
local Reader = {}
---@return table
function Reader:readState() end
---@return any
function Reader:readStatus() end
---@param ok boolean
local function accept(ok) end
---@return any
local function lookup() end
local reader = lookup()
local raw = reader:readStatus()
local before = raw
accept(before)
if not raw then
    local first = raw
    accept(first)
end
local flag = table.unpack(reader:readState())
if not flag then
    local second = flag
    accept(second)
end
---@type boolean?
local confirmed
if not confirmed then
    accept(confirmed)
end
]], { 'type-param-mismatch/confirmed' }, { before = 'any', first = '(false?)~', second = '(false?)~' })

check([[
---@class Reader
local Reader = {}
function Reader:fetch()
    if absent then return { false, 1 } end
    return { true, 2 }
end
---@return [boolean, {message: integer}, string[]?]
local function use(reader)
    local ok, message = table.unpack(reader:fetch() or { false, 3 })
    local first = ok
    if first then return {first, {message = message}, {}} end
    return {first, {message = message}}
end
]], {}, { ok = 'false~ | true~', message = '1~ | 2~' })

check([[
---@class Reader
local Reader = {}
function Reader:load()
    return { true, 12, state = 1 }
end
---@return [boolean, integer]
function Reader:typed() end
---@generic T: table
---@param values T
---@return T[1], T['state']
local function parts(values) end
---@param value string
local function take(value) end
local function read(reader)
    local source = reader:load()
    local alias = source
    local first, state = parts(source)
    alias[1] = 42
    local updated = table.unpack(source)
    local untouched = table.unpack(reader:load())
    local slice = table.unpack(source, 2, 2)
    local declared = table.unpack(reader:typed(), 2, 2)
    take(first)
    take(state)
    take(updated)
    take(untouched)
    take(slice)
    take(declared)
    take(12)
end
]], { 'type-param-mismatch/12' }, {
    first = 'true~', state = '1~', updated = '42~',
    untouched = 'true~', slice = '12~', declared = 'integer~',
})

check([[
---@class Source
local Source = {}
function Source:query()
    if alt then return { 1, 5 } end
    return { 2, 6 }
end
local function test(reader)
    local pair = reader:query()
    pair[1] = 42
    local code, msg = table.unpack(pair)
    return code, msg
end
]], {}, { code = '42~', msg = '5~ | 6~' })

check([[
---@class Service
local Service = {}
function Service:serve() end
local function inspect(data)
    local item = data.user
    item:serve()
    if type(item) == 'string' then
        local named = item
        local n = item:len()
        return named, n
    end
    local still = item
    return still
end
]], {}, { named = 'string', n = 'integer', still = 'Service~' })

local guards = [[
---@class Entity
local Entity = {}
---@overload fun(self: Hero): true
---@overload fun(self: Entity): false
function Entity:isHero() return false end
---@class Unit: Entity
local Unit = {}
---@class Hero: Unit
---@field score integer
local Hero = {}
function Hero:isHero() return true end
---@class Event
---@field target Unit
]]
check(guards .. [[
---@type Event~
local data
local function handle()
    local unit = data and data.target or nil
    if not unit then return end
    if unit:isHero() then
        local hero = unit
        print(hero)
        local score = unit.score
        print(score)
        ---@type string
        local label = unit.score
    elseif unit.isCrystal and unit:isCrystal() then
        local object = unit
        print(object)
    else
        local other = unit
        print(other)
    end
end
]], {}, { hero = 'Hero~', score = 'integer~', object = 'Unit~', other = 'Unit~' })

check(guards .. [[
---@type Event
local data
local function handle()
    local unit = data.target
    if unit:isHero() then
        local hero = unit
        print(hero)
        ---@type string
        local label = unit.score
    else
        local other = unit
        print(other)
        local bad = unit.missing
    end
end
]], { 'type-assign-mismatch/unit.score', 'type-undefined-field/missing' }, { hero = 'Hero', other = 'Unit' })

check(guards .. [[
---@type Unit~
local unit
if type(unit) == 'string' then
    local text = unit
    print(text)
    ---@type boolean
    local flag = unit
end
---@type { id: integer }~
local row
if row.extra then
    local id = row.id
    print(id)
end
if row.tag == 'special' then
    local tagId = row.id
    print(tagId)
end
]], { 'type-assign-mismatch/unit' }, { text = 'string', id = 'integer~', tagId = 'integer~' })

check(guards .. [[
---@type Entity~
local entity
if entity:isHero() then
    ---@type string
    local title = entity.score
    ---@type string
    local bad = 42
end
---@type Unit~?
local candidate
if candidate and candidate:isHero() then
    local present = candidate
    print(present)
end
]], { 'type-assign-mismatch/42' }, { present = 'Hero~' })

check([[
---@type { id: integer }~
local row
if row.tag then
    ---@type boolean
    local first = row.id
    ---@type integer
    local second = 'err'
end
]], { "type-assign-mismatch/'err'" })

check(guards .. [[
---@class Checks
local Checks = {}
---@overload fun(value: Hero): true
---@overload fun(value: Entity): false
function Checks.matches(value) return false end
---@type Checks~
local checks
---@type Unit
local unit
if checks.matches(unit) then
    local unchanged = unit
    print(unchanged)
    local score = unit.score
end
]], { 'type-undefined-field/score' }, { unchanged = 'Unit' })

check([[
---@type { kind: 'ready', id: integer }~
local item
if item.kind == 'busy' then
    local id = item.id
    print(id)
    ---@type string
    local invalid = 42
end
]], { 'type-assign-mismatch/42' }, { id = 'integer~' })

check([[
---@type ({ kind: 'ready', id: integer } | { kind: 'busy', id: string })~
local item
if item.kind == 'busy' then
    local label = item.id
    print(label)
end
]], {}, { label = 'string~' })
