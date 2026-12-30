local library = [[
---@class Basket
local Basket = {}
---@return string
function Basket:get() end
function Basket:save() end
---@private
function Basket:hidden() end
---@class Bin
local Bin = {}
function Bin:get() end
function Bin:put() end
---@class Account
---@field data Basket
local Account = {}
function Account:init(value)
    self.data = value
end
---@class User
---@field data Bin
local User = {}
function User:init(value)
    self.data = value
end
]]

---@async
local function check(body, cases)
    TEST_FRAME(library .. body, function (_, uri, scope)
        local source = assert(scope:getDocument(uri)).text
        for name, expected in pairs(cases) do
            local offset = assert(source:find('local ' .. name .. ' =', 1, true), name) + 6
            local hover = assert(ls.feature.hover(uri, offset), name)
            lt.assertEquals(hover.items[1].label, 'local ' .. name .. ': ' .. expected, name)
        end
    end)
end

check([[
local function inspect(who, other)
    local owner = who
    local child = who.data
    local value = who.data:get()
    who.data:save()
    local ambiguous = other
    other.data:get()
end
]], { owner = 'Account~', child = 'Basket~', value = 'string~', ambiguous = 'any' })

check([[
---@return any
local function make() end
local item = make()
local result = item
item.data:put()
]], { result = 'User~' })

check([[
---@param explicit any
local function inspect(explicit, first, second, third, fourth)
    explicit.data:save()
    first.data:hidden()
    second.data = {}
    second.data:save()
    third[k] = replacement
    third.data:save()
    if type(fourth) == 'table' then fourth.data:save() end
    local keep = explicit
    local hidden = first
    local changed = second
    local dynamic = third
    local guarded = fourth
end
]], { keep = 'any', hidden = 'any', changed = 'any', dynamic = 'any', guarded = 'any' })

check([[
---@class Extra
---@field private data Basket
local Extra = {}
function Extra:init(value) self.data = value end
local function inspect(user)
    user.data:save()
    local visible = user
end
]], { visible = 'Account~' })

check([[
---@class Other
---@field data Basket
local Other = {}
function Other:init(value) self.data = value end
local function inspect(user)
    user.data:save()
    local duplicate = user
end
]], { duplicate = 'any' })

check([[
---@class Phantom
---@field data Basket
local function inspect(user)
    user.data:save()
    local duplicate = user
end
]], { duplicate = 'any' })

check([[
---@class Temp
---@field nested? Basket
local function inspect(user)
    user.nested:save()
    local fields = user
end
]], { fields = 'Temp~' })

check([[
local function inspect(value, key)
    value[key]:save()
    local dynamic = value
end
]], { dynamic = 'any' })

TEST_FRAME(library .. [[
local function inspect(owner)
    local inferred = owner
    owner.data:save(false)
    owner.extra = false
    return owner.data:get()
end
]], function (_, uri, scope)
    local source = assert(scope:getDocument(uri)).text
    local dot = assert(source:find('owner.data:save', 1, true)) + 5
    local colon = dot + 5
    ---@async
    ---@param offset integer
    ---@return table<string, true>
    local function members(offset)
        ---@type table<string, true>
        local fields = {}
        for _, item in ipairs(ls.feature.completion(uri, offset)) do
            fields[item.label:match('^%w+')] = true
        end
        return fields
    end
    local fields = members(dot)
    local methods = members(colon)
    assert(fields.data and methods.save and methods.get and not methods.put)
    local classFields = ls.feature.definition(uri, dot + 1)
    local definitions = ls.feature.definition(uri, colon + 1)
    lt.assertEquals(#classFields, 1)
    lt.assertEquals(#definitions, 1)
    lt.assertEquals(classFields[1].uri, uri)
    lt.assertEquals(definitions[1].uri, uri)
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(not diag.code:match('^type%-'), diag.code)
    end
    local declaration = assert(source:find('Basket:save', 1, true)) + 7
    lt.assertEquals(#ls.feature.references(uri, declaration, false), 0)
    local offset = assert(source:find('local inferred', 1, true)) + 6
    ---@async
    local function view()
        return assert(ls.feature.hover(uri, offset)).items[1].label
    end
    local rival = uri .. '.other.lua'
    local parse = require 'parser'.parse
    lt.assertEquals(view(), 'local inferred: Account~')
    scope.vm:publish(rival, parse('---@class(local) Other\n---@field data Basket\n'))
    lt.assertEquals(view(), 'local inferred: Account~')
    scope.vm:publish(rival, parse('---@class Other\n---@field data Basket\n'))
    lt.assertEquals(view(), 'local inferred: any')
    scope.vm:publish(rival, nil)
    lt.assertEquals(view(), 'local inferred: Account~')
end)

check([[
---@param cb fun(user: any)
local function visit(cb) end
visit(function(user)
    local broad = user
    user.data:save()
end)
---@param cb fun(user: User)
local function known(cb) end
known(function(user)
    local nested = user
    user.data:save()
end)
]], { broad = 'Account~', nested = 'User' })

check([[
local function inspect(owner, changed, guard)
    owner['data']:save()
    local indexed = owner
    changed.data:save()
    changed = replacement
    local mutated = changed
    if type(guard.data) == 'table' then guard.data:save() end
    local protected = guard
end
]], { indexed = 'Account~', mutated = 'any', protected = 'any' })

check([[
---@class Ledger
---@field actions Basket | nil
local function inspect(owner)
    owner.actions:save()
    local callback = owner
end
]], { callback = 'Ledger~' })

check([[
---@class Wallet
---@field close Basket
---@field results Bin
---@class Log
---@field close Basket
local function inspect(owner, conflict)
    owner.close:save()
    owner.results:put()
    local both = owner
    conflict.data:save()
    conflict.data:put()
    local mismatch = conflict
end
]], { both = 'Wallet~', mismatch = 'any' })

check([[
local function inspect(owner)
    local alias = owner
    alias.data = other
    owner.data:save()
    local rewritten = owner
end
]], { rewritten = 'any' })

check([[
---@class Alternate
---@field data Basket # Stored data
local function inspect(owner)
    owner.data:save()
    local ambiguous = owner
end
]], { ambiguous = 'any' })

check([[
local function inspect(owner)
    local alias = owner
    local nested = (alias)
    nested[key] = other
    owner.data:save()
    local rewritten = owner
end
]], { rewritten = 'any' })

check([[
local function inspect(owner)
    local status = owner.active
    owner.data:save()
    local unrelated = owner
end
]], { unrelated = 'any' })

check([[
---@class Device
---@field profile Basket
---@field id integer
local function inspect(owner)
    local id = owner.id
    owner.profile:save()
    local supported = owner
end
]], { supported = 'Device~' })

local crowded = {}
for index = 1, 31 do
    crowded[index] = '---@class Rival{}\n---@field data Bin\n' % { index }
end
check(table.concat(crowded) .. [[
local function inspect(owner)
    owner.data:save()
    local unresolved = owner
end
]], { unresolved = 'any' })


local combined = [[
---@class Entity
local Entity = {}
function Entity:valid() end
---@class Object: Entity
local Object = {}
function Object:valid() end
---@class Actor: Entity
---@field alive boolean
local Actor = {}
]]
check(combined .. [[
---@param data any
local function inspect(data)
    local candidate = data
    if not candidate:valid() or not candidate.alive then return end
    local actor = candidate
    local flag = candidate.alive
    local unused = data
    local ok = unused.alive
    local direct = data
    direct:valid()
end
]], { actor = 'Actor~', flag = 'true~', unused = 'any', direct = 'any' })

check(combined .. [[
---@param data any
local function inspect(data)
    local candidate = data
    candidate:valid()
    local ok = candidate['alive']
    local actor = candidate
end
]], { actor = 'Actor~' })

check(combined .. [[
---@class Rival: Entity
---@field alive boolean
---@param data any
local function inspect(data)
    local candidate = data
    candidate:valid()
    local ok = candidate.alive
    local actor = candidate
end
]], { actor = 'any' })

check(combined .. [[
---@param data any
local function inspect(data, key)
    local original = data
    local target = original
    target.alive = true
    original:valid()
    local ok = original.alive
    local written = original
end
]], { written = 'any' })

check(combined .. [[
---@param data any
local function inspect(data)
    local candidate = data
    candidate:valid()
    local ok = candidate.alive
    local other = candidate.missing
    local conflict = candidate
end
]], { conflict = 'any' })

check(combined:gsub('field alive', 'field private alive') .. [[
---@param data any
local function inspect(data)
    local candidate = data
    candidate:valid()
    local ok = candidate.alive
    local private = candidate
end
]], { private = 'any' })

check(combined .. [[
---@param data any
local function inspect(data, key)
    local candidate = data
    candidate:valid()
    local ok = candidate[key]
    local dynamic = candidate
    local typed = data
    if type(typed) == 'table' then
        local state = typed.alive
    end
    typed:valid()
    local guarded = typed
end
]], { dynamic = 'any', guarded = 'any' })

check(combined .. [[
---@class Inventory: Entity
---@field alive boolean
local Inventory = {}
function Inventory:identify() end
---@param data any
local function inspect(data)
    local candidate = data
    candidate:identify()
    local active = candidate.alive
    local specific = candidate
    ---@type any
    local locked = data
    locked:valid()
    local ok = locked.alive
    local annotated = locked
end
]], { specific = 'Inventory~', annotated = 'any' })

check(combined .. [[
---@param data any
local function inspect(data, key)
    local candidate = data
    local alias = (candidate)
    alias[key] = replacement
    candidate:valid()
    local active = candidate.alive
    local dynamic = candidate
end
]], { dynamic = 'any' })

TEST_FRAME(combined .. [[
---@param input any
local function run(input)
    local subject = input
    subject:valid()
    local active = subject.alive
end
]], function (_, uri, scope)
    local source = assert(scope:getDocument(uri)).text
    local offset = assert(source:find('local subject', 1, true)) + 6
    ---@async
    local function view()
        return assert(ls.feature.hover(uri, offset)).items[1].label
    end
    local rival = uri .. '.rival.lua'
    local parse = require 'parser'.parse
    lt.assertEquals(view(), 'local subject: Actor~')
    scope.vm:publish(rival, parse('---@class Rival: Entity\n---@field alive boolean\n'))
    lt.assertEquals(view(), 'local subject: any')
    scope.vm:publish(rival, parse('---@class Rival: Entity\n---@field private alive boolean\n'))
    lt.assertEquals(view(), 'local subject: Actor~')
    scope.vm:publish(rival, nil)
    lt.assertEquals(view(), 'local subject: Actor~')
end)

local accounts = [[
---@class Storage
---@field cache table<string, any>
local Storage = {}
---@param key string
---@return integer
function Storage:get(key) end
---@class Service
---@field cache Storage
local Service = {}
---@return string
function Service:serve() end
]]

check(accounts .. [[
local function inspect(data)
    local item = data.user
    if not item then return end
    local owner = item
    local child = item.cache
    local count = item.cache:get('key')
    local entry = data['client']
    local plain = entry
    local name = entry:serve()
    local source = data
    local other = data.user
end
]], { owner = 'Service~', child = 'Storage~', count = 'integer~', plain = 'Service~', name = 'string~', source = 'any', other = 'any' })

check(accounts .. [[
local function inspect(data)
    local item = data:load()
    local result = item:serve()
    local current = item
    local _, nextItem = data:load()
    nextItem:serve()
    local later = nextItem
end
]], { current = 'Service~', result = 'string~', later = 'any' })

check(accounts .. [[
---@class Closed
local Closed = {}
---@param typed Closed
---@param unknown unknown
local function inspect(typed, unknown, data, key)
    local missing = typed.entry
    missing:serve()
    local unknownEntry = unknown.entry
    unknownEntry:serve()
    local dynamic = data[key]
    dynamic:serve()
    local noGlobal = absent.entry
    noGlobal:serve()
    local redefined = data.client
    redefined = data.other
    redefined:serve()
    ---@type any
    local explicit = data.user
    explicit:serve()
    local guarded = data.admin
    if type(guarded) == 'table' then guarded:serve() end
    local locked = missing
    local broad = unknownEntry
    local byKey = dynamic
    local global = noGlobal
    local changed = redefined
    local annotated = explicit
    local outside = guarded
end
]], { locked = 'any', broad = 'any', byKey = 'any', global = 'any', changed = 'any', annotated = 'any', outside = 'any' })

check(accounts .. [[
local function inspect(data, extra, key)
    local alias = data
    alias.user = make()
    local changed = data.user
    changed:serve()
    local result = changed
    extra[key] = make()
    local dynamic = extra.user
    dynamic:serve()
    local mutated = dynamic
    local item = data.peer
    item:serve()
    local valid = item
end
]], { result = 'any', mutated = 'any', valid = 'Service~' })

TEST_FRAME(accounts .. [[
local function run(data)
    local candidate = data.client
    local child = candidate.cache
    local count = child:get('foo')
    local result = candidate:serve()
    return count
end
]], function (_, uri, scope)
    local code = assert(scope:getDocument(uri)).text
    local start = assert(code:find('local candidate', 1, true)) + 6
    local hover = assert(ls.feature.hover(uri, start))
    lt.assertEquals(hover.items[1].label, 'local candidate: Service~')
    local point = assert(code:find('candidate:serve', 1, true)) + 10
    local defs = ls.feature.definition(uri, point)
    lt.assertEquals(#defs, 1)
    lt.assertEquals(defs[1].uri, uri)
    local labels = {}
    for _, entry in ipairs(ls.feature.completion(uri, point - 1)) do
        labels[entry.label:match('^%w+')] = true
    end
    assert(labels.serve)
    local rival = scope.uri / 'also.lua'
    scope.vm:publish(rival, require 'parser'.parse([[
---@class Alternative
---@field cache Storage
local Alternative = {}
function Alternative:serve() end
]]))
    lt.assertEquals(assert(ls.feature.hover(uri, start)).items[1].label, 'local candidate: any')
    scope.vm:publish(rival, nil)
    lt.assertEquals(assert(ls.feature.hover(uri, start)).items[1].label, 'local candidate: Service~')
end)

check(accounts .. [[
---@class Reject
---@field load fun(): string
local function inspect(data)
    local item = data:load()
    item:serve()
    local unchanged = item
end
]], { unchanged = 'any' })

check(accounts .. [[
local function inspect(input)
    if not input then return end
    local child = input.item
    child:serve()
    local kept = child
    do
        local child = input.item
        local hidden = child
    end
end
]], { kept = 'Service~', hidden = 'any' })

check(accounts .. [[
local function inspect(data)
    local item = data.user
    local function replace()
        item = data.next
    end
    item:serve()
    local captured = item
    local strong = data.help
    strong:serve()
    local alias = strong
    local function look()
        local child = alias
        return child
    end
end
]], { captured = 'any', alias = 'Service~', child = 'Service~' })

check(accounts .. [[
local function recurse()
    local input = recurse()
    local item = input.child
    item:serve()
    return item
end
local result = recurse()
]], { result = 'any' })

check(accounts .. [[
local function read(data)
    local item = data.user
    item:serve()
    local function second()
        data.user = nil
    end
    local current = item
    local sub = data.child
    sub:serve()
    local present = sub
end
]], { current = 'any', present = 'Service~' })
