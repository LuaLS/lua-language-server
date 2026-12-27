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
    local field = assert(require('vm.class-field').record(vm, assert(value.classes), 'kind'))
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

publish('methods.lua', [[
---@class Partial: MissingParent
---@field title string
local Partial = {}
---@param id integer
---@return string
function Partial:read(id) end
---@return boolean
function Partial.create() end
Partial.number = 42
function Partial:replaced() end
Partial.replaced = false
local function install()
    function Partial:deferred() end
end
if condition then
    function Partial:maybe() end
end
]])

---@async
local function checkOwnMethods()
    local partial = named('Partial')
    local names = ls.vm.getTypeFieldCompletionNames(vm, partial, uri)
    assert(names.title and names.read and names.create)
    for _, key in ipairs { 'read', 'create' } do
        local method, complete = ls.vm.evaluateTypeField(vm, partial, key, uri)
        assert(complete and ls.vm.isSignature(method), key)
        assert(vm:getClassFieldDefinitions(uri, 'Partial', key)?['methods.lua'], key)
    end
end

checkOwnMethods()
local partial = named('Partial')
local names = ls.vm.getTypeFieldCompletionNames(vm, partial, uri)
for _, key in ipairs { 'inherited', 'unknown', 'number', 'maybe', 'replaced', 'deferred' } do
    local _, complete = ls.vm.evaluateTypeField(vm, partial, key, uri)
    assert(not complete and not names[key], key)
    assert(not vm:getClassFieldDefinitions(uri, 'Partial', key), key)
end
publish('parent.lua', [[
---@class MissingParent
---@field inherited integer
]])
checkOwnMethods()
check('Partial', 'integer', 'inherited')
publish('parent.lua', '')
checkOwnMethods()

local indexed = [[
---@class HandlerMap
---@field [string] string
---@field ['exact'] boolean
---@field title integer
---@field reserved any
local Handlers = {}
---@return integer
function Handlers:read() end
---@param id integer
function Handlers.accept(id) end
function Handlers:exact() end
function Handlers:reserved() end
Handlers.other = 'data'
function Handlers:replaced() end
Handlers.replaced = 'reset'
if condition then
    function Handlers:maybe() end
end
---@class ChildMap: HandlerMap
---@field [any] number
]]
publish('indexed.lua', indexed)
for _, name in ipairs { 'HandlerMap', 'ChildMap' } do
    local map = named(name)
    local fields = {}
    local keys = ls.vm.getTypeFieldCompletionNames(vm, map, uri, fields)
    for _, key in ipairs { 'read', 'accept' } do
        local value, complete = ls.vm.evaluateTypeField(vm, map, key, uri)
        assert(complete and ls.vm.isSignature(value), key)
        assert(keys[key] and ls.vm.isSignature(fields[key].value), key)
        local nodes = assert(vm:getClassFieldDefinitions(uri, name, key)?['indexed.lua'])
        lt.assertEquals(#nodes, 1)
        lt.assertEquals(vm.files['indexed.lua'].data[nodes[1]], key)
    end
    check(name, 'integer', 'title')
    check(name, 'boolean', 'exact')
    check(name, 'any', 'reserved')
    for _, key in ipairs { 'other', 'replaced', 'maybe', 'unknown' } do
        check(name, 'string', key)
    end
end
publish('indexed.lua', indexed:gsub('Handlers:read', 'Handlers:renamed'))
check('ChildMap', 'string', 'read')

publish('parent.lua', [[
---@class Parent
local Parent = {}
function Parent:read() end
function Parent:run() end
function Parent:later() end
Parent.size = 10
]])
local child = [[
---@class Child: Parent
local Child = {
    read = 42,
    ['size'] = false,
    run = function () return 'child' end,
    later = 1,
}
function Child:later() end
---@class Leaf: Child
]]
publish('child.lua', child)

---@async
local function checkChild(name)
    check(name, '42', 'read')
    check(name, 'false', 'size')
    local map = named(name)
    local fields = {}
    local names = ls.vm.getTypeFieldCompletionNames(vm, map, uri, fields)
    assert(names.read and names.size and names.run and names.later)
    lt.assertEquals(ls.vm.viewValue(fields.read.value), '42')
    lt.assertEquals(fields.size.value, false)
    assert(ls.vm.isSignature(fields.run.value))
    assert(ls.vm.isSignature(fields.later.value))
    for _, key in ipairs { 'read', 'size', 'run', 'later' } do
        local definitions = assert(vm:getClassFieldDefinitions(uri, name, key))
        local node = assert(definitions['child.lua']?[1], key)
        assert(not definitions['parent.lua'])
        lt.assertEquals(vm.files['child.lua'].data[node], key)
        if key == 'later' then
            assert(vm.files['child.lua'].kind[node] ~= 'table-name')
        end
    end
end
checkChild('Child')
checkChild('Leaf')
publish('child.lua', child:gsub('read = 42,', ''))
assert(vm:getClassFieldDefinitions(uri, 'Leaf', 'read')?['parent.lua'])
assert(ls.vm.isSignature(ls.vm.evaluateTypeField(vm, named('Child'), 'read', uri)))
publish('child.lua', child)
checkChild('Leaf')

publish('indexed-child.lua', [[
---@class IndexedChild: Parent
---@field [string] number
local IndexedChild = { read = 42 }
]])
check('IndexedChild', 'number', 'read')
assert(ls.vm.isSignature(ls.vm.evaluateTypeField(vm, named('IndexedChild'), 'run', uri)))
assert(vm:getClassFieldDefinitions(uri, 'IndexedChild', 'read')?['indexed-child.lua'])
assert(vm:getClassFieldDefinitions(uri, 'IndexedChild', 'run')?['parent.lua'])

local base = [[
---@class PreviewRoot<T>
---@field item T
---@field private internal boolean
local Root = {}
---@return boolean
function Root:accept() end
---@return number
function Root:read() end
---@return T
function Root:value() end
]]
publish('preview-base.lua', base)
local middle = [[
---@class PreviewMiddle: PreviewRoot<integer>
local Middle = {}
---@return string
function Middle:read() end
]]
publish('preview-middle.lua', middle)
publish('preview.lua', [[
---@class Preview: PreviewRoot<integer>, PreviewMiddle
---@field title string
---@class AnotherPreview: PreviewRoot<string>
---@class PreviewFields
---@field private firstSecret string
---@field title string
---@field protected subtitle number
---@field private lastSecret number
]])

---@async
local function preview(name)
    ---@type table<string, VM.Value>
    local fields = {}
    for _, field in ipairs(assert(vm:getInstanceFieldValues(named(name)))) do
        fields[field.name] = field.value
    end
    return fields
end

---@async
local function checkPreview(name, item, result)
    local fields = preview(name)
    assert(not fields.internal)
    lt.assertEquals(ls.vm.viewValue(fields.item), item)
    for key, expected in pairs { accept = 'boolean', read = result, value = item } do
        local method = fields[key]
        assert(ls.vm.isSignature(method), key)
        lt.assertEquals(method.returns[1].type, expected, key)
    end
end

checkPreview('Preview', 'integer', 'string')
lt.assertEquals(ls.vm.viewValue(preview('Preview').title), 'string')
local declared = assert(vm:getClassFieldViews(assert(named('PreviewFields').classes)))
lt.assertEquals(declared, { { name = 'title', view = 'string' }, { name = 'subtitle', view = 'number' } })
local visible = preview('PreviewFields')
assert(visible.title and not visible.subtitle and not visible.firstSecret and not visible.lastSecret)
checkPreview('AnotherPreview', 'string', 'number')
publish('preview-middle.lua', '---@class PreviewMiddle: PreviewRoot<integer>')
checkPreview('Preview', 'integer', 'number')
publish('preview-middle.lua', middle)
checkPreview('Preview', 'integer', 'string')
local indexedFields = preview('IndexedChild')
assert(ls.vm.isSignature(indexedFields.run))
lt.assertEquals(ls.vm.viewValue(indexedFields.read), 'number')
