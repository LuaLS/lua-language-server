local config = {
    ['Lua.diagnostics.neededFileStatus'] = {
        ['type-param-mismatch'] = 'Any',
        ['cats-type-argument-count'] = 'Any',
        ['missing-parameter'] = 'Any',
    },
}

---@async
local function diagnostics(uri, source)
    local errors = {}
    for _, issue in ipairs(ls.feature.diagnostic(uri)) do
        if config['Lua.diagnostics.neededFileStatus'][issue.code] then
            errors[#errors+1] = { issue.code, source:sub(issue.start+1, issue.finish) }
        end
    end
    table.sort(errors, function (a, b) return a[1] < b[1] end)
    return errors
end

TEST_FRAME([[
---@class Box<T>
---@overload fun(value: T): Box<T>
---@overload fun(): Box<T>
local make = {}
local one = make(1<??>)
local other = make('ok')
local empty = make(<??>)
---@type Box<integer>
local fixed
fixed('bad')
---@type Box
local invalid
]], function (marks, uri, scope)
    local ast = assert(scope:awaitSnapshot(uri))
    local source = assert(scope:getDocument(uri)).text
    for i, mark in ipairs(marks['?']) do
        local help = assert(ls.feature.calls.help(scope, uri, ast, source, mark[1]))
        lt.assertEquals(#help.signatures, 2)
        local active = help.signatures[help.activeSignature+1]
        lt.assertEquals(#active.parameters, 2-i)
    end
    lt.assertEquals(diagnostics(uri, source), {
        { 'cats-type-argument-count', 'Box' },
        { 'type-param-mismatch', "'bad'" },
    })
end, config)

TEST_FRAME([[
---@class Child<T: number = integer>: Parent<T>
local make = {}
local a = make(1<??>)
local b = make('bad')
local c = make()
]], function (marks, uri, scope)
    scope:buildRoots({})
    local parent = scope.roots[1].uri / 'parent.lua'
    local library <close> = ls.file.setServerText(parent, [[
---@class Parent<A>
---@overload fun(value: A): self
---@overload fun(): self
local parent = {}
]])
    assert(scope:awaitSnapshot(parent))
    local ast = assert(scope:awaitSnapshot(uri))
    local source = assert(scope:getDocument(uri)).text
    local help = assert(ls.feature.calls.help(scope, uri, ast, source, marks['?'][1][1]))
    lt.assertEquals(help.signatures[help.activeSignature+1].parameters[1].label, 'value')
    lt.assertEquals(diagnostics(uri, source), {
        { 'type-param-mismatch', "'bad'" },
    })
    scope.vm:publish(parent, nil)
    scope.vm:flushPublications()
end, config)

TEST_FRAME([[
Alias('bad'<??>)
]], function (marks, uri, scope)
    scope:buildRoots({})
    local factory = scope.roots[1].uri / 'factory.lua'
    local library <close> = ls.file.setServerText(factory, [[
---@meta
---@class Factory
---@overload fun(id: integer): string
Build = {}
Alias = Build
function Build.count() end
]])
    assert(scope:awaitSnapshot(factory))
    local ast = assert(scope:awaitSnapshot(uri))
    local source = assert(scope:getDocument(uri)).text
    local help = assert(ls.feature.calls.help(scope, uri, ast, source, marks['?'][1][1]))
    lt.assertEquals(#help.signatures, 1)
    lt.assertEquals(help.signatures[1].parameters[1].label, 'id')
    lt.assertEquals(diagnostics(uri, source), { { 'type-param-mismatch', "'bad'" } })
    scope.vm:publish(factory, nil)
    scope.vm:flushPublications()
end, config)

TEST_FRAME([[
---@class Component<T>
local Component = {}
local transform = {}
---@class transform.PositionInstance
---@field x number

---@class transform.Position: Component<transform.PositionInstance>
transform.Position = {}

---@generic T
---@param component Component<T>
---@return T?
local function get(component) end

local <?pos?> = get(transform.Position)
if pos then print(pos.<?x?>) end
get(42)
]], function (marks, uri, scope)
    local source = assert(scope:getDocument(uri)).text
    local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
    lt.assertEquals(hover.items[1].label, 'local pos: transform.PositionInstance | nil')
    local targets = ls.feature.definition(uri, marks['?'][2][1])
    lt.assertEquals(#targets, 1)
    lt.assertEquals(targets[1].uri, uri)
    lt.assertEquals(targets[1].range[1], assert(source:find('x number', 1, true)) - 1)
    lt.assertEquals(diagnostics(uri, source), { { 'type-param-mismatch', '42' } })
end, config)

TEST_FRAME([[
---@class Component<T>
local Component = {}
---@class IntComponent: Component<integer>
local IntComponent = {}
---@generic T
---@param value T
---@param component Component<T>
---@return T
local function put(value, component) end

put(1, IntComponent)
put('wrong', IntComponent)
]], function (_, uri, scope)
    lt.assertEquals(diagnostics(uri, assert(scope:getDocument(uri)).text), {
        { 'type-param-mismatch', 'IntComponent' },
    })
end, config)

TEST_FRAME([[
---@class Vehicle
local Vehicle = {}
---@class VehicleColor
---@generic T
---@param name `T`Color
---@return T
local function color(name) end

local <?a?> = color('Vehicle')
local <?b?> = color(Vehicle)
]], function (marks, uri, scope)
    lt.assertEquals(diagnostics(uri, assert(scope:getDocument(uri)).text), {
        { 'type-param-mismatch', 'Vehicle' },
    })
    local a = assert(ls.feature.hover(uri, marks['?'][1][1]))
    local b = assert(ls.feature.hover(uri, marks['?'][2][1]))
    lt.assertEquals(a.items[1].label, 'local a: VehicleColor')
    lt.assertEquals(b.items[1].label, 'local b: any')
end, config)

TEST_FRAME([=[
---@class Component
local Component = {}
local transform = {}
---@class transform.Position: Component
transform.Position = {}

---@class transform.PositionInstance
---@field x number

--[[@@@ alias(transparent) InstanceOf<T>
    return lua.type(T:valueType() .. 'Instance')
]]

---@generic T: Component
---@param component T
---@return InstanceOf<T>?
local function resolve(component) end

local Alias = transform.Position
local <?direct?> = resolve(transform.Position)
local <?alias?> = resolve(Alias)
if direct then print(direct.<?x?>) end
resolve('transform.Position')
]=], function (marks, uri, scope)
    local source = assert(scope:getDocument(uri)).text
    for i, name in ipairs { 'direct', 'alias' } do
        local hover = assert(ls.feature.hover(uri, marks['?'][i][1]))
        lt.assertEquals(hover.items[1].label, 'local {}: transform.PositionInstance | nil' % { name })
    end
    local targets = ls.feature.definition(uri, marks['?'][3][1])
    lt.assertEquals(#targets, 1)
    lt.assertEquals(targets[1].uri, uri)
    lt.assertEquals(targets[1].range[1], assert(source:find('x number', 1, true)) - 1)
    lt.assertEquals(diagnostics(uri, source), { { 'type-param-mismatch', "'transform.Position'" } })
end, config)

TEST_FRAME([=[
---@class Component
local Component = {}
---@class Position: Component
local Position = { magic = 120 }
---@class PositionInstance
---@field x number
---@class Other
local Other = {}

--[[@@@ alias(transparent) InstanceOf<T>
    return lua.type(T:valueType() .. 'Instance')
]]

---@generic T: Component
---@param component T
---@return InstanceOf<T>?
local function resolve(component) end

---@generic T: Component
---@param component T
---@return T, T['magic']
local function read(component) end

local <?pos?> = resolve(Position)
local copy, <?magic?> = read(Position)
local <?original?> = copy.magic
resolve(Other)
]=], function (marks, uri, scope)
    for i, label in ipairs { 'pos: PositionInstance | nil', 'magic: 120', 'original: 120' } do
        local hover = assert(ls.feature.hover(uri, marks['?'][i][1]))
        lt.assertEquals(hover.items[1].label, 'local ' .. label)
    end
    lt.assertEquals(diagnostics(uri, assert(scope:getDocument(uri)).text), { { 'type-param-mismatch', 'Other' } })
end, config)
