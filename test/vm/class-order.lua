local vm = ls.vm.create()
local uri = 'children.lua'

local function publish(file, code)
    local ast = require('parser').parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(file, ast)
end

publish('root.lua', [[
---@class Root
---@field name? string
---@field kind number
]])
local data = [[
---@class Data: Root
---@field name string
---@field kind integer
]]
publish('data.lua', data)
publish(uri, [[
---@class Bag: Data, Root
---@class Slot: Bag, Root
---@class Reverse: Root, Bag
---@class Unrelated
---@field kind boolean
---@class First: Unrelated, Bag
---@class Second: Bag, Unrelated
---@class Inline: Root, { kind: boolean }, Data
---@class Pending: Root, Missing, Data
---@class Direct: Root, Bag
---@field kind string
---@class Box<T>
---@field item T
---@class NumberBox: Box<number>
---@class TwoBoxes: Box<string>, NumberBox
---@class CircleA: CircleB
---@field kind string
---@class CircleB: CircleA
---@field kind boolean
---@class Circular: CircleA, CircleB
]])

---@async
local function named(name)
    return assert(ls.vm.asType(ls.vm.evaluateNamedType(vm, uri, name)))
end

---@async
local function check(name, expected, key)
    local value, complete = ls.vm.evaluateTypeField(vm, named(name), key or 'kind', uri)
    assert(complete, name)
    lt.assertEquals(ls.vm.viewValue(value), expected, name)
end

for _, name in ipairs { 'Slot', 'Reverse' } do
    check(name, 'string', 'name')
    check(name, 'integer')
    assert(ls.vm.canCast(named(name), named('Bag')))
    assert(vm:getClassFieldDefinitions(uri, name, 'kind')?['data.lua'])
    local value = named(name)
    assert(ls.vm.getTypeFieldCompletionNames(vm, value, uri).kind)
    local field = assert(require('vm.class-field').record(vm, value.classes, 'kind'))
    lt.assertEquals(ls.vm.viewValue(field.value), 'integer')
end
check('First', 'boolean')
check('Second', 'boolean')
check('Inline', 'boolean')
local _, ready = ls.vm.evaluateTypeField(vm, named('Pending'), 'kind', uri)
assert(not ready)
check('Direct', 'string')
check('TwoBoxes', 'string', 'item')
check('Circular', 'string')

publish('data.lua', '---@class Data: Root')
check('Slot', 'number')
assert(vm:getClassFieldDefinitions(uri, 'Reverse', 'kind')?['root.lua'])
publish('data.lua', data)
check('Reverse', 'integer')
