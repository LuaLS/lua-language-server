local snapshot = require 'parser'
local vm = ls.vm.create(true)
local uri = 'forward.lua'
local alias = [=[
--[[@@@ alias Factory<T, K>
return lua.signature(lua.member(lua.args.T, lua.args.K), { omitReceiver = true, returns = { lua.args.T } })
]]
]=]

---@async
local function evaluate(code)
    local ast = snapshot.parse(alias .. code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    local value, ready = vm:getMainReturn(uri)
    assert(ready, code)
    return ls.vm.expandAliases(value)
end

---@async
local function signature(code)
    local value, ready = evaluate(code)
    assert(ready and ls.vm.isSignature(value), code)
    return value
end

local declared = [[
---@class Widget
---@field setup fun(self: Widget, name: string, size?: integer, ...: boolean): false
---@type Factory<Widget, 'setup'>
local make
]]
local create = signature(declared .. 'return make')
lt.assertEquals(create.parameters[1].name, 'name')
lt.assertEquals(create.parameters[2].optional, true)
lt.assertEquals(assert(ls.vm.signatureParameterAt(create, 3)).type, 'boolean')
lt.assertEquals(#create.returns, 1)
lt.assertEquals(create.returns[1].type, 'Widget')
local widget = evaluate(declared .. "return make('demo')")
lt.assertEquals(ls.vm.viewValue(widget), 'Widget')

local method = [[
---@class Widget
local Widget = {}
---@generic A: string
---@param name A
---@param count? integer
function Widget:configure(name, count) end
---@type Factory<Widget, 'configure'>
local make
]]
local generic = signature(method .. 'return make')
lt.assertEquals(generic.parameters[1].name, 'name')
assert(generic.generics.A)
lt.assertEquals(generic.parameters[2].optional, true)
lt.assertEquals(ls.vm.viewValue((evaluate(method .. "return make('demo')"))), 'Widget')

local overloaded, ready = evaluate [[
---@class Widget
---@field setup fun(self: Widget, name: string)
---@field setup fun(self: Widget, count: integer)
---@type Factory<Widget, 'setup'>
local make
return make
]]
assert(ready and ls.vm.isOverloadSet(overloaded))
lt.assertEquals(#overloaded.signatures, 2)
for index, expected in ipairs { 'string', 'integer' } do
    local item = overloaded.signatures[index]
    lt.assertEquals(#item.parameters, 1)
    lt.assertEquals(item.parameters[1].type, expected)
    lt.assertEquals(item.returns[1].type, 'Widget')
end

for _, field in ipairs { '', '---@field setup integer', "---@field setup Factory<Widget, 'setup'>" } do
    local _, complete = evaluate('---@class Widget\n' .. field .. [[

---@type Factory<Widget, 'setup'>
local make
return make
]])
    lt.assertEquals(complete, false, field)
end

local explicit = signature [[
---@class Point
local Point = {}
---@param self Point
---@param x number
function Point.set(self, x) end
---@type Factory<Point, 'set'>
local make
return make
]]
lt.assertEquals(#explicit.parameters, 1)
lt.assertEquals(explicit.parameters[1].name, 'x')

local ordinary = signature [[
---@class Point
---@field build fun(x: number): boolean
---@type Factory<Point, 'build'>
local make
return make
]]
lt.assertEquals(#ordinary.parameters, 1)
lt.assertEquals(ordinary.parameters[1].name, 'x')

local custom = signature [=[
--[[@@@ alias Redirect<T>
return lua.signature(lua.member(lua.args.T, 'test'), { returns = { lua.type('boolean'), lua.args.T } })
]]
---@class Item
---@field test fun(self: Item, x: number): string
---@type Redirect<Item>
local check
return check
]=]
lt.assertEquals(custom.parameters[1].name, 'self')
lt.assertEquals(custom.returns[1].type, 'boolean')
lt.assertEquals(custom.returns[2].type, 'Item')

local library = 'library.lua'
local function install(constraint)
    vm:publish(library, snapshot.parse(([[
---@class Base
local Base = {}
---@generic V: %s
---@param arg V
function Base:configure(arg) end
]]):format(constraint)))
end
local inherited = [[
---@class Derived: Base
---@type Factory<Derived, 'configure'>
local make
]]
install('string')
local original = signature(inherited .. 'return make')
lt.assertEquals(original.uri, library)
lt.assertEquals(original.parameters[1].name, 'arg')
lt.assertEquals(ls.vm.viewValue((evaluate(inherited .. "return make('ok')"))), 'Derived')
---@async
local function constrainedType()
    local factory = signature(inherited .. 'return make')
    local node = factory.generics.V
    assert(type(node) == 'number')
    local constraint = ls.vm.evaluateType(vm, assert(factory.uri), node)
    return ls.vm.viewValue(constraint)
end
lt.assertEquals(constrainedType(), 'string')
install('integer')
lt.assertEquals(constrainedType(), 'integer')
vm:publish(library, nil)
local _, resolved = evaluate(inherited .. 'return make')
lt.assertEquals(resolved, false)

local overloadedResult = evaluate [[
---@class Options
---@field init fun(self: Options, value: integer)
---@field init fun(self: Options, value: string)
---@overload Factory<Options, 'init'>
local function open(...) end
return open('ok')
]]
lt.assertEquals(ls.vm.viewValue(overloadedResult), 'Options')
local classResult = evaluate [[
---@class Thing
---@field setup fun(self: Thing, value: string)
---@class Creator
---@overload Factory<Thing, 'setup'>
---@type Creator
local creator
return creator('demo')
]]
lt.assertEquals(ls.vm.viewValue(classResult), 'Thing')
