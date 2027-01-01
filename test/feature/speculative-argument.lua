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

check([[
---@class Root
local Root = {}
---@param target Element
---@param speed number
function Root:draw(_, target, speed) end
---@class Derived: Root
local Derived = {}
function Derived:draw(id, target, speed)
    local inherited = target
    local rate = speed
    target:show()
end
---@class Renamed: Root
local Renamed = {}
function Renamed:draw(id, other, speed)
    local different = other
end
---@class Short: Root
local Short = {}
function Short:draw(id, target)
    local changed = target
end
---@class Dot: Root
local Dot = {}
function Dot.draw(id, target, speed)
    local style = target
end
---@class Declared: Root
local Declared = {}
---@param target any
function Declared:draw(id, target, speed)
    local explicit = target
end
---@class Mutable: Root
local Mutable = {}
function Mutable:draw(id, target, speed)
    local unstable = target
    target = nil
end
]], {
    inherited = 'Element~', rate = 'number~', different = 'any', changed = 'any',
    style = 'any', explicit = 'any', unstable = 'any',
})

TEST_FRAME(types .. [[
---@class Child: Parent
local Child = {}
function Child:accept(item)
    local shown = <!item!>
    item:show()
end
Child:accept(false)
]], function (marks, uri, scope)
    local parent = uri .. '.parent.lua'
    local document = assert(scope:getDocument(uri))
    local read = assert(document:findSnapshotNode(marks['!'][1][1], 'read'))
    ---@async
    local function replace(input, expected)
        scope.vm:publish(parent, parse([[
---@class Parent
local Parent = {{}}
---@param item {}
function Parent:accept(item) end
]] % { input }))
        local value, ready = scope.vm:evaluate(uri, read)
        assert(ready)
        lt.assertEquals(ls.vm.viewValue(value), expected)
        local guard <close> = require 'vm.value-cache'.beginDiagnostic(scope.vm)
        local actual, complete = scope.vm:evaluate(uri, read)
        assert(complete)
        lt.assertEquals(ls.vm.viewValue(actual), 'any')
    end
    replace('Element', 'Element~')
    replace('Tool', 'Tool~')
    replace('any', 'any')
    scope.vm:publish(parent, nil)
end)

TEST_FRAME([[
---@class Child: Parent
local M = Class('Child')
Extends('Child', 'Parent')
function M:__init(_, item, data)
    local observed = <?item?>
    item:<?show?>()
end
]], function (marks, uri, scope)
    local provider = scope.uri / 'base.lua'
    scope.vm:publish(provider, parse(types .. [[
---@class Object
---@generic T
---@declareclass T: Object
---@param name `T`
---@return T
function Class(name) end
---@generic T, P
---@param name `T`
---@param base `P`
---@declareclass T: P
function Extends(name, base) end
---@class Actor: Element
local Actor = Class('Actor')
---@class Parent
---@field preview? boolean
local M = Class('Parent')
---@param item Actor
function M:__init(id, item, data)
    self.selected = item
end
]]))
    local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
    lt.assertEquals(hover.items[1].label, '(parameter) item: Actor~')
    local offset = marks['?'][2][1]
    local definitions = ls.feature.definition(uri, offset)
    lt.assertEquals(#definitions, 1)
    lt.assertEquals(definitions[1].uri, provider)
    local found = false
    for _, candidate in ipairs(ls.feature.completion(uri, offset)) do
        if candidate.label:match('^select') then found = true end
    end
    assert(found)
    scope.vm:publish(provider, nil)
end, { ['Lua.doc.privateName'] = { '__*' } })

check([[
---@class Left
local Left = {}
---@param item Element
function Left:pick(item) end
---@private
---@param item Element
function Left:hidden(item) end
---@param item? Element
function Left.render(item) end
---@param item Element
---@overload fun(item: number)
function Left:choose(item) end
---@class Right
local Right = {}
---@param item Tool
function Right:pick(item) end
---@class Both: Left, Right
local Both = {}
function Both:pick(item)
    local conflict = item
end
---@class Only: Left
local Only = {}
function Only:hidden(item)
    local private = item
end
function Only.render(item)
    local optional = item
end
function Only:choose(item)
    local overloaded = item
end
]], { conflict = 'any', private = 'any', optional = '(Element?)~', overloaded = 'any' })
