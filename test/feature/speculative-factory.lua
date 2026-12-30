local objects = [[
---@class Account
---@field id integer
local Account = {}
function Account:save() end
---@class Profile
---@field name string
local Profile = {}
---@type Account, Profile
local account, profile
]]
local registry = [[
---@class Registry
---@field builders table
local Registry = {}
function Registry:init()
    self.builders = {
        account = function () return account end,
        ['profile'] = function () return profile end,
    }
end
]]
local cache = [[
---@class Cache
---@field registry Registry
---@field values table<string, any>
local Cache = {}
---@param key string
---@return any
function Cache:lookup(key)
    local result = self.values[key]
    if result == nil then
        local make = self.registry.builders[key]
        result = make(self)
        self.values[key] = result
    end
    return result
end
---@type Cache
local cache
]]

---@async
local function check(text, cases)
    TEST_FRAME(objects .. text, function (_, uri, scope)
        local source = assert(scope:getDocument(uri)).text
        for name, expected in pairs(cases) do
            local offset = assert(source:find('local ' .. name .. ' =', 1, true), name) + 6
            local hover = assert(ls.feature.hover(uri, offset), name)
            lt.assertEquals(hover.items[1].label, 'local ' .. name .. ': ' .. expected, name)
        end
    end)
end

check([[
local builders = { player = function () return account end }
---@return any
local function create(key)
    return builders[key]()
end
local client = create('player')
]], { client = 'Account~' })

check(registry .. [[
---@type Registry
local registry
---@return any
local function create(key)
    return registry.builders[key]()
end
local client = create('account')
]], { client = 'Account~' })

check(registry .. cache .. [[
local first = cache:lookup('account')
local second = cache:lookup('profile')
local number = cache:lookup('account').id
local absent = cache:lookup('other')
---@type string
local key
local dynamic = cache:lookup(key)
---@type table
local declared = cache:lookup('account')
]], {
    first = 'Account~',
    second = 'Profile~',
    number = 'integer~',
    absent = 'any',
    dynamic = 'any',
    declared = 'table',
})

local direct = [[
local factories = {
    one = function () return account end,
    [2] = function () return profile end,
}
---@return any
local function find(key)
    return factories[key]()
end
]]
check(direct .. [[
local one = find('one')
local two = find(2)
local none = find('2')
]], { one = 'Account~', two = 'Profile~', none = 'any' })

local read = [[
local value = cache:lookup('account')
]]
for _, code in ipairs {
    cache:gsub('builders%[key%]', 'builders["account"]'),
    cache:gsub('self.values%[key%] = result', 'self.other[key] = result'),
    cache:gsub('result == nil', 'result ~= nil'),
    cache:gsub('result = make%(self%)', 'result = make(self)\n        result = nil'),
    cache:gsub('local make =', 'key = "profile"\n        local make ='),
    (cache:gsub('return result', 'return result, true')),
} do
    check(registry .. code .. read, { value = 'any' })
end
check(registry .. cache .. [[
function Registry:replace()
    self.builders = {}
end
]] .. read, { value = 'any' })
check(registry .. cache .. [[
function Registry:replace(key)
    self.builders[key] = function () return profile end
end
]] .. read, { value = 'any' })
check(direct .. [[
factories.one = function () return profile end
local value = find('one')
]], { value = 'any' })
check(direct:gsub('return any', 'return Profile') .. [[
local value = find('one')
]], { value = 'Profile' })

for _, change in ipairs {
    direct:gsub('%[2%]', "['one']"),
    direct:gsub('%[2%]', '[key]'),
    direct:gsub('function %(%) return account', 'function (user) return account'),
    direct:gsub('return account', 'return find("one")'),
    direct:gsub('return account', 'return "text"'),
    direct:gsub('return any', 'generic T\n---@return any'),
    (direct .. 'local alias = factories\n'),
} do
    check(change .. 'local value = find("one")', { value = 'any' })
end
check(registry .. [[
---@class Foreign
---@field builders table
local Foreign = {}
]] .. cache:gsub('registry Registry', 'registry Foreign') .. read, { value = 'any' })
check(registry .. cache:gsub('result == nil', 'not result') .. read, { value = 'Account~' })

TEST_FRAME(objects .. registry .. cache .. [[
local user = cache:lookup('account')
user:save()
user:missing()
]], function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local colon = assert(text:find('user:save', 1, true)) + 4
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, colon)) do
        if item.label:match('^save') then found = true end
    end
    assert(found)
    local defs = ls.feature.definition(uri, colon + 1)
    lt.assertEquals(#defs, 1)
    lt.assertEquals(defs[1].uri, uri)
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(not diag.code:match('^type%-'), diag.code)
    end
end)

local parse = require 'parser'.parse
local vm = ls.vm.create()
local client = parse([[
---@type Cache
local data
return data:lookup('account')
]])
local returned
for node, kind in ipairs(client.kind) do
    if kind == 'return' then returned = client.first[node] end
end
local target = assert(returned)
vm:publish('reader', client)
vm:publish('getter', parse(cache))
local function publishFactory(value)
    vm:publish('source', parse(objects .. [[
---@alias(transparent) User Account
---@type User
local user
---@class Registry
---@field builders table
local Registry = {}
---@class Registry
---@param register fun(self: Registry)
local function setup(register) end
setup(function(self)
    self.builders = { account = function () return ]] .. value .. [[ end }
end)
]]))
end
---@async
local function expect(expected)
    local result, complete = vm:evaluate('reader', target)
    assert(complete)
    lt.assertEquals(ls.vm.viewValue(result), expected)
end
publishFactory('user')
expect('Account~')
publishFactory('profile')
expect('Profile~')
vm:publish('other', parse([[
---@type Registry
local r
r.builders[key] = replace
]]))
expect('any')
vm:publish('other', nil)
expect('Profile~')
vm:publish('source', nil)
expect('any')
