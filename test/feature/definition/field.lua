---@diagnostic disable: await-in-sync

local guide = require 'parser.guide'

TEST_DEF [[
---@class TreeNode
---@field private <!getters!> table
local Node = Define('TreeNode')
Node.<?getters?>.name = function () end
]]

TEST_DEF [[
---@class TreeNode
---@field private getters table
local Node = Define('TreeNode')
Node = Other()
Node.<?getters?>.name = function () end
]]

TEST_DEF [[
X.<!y!> = 1

print(X.<?y?>)
]]

TEST_DEF [[
local x = {}
x.<!y!> = 1

print(x.<?y?>)
]]

TEST_DEF [[
X.<!y!> = 1

local t = X

print(t.<?y?>)
]]

TEST_DEF [[
X.x.<!y!> = 1

local t = X.x

print(t.<?y?>)
]]

TEST_DEF [[
X.x.<!y!> = 1

local t = X

print(t.x.<?y?>)
]]

TEST_DEF [[
local t = {}
t.<!x!> = 1
local first = t
local second = first
second.<?x?>
]]

TEST_DEF [[
local a = { b = {} }
local t = a.b
t.<!c!> = 1
local before = a.b.<?c?>
a.b = { c = 2 }
return before, t.c, a.b.c
]]

TEST_DEF [[
local a = { b = {} }
local t = a.b
t.<!c!> = 1
a.b = { c = 2 }
return t.<?c?>
]]

TEST_DEF [[
local a = { b = {} }
local t = a.b
t.c = 1
a.b = { <!c!> = 2 }
return a.b.<?c?>
]]

TEST_DEF [[
---@class A
---@field x number

---@class B: A
---@field <!x!> boolean

---@type B
local t

t.<?x?>
]]

TEST_DEF [[
---@class A
---@field <!x!> number

---@class B: A

---@type B
local t

t.<?x?>
]]

TEST_DEF [[
---@class IndexParent
---@field [<!1!>]? {}

---@class IndexChild: IndexParent
---@type IndexChild
local value

value[<?1?>]
]]

TEST_DEF [[
---@class IndexParent
---@field [1]? {}

---@class IndexChild: IndexParent
---@type IndexChild
local value

value.<?[1]?>
]]

TEST_FRAME([[
---@type { [<!1!>]?: {} }
local value
return value[<?1?>]
]], function (marks, uri, scope)
    local ast = assert(scope.vm:getCurrentSnapshot(uri))
    for node, kind in ipairs(ast.kind) do
        if kind == 'field' then
            local receiver, complete = scope.vm:evaluate(uri, ast.first[node])
            assert(complete, 'receiver evaluation incomplete')
            local record = assert(ls.vm.asType(receiver), 'receiver is not a record')
            assert(record.indexerSources, 'index source missing from receiver')
            local definitions = scope.vm:getFieldDefinitions(uri, node)
            assert(definitions and definitions[uri], 'index definition missing')
            lt.assertEquals(#definitions[uri], 1)
            local start, finish = guide.getRange(ast, definitions[uri][1])
            lt.assertEquals({ start, finish }, marks['!'][1])
            local results = ls.feature.definition(uri, marks['?'][1][1])
            lt.assertEquals(#results, 1)
            lt.assertEquals(results[1].range, marks['!'][1])
            return
        end
    end
    error('index node missing')
end)

TEST_DEF [[
---@type { [<!'key'!>]?: string }
local value
return value.<?key?>
]]

TEST_DEF [[
---@class Indexed
---@field [<!'key'!>]? {}
local value
return value.<?key?>
]]

TEST_DEF [[
---@alias Optional<T> { [<!'key'!>]?: T }
---@type Optional<string>
local value
return value.<?key?>
]]

TEST_DEF [[
---@alias First { [<!'key'!>]?: string }
---@alias Second { [<!'key'!>]?: string }
---@type First | Second
local value
return value.<?key?>
]]

TEST_DEF [[
---@alias First { [<!'key'!>]?: string, [number]: boolean }
---@alias Second { [<!'key'!>]?: string, [number]: boolean }
---@type First | Second
local value
return value.<?key?>
]]

TEST_DEF [[
---@type { [number]: boolean, [<!1!>]?: string }
local value
return value[<?1?>]
]]

TEST_DEF [[
---@type { ['key']?: string, <!name!>: boolean }
local value
return value.<?name?>
]]

TEST_FRAME([[
---@type IndexedAlias
local value
return value.<?key?>
]], function (marks, uri, scope)
    local source = scope.uri / 'index-alias.lua'
    local text, sourceMarks = test.catch([[
---@alias IndexedAlias { [<!'key'!>]?: string }
]], '!')
    local file <close> = ls.file.setServerText(source, text)
    assert(scope:awaitSnapshot(source))
    local results = ls.feature.definition(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].uri, source)
    lt.assertEquals(results[1].range, sourceMarks['!'][1])

    local updated, updatedMarks = test.catch([[

---@alias IndexedAlias { [<!'key'!>]?: number }
]], '!')
    file:setServerText(updated)
    assert(scope:awaitSnapshot(source))
    results = ls.feature.definition(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].uri, source)
    lt.assertEquals(results[1].range, updatedMarks['!'][1])

    file:setServerText('---@alias IndexedAlias { [\'other\']?: number }')
    assert(scope:awaitSnapshot(source))
    lt.assertEquals(#ls.feature.definition(uri, marks['?'][1][1]), 0)
end)

TEST_DEF [[
---@class StringParent
---@field [<!'key'!>]? {}

---@class StringChild: StringParent
---@type StringChild
local value

print(value.<?key?>)
]]

TEST_DEF [[
---@class Indexed
---@field [<!true!>]? MissingType
---@type Indexed
local value
return value[<?true?>]
]]

TEST_DEF [[
---@class Parent
---@field [1] string
---@class Child: Parent
---@field [<!1!>] boolean
---@type Child
local value
return value[<?1?>]
]]

TEST_DEF [[
---@class Parent
---@field [<!1!>] boolean
---@class Child: Parent
---@field [number] string
---@type Child
local value
return value[<?1?>]
]]

TEST_DEF [[
---@class Indexed
---@field [<!number!>] string
---@type Indexed
local value
return value[<?1?>]
]]

TEST_FRAME([[
---@class Child: Parent
---@type Child
local value
return value.<?key?>
]], function (marks, uri, scope)
    local source = scope.uri / 'index-parent.lua'
    local text, sourceMarks = test.catch([[
---@class Parent
---@field [<!'key'!>]? {}
]], '!')
    local file <close> = ls.file.setServerText(source, text)
    assert(scope:awaitSnapshot(source))
    local results = ls.feature.definition(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].uri, source)
    lt.assertEquals(results[1].range, sourceMarks['!'][1])

    ---@async
    local function fields()
        local names = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.kind == ls.spec.CompletionItemKind.Field then
                names[item.filterText or item.label] = true
            end
        end
        return names
    end
    lt.assertEquals(fields(), { key = true })
    file:setServerText([[
---@class Parent
---@field ['other']? {}
]])
    assert(scope:awaitSnapshot(source))
    lt.assertEquals(#ls.feature.definition(uri, marks['?'][1][1]), 0)
    lt.assertEquals(fields(), { other = true })
    scope.vm:publish(source, nil)
    scope.vm:flushPublications()
    lt.assertEquals(fields(), {})
end)

TEST_DEF [[
---@class A
local A

function A:x() end

---@class B: A
local B

function <!B:x() end!>

---@type B
local t

local <!<?v?>!> = t.x
]]

TEST_DEF [[
---@class A
local A

function <!A:x() end!>

---@class B: A
local B

---@type B
local t

local <!<?v?>!> = t.x
]]

TEST_DEF [[
---@class Nested
local Nested = {}

---@field <!method!> <!fun()!>

---@type Nested
local n
n.<?method?>()
]]

TEST_DEF [[
---@class Class
---@field <!name!> string
---@field id integer
local mt = {}
mt.<?name?>
]]

TEST_DEF [[
---@class Bare
---@field <!x!> number
local bare = {}

bare.<?x?>
]]

TEST_DEF [[
---@class Bare
---@field x number
local bare = { <!x!> = 1 }
bare.<?x?>
]]

TEST_DEF [[
---@class Bare
---@field x number
local bare = {}
bare = {}
bare.<?x?>
]]

TEST_DEF [[
---@class Recursive
---@field <!next!> Recursive

---@type Recursive
local value
value.next.<?next?>
]]

TEST_DEF [[
---@class ArrayItem
---@field <!name!> string

---@type ArrayItem[]
local items
items[1].<?name?>
]]

TEST_DEF [[
---@class EmptyParent

---@class FieldParent
---@field <!name!> string

---@class Child: EmptyParent, FieldParent

---@type Child
local value
value.<?name?>
]]

TEST_DEF [[
---@class MethodParent
function MethodParent:run() end

---@class MethodChild: MethodParent
---@type MethodChild
local value

value.<?run?>()
]]

TEST_DEF [[
---@class MetaParent
local parent
parent.__index = parent

---@class MetaChild: MetaParent
local child
child.<!<?__index?>!> = child
]]

TEST_DEF [[
---@class Recursive
---@field next Recursive
Recursive = {}

function Recursive:<!run!>() end

Recursive.next.next.<?run?>
]]

TEST_DEF [[
---@class Recursive
---@field next Recursive
Recursive = {}
function Recursive:<!run!>() end
return _ENV.Recursive.next.<?run?>
]]

TEST_DEF [[
---@class Recursive
---@field <!next!> Recursive
Recursive = {}
Recursive.next = nil
return Recursive.<?next?>
]]

TEST_FRAME([[
---@class Recursive
---@field next Recursive
Recursive = {}
function Recursive:<!run!>() end
]], function (marks, uri, scope)
    local reader = scope.uri / 'recursive-class-reader.lua'
    local text, readerMarks = test.catch([[
return Recursive.next.<?run?>
]], '?')
    local readerFile <close> = ls.file.setServerText(reader, text)
    assert(scope:awaitSnapshot(reader))
    local results = ls.feature.definition(reader, readerMarks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].uri, uri)
    lt.assertEquals(results[1].range, marks['!'][1])
end)

TEST_FRAME([[
---@class Previous
local previous = {}
---@class Nearest
local nearest = {}
---@field <!method!> <!fun()!>

---@type Previous
local previousValue
previousValue.<?method?>()

---@type Nearest
local nearestValue
nearestValue.<?method?>()
]], function (marks, uri)
    local previous = ls.feature.definition(uri, marks['?'][1][1])
    lt.assertEquals(#previous, 0)

    local nearest = ls.feature.definition(uri, marks['?'][2][1])
    lt.assertEquals(#nearest, 2)
    lt.assertEquals(nearest[1].range, marks['!'][1])
    lt.assertEquals(nearest[2].range, marks['!'][2])
end)

TEST_DEF [[
---@generic T, M
---@param base T
---@param options M
---@return T & M['defaults']
local function extend(base, options) end
local defaults = { port = 10 }
defaults.<!port!> = 80
local result = extend({}, { defaults = defaults })
return result.<?port?>
]]

TEST_DEF [[
---@generic A, B
---@param a A
---@param b B
---@return A['defaults'] | B['defaults']
local function combine(a, b) end
local result = combine({ defaults = { child = { <!port!> = 80 } } }, { defaults = { child = { <!port!> = 80 } } })
return result.child.<?port?>
]]

TEST_DEF [[
---@generic A, B
---@param a A
---@param b B
---@return A['defaults'] & B['defaults']
local function combine(a, b) end
local result = combine({ defaults = { <!port!> = 80 } }, { defaults = { <!port!> = 80, other = true } })
return result.<?port?>
]]

TEST_DEF [[
---@generic A, B
---@param a A
---@param b B
---@return A['defaults'] & B['defaults']
local function combine(a, b) end
local result = combine({ defaults = { <!port!> = 80 } }, { defaults = { <!port!> = 80 } })
return result.<?port?>
]]

TEST_DEF [[
---@generic M
---@param options M
---@return M['defaults']
local function defaults(options) end
---@generic A, B
---@param a A
---@param b B
---@return A | B
local function combine(a, b) end
local first = defaults({ defaults = { <!port!> = 80 } })
local second = defaults({ defaults = { port = 80 } })
local combined = combine(first, second)
local _ = combined.port
return first.<?port?>
]]

TEST_DEF [[
---@generic A, B
---@param a A
---@param b B
---@return A['defaults'] | B['defaults']
local function combine(a, b) end
local a, b = {}, {}
a.self = a
b.self = b
a.<!port!> = 80
b.<!port!> = 80
local result = combine({ defaults = a }, { defaults = b })
return result.self.<?port?>
]]

TEST_FRAME([[
---@declareclass name
---@param name string
local function Class(name) end
---@class Gadget
local M = Class('Gadget')
local old = M.<?create?>
function M.<!create!>(input)
    return old(input)
end
return M.<?create?>('x')
]], function (marks, uri, scope)
    local other = scope.uri / 'z-gadget.lua'
    local text, original = test.catch([[
---@declareclass name
---@param name string
local function Class(name) end
---@class Gadget
local M = Class('Gadget')
---@return integer
function M.<!create!>(input) end
]], '!')
    local file <close> = ls.file.setServerText(other, text)
    assert(scope:awaitSnapshot(other))
    local before = ls.feature.definition(uri, marks['?'][1][1])
    lt.assertEquals(#before, 1)
    lt.assertEquals(before[1].uri, other)
    lt.assertEquals(before[1].range, original['!'][1])
    local after = ls.feature.definition(uri, marks['?'][2][1])
    lt.assertEquals(#after, 1)
    lt.assertEquals(after[1].uri, uri)
    lt.assertEquals(after[1].range, marks['!'][1])
end)
