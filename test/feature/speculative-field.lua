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

local panel = [[
---@class Panel
local Panel = {}
function Panel:init(child)
    self.child = child
end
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
---@class Container
local Container = {}
function Container:init(parent)
    self.component = parent:getChild()
end
function Container:show()
    local component = self.component
    self.component:select('a')
end
]], { component = 'Element~' })

check([[
---@class Cycle
local Cycle = {}
function Cycle:init()
    self.component = self.component:getChild()
end
function Cycle:show()
    local cycle = self.component
    self.component:select('a')
end
]], { cycle = 'any' })

local functionBody = [[
function Panel:read()
    local view = self.child
    self.child:show()
    return view
end
function Panel:choose()
    local function choose()
        local code = self.child:select('a')
        return code
    end
    return choose()
end
]]

check(panel .. functionBody .. [[
---@class Slot
local Slot = {}
function Slot:init(child)
    self.child = child
end
function Slot:use()
    self.child:equip()
    local tool = self.child
end
]], { view = 'Element~', code = 'integer~', tool = 'Tool~' })

check(panel .. [[
function Panel:show()
    self.child:show()
    local shared = self.child
end
]], { shared = 'any' })

check(panel .. [[
function Panel:read()
    self.child:select('a')
    self.child:equip()
    local value = self.child
end
]], { value = 'any' })

check(panel .. [[
function Panel:replace(child)
    self.child = child
end
]] .. functionBody, { view = 'any' })

check(panel .. [[
function Panel:replace(key, value)
    self[key] = value
end
]] .. functionBody, { view = 'any' })

check(panel .. [[
function Panel:replace(self)
    self.child:select('a')
end
function Panel:show()
    local other = self.child
end
]], { other = 'any' })

check(panel:gsub('class Panel', 'class Panel\n---@field child any') .. functionBody, { view = 'any' })
check(panel:gsub('class Panel', 'class Panel\n---@field child Tool') .. functionBody, { view = 'Tool' })
check(panel:gsub('self.child = child', '---@type any\n    self.child = child') .. functionBody, { view = 'any' })
check(panel .. [[
function Panel:replace(other)
    self = other
    self.child:select('a')
end
function Panel:read()
    local clean = self.child
end
]], { clean = 'any' })
check(panel .. [[
function Panel:replace(child)
    self.child = child
    local active = self.child
    self.child:select('a')
end
]], { active = 'any' })
check([[
---@class Base
---@field child any
]] .. panel:gsub('class Panel', 'class Panel: Base') .. functionBody, { view = 'any' })

check(panel .. [[
function Panel:guard()
    if not self.child then return end
    self.child:select('a')
    local guarded = self['child']
end
]], { guarded = 'Element~' })

TEST_FRAME(types .. panel .. [[
function Panel:read()
    local handle = self.child
    self.child:select(false)
    return handle
end
]], function (_, uri, scope)
    local source = assert(scope:getDocument(uri)).text
    local colon = assert(source:find('self.child:select', 1, true)) + 10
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
    local offset = assert(source:find('local handle', 1, true)) + 6
    local rival = uri .. '.other.lua'
    local parse = require 'parser'.parse
    scope.vm:publish(rival, parse([[
---@class Other
local Other = {}
function Other:select(name) end
]]))
    lt.assertEquals(assert(ls.feature.hover(uri, offset)).items[1].label, 'local handle: any')
    scope.vm:publish(rival, nil)
    lt.assertEquals(assert(ls.feature.hover(uri, offset)).items[1].label, 'local handle: Element~')
end)

local parse = require 'parser'.parse
local vm = ls.vm.create()
local function put(uri, script)
    local ast = parse(script)
    lt.assertEquals(ast.errors, {})
    vm:publish(uri, ast)
    return ast
end
put('panel', types .. panel .. functionBody)
local childSource = [[
---@class ChildPanel: Panel
local Child = {}
---@type ChildPanel
local child
local function read()
    return child.child
end
]]
local reader = put('child', childSource)
---@async
local function selected(ast, expected)
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' then
            local result, complete = vm:evaluate('child', ast.first[node])
            assert(complete)
            lt.assertEquals(ls.vm.viewValue(result), expected)
        end
    end
end
selected(reader, 'Element~')
put('panel', types .. panel)
selected(reader, 'any')
put('panel', types .. panel .. functionBody)
selected(reader, 'Element~')
selected(put('child', childSource .. [[
function Child:init(value)
    self.child = value
end
]]), 'any')
selected(put('child', childSource:gsub('local Child', '---@field child Tool\nlocal Child')), 'Tool')
selected(put('child', [[
---@type Panel
local panel
return panel.child
]]), 'Element~')
selected(put('child', [[
---@return ChildPanel
local function make() end
---@class ChildPanel: Panel
local Child = make()
function Child:get()
    self.child:equip()
    return self.child
end
]]), 'Tool~')
put('panel', types:gsub('class Element', 'class(local) Element') .. panel .. functionBody)
selected(put('child', childSource), 'any')
