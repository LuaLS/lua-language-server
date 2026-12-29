local snapshot = require 'parser'
local vm = ls.vm.create()
local function publish(uri, code)
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
end

local factory = [[
---@declareclass name
---@field private __getter table
---@field private __setter table
---@field tag string
---@param kind string
---@param name string
function Define(kind, name) end
]]
local source = [[
local make = Define
local M = make('ignored', 'Example')
---@type integer
M.x = nil
function M:__init()
    ---@type integer
    self.y = 10
end
return M
]]
publish('source.lua', source)
publish('read.lua', [[
---@type Example
local value
return value.y
]])
---@async
local function count(name, expected)
    lt.assertEquals(#vm:getTypeDeclarations('read.lua', name), expected, name)
end
count('Example', 0)
publish('factory.lua', factory)
count('Example', 1)
do
    publish('retry.lua', [[
local M = Define('ignored', 'Retry')
function M:get() return 1 end
]])
    publish('read-retry.lua', [[
---@class Retry
local Retry = {}
---@type Retry
local item
return item.get
]])
    local uri = 'retry.lua'
    local graph = assert(vm:getBindings(uri))
    local binding = vm.fileDeclarations[uri]['factory-call:Retry'][1]
    local call = assert(graph.declaredInitializers[binding])
    local callee = vm.files[uri].first[call]
    -- 解析工厂自身时，嵌套的类型查询暂时不能再次求值同一节点。
    vm:withEvaluation(function (context) ---@async
        context.active[uri] = { [callee] = true }
        assert(not vm:getFactoryClass(uri, binding))
        local _, ready = vm:getMainReturn('read-retry.lua')
        assert(not ready)
        context.active[uri] = nil
    end)
    count('Retry', 2)
    local method, complete = vm:getMainReturn('read-retry.lua')
    assert(complete and ls.vm.isSignature(method))
    assert(vm:getClassFieldDefinitions('read.lua', 'Retry', 'get'))
end

count('ignored', 0)
assert(vm:getTypeCompletionNames('read.lua').Example)
---@async
local function expect(uri, expected)
    local value, complete = vm:getMainReturn(uri)
    lt.assertEquals(complete, true, uri)
    lt.assertEquals(ls.vm.viewValue(value), expected)
end
expect('source.lua', 'Example')
expect('read.lua', 'integer')
do
    local declaration = [[
---@class Shared.Base
---@field inherited integer
---@declareclass name: Shared.Base
---@field tag string
---@param name string
function MakeClass(name) end
]]
    publish('make.lua', declaration)
    publish('make-use.lua', [[
---@class(local) Shared.Base
---@field inherited string
local Shadow = {}
local Item = MakeClass 'Item'
---@class Explicit
local Explicit = MakeClass 'Explicit'
---@class(local) HiddenItem
local HiddenItem = MakeClass 'HiddenItem'
---@class Child: Item
local Child = MakeClass 'Child'
---@class Other
---@field inherited boolean
local Other = {}
---@class Override: Other
local Override = MakeClass 'Override'
return Item.inherited
]])
    ---@async
    local function check(name, expected, inherits)
        local value = assert(ls.vm.asType(ls.vm.evaluateNamedType(vm, 'make-use.lua', name)))
        local field, complete = ls.vm.evaluateTypeField(vm, value, 'inherited', 'make-use.lua')
        assert(complete, name)
        lt.assertEquals(ls.vm.viewValue(field), expected, name)
        local base = vm:getTypeDeclarations('make.lua', 'Shared.Base')[1]
        lt.assertEquals(vm:findAncestor(value, base) ~= nil, inherits, name)
        local parent = assert(ls.vm.asType(ls.vm.evaluateNamedType(vm, 'make.lua', 'Shared.Base')))
        lt.assertEquals(ls.vm.classBase(value, parent) ~= nil, inherits, name)
        assert(vm:getClassFieldDefinitions('make-use.lua', name, 'tag')?['make.lua'])
    end
    expect('make-use.lua', 'integer')
    check('Item', 'integer', true)
    check('Explicit', 'integer', true)
    check('HiddenItem', 'integer', true)
    count('HiddenItem', 0)
    check('Child', 'integer', true)
    check('Override', 'boolean', false)
    assert(vm:getClassFieldDefinitions('make-use.lua', 'Item', 'inherited')?['make.lua'])
    publish('make-extension.lua', '---@class Item: Other\nlocal Item = {}')
    check('Item', 'boolean', false)
    check('Child', 'boolean', false)
    vm:publish('make-extension.lua', nil)
    check('Item', 'integer', true)
    publish('make.lua', (declaration:gsub('name: Shared.Base', 'name')))
    assert(not vm:getClassFieldDefinitions('make-use.lua', 'Item', 'inherited'))
    vm:publish('make.lua', nil)
    vm:publish('make-use.lua', nil)
end
do
    local original = [[
---@class Widget
local M = Define('ignored', 'Widget')
---@param input string
---@return integer
function M.create(input) end
]]
    local wrapper = [[
---@class Widget
local M = Define('ignored', 'Widget')
local old = M.create
function M.create(data)
    return old(data)
end
]]
    publish('z-widget.lua', original)
    publish('a-wrap.lua', wrapper .. "return old('x')")
    expect('a-wrap.lua', 'integer')
    publish('a-wrap.lua', wrapper .. "return M.create('x')")
    expect('a-wrap.lua', 'integer')
    publish('z-widget.lua', original:gsub('return integer', 'return boolean'))
    expect('a-wrap.lua', 'boolean')
    publish('a-wrap.lua', wrapper .. 'return M.create')
    local wrapped, ready = vm:getMainReturn('a-wrap.lua')
    assert(ready and ls.vm.isSignature(wrapped))
    lt.assertEquals(wrapped.parameters[1].name, 'data')
    lt.assertEquals(wrapped.parameters[1].type, 'any')
    local annotated = wrapper:gsub('M%.create\nfunction', "M['create']\n---@type $old\nfunction")
    publish('a-wrap.lua', annotated .. 'return M.create')
    local copied, complete = vm:getMainReturn('a-wrap.lua')
    assert(complete and ls.vm.isSignature(copied))
    lt.assertEquals(copied.parameters[1].name, 'input')
    lt.assertEquals(copied.parameters[1].type, 'string')
    publish('a-wrap.lua', annotated .. "return M.create('x')")
    expect('a-wrap.lua', 'boolean')
    publish('z-widget.lua', original)
    expect('a-wrap.lua', 'integer')

    publish('a-first.lua', original:gsub('Widget', 'Later'))
    publish('z-second.lua', [[
local M = Define('ignored', 'Later')
local old = M.create
---@return boolean
function M.create(data) return true end
return M.create('x')
]])
    expect('z-second.lua', 'boolean')
    local sequence = [[
local M = Define('ignored', 'Sequence')
---@return integer
function M.step() end
local first = M.step
---@return boolean
function M.step() end
local second = M['step']
---@return string
function M.step() end
]]
    for _, case in ipairs {
        { 'first()', 'integer' },
        { 'second()', 'boolean' },
        { 'M.step()', 'string' },
    } do
        publish('sequence.lua', sequence .. 'return ' .. case[1])
        expect('sequence.lua', case[2])
    end
    publish('deferred.lua', [[
local M = Define('ignored', 'Deferred')
local function read() return M.later() end
---@return integer
function M.later() end
return read()
]])
    expect('deferred.lua', 'integer')
end
do
    publish('a-reset.lua', [[
---@class SplitStore
local M = Define('ignored', 'SplitStore')
function M:clear()
    self.values = {}
end
]])
    publish('b-init.lua', [[
---@class SplitStore
local M = Define('ignored', 'SplitStore')
function M:__init()
    ---@type string[]
    self.values = {}
end
]])
    publish('use-store.lua', [[
---@type SplitStore
local store
return store.values[1]
]])
    expect('use-store.lua', 'string')
    publish('unrelated.lua', [[local other = unknown('SplitStore')]])
    expect('use-store.lua', 'string')
    publish('child-store.lua', [[
---@class ChildStore: SplitStore
local M = Define('ignored', 'ChildStore')
function M:clear()
    self.values = {}
end
---@type ChildStore
local store
return store.values[1]
]])
    expect('child-store.lua', 'any')
end

---@async
local function check(name, expected, owner)
    local value = ls.vm.evaluateNamedType(vm, 'read.lua', 'Example')
    local field, complete, status = ls.vm.evaluateTypeField(vm, value, name, 'read.lua')
    assert(complete and status == 'found', name)
    lt.assertEquals(ls.vm.viewValue(field), expected)
    local locations = assert(vm:getClassFieldDefinitions('read.lua', 'Example', name))
    assert(locations[owner], name)
end
check('x', 'integer', 'source.lua')
check('y', 'integer', 'source.lua')
check('tag', 'string', 'factory.lua')
check('__getter', 'table', 'factory.lua')
check('__setter', 'table', 'factory.lua')
do
    local value = vm:getMainReturn('source.lua')
    lt.assertEquals(ls.vm.asType(value)?.prototype, true)
    local instance = assert(ls.vm.evaluateNamedType(vm, 'source.lua', 'Example'))
    lt.assertEquals(ls.vm.canCast(value, instance), true)
    lt.assertEquals(ls.vm.canCast(instance, value), true)
    lt.assertEquals(ls.vm.sameTypeMember(instance, value), true)
    ---@async
    local function checkUnion(first, second)
        local union = ls.vm.createUnion()
        union:add(first)
        union:add(second)
        union:add(first)
        lt.assertEquals(union.n, 2)
        lt.assertEquals(ls.vm.viewValue(union), 'Example')
        lt.assertEquals(ls.vm.canCast(union, instance), true)
    end
    checkUnion(value, instance)
    checkUnion(instance, value)
    local _, _, status = ls.vm.evaluateTypeField(vm, value, 'y', 'source.lua')
    lt.assertEquals(status, 'missing')
    local x, known = ls.vm.evaluateTypeField(vm, value, 'x', 'source.lua')
    lt.assertEquals(known, true)
    lt.assertEquals(ls.vm.viewValue(x), 'integer')
    local names = ls.vm.getTypeFieldCompletionNames(vm, value, 'source.lua')
    lt.assertEquals(names.x, true)
    lt.assertEquals(names.y, nil)
end

publish('other.lua', [[
local Define = function (kind, name) end
local M = Define('ignored', 'NotAClass')
]])
count('NotAClass', 0)

-- 普通函数和它的稳定别名不必构建流图。声明变更或局部重绑后仍按实际签名判断。
do
    local prefix = 'Registry = {}\nRegistry.tools = {}\n'
    local definition = 'function Registry.tools.make(name) return name end'
    publish('registry.lua', prefix .. definition)
    publish('candidates.lua', [[
local make = Registry.tools.make
local A = make('Registered')
local function check(name) return name end
local B = check('Ordinary')
]])
    count('Registered', 0)
    count('Ordinary', 0)
    assert(not assert(vm:getBindings('candidates.lua')).flowReady)
    assert(not assert(vm:getBindings('registry.lua')).flowReady)
    publish('registry.lua', prefix .. '---@declareclass name\n---@param name string\n' .. definition)
    count('Registered', 1)
    publish('candidates.lua', [[
local function make(name) return name end
make = Define
local A = make('ignored', 'Reassigned')
]])
    count('Registered', 0)
    count('Reassigned', 1)
    vm:publish('candidates.lua', nil)
    vm:publish('registry.lua', nil)
end
publish('other.lua', [[
local name = 'Dynamic'
local A = Define('other', name)
local B = Define('other', 'Example')
B.enabled = true
]])
count('Dynamic', 0)
count('Example', 2)
check('enabled', 'true', 'other.lua')
vm:publish('other.lua', nil)
count('Example', 1)
publish('source.lua', (source:gsub('local M =', '---@class Example\n---@field explicit integer\nlocal M =')))
count('Example', 1)
check('explicit', 'integer', 'source.lua')
check('__getter', 'table', 'factory.lua')
publish('source.lua', source)
publish('factory.lua', 'function Define(kind, name) end')
count('Example', 0)
assert(not vm:getTypeCompletionNames('read.lua').Example)
publish('factory.lua', factory)
count('Example', 1)
vm:publish('source.lua', nil)
count('Example', 0)

publish('source.lua', [[
---@class(local) Hidden
local M = Define('ignored', 'Hidden')
return M
]])
count('Hidden', 0)
assert(not vm:getTypeCompletionNames('read.lua').Hidden)
assert(vm:getTypeCompletionNames('source.lua').Hidden)
assert(vm:getClassFieldDefinitions('source.lua', 'Hidden', '__getter')?['factory.lua'])
publish('source.lua', [[
---@class Visible
local M = Define('ignored', 'Visible')
return M
]])
count('Hidden', 0)
count('Visible', 1)
publish('source.lua', [[
local M = Define('ignored', 'Changed')
return M
]])
count('Visible', 0)
count('Changed', 1)

publish('factory.lua', [[
---@declareclass name
---@field private data table
function Define(name) end
]])
publish('source.lua', [[
local M = Define 'Simple'
return M
]])
count('Simple', 1)
expect('source.lua', 'Simple')
assert(vm:getClassFieldDefinitions('read.lua', 'Simple', 'data')?['factory.lua'])

publish('factory.lua', [[
---@declareclass name
---@return table, boolean
function Define(name) end
]])
publish('source.lua', [[
local M, configured = Define 'Simple'
return configured
]])
count('Simple', 1)
expect('source.lua', 'boolean')

publish('factory.lua', [=[
---@declareclass name
---@field private __getter { [any]: fun(self: Result): (any, boolean?) }
---@generic Result, Parent
---@param name `Result`
---@param super? `Parent`
---@return Result
function Define(name, super) end
]=])
publish('source.lua', [[
local M = Define 'First'
---@type integer
M.x = nil
---@class Second
local N = Define 'Second'
function N.__getter:value()
    self.value = 'sentinel'
    return self
end
return M
]])
---@async
local function getter(name)
    local class = ls.vm.evaluateNamedType(vm, 'source.lua', name)
    local map, complete = ls.vm.evaluateTypeField(vm, class, '__getter', 'source.lua')
    assert(complete, name)
    local fn, ok = ls.vm.evaluateTypeField(vm, map, 'value', 'source.lua')
    assert(ok and ls.vm.isSignature(fn), name)
    lt.assertEquals(#fn.returns, 2)
    lt.assertEquals(fn.returns[1].type, 'any')
    lt.assertEquals(ls.vm.viewValue(fn.returns[2].value), 'boolean | nil')
    lt.assertEquals(fn.parameters[1].type, name)
    return fn.parameters[1].value
end
local first = getter('First')
getter('Second')
do
    local ast = assert(vm.files['source.lua'])
    local reads = 0
    for node, kind in ipairs(ast.kind) do
        if kind == 'read' and ast.data[node] == 'self' then
            lt.assertEquals(ls.vm.viewValue(vm:evaluate('source.lua', node)), 'Second')
            reads = reads + 1
        end
    end
    lt.assertEquals(reads, 2)
end
local field, found = ls.vm.evaluateTypeField(vm, first, 'x', 'source.lua')
assert(found)
lt.assertEquals(ls.vm.viewValue(field), 'integer')

publish('owner.lua', [[
---@class GlobalExtensible
SharedObject = {}
]])
publish('method.lua', [[
function SharedObject:set()
    ---@type integer
    self.added = 1
    local self = {}
    self.hidden = 2
end
]])
publish('consumer.lua', [[
---@type GlobalExtensible
local external
external.unrelated = true
return external.added
]])
expect('consumer.lua', 'integer')
local global = ls.vm.evaluateNamedType(vm, 'consumer.lua', 'GlobalExtensible')
for _, key in ipairs { 'hidden', 'unrelated' } do
    local _, _, status = ls.vm.evaluateTypeField(vm, global, key, 'consumer.lua')
    lt.assertEquals(status, 'missing', key)
end

do
    local factoryCode = [[
Registry = {}
---@class CommonObject
---@field shared boolean
---@generic T
---@param name `T`
---@param caption? string
---@declareclass T: CommonObject
---@return T
function Registry.create(name, caption) end
---@generic T, Parent
---@param child `T`
---@param parent `Parent`
---@declareclass T: Parent
---@return integer
function Registry.attach(child, parent) return 1 end
---@generic T, E
---@param element `E`
---@param name `T`
---@declareclass T: Items<E>
function Registry.items(element, name) end
]]
    publish('class-lib.lua', factoryCode)
    publish('class-exports.lua', [[
Create = Registry.create
Attach = Registry.attach
]])
    local bases = [[
---@class Panel
---@field title string
---@class Clickable
---@field clicks integer
---@class Items<E>
---@field item E
]]
    publish('class-bases.lua', bases)
    publish('class-client.lua', [[
local M = Create 'ShopPanel'
local add = Attach
add('ShopPanel', 'Panel')
Attach('ShopPanel', 'Clickable')
Registry.items('integer', 'Queue')
Create('Once', 'Once')
local function title(text) end
title('NotDeclared')
do
    local function Attach(child, parent) end
    Attach('Shadow', 'Clickable')
end
function M:get() return self.title end
return M
]])
    count('ShopPanel', 3)
    count('Queue', 1)
    count('Once', 1)
    count('Shadow', 0)
    count('NotDeclared', 0)
    count('Clickable', 1)
    local prototype, complete = vm:getMainReturn('class-client.lua')
    assert(complete and ls.vm.asType(prototype)?.prototype)
    publish('private-panel.lua', [[
---@class(local) HiddenPanel
local M = Create 'HiddenPanel'
Attach('HiddenPanel', 'Panel')
return M.title
]])
    expect('private-panel.lua', 'string')
    count('HiddenPanel', 0)
    assert(not vm:getTypeCompletionNames('read.lua').HiddenPanel)
    assert(vm:getTypeCompletionNames('private-panel.lua').HiddenPanel)
    publish('mixed-panel.lua', [[
---@class MixedPanel: Clickable
local M = Create 'MixedPanel'
Attach('MixedPanel', 'Panel')
return M.shared
]])
    expect('mixed-panel.lua', 'boolean')
    local mixed = ls.vm.getTypeFieldCompletionNames(vm, ls.vm.evaluateNamedType(vm, 'read.lua', 'MixedPanel'), 'read.lua')
    assert(mixed.clicks and mixed.title and mixed.shared)
    publish('local-parent.lua', [[
---@class(local) Panel
---@field title integer
local Panel = {}
Attach('LocalChild', 'Panel')
]])
    publish('local-read.lua', [[
---@type LocalChild
local item
return item.title
]])
    expect('local-read.lua', 'integer')
    publish('dynamic-panel.lua', [[
local name = 'DynamicPanel'
Attach(name, 'Panel')
local parent = 'Panel'
Attach('UncertainPanel', parent)
]])
    count('DynamicPanel', 0)
    count('UncertainPanel', 0)
    publish('extra-base.lua', "Attach('ShopPanel', 'CommonObject')")
    count('ShopPanel', 4)
    vm:publish('extra-base.lua', nil)
    count('ShopPanel', 3)
    local panel = assert(ls.vm.asType(ls.vm.evaluateNamedType(vm, 'read.lua', 'ShopPanel')))
    local names = ls.vm.getTypeFieldCompletionNames(vm, panel, 'read.lua')
    assert(names.title and names.clicks and names.shared and names.get)
    assert(vm:getClassFieldDefinitions('read.lua', 'ShopPanel', 'title')?['class-bases.lua'])
    for _, base in ipairs { 'Panel', 'Clickable', 'CommonObject' } do
        assert(vm:findAncestor(panel, vm:getTypeDeclarations('read.lua', base)[1]), base)
    end
    publish('class-read.lua', [[
---@type ShopPanel
local shop
return shop:get()
]])
    expect('class-read.lua', 'string')
    publish('list-read.lua', [[
---@type Queue
local list
return list.item
]])
    expect('list-read.lua', 'integer')
    publish('attach-result.lua', [[
local result = Attach('OtherPanel', 'Panel')
return result
]])
    expect('attach-result.lua', 'integer')
    count('OtherPanel', 1)
    local resultBinding = vm.fileDeclarations['attach-result.lua']['factory-call:OtherPanel'][1]
    assert(not vm:getFactoryClass('attach-result.lua', resultBinding))
    publish('class-lib.lua', (factoryCode:gsub('%-%-%-@declareclass T: Parent', '')))
    count('ShopPanel', 1)
    assert(not vm:getClassFieldDefinitions('read.lua', 'ShopPanel', 'title'))
    publish('class-lib.lua', factoryCode)
    count('ShopPanel', 3)
    expect('class-read.lua', 'string')
    publish('class-bases.lua', (bases:gsub('title string', 'title number')))
    expect('class-read.lua', 'number')
    publish('class-exports.lua', 'Create = Registry.create\nAttach = function() end')
    count('ShopPanel', 1)
    assert(not vm:getClassFieldDefinitions('read.lua', 'ShopPanel', 'clicks'))
end

do
    local registry = ls.vm.create()
    local code = [[
---@generic T, Parent
---@param base `Parent`
---@param child `T`
---@declareclass T: Parent
function Register(base, child) end
]]
    registry:publish('factory.lua', snapshot.parse(code))
    registry:publish('calls.lua', snapshot.parse([[
Register('Panel', 'First')
Register('Panel', 'Second')
]]))
    lt.assertEquals(#registry:getTypeDeclarations('calls.lua', 'First'), 1)
    lt.assertEquals(#registry:getTypeDeclarations('calls.lua', 'Panel'), 0)
    lt.assertEquals(#registry:getTypeDeclarations('calls.lua', 'Second'), 1)
    registry:publish('factory.lua', snapshot.parse((code:gsub('base, child', 'child, base'))))
    lt.assertEquals(#registry:getTypeDeclarations('calls.lua', 'First'), 0)
    lt.assertEquals(#registry:getTypeDeclarations('calls.lua', 'Panel'), 2)
end

do
    local registry = ls.vm.create()
    registry:publish('factory.lua', snapshot.parse([[
---@generic T
---@declareclass T
---@field protected listeners { [any]: fun(self: T): boolean }
---@param name `T`
---@return T
function Define(name) end
]]))
    registry:publish('base.lua', snapshot.parse([[
---@class Parent
---@field id integer
local Parent = Define 'Parent'
]]))
    registry:publish('child.lua', snapshot.parse([[
---@class Child: Parent
local Child = Define 'Child'
---@class Inherited: Child
local Inherited = {}
---@class Bad: Parent
---@field id string
local Bad = Define 'Bad'
]]))
    registry:publish('extension.lua', snapshot.parse([[
---@class Child
local Child = Define 'Child'
]]))
    registry:flushPublications()
    local parent = assert(ls.vm.evaluateNamedType(registry, 'base.lua', 'Parent'))
    local child = assert(ls.vm.evaluateNamedType(registry, 'child.lua', 'Child'))
    local other = assert(ls.vm.evaluateNamedType(registry, 'extension.lua', 'Child'))
    local bad = assert(ls.vm.evaluateNamedType(registry, 'child.lua', 'Bad'))
    local inherited = assert(ls.vm.evaluateNamedType(registry, 'child.lua', 'Inherited'))
    lt.assertEquals(ls.vm.canCast(inherited, parent), true)
    lt.assertEquals(ls.vm.canCast(child, other), true)
    lt.assertEquals(ls.vm.canCast(child, parent), true)
    lt.assertEquals(ls.vm.canCast(bad, parent), false)
end

-- 首次查找也能排除非类名位置的字面量，位置有分歧时仍检查所有签名。
do
    local registry = ls.vm.create()
    local declarations = [[
---@generic T
---@param name `T` | table
---@declareclass T
function Register(tag, name) end
]]
    registry:publish('factory.lua', snapshot.parse(declarations))
    registry:publish('calls.lua', snapshot.parse([[
local first = Register('Tag', 'First')
Register('Tag', 'Second')
]]))
    ---@async
    local function count(name)
        return #registry:getTypeDeclarations('calls.lua', name)
    end
    local queries = 0
    registry.resolveEnvironment = function (_, _, _, name)
        if name == 'Register' then queries = queries + 1 end
        return nil, nil
    end
    lt.assertEquals(count('Tag'), 0)
    lt.assertEquals(queries, 0)
    lt.assertEquals(count('First'), 1)
    assert(queries > 0)
    lt.assertEquals(count('Second'), 1)
    registry:publish('factory.lua', snapshot.parse(declarations .. [[
---@declareclass name
function Make(name, tag) end
]]))
    registry:publish('more.lua', snapshot.parse("Make('Tag', 'Second')"))
    lt.assertEquals(count('Tag'), 1)
    lt.assertEquals(count('Second'), 1)
    registry:publish('factory.lua', snapshot.parse(declarations))
    registry:publish('other.lua', snapshot.parse([[
---@declareclass name
function Make(name, tag) end
]]))
    lt.assertEquals(count('Tag'), 1)
    lt.assertEquals(count('First'), 1)
end

-- 确定类名位置后，另一个字符串不阻止复用，也不排除真正的类名。
do
    local registry = ls.vm.create()
    local function setFactory(name)
        registry:publish('factory.lua', snapshot.parse(([[
---@declareclass {}
---@param first string
---@param second string
function Define(first, second) end
]]) % { name }))
    end
    setFactory('second')
    registry:publish('calls.lua', snapshot.parse([[
Define('Tag', 'Warm')
Define('Ignored', 'Item')
]]))
    registry:publish('types.lua', snapshot.parse('---@alias Envelope { item: Item }'))
    registry:publish('use.lua', snapshot.parse('return 1'))
    lt.assertEquals(#registry:getTypeDeclarations('use.lua', 'Warm'), 1)
    lt.assertEquals(#registry:getTypeDeclarations('use.lua', 'Ignored'), 0)
    assert(registry.visibleClasses?['use.lua']?.Ignored)
    lt.assertEquals(#registry:getTypeDeclarations('use.lua', 'Item'), 1)
    local envelope = assert(ls.vm.evaluateNamedType(registry, 'types.lua', 'Envelope'))
    local first = ls.vm.expandAliases(envelope)
    local second = ls.vm.expandAliases(envelope)
    assert(first and rawequal(first, second))
    setFactory('first')
    assert(not registry.visibleClasses and not registry.aliasBodies)
    lt.assertEquals(#registry:getTypeDeclarations('use.lua', 'Ignored'), 1)
    lt.assertEquals(#registry:getTypeDeclarations('use.lua', 'Item'), 0)
    registry:publish('factory.lua', nil)
    lt.assertEquals(#registry:getTypeDeclarations('use.lua', 'Ignored'), 0)
end

-- 同一记录的第二个字段解析成功，也不能让第一个字段的未完成结果进入缓存。
do
    local registry = ls.vm.create()
    registry:publish('factory.lua', snapshot.parse([[
---@declareclass name
---@field id integer
---@param name string
function Build(name) end
]]))
    registry:publish('calls.lua', snapshot.parse("Build('Late')"))
    registry:publish('types.lua', snapshot.parse('---@alias Packet { item: Late, other: Late }'))
    local ready = false
    registry.resolveEnvironment = function (_, _, _, name)
        if name == 'Build' and not ready then
            ready = true
            return nil, false
        end
        return nil, nil
    end
    local packet = assert(ls.vm.evaluateNamedType(registry, 'types.lua', 'Packet'))
    local first = ls.vm.asType(ls.vm.expandAliases(packet))
    local second = ls.vm.asType(ls.vm.expandAliases(packet))
    assert(first and second and not rawequal(first, second))
    local fields = assert(second.fields)
    lt.assertEquals(#fields, 2)
    for _, field in ipairs(fields) do
        local item = assert(ls.vm.asType(field.value))
        assert(item.classes)
    end
    assert(rawequal(second, ls.vm.expandAliases(packet)))
end
