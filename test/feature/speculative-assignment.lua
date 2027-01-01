local types = [[
---@class Box<T>
---@field content T
local Box = {}

---@class Element
local Element = {}
function Element:select(name) end
function Element:show() end

---@class Tool
local Tool = {}
function Tool:show() end
function Tool:equip() end
]]

local sample = [[
---@class Parent
---@field root Element
local Parent = {}

---@class View: Parent
local View = {}
function View:setup(ui)
    self.root = ui
    self.current = ui
    local original = ui
end
function View:paint()
    local inside = self.current
end

---@class Window: View
local Window = {}
function Window:paint()
    local inheritedRoot = self.root
end
---@type View
local view
local outside = view.current
---@type Window
local window
local beyond = window.current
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

check(sample, {
    original = 'Element~',
    inside = 'Element~',
    outside = 'Element~',
    inheritedRoot = 'Element',
    beyond = 'Element~',
})
check(sample:gsub('function Window:paint', [[
function Window:setup(input)
    self.current = input
end
function Window:paint]]), { outside = 'Element~', beyond = 'any' })
check(sample:gsub('self.root = ui', 'ui:equip()\n    self.root = ui'), { original = 'Tool~' })
check(sample:gsub('self.root = ui', 'local store = self\n    store.root = ui'), { original = 'any' })
check(sample:gsub('self.root = ui', 'self.root = ui\n    local read = self.root'), { original = 'Element~', read = 'Element~' })
check(sample:gsub('field root Element', 'field [string] Element'):gsub('self.root', 'self.string'), { original = 'any' })
check('---@alias MyElement Element\n' .. sample:gsub('root Element', 'root MyElement'), { original = 'Element~' })
check('---@alias MyElement Original\n---@alias Original Element\n' .. sample:gsub('root Element', 'root MyElement'), { original = 'Element~' })
check('---@alias MyElement Element | Tool\n' .. sample:gsub('root Element', 'root MyElement'), { original = 'any' })
check('---@alias MyElement MyElement\n' .. sample:gsub('root Element', 'root MyElement'), { original = 'any' })
check(sample:gsub('self.root = ui', "self['root'] = (ui)"), { inside = 'Element~' })
check(sample:gsub('function View:setup', '---@param ui Tool\nfunction View:setup'), { original = 'Tool' })

check(sample:gsub('self.root = ui', 'ui = ui or {}\n    self.root = ui'), { original = 'truly | {}' })

for _, change in ipairs {
    { 'field root Element', 'field root? Element' },
    { 'field root Element', 'field root Element | Tool' },
    { 'field root Element', 'field root Element | nil' },
    { 'field root Element', 'field root Missing' },
    { 'field root Element', 'field private root Element' },
    { 'field root Element', 'field (readonly) root Element' },
    { 'field root Element', 'field (get) root Element' },
    { 'field root Element', 'field (set) root Element' },
    { 'field root Element', 'field root Box<Element>' },
    { 'field root Element', 'field root Element\n---@field current Element' },
    { 'field root Element', 'field root Element\n---@field current Tool' },
    { 'field root Element', 'field [string] Element' },
    { 'field root Element', 'field root string' },
    { 'self.root = ui', 'self[ui] = ui' },
    { 'self.root = ui', 'self.other, self.root = ui' },
    { 'self.root = ui', 'self.root = ui or {}' },
    { 'self.root = ui', 'if ui then self.root = ui end' },
    { 'self.root = ui', 'local function save() self.root = ui end' },
    { 'self.root = ui', 'local function reset() ui = nil end\n    self.root = ui' },
    { 'function View:setup', '---@param ui any\nfunction View:setup' },
} do
    check(sample:gsub(change[1], change[2]), { original = 'any' })
end

TEST_FRAME(types .. sample .. [[
view:setup(42)
view.current:select(false)
]], function (_, uri, scope)
    local source = assert(scope:getDocument(uri)).text
    local offset = assert(source:find('view.current:select', 1, true)) + 13
    local defs = ls.feature.definition(uri, offset)
    lt.assertEquals(#defs, 1)
    lt.assertEquals(defs[1].range[1], assert(source:find('select', 1, true)) - 1)
    local found = {}
    for _, entry in ipairs(ls.feature.completion(uri, offset - 1)) do
        found[entry.label:match('^%w+')] = true
    end
    assert(found.select and found.show and not found.equip)
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        assert(diagnostic.code ~= 'type-assign-mismatch' and diagnostic.code ~= 'type-param-mismatch', diagnostic.code)
    end
end)

TEST_FRAME([[
---@type Control
local view
local target = view.current
]], function (_, uri, scope)
    local parse = require 'parser'.parse
    local provider = scope.uri / 'provider.lua'
    local implementation = scope.uri / 'implementation.lua'
    local body = [[
---@class Control: Base
local Control = {}
function Control:setup(widget)
    self.root = widget
    self.current = widget
end
]]
    local base = [[
---@class Element
---@class Tool
---@class Base
---@field root Element
]]
    local document = assert(scope:getDocument(uri))
    local offset = assert(document.text:find('local target', 1, true)) + 6
    local function verify(text, expected) ---@async
        scope.vm:publish(provider, parse(text))
        local hover = assert(ls.feature.hover(uri, offset))
        lt.assertEquals(hover.items[1].label, 'local target: ' .. expected)
    end
    scope.vm:publish(implementation, parse(body))
    verify(base, 'Element~')
    verify(base:gsub('root Element', 'root Tool'), 'Tool~')
    verify(base:gsub('root Element', 'other Element'), 'any')
    verify(base, 'Element~')
    scope.vm:publish(implementation, nil)
    scope.vm:publish(provider, nil)
end)
