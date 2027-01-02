---@diagnostic disable: await-in-sync

TEST_DEF [[
---@class Box
local Box = {}

function Box:init()
    self.<!item!> = 1
end

function Box:read()
    return self.<?item?>
end
]]

TEST_DEF [[
---@generic T
---@param value T
---@return T
local function wrap(value) return value end

---@class Box
local box = wrap {}

function box.init()
    box.<!item!> = 1
end

function box.read()
    return box.<?item?>
end
]]

TEST_DEF [[
---@class AliasedState
---@field <!environment!> string
local state = {}
local alias = state
Consume(alias.<?environment?>)
]]

TEST_DEF [[
---@class Environment
---@field <!item!> integer
local env = {}
env.alias = env
Consume(env.alias.<?item?>)
]]

TEST_DEF [[
---@param flag boolean
local function build(flag)
    local options = {}
    if flag then
        return options
    end
    options.<!enabled!> = true
    return options
end

---@type boolean
local flag
local options = build(flag)
Consume(options.<?enabled?>)
]]

TEST_DEF [[
---@class NestedPrototype
local prototype = { nested = {} }
function prototype.nested.<!run!>() end
---@type NestedPrototype
local instance
instance.nested.<?run?>()
]]

TEST_DEF [[
---@class DeepPrototype
local prototype = { outer = { nested = {} } }
function prototype.outer.nested.<!run!>() end
---@type DeepPrototype
local instance
instance.outer.nested.<?run?>()
]]

TEST_DEF [[
---@class ReboundPrototype
local prototype = { nested = {} }
function prototype.nested.<!run!>() end
prototype.nested = {}
function prototype.nested.<!run!>() end
---@type ReboundPrototype
local instance
instance.nested.<?run?>()
]]

TEST_DEF [[
---@class IsolatedPrototype
local prototype = { nested = {} }
function prototype.nested.<!run!>() end
---@class OtherPrototype
local other = { nested = {} }
function other.nested.run() end
---@type IsolatedPrototype
local instance
instance.nested.<?run?>()
]]

TEST_DEF [[
---@class ReassignedRoot
local prototype = { nested = {} }
prototype = { nested = {} }
function prototype.nested.<!run!>() end
---@type ReassignedRoot
local instance
instance.nested.<?run?>()
]]

TEST_DEF [[
---@class ShadowedPrototype
local prototype = { nested = {} }
function prototype.nested.<!run!>() end
do
    local prototype = { nested = {} }
    function prototype.nested.run() end
end
---@type ShadowedPrototype
local instance
instance.nested.<?run?>()
]]

TEST_DEF [[
---@class PrototypeAncestor
local prototype = { nested = {} }
function prototype.nested.<!run!>() end
---@class PrototypeDescendant: PrototypeAncestor
---@type PrototypeDescendant
local instance
instance.nested.<?run?>()
]]

TEST_DEF [[
---@class AncestorNested
local parent = { nested = {} }
function parent.nested.run() end
---@class ChildOverrideNested: AncestorNested
local child = { nested = {} }
function child.nested.<!run!>() end
---@type ChildOverrideNested
local instance
instance.nested.<?run?>()
]]

TEST_DEF [[
---@class BlockingParent
local parent = { nested = {} }
function parent.nested.<!run!>() end
---@class BlockingChild: BlockingParent
local child = { nested = {} }
---@type BlockingChild
local instance
instance.nested.<?run?>()
]]

TEST_FRAME([[
---@type CrossNested
local instance
instance.nested.<?run?>()
]], function (marks, uri, scope)
    local source = scope.uri / 'cross-nested.lua'
    local text, targets = test.catch([[
---@class CrossNested
local prototype = { nested = {} }
function prototype.nested.<!run!>() end
]], '!')
    local file <close> = ls.file.setServerText(source, text)
    assert(scope:awaitSnapshot(source))
    ---@async
    local function check(expected)
        local results = ls.feature.definition(uri, marks['?'][1][1])
        lt.assertEquals(#results, expected and 1 or 0)
        if expected then
            lt.assertEquals(results[1].uri, source)
            lt.assertEquals(results[1].range, expected)
        end
    end
    check(targets['!'][1])
    local updated, updatedTargets = test.catch([[
---@class CrossNested
local prototype = { nested = {} }

function prototype.nested.<!run!>() end
]], '!')
    file:setServerText(updated)
    assert(scope:awaitSnapshot(source))
    check(updatedTargets['!'][1])
    file:setServerText('---@class CrossNested\nlocal prototype = { nested = {} }\n')
    assert(scope:awaitSnapshot(source))
    check(nil)
end)

TEST_DEF [[
---@class IndexedNested
local prototype = { nested = {} }
prototype.nested = { <!run!> = <!function () end!> }
---@type IndexedNested
local instance
instance.nested.<?run?>()
]]

TEST_DEF [[
---@class BeforePrototype
local prototype = { nested = {} }
---@type BeforePrototype
local instance
instance.nested.<?run?>()
function prototype.nested.<!run!>() end
]]

TEST_DEF [[
---@class AliasNested
local prototype = { nested = {} }
function prototype.nested.<!run!>() end
---@type AliasNested
local instance
local alias = instance
alias.nested.<?run?>()
]]

TEST_DEF [[
---@class DeclaredNested
---@field <!run!> <!fun()!>
---@class DeclaredRoot
---@field nested DeclaredNested
local prototype = { nested = {} }
function prototype.nested.run() end
---@type DeclaredRoot
local instance
instance.nested.<?run?>()
]]

TEST_DEF [[
---@class Foo
local Foo = {}
function Foo:<!bar!>() end

---@generic T
---@param name `T`
---@return T
local function resolve(name) end

local value = resolve('Foo')
value:<?bar?>()
]]

TEST_DEF [[
---@class Foo
local Foo = {}
function Foo:<!bar!>() end

---@generic T
---@param name `T` | table
---@return T
local function resolve(name) end

local value = resolve('Foo')
value:<?bar?>()
]]

TEST_DEF [[
---@class Foo
local Foo = {}
function Foo:bar() end

---@generic T
---@param name T
---@return T
local function resolve(name) end

local value = resolve('Foo')
value:<?bar?>()
]]

TEST_DEF [[
---@class n-Foo-2
local Foo = {}
function Foo:<!bar!>() end

---@generic T
---@param names n-`T`-2[]
---@return T
local function resolve(names) end

local value = resolve({ 'Foo' })
value:<?bar?>()
]]

TEST_DEF [[
---@class n-Foo-2
local Foo = {}
function Foo:bar() end

---@generic T
---@param names n-`T`-2[]
---@return T
local function resolve(names) end

local value = resolve({ Foo })
value:<?bar?>()
]]

TEST_DEF [[
---@class n.Foo.2
local Foo = {}
function Foo:<!bar!>() end

---@generic T
---@param name n.`T`.2
---@return T
local function resolve(name) end

resolve('Foo'):<?bar?>()
]]

TEST_DEF [[
---@class Foo*
local Foo = {}
function Foo:<!bar!>() end

---@generic T
---@param name `T`*?
---@return T
local function resolve(name) end

resolve('Foo'):<?bar?>()
]]

TEST_DEF [[
---@class string: StringMembers
---@class StringMembers
---@field <!measure!> <!fun(self: string): integer!>
return ('text'):<?measure?>()
]]

TEST_DEF [[
---@class table
---@field <!marker!> integer
local value = {}
return value.<?marker?>
]]

TEST_DEF [[
---@class table
---@field marker integer
local value = { <!marker!> = true }
return value.<?marker?>
]]

TEST_DEF [[
---@class Parent
local Parent = {}
function Parent:<!run!>() end
---@class Child: Parent
---@type Child
local instance
instance:<?run?>()
]]

TEST_DEF [[
---@class Parent
local Parent = {}
function Parent:run() end
---@class Child: Parent
local Child = {}
function Child:<!run!>() end
---@type Child
local instance
instance:<?run?>()
]]

TEST_DEF [[
---@class Parent
local Parent = {}
Parent.value = 0
---@class Child: Parent
local Child = {}
Child.<!value!> = 1
Child.<!value!> = 2
---@type Child
local instance
return instance.<?value?>
]]

TEST_DEF [[
---@class First
local First = {}
First.<!value!> = 1
---@class Second
local Second = {}
Second.value = 2
---@class Child: First, Second
---@type Child
local instance
return instance.<?value?>
]]

TEST_DEF [[
---@class First
---@class Second
---@field <!value!> string
---@class Child: First, Second
---@type Child
local instance
return instance.<?value?>
]]

TEST_DEF [[
---@class First
---@field <!value!> string
---@class Second
---@field value integer
---@class Child: First, Second
---@type Child
local instance
return instance.<?value?>
]]

TEST_DEF [[
---@class First
---@field value string
---@class Second
---@field <!value!> integer
---@class Child: Second, First
---@type Child
local instance
return instance.<?value?>
]]

TEST_DEF [[
---@class First
---@field value string
---@class Second
---@field value integer
---@class Child: First, Second
---@field <!value!> boolean
---@type Child
local instance
return instance.<?value?>
]]

TEST_FRAME([[
---@type InheritedChild
local instance
return instance.<?value?>
]], function (marks, uri, scope)
    local source = scope.uri / 'parent-fields.lua'
    local text, targets = test.catch([[
---@class InheritedFirst
---@field <!value!> string
---@class InheritedSecond
---@field value integer
---@class InheritedChild: InheritedFirst, InheritedSecond
]], '!')
    local file <close> = ls.file.setServerText(source, text)
    assert(scope:awaitSnapshot(source))
    ---@async
    local function check(expected)
        local results = ls.feature.definition(uri, marks['?'][1][1])
        lt.assertEquals(#results, expected and 1 or 0)
        if expected then
            lt.assertEquals(results[1].uri, source)
            lt.assertEquals(results[1].range, expected)
        end
    end
    check(targets['!'][1])

    local updated, updatedTargets = test.catch([[
---@class InheritedFirst
---@class InheritedSecond
---@field <!value!> integer
---@class InheritedChild: InheritedFirst, InheritedSecond
]], '!')
    file:setServerText(updated)
    assert(scope:awaitSnapshot(source))
    check(updatedTargets['!'][1])

    file:setServerText('---@class InheritedFirst\n---@class InheritedSecond\n---@class InheritedChild: InheritedFirst, InheritedSecond\n')
    assert(scope:awaitSnapshot(source))
    check(nil)
end)

TEST_DEF [[
---@type { <!value!>: number, other: number }
local instance
return instance.<?value?>
]]

TEST_DEF [[
---@type { <!x!>: number, y: number }
local t
print(t.<?x?>)
]]

TEST_DEF [[
---@class Foo
local Foo = {}
function Foo:<!bar!>() end

---@type { [number]: Foo }
local values
print(values[1].<?bar?>)
]]

TEST_DEF [[
---@class Parent
---@field <!value!> number
---@class Child: Parent
local Child = {}
Child.value = false
---@type Child
local instance
return instance.<?value?>
]]

TEST_DEF [[
---@class Parent
---@field value number
---@class Child: Parent
---@field <!value!> boolean
---@type Child
local instance
return instance.<?value?>
]]

TEST_DEF [[
---@class Parent
local Parent = {}
Parent.<!value!> = unknown()
---@class Child: Parent
---@type Child
local other = {}
other.value = 2
---@type Child
local instance
return instance.<?value?>
]]

TEST_DEF [[
---@class <!A!>
---@class B : <?A?>
]]

TEST_DEF [[
---@class Class
local <?<!t!>?>
---@type Class
local x
]]

TEST_DEF [[
---@class Class
local t
---@type Class
local <?<!x!>?>
]]

TEST_DEF [[
---@class A
local prototype = {}
function prototype:<!run!>() end

---@type A
local instance
instance:<?run?>()
]]

TEST_DEF [[
local function f()
    local x
    return x
end

---@class Class
local prototype

---@type Class
local <?<!x!>?> = f()
]]

TEST_DEF [[
---@class <!Generic!><K, V>: {}
---@type <?Generic?><>
]]

TEST_DEF [[
---@class <!A!>
---@type <?A?>
]]

TEST_DEF [[
---@class <!A!>
---@type B|<?A?>
]]

TEST_DEF [[
---@class <!Value!>
---@type Unknown<<?Value?>>
]]

TEST_DEF [[
---@alias <!B!> string
---@type <?B?>
]]

TEST_DEF [[
---@alias <!B!> A
---@type <?B?>
]]

TEST_DEF [[
---@class X
---@field <!a!> string

---@class Y: X

---@type Y
local y
return y.<?a?>
]]

TEST_DEF [[
---@class <!Class!>
---@param value <?Class?>
function f(value) end
]]

TEST_DEF [[
---@class <!Class!>
---@param value <?Class?>
]]

TEST_DEF [[
---@class <!A!>
local prototype
function prototype:run() end

---@see <?A?>
]]

TEST_DEF [[
---@class <!Generic!><T>
---@type <?Generic?><string>
]]

TEST_DEF [[
---@alias <!List!><T> T[]
---@type <?List?><string>
]]

TEST_DEF [[
---@class <!Value!>
---@class Box
---@field value <?Value?>
]]

TEST_DEF [[
---@class A
local A
A.<!x!> = 1

---@see A.<?x?>
]]

TEST_DEF [[
---@class A
local mt

function mt:<!f!>() end

---@see <?A.f?>
]]

TEST_DEF [[
---@alias <!Text!> string
---@see <?Text?>
]]

TEST_DEF [[
---@class A
local t = {
    <!x!> = nil,
}

---@type A
local value
value.<?x?>
]]

TEST_DEF [[
---@class A
G = {
    <!x!> = nil,
}

---@type A
local value
value.<?x?>
]]

TEST_DEF [[
---@class <!Widget!>
---@see <?Widget?>
]]

TEST_DEF [[
---@class Base
---@alias <!Child!> Base
---@type <?Child?>
]]

TEST_DEF [[
---@class <!A!>
---@class <!<?A?>!>
]]

TEST_DEF [[
---@alias <!A!> number
---@alias <!<?A?>!> number
]]

TEST_DEF [[
---@class A<T>
---@type A<?T?>
]]

TEST_DEF [[
---@alias List<T> T[]
---@type List<?T?>
]]

TEST_DEF [[
---@type <!fun()!>
local <?<!callback!>?>
]]

TEST_DEF [[
---@param callback <!fun()!>
function f(<?<!callback!>?>) end
]]

TEST_DEF [[
---@vararg <!fun()!>
function f(<?...?>) end
]]

TEST_DEF [[
---@param ... <!fun()!>
function f(<?...?>) end
]]

TEST_DEF [[
---@type <!fun():void!>
local <?<!f!>?>
]]

TEST_DEF [[
---@param f <!fun():void!>
function t(<?<!f!>?>) end
]]

TEST_DEF [[
---@param f <!fun(x: MissingInput)!>
function t(<?<!f!>?>) end
]]

TEST_DEF [[
---@vararg <!fun():void!>
function f(<?...?>) end
]]

TEST_DEF [[
---@param ... <!fun():void!>
function f(<?...?>) end
]]

TEST_DEF [[
---@alias A <!fun()!>

---@type A
local <?<!x!>?>
]]

TEST_DEF [[
---@return <!fun()!>
local function f() end

local <?<!result!>?> = f()
]]

TEST_DEF [[
---@return string
---@return <!fun()!>
local function f() end

local first, <?<!result!>?> = f()
]]

TEST_DEF [[
---@type fun():<!fun()!>
local f

local <?<!result!>?> = f()
]]

TEST_DEF [[
---@type fun(): (string, <!fun()!>)
local f

local first, <?<!result!>?> = f()
]]

TEST_DEF [[
---@generic T
---@param p T
---@return T
local function f(p) end

local k = <!function () end!>
local <?<!result!>?> = f(k)
]]

TEST_DEF [[
---@type fun<T>(x: T): T
local f

local <?<!result!>?> = f(<!function () end!>)
]]

TEST_DEF [[
---@generic T
---@param x T
---@return fun():T
local function f(x) end

local v1 = f(<!function () end!>)
local <?<!result!>?> = v1()
]]

TEST_DEF [[
---@type fun<T>(x: T): fun(): T
local f

local v1 = f(<!function () end!>)
local <?<!result!>?> = v1()
]]

TEST_DEF [[
---@return fun<V>(x: V): V
local function f() end

local v1 = f()
local <?<!result!>?> = v1(<!function () end!>)
]]

TEST_DEF [[
---@generic T
---@param t T
---@return fun<V>(t: V): V
---@return T
local function iterator(t) end

for <!value!> in iterator(<!function () end!>) do
    print(<?value?>)
end
]]

TEST_DEF [[
---@alias C <!fun()!>

---@type C[]
local v1

---@generic T
---@param t T
---@return fun<V>(t: V[]): V
---@return T
local function iterator(t) end

for <!value!> in iterator(v1) do
    print(<?value?>)
end
]]

TEST_DEF [[
---@generic T
---@param state any
---@param control T
---@return T
local function iterator(state, control) end

local control = <!function () end!>
for <!value!> in iterator, {}, control do
    print(<?value?>)
end
]]

TEST_DEF [[
---@class A: <!{}!>

---@type A
local <?<!x!>?>
]]

TEST_DEF [[
---@overload <!fun(y: boolean)!>
---@param x number
---@param y boolean
---@param z string
function <!f!>(x, y, z) end

print(<?f?>)
]]

TEST_DEF [[
AAA = {}
AAA.<!BBB!> = 1

---@see <?AAA.BBB?>
]]

TEST_DEF [[
---@class Item
local prototype = {}
prototype.<!name!> = 'item'

---@type Item[]
local items
local first = items[1]
return first.<?name?>
]]

TEST_DEF [[
---@generic T
---@param items T[]
---@return T
local function first(items) end

---@class Item
local prototype = {}
prototype.<!name!> = 'item'

---@type Item[]
local items
first(items).<?name?>
]]

TEST_DEF [[
---@return fun<V>(items: V[]): V
local function makeFirst() end

---@type MissingItem[]
local items
local first = makeFirst()
local <?<!result!>?> = first(items)
]]

TEST_DEF [[
---@generic T
---@param items T
---@return fun<V>(items: V[]): V
---@return T
local function makeFirst(items) end

---@class Item
local prototype
prototype.<!name!> = 1

---@type Item[]
local items
local first, values = makeFirst(items)
local result = first(values)
result.<?name?>
]]

TEST_DEF [[
---@class Item
local prototype = {}
function prototype:<!run!>() end

---@class Other
local other = {}
function other:run() end

---@type { [number]: Item }
local items
return items[1].<?run?>
]]

TEST_DEF [[
---@type A
local instance
instance:<?run?>()

---@class A
local prototype
function prototype:<!run!>() end
]]

TEST_DEF [[
---@type A
local instance
instance:<?run?>()

---@class A
local prototype = {}
function prototype:<!run!>() end
]]

TEST_DEF [[
---@class n.Foo
local Foo = {}
function Foo:<!run!>() end

---@generic T
---@param name n.`T`
---@return T
function resolve(name) end

return resolve('Foo').<?run?>
]]

TEST_DEF [[
---@class n.Foo
local Foo = {}
function Foo:run() end

---@generic T
---@param name n.`T`
---@return T
function resolve(name) end

return resolve(Foo).<?run?>
]]

TEST_DEF [[
---@class Foo*
local Foo = {}
function Foo:<!run!>() end

---@generic T
---@param name `T`*?
---@return T
function resolve(name) end

local value = resolve('Foo')
return value.<?run?>
]]

TEST_DEF [[
---@class Foo*
local Foo = {}
function Foo:run() end

---@generic T
---@param name `T`*?
---@return T
function resolve(name) end

local value = resolve(Foo)
return value.<?run?>
]]

TEST_DEF [[
---@class Foo
local Foo = {}
function Foo:run() end

---@generic T
---@param value T
---@return T
function identity(value) end

local value = identity('Foo')
return value.<?run?>
]]

TEST_DEF [[
---@class Foo
local Foo = {}
function Foo:<!run!>() end

---@generic T
---@param name `T`
---@return T
function resolve(name) end

local value = resolve('Foo')
return value.<?run?>
]]

TEST_DEF [[
---@class n-Foo-2
local Foo = {}
function Foo:<!run!>() end

---@generic T
---@param names n-`T`-2[]
---@return T
function resolve(names) end

local value = resolve({ 'Foo' })
return value.<?run?>
]]

TEST_DEF [[
---@class n-Foo-2
local Foo = {}
function Foo:run() end

---@generic T
---@param names n-`T`-2[]
---@return T
function resolve(names) end

local value = resolve({ Foo })
return value.<?run?>
]]

TEST_DEF [[
---@class n.Foo.2
local Foo = {}
function Foo:<!run!>() end

---@generic T
---@param name n.`T`.2
---@return T
function resolve(name) end

local value = resolve('Foo')
return value.<?run?>
]]

TEST_DEF [[
---@class n.Foo.2
local Foo = {}
function Foo:run() end

---@generic T
---@param name n.`T`.2
---@return T
function resolve(name) end

local value = resolve(Foo)
return value.<?run?>
]]

TEST_DEF [[
---@generic T
---@param items { [number]: T }
---@return T
local function first(items) end

---@class Item
local prototype = {}
prototype.<!name!> = 'item'

---@type { [number]: Item }
local items
return first(items).<?name?>
]]

TEST_DEF [[
---@generic T
---@param items { [integer]: T }
---@return T
local function first(items) end

---@class Item
local prototype = {}
prototype.<!name!> = 'item'

---@type { [number]: Item }
local items
return first(items).<?name?>
]]

TEST_DEF [[
---@generic T
---@param items { [number]: T }
---@return T
local function first(items) end

---@class Item
local prototype = {}
prototype.<!name!> = 'item'

---@type Item[]
local items
return first(items).<?name?>
]]

TEST_DEF [[
---@generic T
---@param items { [number]: T }
---@return T
local function first(items) end

---@class Item
local prototype = {}
prototype.<!name!> = 'item'

---@type { [integer]: Item }
local items
return first(items).<?name?>
]]

TEST_DEF [[
---@generic K
---@param items { [K]: number }
---@return K
local function firstKey(items) end

---@class Item
local prototype = {}
prototype.<!name!> = 'item'

---@type { [Item]: number }
local items
return firstKey(items).<?name?>
]]

TEST_DEF [[
---@generic K
---@param items { [K]: Item }
---@return K
local function firstKey(items) end

---@class Item
local prototype = {}
prototype.name = 'item'

---@type Item[]
local items
return firstKey(items).<?name?>
]]

TEST_DEF [[
---@generic K
---@param items { [K]: number }
---@return K
local function firstKey(items) end

---@class Item
local prototype = {}
prototype.<!name!> = 'item'

---@type { [Item]: integer }
local items
return firstKey(items).<?name?>
]]

TEST_DEF [[
---@generic K
---@param items { [K]: integer }
---@return K
local function firstKey(items) end

---@class Item
local prototype = {}
prototype.<!name!> = 'item'

---@type { [Item]: number }
local items
return firstKey(items).<?name?>
]]

TEST_DEF [[
---@class Item
local Item = {}
function Item:<!run!>() end

---@type table<number, table<number, Item>>
local items
local result = items[1][1].<?run?>
]]

TEST_DEF [[
---@type { [1]?: <!{}!> }
local values
local <!value!> = values[1]
print(<?value?>)
]]

TEST_DEF [[
---@class OptionalIndexed
---@field [1]? <!{}!>
local values
local <!value!> = values[1]
print(<?value?>)
]]

TEST_DEF [[
---@alias FirstEmpty <!{}!>
---@alias SecondEmpty <!{}!>
---@type { [1]?: FirstEmpty | SecondEmpty }
local values
local <!value!> = values[1]
print(<?value?>)
]]

TEST_DEF [[
---@type <!{}!>
local <!value!>
print(<?value?>)
]]

TEST_DEF [[
local original = {}
local <!value!> = original
print(<?value?>)
]]

TEST_DEF [[
---@alias First <!{}!>
---@alias Second <!{}!>
---@type First | Second
local <!value!>
print(<?value?>)
]]

TEST_DEF [[
---@type <!{ x: number } & { y: string }!>
local <!value!>
print(<?value?>)
]]

TEST_DEF [[
---@alias Empty {}
---@type <!Empty & any!>
local <!value!>
print(<?value?>)
]]

TEST_DEF [[
---@generic T
---@param input T
---@return T & any
---@return T
local function split(input) end

---@type <!{}!>
local input
local intersection, <!value!> = split(input)
print(<?value?>)
]]

TEST_FRAME([[
---@type ExternalRecord
local <!value!>
print(<?value?>)
]], function (marks, uri, scope)
    local source = scope.uri / 'external-record.lua'
    local text, sourceMarks = test.catch('---@alias ExternalRecord <!{}!>\n', '!')
    local file <close> = ls.file.setServerText(source, text)
    assert(scope:awaitSnapshot(source))
    ---@async
    local function check(expected)
        local results = ls.feature.definition(uri, marks['?'][1][1])
        local byUri = {}
        for _, result in ipairs(results) do
            byUri[result.uri] = result.range
        end
        lt.assertEquals(#results, expected and 2 or 1)
        lt.assertEquals(byUri[uri], marks['!'][1])
        lt.assertEquals(byUri[source], expected)
    end
    check(sourceMarks['!'][1])

    local updated, updatedMarks = test.catch('\n---@alias ExternalRecord <!{ x: string }!>\n', '!')
    file:setServerText(updated)
    assert(scope:awaitSnapshot(source))
    check(updatedMarks['!'][1])

    file:setServerText('---@alias ExternalRecord string\n')
    assert(scope:awaitSnapshot(source))
    check(nil)
end)

TEST_DEF [[
---@class Indexed<V>: { [number]: V }
---@type Indexed<<!{}!>>
local items

---@generic T
---@param items T
---@return fun<V>(items: { [number]: V }): V
---@return T
local function iterator(items) end

for <!value!> in iterator(items) do
    print(<?value?>)
end
]]

TEST_DEF [[
---@class Indexed<K, V>: { [K]: V }
---@type Indexed<number, <!{}!>>
local items

---@generic T
---@param items T
---@return fun<V>(items: { [number]: V }): V
---@return T
local function iterator(items) end

for <!value!> in iterator(items) do
    print(<?value?>)
end
]]

TEST_DEF [[
---@class Item
local Item = {}
function Item:<!run!>() end

---@type table<number, Item>
local items

---@generic T: table
---@param t T
---@return fun<V>(table: { [number]: V }, i?: integer): (integer, V)
---@return T
---@return integer i
local function ipairs(t) end

for i, v in ipairs(items) do
    local result = v.<?run?>
end
]]

TEST_DEF [[
---@class Item
local Item = {}
function Item:<!run!>() end

---@type { [number]: Item }
local items

---@generic T: table
---@param t T
---@return fun<V>(table: { [number]: V }, i?: integer): (integer, V)
---@return T
---@return integer i
local function ipairs(t) end

for i, v in ipairs(items) do
    local result = v.<?run?>
end
]]

TEST_DEF [[
---@class Item
local Item = {}
function Item:<!run!>() end

---@type table<Item, Item>
local items

---@generic T: table
---@param t T
---@return fun<K, V>(table: table<K, V>, index: K?): (K, V)
---@return T
---@return nil
local function pairs(t) end

for k, v in pairs(items) do
    local result = v.<?run?>
end
]]

TEST_DEF [[
---@class Item
local Item = {}
function Item:<!run!>() end

---@type table<Item, Item>
local items

---@generic T: table
---@param t T
---@return fun<K, V>(table: table<K, V>, index: K?): (K, V)
---@return T
---@return nil
local function pairs(t) end

for k, v in pairs(items) do
    local result = k.<?run?>
end
]]

TEST_DEF [[
---@class Item
local Item = {}
function Item:<!run!>() end

---@type table<number, table<number, Item>>
local items

---@generic T: table
---@param t T
---@return fun<V>(table: table<number, V>, i?: integer): (integer, V)
---@return T
---@return integer i
local function ipairs(t) end

for i, v in ipairs(items) do
    local v2 = v[1]
    local result = v2.<?run?>
end
]]

TEST_DEF [[
---@class A
---@field <!x!> number

---@param a A
local function f(a) end

f {
    <?x?> = 1,
}
]]

TEST_DEF [[
---@class A
---@field <!x!> number

---@type A
local t = {
    <?x?> = 1,
}
]]

TEST_DEF [[
---@type { child: { <!x!>: number }, x: string }
local t
t = ({
    child = { <?x?> = 1 },
})
]]

TEST_DEF [[
---@class A
---@field x number

local t = { <?x?> = 1 }
]]

TEST_DEF [[
---@type { x: number }
local t = { x = <?1?> }
]]

TEST_DEF [[
---@class Foo
local Foo = {}
function Foo:<!bar!>() end

---@generic T
---@param value T
---@return T
local function identity(value) end

return identity(Foo).<?bar?>
]]

TEST_DEF [[
---@class Foo
local Foo = {}
function Foo:bar() end

---@generic T
---@param value `T`
---@return T
local function resolve(value) end

return resolve(Foo).<?bar?>
]]

TEST_DEF [[
---@type table<string, integer>
local value = {
    <!a!> = 1,
    b = 2,
}

return value.<?a?>
]]

TEST_DEF [[
---@class A
local prototype
prototype.<!x!> = 1

---@type A[]
local items
local item = items[1]
return item.<?x?>
]]

TEST_DEF [[
---@class A
local prototype
prototype.<!x!> = 1

---@type { [number]: A }
local items
local item = items[1]
return item.<?x?>
]]

TEST_DEF [[
---@class First
local first = {}
function first:<!run!>() end

---@class Second
local second = {}
function second:run() end

---@type { [number]: First }
local items
return items[1].<?run?>
]]

TEST_DEF [[
---@class ParentAssignment
local P = {}
function P:run() end
---@class ChildAssignment: ParentAssignment
local C = {}
C.<?<!run!>?> = function(self) end
]]

for _, prefix in ipairs { '', 'local ' } do
    TEST_FRAME(prefix .. [[NewShipType = StartShipConfig()
NewShipType.<?displayedName?> = 'ship1'
]], function (marks, uri, scope)
        local library = scope.uri / 'ship-meta.lua'
        local code, source = test.catch([[
---@meta

---@class Ship
---@field <!displayedName!> string

---@return Ship
function StartShipConfig() end
]], '!')
        local meta <close> = ls.file.setServerText(library, code)
        assert(scope:awaitSnapshot(library))
        local other = scope.uri / 'ship2.lua'
        local peer <close> = ls.file.setServerText(other, prefix .. [[NewShipType = StartShipConfig()
NewShipType.displayedName = 'ship2'
]])
        assert(scope:awaitSnapshot(other))
        local at = marks['?'][1][1] + 1
        for _, request in ipairs { ls.feature.definition, ls.feature.declaration } do
            local result = request(uri, at)
            lt.assertEquals(#result, 1, prefix)
            lt.assertEquals(result[1].uri, library)
            lt.assertEquals(result[1].range, source['!'][1])
        end
        local writes = ls.feature.implementation(uri, at)
        lt.assertEquals(#writes, prefix == '' and 2 or 1)
        for _, write in ipairs(writes) do
            assert(write.uri == uri or prefix == '' and write.uri == other)
        end
        if prefix == '' then
            peer:setServerText([[
NewShipType = {}
NewShipType.displayedName = 'ship2'
]])
            assert(scope:awaitSnapshot(other))
            lt.assertEquals(#ls.feature.declaration(uri, at), 0)
            peer:setServerText([[
NewShipType = StartShipConfig()
NewShipType.displayedName = 'ship2'
]])
            assert(scope:awaitSnapshot(other))
            local restored = ls.feature.declaration(uri, at)
            lt.assertEquals(#restored, 1)
            lt.assertEquals(restored[1].uri, library)
        end
        scope.vm:publish(library, nil)
        scope.vm:publish(other, nil)
        scope.vm:flushPublications()
    end)
end

TEST_FRAME([[
---@type { <!id!>: integer }
local user
user.<?id?> = 1
local a = user[<?'id'?>]
local other = { id = 1 }
other.id = 2
local b = other.<?id?>
]], function (marks, uri)
    for i = 1, 2 do
        local result = ls.feature.declaration(uri, marks['?'][i][1] + 1)
        lt.assertEquals(#result, 1)
        lt.assertEquals(result[1].range, marks['!'][1])
    end
    lt.assertEquals(#ls.feature.declaration(uri, marks['?'][3][1]), 0)
end)
