local types = [[
---@class Element
local Element = {}
---@param name string
---@return integer
function Element:select(name) end
function Element:show() end
---@class Tool
local Tool = {}
function Tool:show() end
function Tool:equip() end
]]

---@async
local function check(script, cases)
    TEST_FRAME(types .. script, function (_, uri, scope)
        local source = assert(scope:getDocument(uri)).text
        for name, expected in pairs(cases) do
            local offset = assert(source:find('local ' .. name .. ' =', 1, true), name) + 6
            local hover = assert(ls.feature.hover(uri, offset), name)
            lt.assertEquals(hover.items[1].label, 'local ' .. name .. ': ' .. expected, name)
        end
    end)
end

check([[
---@param handler fun(client: any)
local function on(handler) end
on(function (x)
    x:select('name')
    local automatic = x
end)
on(
    ---@param x any
    function (x)
        x:select('name')
        local explicit = x
    end
)
---@param handler fun(client: Tool)
local function known(handler) end
known(function (x)
    x:select('name')
    local typed = x
end)
]], { automatic = 'Element~', explicit = 'any', typed = 'Tool' })

---@async
local function argument(body, cases)
    check([[
local service = {}
---@param count integer
---@param object Element
function service.draw(count, object) end
---@param object Tool
function service:use(object) end
]] .. body, cases)
end

argument([[
local function setup(user, value)
    service.draw(2, user)
    service:use(value)
    local owner = user
    local tool = value
end
]], { owner = 'Element~', tool = 'Tool~' })

argument([[
---@param user any
local function setup(user)
    service.draw(2, user)
    local explicit = user
end
]], { explicit = 'any' })

argument([[
local function setup(user)
    service.draw(2, user)
    service:use(user)
    local conflict = user
end
]], { conflict = 'any' })

argument([[
local function setup(user)
    service.draw(2, user)
    user = "updated"
    local reset = user
end
]], { reset = "'updated'" })

argument([[
local function setup(user)
    service.(user)
    local incomplete = user
end
]], { incomplete = 'any' })

argument([[
---@overload fun(object: Tool)
---@param object Element
function service.choose(object) end
---@param object Element?
function service.maybe(object) end
---@generic T: Element
---@param object T
function service.generic(object) end
local function setup(a, b, c, d, e)
    service.choose(a)
    service.maybe(b)
    service.generic(c)
    if type(d) == 'table' then service.draw(1, d) end
    local function nested() service:use(e) end
    local overload = a
    local optional = b
    local generic = c
    local guarded = d
    local captured = e
end
]], { overload = 'any', optional = 'any', generic = 'any', guarded = 'any', captured = 'any' })

argument([[
local function setup(user, self)
    service.use(service, user)
    service:draw(self)
    local dotted = user
    local colon = self
end
]], { dotted = 'Tool~', colon = 'Element~' })

argument([[
local function setup(user, obj)
    service.draw(1, user)
    user:show()
    service:use(obj)
    obj:select('name')
    local ambiguous = user
    local own = obj
end
]], { ambiguous = 'Element~', own = 'Element~' })

argument([[
local function setup(user)
    service.draw(1, user)
    local known = user
end
setup(1)
]], { known = '1' })

TEST_FRAME(types .. [[
---@class View
local View = {}
---@param item Element
function View:add(item) end
function View:init(item)
    self.current = item
    self:add(item)
end
function View:paint()
    local target = self.current
    self.current:select(false)
end
View:init(42)
]], function (_, uri, scope)
    local source = assert(scope:getDocument(uri)).text
    local offset = assert(source:find('local target', 1, true)) + 6
    lt.assertEquals(assert(ls.feature.hover(uri, offset)).items[1].label, 'local target: Element~')
    local colon = assert(source:find('self.current:select', 1, true)) + 12
    local members = {}
    for _, item in ipairs(ls.feature.completion(uri, colon)) do
        members[item.label:match('^%w+')] = true
    end
    assert(members.select and members.show and not members.equip)
    local defs = ls.feature.definition(uri, colon + 1)
    lt.assertEquals(#defs, 1)
    lt.assertEquals(defs[1].uri, uri)
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(not diag.code:match('^type%-'), diag.code)
    end
end)

argument([[
---@type Element
local fallbackItem
---@class Group
local Group = {}
function Group:init(item, fallback)
    service.draw(1, item)
    if fallback then
        self.active = fallbackItem
    else
        self.active = item
    end
end
function Group:select()
    local active = self.active
end
]], { active = 'Element' })

local parse = require 'parser'.parse
local vm = ls.vm.create()
local reader = parse([[
local function widget(item)
    api.draw(item)
    local chosen = item
end
]])
vm:publish('reader', reader)
local node
for id, kind in ipairs(reader.kind) do
    if kind == 'read' and reader.data[id] == 'item' then node = id end
end
local target = assert(node)
---@async
local function expect(input, expected, classes)
    local declaration = [[
api = {{}}
---@param value {input}
function api.draw(value) end
]]
    vm:publish('api', parse((classes or types) .. declaration % { input = input }))
    local value, ready = vm:evaluate('reader', target)
    assert(ready)
    lt.assertEquals(ls.vm.viewValue(value), expected)
end
expect('Element', 'Element~')
expect('Tool', 'Tool~')
expect('any', 'any')
expect('Element', 'any', [[
---@class(local) Element
local Element = {}
]])
