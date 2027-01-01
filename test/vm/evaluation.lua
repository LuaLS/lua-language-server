local snapshot   = require 'parser'
local guide      = require 'parser.guide'
local newVM      = test.newIndexVM
local returnRead = require 'test.vm.return-read'

local function signatureEntriesShape(entries)
    local result = {}
    for index, entry in ipairs(entries) do
        local shaped = { type = entry.type }
        if entry.name then
            shaped.name = entry.name
        end
        result[index] = shaped
    end
    return result
end

local function publishCode(vm, uri, code, options)
    local ast = snapshot.parse(code, options)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

do
    local vm = ls.vm.create()
    local uri = 'use.lua'
    local ast = publishCode(vm, uri, [[
---@type table<string, integer>
local dict
]])
    local application
    for id, kind in ipairs(ast.kind) do
        if kind == 'cat-generic' then application = id end
    end
    ---@async
    local function check(expected)
        local bare = ls.vm.evaluateNamedType(vm, uri, 'table')
        lt.assertEquals(bare, ls.vm.typeValue('table'))
        local value, complete = ls.vm.evaluateType(vm, uri, assert(application))
        lt.assertEquals(complete, expected ~= nil)
        if complete then
            local expanded, ready = ls.vm.expandAliases(value)
            lt.assertEquals(ready, true)
            local indexer = assert(ls.vm.asType(expanded)?.indexer)
            lt.assertEquals(ls.vm.viewValue(indexer[1]), 'string')
            lt.assertEquals(ls.vm.viewValue(indexer[2]), expected)
        end
    end
    check(nil)
    publishCode(vm, 'tools', test.includeCodes.indexTable)
    check('integer')
    publishCode(vm, 'tools', '---@alias table<K, V> { [K]: boolean }')
    check('boolean')
    vm:publish('tools', nil)
    check(nil)
    publishCode(vm, 'tools', test.includeCodes.indexTable)
    check('integer')
end

---@async
local function evaluateReturn(code, options)
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code, options)
    return vm:evaluate('test.lua', returnRead(ast))
end

---@async
local function evaluateExpandedReturn(code, options)
    local value, complete = evaluateReturn(code, options)
    if not complete then
        return nil, false
    end
    return ls.vm.expandAliases(value)
end

---@async
local function expectReturn(code, expected, options)
    local value, complete = evaluateExpandedReturn(code, options)
    lt.assertEquals(complete, true, code)
    lt.assertEquals(value, expected, code)
end

do
    local options = { nonestandardSymbols = { '+=', '*=', '>>=' } }
    expectReturn('local i = 1; i += 1; return i', 2, options)
    expectReturn('local i = 1; i += 3; i *= 2; return i', 8, options)
    expectReturn('local i = 8; i >>= 2; return i', 2, options)
    expectReturn('local t = { x = 2 }; t.x += 3; return t.x', 5, options)
    expectReturn('local i = 4; i += i; return i', 8, options)
    expectReturn('local t = { x = 2 }; t["x"] += t.x; return t.x', 4, options)
    expectReturn('local function f() return 3, 4 end; local i = 2; i += f(); return i', 5, options)
    expectReturn('local i = 1; do local i = 2; i += 3 end; return i', 1, options)
end

---@async
local function expectIncomplete(code)
    local value, complete = evaluateExpandedReturn(code)
    lt.assertEquals(complete, false, code)
    lt.assertEquals(value, nil, code)
end

---@async
local function expectReturnType(code, expected, options)
    local value, complete = evaluateExpandedReturn(code, options)
    lt.assertEquals(complete, true, code)
    lt.assertEquals(type(value), 'table', code)
    lt.assertEquals(ls.vm.viewValue(value), expected, code)
end

do
    local options = {
        nonstandardSymbols = { '?.', '?[', '?:', '?(', '??' },
        optionalChainFalsy = true,
    }
    expectReturn('local obj = false; return obj?.child.name', false, options)
    expectReturn('local obj = false; return obj?[1] ?? 42', false, options)
    expectReturn('local obj = nil; return obj?.child ?? 42', 42, options)
    expectReturn('local obj = false; return obj?:run().value', false, options)
    expectReturn('local fn = false; return fn?(1).name', false, options)
    expectReturn('local obj = { child = false }; return obj?.child?.name', false, options)
    expectReturnType([[
---@alias MaybeBox { child: { value: integer } } | false | nil
---@type MaybeBox
local obj
return obj?.child.value
]], 'integer | false | nil', options)
    expectReturnType([[
---@type (fun(): integer, string) | false
local fn
local _, second = fn?()
return second
]], 'string | nil', options)
end

do
    local options = { nonstandardSymbols = { 'in' } }
    expectReturn('local t = { x = 3, y = 4 }; local y, x in t; return x * 10 + y', 34, options)
    expectReturn('local x = { x = 5 }; local x in x; return x', 5, options)
    expectReturn('local x, y; x, y in ({ y = 3, x = 1 }); return x + y', 4, options)
    expectReturn('local t = {}; t.x in ({ x = false }); return t.x', false, options)
    expectReturn('local t = {}; t[2] in ({ 5, 6 }); return t[2]', 6, options)
    expectReturn('local x in ({ x = false }); return x', false, options)
    expectReturn('local t = {}; t.x = 42; local x in t; return x', 42, options)
    expectReturn('local t = {x=2}; t.x = 3; local x in t; return x', 3, options)
    expectReturn('local x, y; x, y in ({ x = 1, y = 3 }); return y', 3, options)
    expectReturnType([[
---@return { x: integer, y: string }, boolean
local function get() end
local x, y in get()
return y
]], 'string', options)
end

do
    expectReturn("return 'ui.' .. 'Button'", 'ui.Button')
    expectReturn("local prefix = 'ui' .. '.'; return prefix .. 'Button'", 'ui.Button')
    expectReturn("local prefix = '中文' .. '.'; return prefix .. '按钮'", '中文.按钮')
    expectReturnType("---@type string\nlocal prefix\nreturn prefix .. 'Button'", 'string')
    expectReturnType("---@type 'ui.' | 'app.'\nlocal prefix\nreturn prefix .. 'Button'", 'string')
    expectReturnType("return 1 .. 'b'", 'string')
    local prefix = ('a'):rep(4095)
    expectReturn("return '" .. prefix .. "' .. 'b'", prefix .. 'b')
    expectReturnType("return '" .. prefix .. "' .. 'bc'", 'string')
end

expectReturnType('return HostData', 'any')
expectReturnType('return _ENV.HostData', 'any')
expectReturnType('local env = _ENV; return env.HostData', 'any')
expectReturnType('local t = {}; t.HostData = 1; return HostData', 'any')
expectReturnType('do local _ENV = {}; HostData = 1 end; return HostData', 'any')
expectReturn('HostData = nil; return HostData', nil)
expectReturn('local x = HostData; HostData = 1; return x', nil)
expectReturn('local _ENV = {}; return HostData', nil)
expectReturn('local HostData; return HostData', nil)

do
    local options = { version = 'Lua 5.1', jit = true, enableLuaJITExtensions = true }
    expectReturn('return false ?? 7', false, options)
    expectReturn('return nil ?? 7', 7, options)
    expectReturn('return true ? false : 1', false, options)
    expectReturn('return true ? nil : 1', nil, options)
    expectReturn('return false ? 1 : true ? 2 : 3', 2, options)
    expectReturn('return false || true ? 3 : 4', 3, options)
    expectReturn('return !1 && 2 || 3', 3, options)
    expectReturnType('return 1 != 2', 'boolean', options)
    expectReturnType('return 1 ~= 1', 'boolean', options)
    expectReturn('return 0xFF_FF ~>> 8', 255, options)
    expectReturn('return 0x8000_0000 ~>> 33', -1073741824, options)
    expectReturn('local i = -8; i ~>>= 2; return i', -2, options)
    expectReturn('local t = { x = 1 }; t?.x += 2; return t.x', 3, options)
    expectReturn('local t = {}; t?.["x"] = 4; return t.x', 4, options)
    expectReturn('local i = 5; i ~= 3; return i', 6, options)
    expectReturn('local s = "a"; s ..= "b"; return s', 'ab', options)
    expectReturn('const i = 0__x__1__0; return i', 16, options)
    expectReturn('local f = || -> 11; return f()', 11, options)
    expectReturn('local f = x -> x; return f(12)', 12, options)
    expectReturn('const function f() return 13 end; return f()', 13, options)
end

-- 其他文件临时替换后恢复原函数，读取者仍能取得同一份签名。
do
    local vm = newVM()
    publishCode(vm, 'api.lua', 'function loadData() return 1 end')
    publishCode(vm, 'wrapper.lua', [[
        local saved = loadData
        loadData = function () return 2 end
        loadData = saved
    ]])
    local ast = publishCode(vm, 'reader.lua', 'return loadData')
    ---@async
    local function read()
        return vm:evaluate('reader.lua', returnRead(ast))
    end
    local value, complete = read()
    lt.assertEquals(complete, true)
    assert(ls.vm.isFunctionSignature(value))

    -- 签名相同的两个函数不是同一个对象，无法求值的写入也不能忽略。
    for _, code in ipairs {
        'function loadData() return 1 end',
        'loadData = unknown()',
        'loadData = nil',
    } do
        publishCode(vm, 'wrapper.lua', code)
        value, complete = read()
        lt.assertEquals(complete, false, code)
        lt.assertEquals(value, nil, code)
    end
end

expectReturnType([[
---@class string: StringMembers
---@class StringMembers
---@field size integer
---@type string
local value
return value.size
]], 'integer')

expectReturnType([[
---@class string: StringMembers
---@class StringMembers
local members = {}
---@return integer
function members:measure() end
return ('text'):measure()
]], 'integer')

expectReturnType([[
---@class integer: number
---@class number
---@field marker boolean
return (1).marker
]], 'boolean')

expectReturnType([[
---@class boolean
---@field marker integer
return (true).marker
]], 'integer')

expectReturnType([[
---@class table
---@field marker integer
---@type table
local value
return value.marker
]], 'integer')

expectReturnType([[
---@class table
---@field marker integer
local value = {}
return value.marker
]], 'integer')

expectReturnType([[
---@class table
---@field marker integer
local value = { marker = true }
return value.marker
]], 'integer')

expectReturn([[
---@class table
---@field marker integer
local value = {}
return value.other
]], nil)

expectIncomplete([[
---@class table: UnknownTableParent
local value = {}
return value.marker
]])

expectReturnType([[
---@class function
---@field marker integer
local function value() end
return value.marker
]], 'integer')

expectIncomplete([[
---@type string
local value
return value.marker
]])

expectReturnType([[
---@class string: StringMembers
---@class StringMembers
---@field size integer
---@type string
local value
return value
]], 'string')

expectReturn([[
---@class EventSink
---@field on fun(event: 'start'): integer
---@field on fun(event: 'stop'): string
---@type EventSink
local sink
return sink.on('stop')
]], ls.vm.typeValue('string'))

expectReturnType([[
---@class EventSink
---@field on fun(event: 'start'): integer
---@field other fun(event: 'stop'): boolean
---@field on fun(event: 'stop'): string
---@type EventSink
local sink
return sink.on('start')
]], 'integer')

expectReturnType([[
---@class EventSink
---@field on fun(event: 'start'): integer
---@field other fun(event: 'stop'): boolean
---@field on fun(event: 'stop'): string
---@type EventSink
local sink
return sink.other('stop')
]], 'boolean')

expectReturnType([[
---@class Parent
---@field on fun(event: 'start'): integer
---@field on fun(event: 'stop'): string
---@class Child: Parent
---@field on fun(event: 'stop'): boolean
---@type Child
local sink
return sink.on('stop')
]], 'boolean')

expectReturnType([[
---@class Box<T>
---@field on fun(event: 'first'): T
---@field on fun(event: 'second'): string
---@type Box<integer>
local box
return box.on('first')
]], 'integer')

expectReturn([[
---@class EventSink
---@field on fun(): integer
local sink = {}
sink = { on = function () return 'new' end }
return sink.on()
]], 'new')

expectReturnType([[
---@class EventSink
---@field on fun(event: 'start'): integer
---@field on fun(event: 'stop'): string
local sink = {}
return sink.on('stop')
]], 'string')

expectReturnType([[
---@alias Identity<T> T
---@type Identity<boolean>
local value
return value
]], 'boolean')

expectReturnType([[
---@alias legacy-result.item integer
---@type legacy-result.item[]?
local value
return value
]], 'legacy-result.item[] | nil')

expectReturnType([[
---@alias legacy-result.item integer
---@type legacy-result.item[]
local value
return value[1]
]], 'integer')

expectReturnType([[
---@alias integer-integer boolean
---@type integer-integer
local value
return value
]], 'never')

expectReturnType([[
---@alias Identity<T> `T`
---@type Identity<42>
local value
return value
]], 'string')

expectReturnType([[
---@type { value: integer }
local _ENV = {}
return value
]], 'integer')

expectReturn([[
local _ENV = {}
value = 42
return value
]], 42)

expectReturn([[
local old = {}
local _ENV = old
_ENV = {}
value = 2
return old.value
]], nil)

expectReturn([[
local old = {}
local _ENV = old
value = 1
_ENV = {}
return old.value
]], 1)

expectReturn([[
local _ENV = {}
_ENV = {}
value = 2
return value
]], 2)

expectReturn([[
local _ENV = {}
value = 1
_ENV = {}
return value
]], nil)

expectReturn([[
local _ENV = {}
value = 1
_ENV = {}
value = 2
return value
]], 2)

expectIncomplete([[
local _ENV = { value = 1 }
_ENV = nil
return value
]])

expectReturn([[
local _ENV = { value = 1 }
_ENV = { value = 2 }
return value
]], 2)

expectReturnType([[
local _ENV = { value = 1 }
if condition then
    _ENV = { value = 2 }
end
return value
]], '1 | 2')

expectReturnType([[
SharedValue = 1
local condition = ...
if condition then
    _ENV = { SharedValue = 2 }
end
return SharedValue
]], '1 | 2')

expectReturn([[
value = 1
local condition = ...
if condition then
    _ENV = { value = 2 }
end
---@cast value string
return value
]], ls.vm.typeValue('string'))

expectReturn([[
value = 1
local condition = ...
if condition then
    _ENV = { value = 2 }
end
---@cast value string
value = 3
return value
]], 3)

expectReturnType([[
SharedValue = 1
local condition = ...
while condition do
    _ENV = { SharedValue = 2 }
end
return SharedValue
]], '1 | 2')

expectReturn([[
SharedValue = 1
local original = _ENV
_ENV = { SharedValue = 2 }
_ENV = original
return SharedValue
]], 1)

expectReturn([[
---@type { value: integer }
_ENV = {}
return value
]], ls.vm.typeValue('integer'))

expectReturn([[
---@class EnvironmentClass
---@field value integer
_ENV = {}
return value
]], ls.vm.typeValue('integer'))

expectReturnType([[
local condition = ...
if condition then
    ---@type { value: integer }
    _ENV = {}
else
    _ENV = { value = 2 }
end
return value
]], 'integer | 2')

expectReturn([[
_ENV = { value = 1 }
value = 2
return value
]], 2)

expectReturn([[
local old = _ENV
_ENV = {}
_ENV = old
value = 2
_ENV = {}
return value
]], nil)

expectReturnType([[
local old = _ENV
_ENV = {}
_ENV = old
value = 2
local condition = ...
if condition then
    _ENV = {}
end
return value
]], '2 | nil')

expectReturn([[
local condition = ...
if condition then
    _ENV = {}
end
value = 2
return value
]], 2)

expectReturnType([[
_ENV = { value = 1 }
local condition = ...
if condition then
    _ENV = { value = 2 }
end
return value
]], '1 | 2')

expectReturn([[
_ENV = { value = 1 }
local condition = ...
if condition then
    _ENV = { value = 2 }
end
value = 3
return value
]], 3)

expectReturn([[
local old = _ENV
_ENV = {}
_ENV = old
value = 2
return value
]], 2)

expectReturn([[
local old = _ENV
_ENV = {}
_ENV = old
_ENV.value = 2
return value
]], 2)

expectReturn([[
local old = _ENV
_ENV = {}
_ENV = old
value = 1
---@cast value string
return value
]], ls.vm.typeValue('string'))

expectReturn([[
local function make()
    return { value = 4 }
end
_ENV = make()
return value
]], 4)

expectIncomplete([[
_ENV = nil
return value
]])

expectReturnType([[
local condition = ...
if condition then
    _ENV = { value = 1 }
else
    _ENV = { value = 2 }
end
return value
]], '1 | 2')

expectReturn([[
_ENV = { value = 1 }
_ENV.value = 2
return value
]], 2)

expectReturn([[
_ENV = { value = 1 }
---@cast value string
return value
]], ls.vm.typeValue('string'))

expectReturn([[
local original = _ENV
_ENV = { value = 1 }
local _ENV = original
SharedValue = 3
return SharedValue
]], 3)

expectReturn([[
_ENV = { value = 1 }
local alias = _ENV
alias.value = 2
return value
]], 2)

expectIncomplete([[
SharedValue = 1
local function rebind()
    _ENV = { SharedValue = 2 }
end
rebind()
return SharedValue
]])

expectReturnType([[
SharedValue = 1
local function read()
    return SharedValue
end
_ENV = { SharedValue = 2 }
return read()
]], '1 | 2')

expectReturnType([[
local function read(condition)
    local value = 0
    if condition then
        value = 1
    else
        value = 2
    end
    return value
end
return read()
]], '1 | 2')

expectReturn([[A = 1
return A
]], 1)

expectReturnType([[
---@class Recursive
---@field next Recursive
Recursive = {}
return Recursive.next
]], 'Recursive')

expectReturnType([[
---@class Recursive
---@field next Recursive
Recursive = {}
Recursive.next = nil
return Recursive.next
]], 'Recursive')

do
    local value, complete = evaluateReturn [[
---@class Recursive
---@field next Recursive
Recursive = { other = 7 }
return Recursive
]]
    lt.assertEquals(complete, true)
    lt.assertEquals(value.other, 7)
end

expectReturn([[
---@class Recursive
---@field next Recursive
Recursive = {}
function Recursive:run() return 42 end
return Recursive.next:run()
]], 42)

expectReturn([[
---@class Recursive
---@field next Recursive
Recursive = {}
function Recursive:run() return 42 end
return _ENV.Recursive.next:run()
]], 42)

expectReturn([[
---@class Recursive
---@field next Recursive
_ENV.Recursive = {}
function Recursive:run() return 42 end
return Recursive.next:run()
]], 42)

expectReturn([[
---@class Recursive
---@field next Recursive
Recursive = {}
function Recursive:run() return 42 end
local environment = _ENV
return environment['Recursive'].next:run()
]], 42)

expectReturn([[
---@class Recursive
---@field next Recursive
Recursive = {}
Recursive.other = 7
return Recursive.other
]], 7)

expectReturn([[
---@class Recursive
Recursive = {}
function Recursive:run() return 1 end
function Recursive:run() return 2 end
return Recursive:run()
]], 2)

expectReturn([[
---@class Recursive
---@field next Recursive
Recursive = {}
Recursive = { next = 7 }
return Recursive.next
]], 7)

expectReturn([[
---@class Recursive
Recursive = {}
function Recursive:run() return 42 end
Recursive = {}
function Recursive:run() return 7 end
---@type Recursive
local instance
return instance:run()
]], 42)

expectReturn([[
---@class Recursive
---@field next Recursive
Recursive = {}
local Recursive = { next = 7 }
return Recursive.next
]], 7)

expectReturn([[
---@class Recursive
---@field next Recursive
Recursive = {}
local _ENV = { Recursive = { next = 7 } }
return _ENV.Recursive.next
]], 7)

expectReturn([[
if condition then
    ---@class Recursive
    ---@field next Recursive
    Recursive = {}
end
return Recursive.next
]], nil)

do
    local vm = newVM()
    publishCode(vm, 'recursive-class.lua', [[
---@class Recursive
---@field next Recursive
Recursive = {}
]])
    publishCode(vm, 'recursive-method.lua', [[
function Recursive:run() return 42 end
]])
    local reader = publishCode(vm, 'recursive-reader.lua', [[
return Recursive.next:run()
]])
    local read = returnRead(reader)
    lt.assertEquals(vm:evaluate('recursive-reader.lua', read), 42)

    publishCode(vm, 'recursive-method.lua', [[
function Recursive:run() return 43 end
]])
    lt.assertEquals(vm:evaluate('recursive-reader.lua', read), 43)
    vm:publish('recursive-method.lua', nil)
    local _, complete = vm:evaluate('recursive-reader.lua', read)
    lt.assertEquals(complete, false)
end

expectReturn([[
A.B.C = 1
return A.B.C
]], 1)

expectReturn([[
A[1].C = 1
return A[1].C
]], 1)

expectReturnType([[
---@alias BatchAlias 1 | 2 | 3
---@type BatchAlias
local value
return value
]], '1 | 2 | 3')

expectReturnType([[
---@alias BatchAlias number?
---@type BatchAlias
local value
return value
]], 'number | nil')

expectReturnType([[
---@alias BatchAlias number[]
---@type BatchAlias
local value
return value
]], 'number[]')

expectReturnType([[
---@alias BatchAlias { x: number, y: string }
---@type BatchAlias
local value
return value
]], '{ x: number, y: string }')

expectReturnType([[
---@alias BatchAlias [1, 2, 3]
---@type BatchAlias
local value
return value
]], '[1, 2, 3]')

expectReturnType([[
---@alias BatchAlias table<number, boolean>
---@type BatchAlias
local value
return value
]], '{ [number]: boolean }')

expectReturnType([[
---@type async fun<T1: table, T2>(a: T1, b?: string, ...: T2): (T2[])
local value
return value
]], 'function')

expectReturn([[
---@class Foo
local Foo = {}
function Foo:bar() return 42 end

---@generic T
---@param name `T`
---@return T
local function resolve(name) end

local name = 'Foo'
return resolve(name):bar()
]], 42)

expectReturnType([[
local container = {
    ---@class TableFieldClass
    ---@field value string
    item = {}
}
---@type TableFieldClass
local instance
return instance.value
]], 'string')

for _, signature in ipairs {
    '---@generic T\n---@param name `T` | table\n---@return T\nlocal function resolve(name) end',
    '---@type fun<T>(name: table | `T`): T\nlocal resolve',
} do
    local code = '---@class Sample\nlocal Sample = {}\n' .. signature .. '\n'
    expectReturnType(code .. "return resolve('Sample')", 'Sample')
    expectReturnType(code .. "local name = 'Sample'\nreturn resolve(name)", 'Sample')
    expectReturnType(code .. 'return resolve(Sample)', 'any')
    expectReturnType(code .. 'return resolve({})', 'any')
    expectReturnType(code .. "return resolve('MissingType')", 'MissingType')
    local signatureValue = assert(evaluateReturn(code .. 'return resolve'))
    local parameter = assert(signatureValue.parameters[1].value)
    lt.assertEquals(ls.vm.viewValue(parameter), 'string | table')
end

expectReturnType([[
---@class Sample
local Sample = {}
---@generic T
---@param name `T` | table
---@return T | fun(...): T
local function new(name) end
return new('Sample')
]], 'Sample | function')

expectReturn([[
---@alias Kind.Answer 42
---@type fun<T>(name: Kind.`T` | table | nil): T
local resolve
return resolve('Answer')
]], 42)

expectReturnType([[
---@class Sample
local Sample = {}
---@generic T
---@param name `T` | string
---@return T
local function resolve(name) end
return resolve('Sample')
]], 'any')

expectReturn([[
---@alias Answer 42
---@type fun<T>(name: `T`): T
local resolve
return resolve('Answer')
]], 42)

expectReturnType([[
---@generic T
---@param name `T`
---@return T
local function resolve(name) end
return resolve('MissingType')
]], 'MissingType')

expectReturnType([[
---@class Foo
local Foo = {}
---@generic T
---@param name `T`
---@return T
local function resolve(name) end
return resolve(Foo)
]], 'any')

expectReturn([[
---@class Foo
local Foo = {}
---@generic T
---@param name T
---@return T
local function identity(name) end
return identity('Foo')
]], 'Foo')

expectReturnType([[
---@alias Name.Foo.End 42
---@type fun<T>(names: Name.`T`.End[]): T
local resolve
return resolve({ 'Missing', 'Foo' })
]], 'any')

expectReturnType([[
---@alias Name.Foo.End 42
---@type fun<T>(names: Name.`T`.End[]): T
local resolve
return resolve({ extra = 'Foo' })
]], 'any')

do
    local signature, complete = evaluateReturn [[
---@generic T
---@param names Name.`T`.End[]
---@return T
local function resolve(names) end
return resolve
]]
    lt.assertEquals(complete, true)
    assert(ls.vm.isSignature(signature))
    lt.assertEquals(ls.vm.viewValue(signature.parameters[1].value), 'string[]')
end

expectReturn([[
---@class Parent
local Parent = {}
function Parent:run() return 1 end
---@class Child: Parent
local Child = {}
function Child:run() return 2 end
---@type Child
local instance
return instance:run()
]], 2)

expectReturn([[
---@class Parent
local Parent = {}
function Parent:run() return 1 end
---@class Child: Parent
---@type Child
local instance
return instance:run()
]], 1)

expectReturn([[
---@class First
local First = {}
First.value = 1
---@class Second
local Second = {}
Second.value = 2
---@class Child: First, Second
---@type Child
local unrelated = {}
unrelated.value = 3
---@type Child
local instance
return instance.value
]], 1)

expectReturnType([[
---@class Parent
---@field value number
---@class Child: Parent
local Child = {}
Child.value = false
---@type Child
local instance
return instance.value
]], 'number')

expectReturnType([[
---@type string
local value = 1
return value
]], 'string')

expectReturnType([[
local function split(t)
    return t.first, t.second
end
local _, second = split(source)
return second
]], 'any')

expectReturn([[
local function split(t)
    return t.first, t.second
end
local _, _, third = split(source)
return third
]], nil)

expectReturn([[
local function single() return 1 end
local _, second = single()
return second
]], nil)

expectReturn([[
local owner = { methods = { id = 1 } }
function owner.methods:read()
    return self.id
end
return owner.methods:read()
]], 1)

expectReturnType([[
---@class DiskPath
---@field string fun(self: DiskPath): string
---@class MemoryPath
---@field string fun(self: MemoryPath): string
---@type DiskPath|MemoryPath
local path
return path:string()
]], 'string')

expectIncomplete([[
---@type (fun(): string) | integer
local target
return target()
]])

expectIncomplete([[
---@type (fun(): string)?
local target
return target()
]])

do
    local options = { nonestandardSymbols = { '?.', '?[', '?(', '?:' } }
    expectReturnType([[
    ---@class OptionalBox
    ---@field value string
    ---@type OptionalBox
    local box
    return box?.value
    ]], 'string', options)
    expectReturnType([[
    ---@class OptionalBox
    ---@field value string
    ---@type OptionalBox?
    local box
    return box?.value
    ]], 'string | nil', options)
    expectReturnType([[
    ---@class GuardedOptionalBox
    ---@field value string
    ---@type GuardedOptionalBox?
    local box
    if box == nil then return end
    return box?.value
    ]], 'string', options)
    expectReturnType([[
    ---@type string[]?
    local values
    return values?[1]
    ]], 'string | nil', options)
    expectReturn([[
    local values = nil
    return values?[missing()]
    ]], nil, options)
    expectReturnType([[
    ---@class OptionalOuter
    ---@field child { value: string }
    ---@type OptionalOuter?
    local box
    return box?.child.value
    ]], 'string | nil', options)
    expectReturnType([[
    ---@type (fun(): string)?
    local f
    return f?()
    ]], 'string | nil', options)
    expectReturnType([[
    ---@type (fun(): string)?
    local f
    if f == nil then return end
    return f?()
    ]], 'string', options)
    expectReturn([[
    local f = nil
    return f?(missing())
    ]], nil, options)
    expectReturnType([[
    ---@class OptionalMethod
    ---@field get fun(self: OptionalMethod): string
    ---@type OptionalMethod?
    local box
    return box?:get()
    ]], 'string | nil', options)
    expectReturnType([[
    ---@class OptionalGenericMethod
    ---@field identity fun<T>(self: T): T
    ---@type OptionalGenericMethod?
    local box
    return box?:identity()
    ]], 'OptionalGenericMethod | nil', options)
    expectReturnType([[
    ---@type (fun(): (string, integer))?
    local f
    local first, second = f?()
    return second
    ]], 'integer | nil', options)
    expectReturnType([[
    ---@type fun(): (string, integer)
    local function f() end
    local first, second = f?()
    return second
    ]], 'integer', options)
    expectReturnType([[
    ---@type (fun(): (string, integer))?
    local f
    ---@overload fun(value: nil): 'nil'
    ---@overload fun(first: string, second: integer): 'pair'
    ---@overload fun(first: any, second: any): 'fallback'
    local function choose(...) end
    return choose(f?())
    ]], '"pair" | "fallback" | "nil"', options)
    expectReturnType([[
    ---@type (fun(): (string, integer))?
    local f
    ---@type fun<T>(first: T, second: T): T
    local function choose(first, second) end
    return choose(f?())
    ]], 'any | nil', options)
    expectReturnType([[
    ---@type (fun(): (string, integer))?
    local f
    local result = { f?() }
    return result[2]
    ]], 'integer | nil', options)
end

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [==[
    ---@type string?
    local value
    return value --[[@as string]], value --[[普通注释]]
    ]==])
    local first = returnRead(ast)
    local value, complete = vm:evaluate('test.lua', first)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'string')
    value, complete = vm:evaluate('test.lua', assert(ast.next[first]))
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'string | nil')
end

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [==[
    ---@class Box
    ---@field value string?
    ---@type Box
    local box
    return box.value --[[@as string]], box.value
    ]==])
    local first = returnRead(ast)
    local value, complete = vm:evaluate('test.lua', first)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'string')
    value, complete = vm:evaluate('test.lua', assert(ast.next[first]))
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'string | nil')
end

expectReturnType([==[
---@type fun<T>(value: T): T
local function identity(value) end
---@type string?
local value
return identity(value --[[@as string]])
]==], 'string')

expectReturn([==[
local value = 1
return value --[[@as nil]]
]==], nil)

expectReturn([==[
local value = 1
return value --[[@as false]]
]==], false)

expectReturnType([==[
---@type string?
local value
if value then return end
return value --[[@as string]]
]==], 'string')

expectReturnType([==[
local value = 1
return value --[[@as MissingType]]
]==], 'MissingType')

expectReturnType([[
---@type any
local value = 1
return value
]], 'any')

expectReturnType([[
---@type nil & 1
local value = 1
return value
]], 'never')

expectReturn([[
---@type nil & nil
local value = 1
return value
]], nil)

expectReturnType([[
---@alias Overlap (number | nil) & string
---@type Overlap
local value = 1
return value
]], 'never')

expectReturn([[
---@type 1 & number
local value = 0
return value
]], 1)

expectReturn([[
---@type number & 1
local value = 0
return value
]], 1)

for _, types in ipairs { 'number & integer', 'integer & number' } do
    expectReturnType([[
    ---@type {}
    local value
    return value
    ]] % { types }, 'integer')
end

expectReturn([[
---@type (number | nil) & nil
local value = 1
return value
]], nil)

expectReturnType([[
---@type unknown & nil
local value = 1
return value
]], 'never')

expectReturn([[
---@type unknown & false
local value = 1
return value
]], false)

expectReturnType([[
---@type (nil | false | 1) & (number | boolean)
local value = 0
return value
]], 'false | 1')

expectReturnType([[
---@type Missing & 1
local value = 0
return value
]], 'never')

expectReturn([[
---@type { x: 'x' } & { y: 'y' }
local value
return value.y
]], 'y')

expectReturn([[
---@type { x: number } & { x: 1 }
local value
return value.x
]], 1)

expectReturnType([[
---@type { x: number } & { x: string }
local value
return value.x
]], 'never')

expectReturn([[
---@type { x?: number } & { x?: string }
local value
return value.x
]], nil)

expectReturnType([[
---@type { x?: number } & { x?: integer }
local value
return value.x
]], 'integer | nil')

for _, types in ipairs { '{ x?: number } & { x: integer }', '{ x: integer } & { x?: number }' } do
    expectReturnType([[
    ---@type {}
    local value
    return value.x
    ]] % { types }, 'integer')
end

expectReturn([[
---@type { nested: { x: 'x' } } & { nested: { y: 'y' } }
local value
return value.nested.y
]], 'y')

expectReturnType([[
---@alias Choice { x: 'x' } | { z: 'z' }
---@alias Combined Choice & { y: 'y' }
---@type Combined
local value
return value.x
]], '"x" | nil')

expectReturn([[
---@alias Choice { x: 'x' } | { z: 'z' }
---@alias Combined Choice & { y: 'y' }
---@type Combined
local value
return value.y
]], 'y')

expectIncomplete [[
---@alias Left { x: Left }
---@alias Right { x: Right }
---@type Left & Right
local value
return value.x
]]

for _, types in ipairs { "[1, 'second'] & { n: false }", "{ n: false } & [1, 'second']" } do
    local code = [[
    ---@type {}
    local value
    return value.n
    ]] % { types }
    expectReturn(code, false)
    expectReturn([[
    ---@type {}
    local value
    return value[1]
    ]] % { types }, 1)
end

expectReturnType([[
---@alias Tuple [number, string]
---@alias Combined Tuple & { n: false }
---@type Combined
local value
---@type any
local key
return value[key]
]], 'number | string | false')

expectReturn([[
---@type ([1] & { x: false }) & { y: 'y' }
local value
return value[1]
]], 1)

expectReturn([[
---@type ([1] & { x: false }) & { y: 'y' }
local value
return value.y
]], 'y')

expectReturnType([[
---@type [nil, false] & { n?: string }
local value
---@type any
local key
return value[key]
]], 'nil | false | string')

expectReturnType([[
---@type [number, integer] & {}
local value
return value
]], '[number, integer]')

expectReturnType([[
---@type [1, 'second'] & { n: false }
local value
return value
]], "[1, \"second\"] & { n: false }")

expectReturnType([[
---@type ([1] & { x: false }) | ([2] & { x: false })
local value
return value[1]
]], '1 | 2')

expectReturnType([[
---@type ([1] & { x: 'x' }) | ([1] & { y: 'y' })
local value
return value.x
]], '"x" | nil')

expectReturn([[
---@type fun<T>(value: [T, string]): T
local function infer(value) end
---@type [1, string] & { n: false }
local value
return infer(value)
]], 1)

expectReturn([[
---@type fun<T>(value: { n: T }): T
local function infer(value) end
---@type [1, string] & { n: false }
local value
return infer(value)
]], false)

expectIncomplete [[
---@type ([1] & { x: false }) & ([2] & { x: false })
local value
return value[1]
]]

---@async
local function expectFalsy(value)
    assert(type(value) == 'table')
    lt.assertEquals(ls.vm.viewValue(value), 'false | nil')
    local union = assert(ls.vm.asUnion(value))
    lt.assertEquals(union.n, 2)
    lt.assertEquals(union[1], false)
    lt.assertEquals(union[2], nil)
end

for _, name in ipairs { 'any', 'unknown', 'truly', 'never' } do
    expectReturnType([[
    ---@type {name}
    local value
    return value
    ]] % { name = name }, name)
    expectReturnType([[
    ---@alias Preset {name}
    ---@type Preset
    local value
    return value
    ]] % { name = name }, name)
end

expectReturn([[
---@type nil
local value
return value
]], nil)

expectReturnType([[
---@type MissingPreset
local value
return value
]], 'MissingPreset')

do
    local value, complete = evaluateExpandedReturn [[
    ---@alias Maybe number?
    ---@type Maybe
    local value
    return value
    ]]
    assert(complete and type(value) == 'table')
    lt.assertEquals(ls.vm.viewValue(value), 'number | nil')
    local members = assert(ls.vm.asUnion(value))
    lt.assertEquals(members.n, 2)
    lt.assertEquals(members[2], nil)
end

do
    local value, complete = evaluateExpandedReturn [[
    ---@alias Choice 1 | (2 | 3) | 2
    ---@type Choice
    local value
    return value
    ]]
    assert(complete and type(value) == 'table')
    local union = assert(ls.vm.asUnion(value))
    lt.assertEquals(table.pack(table.unpack(union, 1, union.n)), { 1, 2, 3, n = 3 })
end

do
    local value, complete = evaluateExpandedReturn [[
    ---@alias Choice false | 'on' # description
    ---| nil
    ---@type Choice?
    local value
    return value
    ]]
    assert(complete and type(value) == 'table')
    local union = assert(ls.vm.asUnion(value))
    lt.assertEquals(union.n, 3)
    lt.assertEquals(union[1], false)
    lt.assertEquals(union[2], 'on')
    lt.assertEquals(union[3], nil)
end

expectIncomplete [[
---@alias Recursive string | Recursive?
---@type Recursive
local value
return value
]]

expectReturn([[
---@alias Disabled false
---@return Disabled
local function status() end
return status()
]], false)

for _, code in ipairs {
    [[
    ---@type falsy
    local value
    return value
    ]],
    [[
    ---@alias Preset falsy
    ---@alias Preset nil
    ---@alias Preset falsy
    ---@type Preset
    local value
    return value
    ]],
} do
    local value, complete = evaluateExpandedReturn(code)
    lt.assertEquals(complete, true, code)
    expectFalsy(value)
end

do
    local vm = newVM()
    local ast = publishCode(vm, 'usage.lua', [[
    ---@type Project.Id
    local value = false
    return value
    ]])
    local read = returnRead(ast)
    ---@async
    local function expectType(expected)
        local value, complete = vm:evaluate('usage.lua', read)
        if complete then
            lt.assertEquals(ls.vm.viewValue(value), 'Project.Id')
            value, complete = ls.vm.expandAliases(value)
        end
        if expected then
            lt.assertEquals(ls.vm.viewValue(value), expected)
        else
            lt.assertEquals(complete, false)
            lt.assertEquals(value, nil)
            lt.assertEquals(vm.values['usage.lua']?[read], nil)
        end
    end

    expectType('Project.Id')
    publishCode(vm, 'types.lua', '---@alias Project.Id integer')
    expectType('integer')
    publishCode(vm, 'types.lua', '---@alias Project.Id string')
    expectType('string')
    publishCode(vm, 'duplicate.lua', '---@alias Project.Id boolean')
    expectType('boolean | string')
    vm:publish('duplicate.lua', nil)
    expectType('string')
    vm:publish('types.lua', nil)
    expectType('Project.Id')
    publishCode(vm, 'types.lua', '---@alias(local) Project.Id integer')
    expectType('Project.Id')
end

expectReturnType([[
---@alias Shared integer
---@alias Choice Shared
---@alias Choice string
---@alias Choice Shared
---@type Choice
local value
return value
]], 'integer | string')

expectReturnType([[
---@alias Record Record
---@class Record
---@field id integer
---@type Record
local value
return value.id
]], 'integer')

expectIncomplete [[
---@alias First Second
---@alias Second First
---@type First
local value = 1
return value
]]

expectReturnType([[
---@alias(local) PrivateId integer
---@type PrivateId
local value = false
return value
]], 'integer')

do
    local vm = newVM()
    publishCode(vm, 'types.lua', [[
    ---@class Project.Record
    ---@field id integer
    ---@class Project.Other
    ---@field id boolean

    ---@field detached string
    ---@alias Project.Row Project.Record
    ]])
    local ast = publishCode(vm, 'usage.lua', [[
    ---@type Project.Row
    local record = {}
    return record.id, record.detached
    ]])
    local field = returnRead(ast)
    local value, complete = vm:evaluate('usage.lua', field)
    assert(complete and type(value) == 'table')
    lt.assertEquals(ls.vm.viewValue(value), 'integer')
    local _, detached = vm:evaluate('usage.lua', assert(ast.next[field]))
    lt.assertEquals(detached, false)
end

do
    local sources = {
        ['z/a.lua'] = [[
        ---@class Left: Record
        ---@field left boolean
        ---@field shared boolean
        ---@class Record: Left
        ---@field shared integer
        ---@class Record
        ---@field shared number
        ]],
        ['a/b.lua'] = [[
        ---@class Right
        ---@field right boolean
        ---@class Record: Right, Left
        ---@field shared string
        ---@field extra string
        ]],
        ['zz/a.lua'] = [[
        ---@class Record
        ---@field shared float
        ]],
    }
    for _, order in ipairs {
        { 'z/a.lua', 'zz/a.lua', 'a/b.lua' },
        { 'a/b.lua', 'zz/a.lua', 'z/a.lua' },
    } do
        local vm = newVM()
        for _, uri in ipairs(order) do
            publishCode(vm, uri, sources[uri])
        end
        local ast = publishCode(vm, 'usage.lua', [[
        ---@type Record
        local record
        return record.shared, record.extra, record.left, record.right, record.missing
        ]])
        local read = returnRead(ast)
        for _, expected in ipairs { 'integer', 'string', 'boolean', 'boolean' } do
            local value, complete = vm:evaluate('usage.lua', read)
            lt.assertEquals(complete, true, expected)
            assert(type(value) == 'table')
            lt.assertEquals(ls.vm.viewValue(value), expected)
            read = ast.next[read]
            assert(read)
        end
        local missing, complete = vm:evaluate('usage.lua', read)
        lt.assertEquals(missing, nil)
        lt.assertEquals(complete, false)
    end
end

---@async
local function expectFieldStatuses(code, results)
    local vm = newVM()
    local uri = 'test.lua'
    local ast = publishCode(vm, uri, code)
    local read = returnRead(ast)
    for index, expected in ipairs(results) do
        local value, complete = vm:evaluate(uri, read)
        lt.assertEquals(vm:getFieldStatus(uri, read), expected[1], index)
        lt.assertEquals(complete, expected[2], index)
        if expected[4] == 'view' then
            lt.assertEquals(ls.vm.viewValue(value), expected[3], index)
        else
            lt.assertEquals(value, expected[3], index)
        end
        if index < #results then
            read = assert(ast.next[read])
        end
    end
end

do
    local vm = newVM()
    local uri = 'callbacks.lua'
    ---@async
    local function check(code, status, view)
        local ast = publishCode(vm, uri, code)
        local graph = assert(vm:getGraph(uri))
        for node, kind in ipairs(ast.kind) do
            if kind == 'field' and not graph.fieldWritesByNode[node] then
                lt.assertEquals(vm:getFieldStatus(uri, node), status, code)
                local value, complete = vm:evaluate(uri, node)
                lt.assertEquals(complete, true, code)
                lt.assertEquals(ls.vm.viewValue(value), view, code)
                return
            end
        end
        assert(false, code)
    end
    local read = 'local m = {}\nlocal function run() return m.watch end\n'
    check(read, 'missing', 'nil')
    check(read .. 'return m', 'unknown', 'any')
    check(read .. 'return (m)', 'unknown', 'any')
    local callback = [[
local t = {}
request(function () return t.result end, t)
]]
    check('---@type fun(cb: function, t: table)\nlocal request\n' .. callback, 'unknown', 'any')
    check('---@type fun(cb: function, (readonly) t: table)\nlocal request\n' .. callback, 'missing', 'nil')
    check([[
local t = {}
local function receive() return t['result'] end
request((t), receive)
]], 'unknown', 'any')
    check([[
---@writes t: { result: integer }
local function request(cb, t) end
local t = {}
request(function () return t.typo end, t)
]], 'missing', 'nil')
    check([[
local t = {}
request(function ()
    t.result = nil
    return t.result
end, t)
]], 'missing', 'nil')
    check([[
local t = {}
t.result = 42
request(function () return t.result end, t)
]], 'found', '42')
    check('---@class table\n---@field watch integer\n\n' .. read .. 'return m', 'found', 'integer')
    check(read .. 'local other = {}\nother.watch = false\nreturn m', 'unknown', 'any')
    check(read .. 'return {}', 'missing', 'nil')
    check(read .. 'return {}, m', 'missing', 'nil')
    check(read .. 'local m = {}\nreturn m', 'missing', 'nil')
    check(read .. 'return m', 'unknown', 'any')
    check(read, 'missing', 'nil')
    local store = 'local item = { done = false }\npending[id] = item\n'
    check(store .. 'return item.cancelled', 'unknown', 'any')
    check(store .. 'return item.done', 'found', 'false')
    check(store .. 'item.done = true\nreturn item.done', 'found', 'true')
    check(store .. 'item.cancelled = nil\nreturn item.cancelled', 'missing', 'nil')
    check('local pending = {}\n' .. store .. 'return item.cancelled', 'missing', 'nil')
    check(store .. 'local item = {}\nreturn item.cancelled', 'missing', 'nil')
    check(store .. 'item = {}\nreturn item.cancelled', 'missing', 'nil')
    check([[
local item = {}
if flag then
    pending[id] = item
else
    print(item.cancelled)
end
]], 'missing', 'nil')
    check('local item = {}\nshared = item\nreturn item.cancelled', 'unknown', 'any')
    check('local item = {}\nreturn item.cancelled', 'missing', 'nil')
    check([[
local function active(item) return item.cancelled end
local request = {}
active(request)
pending[id] = request
]], 'missing', 'nil')
    check([[
local function active(item) return item.cancelled end
local pending = {}
local function connect(id)
    local request = { done = false }
    pending[id] = request
    return function () return active(request) end
end
]], 'unknown', 'any')
    check([[
local function connect(pending, id)
    local request = { done = false }
    pending[id] = request
    return function () return request['cancelled'] end
end
]], 'unknown', 'any')
    check('local item = { done = false }\nreturn item.cancelled', 'missing', 'nil')
    check([[
local m = {}
local function run() return m['watch'] end
return m
]], 'unknown', 'any')
    check([[
local m = { watch = false }
local function run() return m.watch end
return m
]], 'found', 'false')
    check([[
local m = {}
local function run()
    local key = 'watch'
    m[key] = nil
    return m.watch
end
return m
]], 'missing', 'nil')
    check([[
local m = {}
local function run()
    m['watch'] = nil
    return m.watch
end
return m
]], 'missing', 'nil')
    check([[
local m = {}
local function run()
    m.watch = nil
    return m.watch
end
return m
]], 'missing', 'nil')
end

expectFieldStatuses([[
---@type string | false | nil
local choice
return choice[1], choice.n
]], { { 'unknown', false }, { 'unknown', false } })

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
    ---@type 'a' | 'b'
    local key
    local t = { a = false }
    t[key] = true
    return t.a
    ]])
    local read = returnRead(ast)
    local value, complete = vm:evaluate('test.lua', read)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'true | false')
    lt.assertEquals(vm:getFieldStatus('test.lua', read), 'unknown')
end

expectFieldStatuses([[
local t = { flag = false, uncertain = false }
t.flag = nil
t.uncertain = unknownValue()
return t.uncertain, t.flag
]], { { 'unknown', false }, { 'missing', true } })

expectFieldStatuses([[
local t = { flag = false, restored = true }
t.restored = unknownValue()
t.restored = false
return t.flag, t.restored
]], { { 'found', true, false }, { 'found', true, false } })

expectFieldStatuses([[
---@class Base
---@field declared UnresolvedType
---@field empty nil
---@class Child: Base
---@type Child
local t
return t.declared, t.empty, t.absent
]], { { 'found', true, 'UnresolvedType', 'view' }, { 'found', true }, { 'missing', false } })

expectFieldStatuses([[
---@class Base
---@field shared string
---@class Child: UnresolvedBase, Base
---@type Child
local t
return t.shared, t.absent
]], { { 'found', false }, { 'unknown', false } })

expectFieldStatuses([[
---@class Base<T>
---@field item T
---@class Child: Base<true>
---@type Child
local t
return t.item
]], { { 'found', true, true } })

expectFieldStatuses([[
---@class Map<K, V>
---@field [K] V
---@type Map<string, false>
local value
return value.key
]], { { 'found', true, false } })

expectReturnType([[
---@class WithNode
---@field node integer
---@class WithoutNode
---@alias Choice WithNode | WithoutNode
---@type Choice
local value
return value.node
]], 'integer | nil')

expectReturnType([[
---@type { node: integer } | { other: string }
local value
return value.node
]], 'integer | nil')

expectReturnType([[
---@type { node?: integer } | { node: string }
local value
return value.node
]], 'integer | nil | string')

expectReturnType([[
---@class OptionalNode
---@field node? integer
---@class StringNode
---@field node string
---@type OptionalNode | StringNode
local value
return value.node
]], 'integer | nil | string')

expectReturnType([[
---@class OptionalNode
---@field node? integer
---@type OptionalNode
local value
return value.node
]], 'integer | nil')

expectReturnType([[
---@class IndexedClass
---@field [number] string
---@type IndexedClass
local value
return value[1]
]], 'string')

expectReturnType([[
---@class IndexedClass
---@field [number] string
---@type IndexedClass
local value
---@type integer
local index
return value[index]
]], 'string')

expectReturnType([[
---@class IndexedClass
---@field [number] string
---@type IndexedClass
local value
return value?[1]
]], 'string', { nonestandardSymbols = { '?[' } })

expectReturnType([[
---@class IndexedClass
---@field [number] string
---@type IndexedClass?
local value
return value?[1]
]], 'string | nil', { nonestandardSymbols = { '?[' } })

expectReturnType([[
---@class IndexedBase
---@field [number] string
---@class IndexedChild: IndexedBase
---@type IndexedChild
local value
return value[1]
]], 'string')

expectReturnType([[
---@alias IndexKey number
---@class IndexedClass
---@field [IndexKey] string
---@type IndexedClass
local value
return value[1]
]], 'string')

expectReturnType([[
---@class StringIndexed
---@field [string] string
---@class NumberIndexed
---@field [number] boolean
---@type StringIndexed | NumberIndexed
local value
return value[1]
]], 'nil | boolean')

expectReturnType([[
---@class IndexedClass
---@field [number] string
---@field [1] boolean
---@type IndexedClass
local value
return value[1]
]], 'boolean')

expectReturnType([[
---@class IndexedBase
---@field [1] boolean
---@class IndexedChild: IndexedBase
---@field [number] string
---@field [number] integer
---@type IndexedChild
local value
return value[1]
]], 'boolean')

expectReturnType([[
---@class IndexedBase
---@field [integer] boolean
---@class IndexedChild: IndexedBase
---@field [number] string
---@type IndexedChild
local value
return value[1]
]], 'boolean')

expectReturnType([[
---@class IndexedBase
---@field [number] string
---@class IndexedChild: IndexedBase
---@field [integer] boolean
---@type IndexedChild
local value
return value[1]
]], 'boolean')

expectReturnType([[
---@class IndexedBase
---@field [integer]? boolean
---@class IndexedChild: IndexedBase
---@field [number] string
---@field [number] integer
---@type IndexedChild
local value
return value[1]
]], 'boolean | nil')

expectReturnType([[
---@class IndexedBase
---@field [number] string
---@class IndexedChild: IndexedBase
---@field [number] boolean
---@type IndexedChild
local value
return value[1]
]], 'boolean')

expectReturnType([[
---@class IndexedBase
---@field [string] boolean
---@class IndexedChild: IndexedBase
---@field [any] string
---@type IndexedChild
local value
return value.name
]], 'boolean')

expectIncomplete [[
---@class IndexedChild
---@field [number] string
---@field [number] boolean
---@type IndexedChild
local value
return value[1]
]]

expectReturnType([[
---@alias AllKeys any
---@class IndexedClass
---@field [AllKeys] string
---@field [number] boolean
---@type IndexedClass
local value
return value[1]
]], 'boolean')

do
    local vm = newVM()
    publishCode(vm, 'types.lua', [[
    ---@class IndexedClass
    ---@field [number] string
    ]])
    local ast = publishCode(vm, 'usage.lua', [[
    ---@type IndexedClass
    local value
    return value[1]
    ]])
    local read = returnRead(ast)
    local value, complete = vm:evaluate('usage.lua', read)
    assert(complete)
    lt.assertEquals(ls.vm.viewValue(value), 'string')
    publishCode(vm, 'types.lua', [[
    ---@class IndexedClass
    ---@field [number] boolean
    ]])
    value, complete = vm:evaluate('usage.lua', read)
    assert(complete)
    lt.assertEquals(ls.vm.viewValue(value), 'boolean')
end

expectReturnType([[
---@class IndexedClass
---@field [number] string
---@field [integer] boolean
---@type IndexedClass
local value
return value[1]
]], 'boolean')

expectReturnType([[
---@class IndexedClass
---@field [string] integer
---@type IndexedClass
local value
return value.name
]], 'integer')

expectReturnType([[
---@class IndexedClass
---@field [table] integer
---@type IndexedClass
local value
---@type table
local index
return value[index]
]], 'integer')

expectReturnType([[
---@class IndexedClass
---@field [boolean] string
---@type IndexedClass
local value
return value[false]
]], 'string')

expectReturnType([[
---@class IndexedClass
---@field name? boolean
---@field [string] string
---@type IndexedClass
local value
---@type string
local index
return value[index]
]], 'boolean | nil | string')

expectReturnType([[
---@class IndexedBase
---@field name string
---@class IndexedChild: IndexedBase
---@field [string] integer
---@type IndexedChild
local value
return value.name
]], 'string')

expectReturnType([[
---@class IndexedBase
---@field ['name'] boolean
---@class IndexedChild: IndexedBase
---@field [string] integer
---@type IndexedChild
local value
return value.name
]], 'boolean')

expectReturnType([[
---@class IndexedBase
---@field [1] boolean
---@class IndexedChild: IndexedBase
---@field [number] string
---@type IndexedChild
local value
return value[1]
]], 'boolean')

expectReturnType([[
---@class IndexedBase
---@field [false] boolean
---@class IndexedChild: IndexedBase
---@field [boolean] string
---@type IndexedChild
local value
return value[false]
]], 'boolean')

expectIncomplete [[
---@class IndexedChild: MissingBase
---@field [number] string
---@type IndexedChild
local value
return value[1]
]]

expectReturnType([[
---@class IndexedChild: MissingBase
---@field [1] boolean
---@type IndexedChild
local value
return value[1]
]], 'boolean')

expectReturnType([[
---@class IndexedBase
---@field [1]? boolean
---@class IndexedChild: IndexedBase
---@field [number] string
---@type IndexedChild?
local value
return value?[1]
]], 'boolean | nil', { nonestandardSymbols = { '?[' } })

expectReturnType([[
---@type { [1]?: string }
local value
return value[1]
]], 'string | nil')

expectReturnType([[
---@type {}
local value
return value
]], '{}')

expectReturn([[
---@type {}
local value
return value.missing
]], nil)

expectReturnType([[
---@type { ['key']?: string }
local value
return value.key
]], 'string | nil')

expectReturnType([[
---@type { [1]?: string, [number]: boolean }
local value
return value[1]
]], 'string | nil')

expectReturnType([[
---@type { [1]?: string, [number]: boolean }
local value
return value[2]
]], 'boolean')

expectReturnType([[
---@type { [1]?: string, [number]: boolean }
local value
---@type number
local key
return value[key]
]], 'string | nil | boolean')

expectReturnType([[
---@type { [1]?: string, a: boolean } | { [1]?: string, b: number }
local value
return value.a
]], 'boolean | nil')

expectReturn([[
---@type fun<T>(values: { [1]?: T }): T
local function infer(values) end
return infer({ [1] = 42 })
]], 42)

expectReturnType([[
---@class IndexedBase
---@field [number] string
---@class IndexedChild: IndexedBase
---@field [1] boolean
---@type IndexedChild
local value
return value[1]
]], 'boolean')

expectReturnType([[
---@class IndexedClass
---@field [number]? string
---@type IndexedClass
local value
return value[1]
]], 'string | nil')

expectReturnType([[
---@class IndexedClass
---@field [number]? false
---@type IndexedClass
local value
return value[1]
]], 'false | nil')

expectReturnType([[
---@class IndexedClass
---@field [number]? string
---@type IndexedClass?
local value
return value?[1]
]], 'string | nil', { nonestandardSymbols = { '?[' } })

expectReturnType([[
---@class IndexedClass
---@field [integer] boolean
---@field [number] string
---@type IndexedClass
local value
---@type number
local index
return value[index]
]], 'boolean | string')

expectReturnType([[
---@class IndexedBase
---@field [number] string
---@class IndexedChild: IndexedBase
---@field name boolean
---@type IndexedChild
local value
---@type any
local index
return value[index]
]], 'boolean | string')

expectIncomplete [[
---@class IndexedBase
---@field [number] string
---@class IndexedChild: IndexedBase
---@field [integer] boolean
---@type IndexedChild
local value
---@type number
local index
return value[index]
]]

expectReturnType([[
---@class IndexedClass
---@field [number] string
---@field [integer] boolean
---@field [any] number
---@type IndexedClass
local value
return value[1]
]], 'boolean')

expectReturnType([[
---@class IntegerIndex
---@field [integer] string
---@class NumberIndex
---@field [number] boolean
---@type IntegerIndex | NumberIndex
local value
---@type number
local index
return value[index]
]], 'string | boolean')

expectIncomplete [[
---@class IndexedClass
---@field [MissingKey] string
---@type IndexedClass
local value
return value[1]
]]

expectReturnType([[
---@class IndexedClass
---@field [number] MissingValue
---@type IndexedClass
local value
return value[1]
]], 'MissingValue')

expectReturnType([[
---@type { node: false } | { other: string }
local value
return value.node
]], 'false | nil')

expectIncomplete [[
---@class Known
---@field node integer
---@class Unknown: MissingBase
---@type Known | Unknown
local value
return value.node
]]

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
    ---@type { node: integer } | { other: string }
    local value
    return value.node, value.absent
    ]])
    local read = returnRead(ast)
    lt.assertEquals(vm:getFieldStatus('test.lua', read), 'unknown')
    lt.assertEquals(vm:getFieldStatus('test.lua', assert(ast.next[read])), 'missing')
end

do
    local vm = newVM()
    local ast = publishCode(vm, 'usage.lua', [[
    ---@class Known
    ---@field node integer
    ---@class Derived: Later
    ---@type Known | Derived
    local value
    return value.node
    ]])
    local read = returnRead(ast)
    local _, complete = vm:evaluate('usage.lua', read)
    lt.assertEquals(complete, false)
    lt.assertEquals(vm:getFieldStatus('usage.lua', read), 'unknown')
    publishCode(vm, 'types.lua', [[
    ---@class Later
    ---@field node string
    ]])
    local value
    value, complete = vm:evaluate('usage.lua', read)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'integer | string')
    lt.assertEquals(vm:getFieldStatus('usage.lua', read), 'found')
end

-- 函数签名与调用返回
do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
    ---@param last string
    ---@param first integer
    local function example(first, middle, last) end
    local function nextFunction(first) end
    return example, nextFunction
    ]])
    local read = returnRead(ast)
    local signature, complete = vm:evaluate('test.lua', read)
    assert(complete and type(signature) == 'table')
    lt.assertEquals(signatureEntriesShape(signature.parameters), {
        { name = 'first', type = 'integer' },
        { name = 'middle', type = 'any' },
        { name = 'last', type = 'string' },
    })
    lt.assertEquals(signature.returns, { { type = 'any' } })

    local nextSignature, nextComplete = vm:evaluate('test.lua', assert(ast.next[read]))
    assert(nextComplete and type(nextSignature) == 'table')
    lt.assertEquals(nextSignature.parameters, { { name = 'first', type = 'any' } })
end

for _, case in ipairs {
    { [[---@overload fun(a: string, b: number)
local function f(a) end
return f]], 2 },
    { [[---@overload fun(a: string)
local function f(a, b) end
return f]], 2 },
    { [[---@overload fun(a: string, b: number)
---@overload fun(a: boolean)
local function f(a) end
return f]], 3 },
    { [[---@overload fun(a: string)
---@overload fun(a: number)
local function f(a) end
return f]], 2 },
    { [[---@overload fun(a: string, b?: number)
local function f(a) end
return f]], 1 },
    { [[---@overload fun(a: string, b?: number)
local function f(a, b) end
return f]], 1 },
    { [[---@overload fun(a: string, b?: number)
local function f(a, b, c) end
return f]], 2 },
    { [[---@overload fun(a?: string, b: number)
local function f(a) end
return f]], 2 },
    { [[---@overload fun(a?: string)
local function f(a) end
return f]], 1 },
    { [[---@overload fun(a: string, b: number)
local function f(a, ...) end
return f]], 1 },
    { [[---@overload fun(a: string, ...: number)
local function f(a, ...) end
return f]], 1 },
    { [[---@overload fun(a: string, ...: number)
local function f(a, b, ...) end
return f]], 2 },
    { [[---@overload fun(a: string, ...: number)
local function f(a) end
return f]], 2 },
    { [[---@overload fun(a: string)
---@return boolean
local function f(a) end
return f]], 2 },
    { [[---@overload fun(a: string)
---@param a any
local function f(a) end
return f]], 2 },
    { [[---@overload fun(a: string, ...: number)
---@vararg number
local function f(a, ...) end
return f]], 2 },
} do
    local value, complete = evaluateReturn(case[1])
    assert(complete, case[1])
    assert(ls.vm.isOverloadSet(value), case[1])
    lt.assertEquals(#value.signatures, case[2], case[1])
end

expectReturn([[
---@overload fun(a: string, b: number): 'overload'
local function f(a) return 'base' end
return f(true)
]], 'base')

expectReturn([[
---@overload fun(a: string): 'overload'
local function f(a, ...) return 'base' end
return f('text')
]], 'overload')

expectReturn([[
---@overload fun(value: string): true
---@overload fun(value: integer): false
local function choose(value) end
return choose('text')
]], true)

expectReturn([[
---@generic T
---@overload fun(value: T): T
local function identity(value) end
local first = identity(42)
return identity(first and 'text')
]], 'text')

expectReturn([[
---@generic T
---@overload fun(value: T, enabled: boolean): T
---@param value T
---@return T
local function choose(value, enabled) end
return choose(choose(42) and 'text', true)
]], 'text')

expectReturn([[
---@overload fun(value: T): T
---@generic T: number
local function identity(value) end
return identity(42)
]], 42)

expectReturn([[
---@generic T
---@overload fun(value: T): T - nil
local function identity(value) end
return identity(42)
]], 42)

expectReturn([[
---@alias Answer 42
---@generic T
---@overload fun(name: `T`): T
local function resolve(name) end
return resolve('Answer')
]], 42)

expectReturnType([[
---@generic T: number
---@overload fun(value: T): T
local function identity(value) end
return identity('text')
]], 'number')

expectReturn([[
---@generic T: string
---@overload fun<T: number>(value: T): T
local function identity(value) end
return identity(42)
]], 42)

expectReturn([[
---@generic T
---@overload fun(callback: fun(value: T): T, value: T): T
local function apply(callback, value) end
---@param value number
---@return number
local function identity(value) return value end
return apply(identity, 42)
]], 42)

expectReturnType([[
---@generic T: Missing
---@overload fun(value: string): integer
local function identity(value) end
return identity('text')
]], 'integer')

expectReturnType([[
---@generic T: Missing
---@overload fun(callback: fun<T>(value: T): T): boolean
local function apply(callback) end
return apply(nil)
]], 'boolean')

expectReturn([[
---@overload fun(value: string): true
---@overload fun(value: integer): false
local function choose(value) end
return choose(42)
]], false)

expectReturn([[
---@overload fun(value: string): 'text'
---@param value any
---@return 'fallback'
local function choose(value) end
return choose(false)
]], 'fallback')

expectReturnType([[
local function choose(value) end
---@overload fun(value: string): true
return choose('text')
]], 'any')

expectReturnType([[
---@overload fun(): true
---@overload fun(): false, string
local function check() end
local ok, err = check()
return ok
]], 'true | false')

expectReturnType([[
---@overload fun(): true
---@overload fun(): false, string
local function check() end
local ok, err = check()
return err
]], 'nil | string')

expectReturnType([[
---@overload fun(): true
---@overload fun(): false, string
local function check() end
local ok, err
ok, err = check()
return err
]], 'nil | string')

expectReturn([[
---@overload fun(flag: false): 'off'
---@overload fun(flag: boolean): 'boolean'
local function describe(flag) end
return describe(false)
]], 'off')

expectReturn([[
---@overload fun(value?: string): 'optional'
---@overload fun(): 'none'
local function describe(value) end
return describe()
]], 'none')

expectReturn([[
---@overload fun(value?: string): 'optional'
---@overload fun(value: number): 'number'
local function describe(value) end
return describe(nil)
]], 'optional')

expectReturn([[
---@overload fun<T>(values: T[]): 'array'
---@overload fun(value: any): 'any'
local function describe(value) end
return describe()
]], 'any')

expectReturn([[
---@overload fun(values: number[]): 'array'
---@overload fun(value: any): 'any'
local function describe(value) end
return describe()
]], 'any')

expectReturn([[
---@overload fun(...: string): 'strings'
---@overload fun(value: number): 'number'
local function describe(...) end
return describe('first', 'second')
]], 'strings')

expectReturn([[
---@overload fun(value: number): 'number'
---@param ... string
---@return 'strings'
local function describe(...) end
return describe(1)
]], 'number')

expectReturn([[
---@overload fun(value: number): 'number'
---@param ... string
---@return 'strings'
local function describe(...) end
return describe('text')
]], 'strings')

expectReturnType([[
---@overload fun(...: string): 'strings'
---@overload fun(left: string, right: string): 'fixed'
local function describe(...) end
return describe('first', 'second')
]], '"strings" | "fixed"')

expectReturnType([[
---@overload fun(value: string): 'text'
---@overload fun(value: integer): 'integer'
local function describe(value) end
return describe(false)
]], '"text" | "integer"')

expectReturnType([[
---@overload fun(value: string): 'text'
---@overload fun(value: integer): 'integer'
local function describe(value) end
---@type any
local value
return describe(value)
]], '"text" | "integer"')

expectReturn([[
---@overload fun(left: string, right: any): 'left'
---@overload fun(left: any, right: string): 'right'
local function choose(left, right) end
return choose('first', 'second')
]], 'left')

expectReturn([[
---@overload fun(left: number, right: integer): 'first'
---@overload fun(left: integer, right: number): 'second'
local function choose(left, right) end
return choose(1, 1)
]], 'second')

expectReturn([[
---@alias Anything any
---@overload fun(value: Anything): 'broad'
---@overload fun(value: number): 'narrow'
local function choose(value) end
return choose(1)
]], 'narrow')

expectReturn([[
---@overload fun(opt: string): 'short'
---@overload fun(opt: 'start', n?: integer): 'literal'
local function run(...) end
return run('start')
]], 'literal')

expectReturn([[
---@overload fun(opt: 'stop'): false
---@overload fun(opt: string, n: integer): true
local function run(...) end
return run('stop', 123)
]], true)

expectReturn([[
---@alias Mode 'start' | 'stop'
---@overload fun(opt: 'set', name: string, n?: integer): 'setting'
---@overload fun(opt: Mode): 'mode'
local function run(...) end
return run('stop', 160, 144, 11)
]], 'mode')

expectReturn([[
---@overload fun(opt: 'stop'): 'mode'
---@overload fun(opt: 'set', name: string): 'setting'
local function run(...) end
return run('set')
]], 'setting')

expectReturn([[
---@overload fun(id: integer, flag: boolean): 'short'
---@overload fun(id: 1, flag: false, n?: integer): 'literal'
local function run(...) end
return run(1, false)
]], 'literal')

expectReturnType([[
---@overload fun(opt: 'stop'): 'mode'
---@overload fun(opt: 'set', name: string): 'setting'
local function run(...) end
return run('unknown', 1)
]], '"mode" | "setting"')

expectReturn([[
---@overload fun(flag: boolean): 'short'
---@overload fun(flag: false, other?: any): 'off'
local function run(...) end
return run(false)
]], 'off')

expectReturn([[
---@overload fun(id: integer): 'short'
---@overload fun(id: 42, other?: string): 'literal'
local function run(...) end
return run(42)
]], 'literal')

expectReturnType([[
---@overload fun(tag: 'left'): 'first'
---@overload fun(tag: 'right'): 'second'
local function run(...) end
---@type 'left' | 'right'
local tag
return run(tag)
]], '"first" | "second"')

expectReturn([[
---@overload fun(value: any): 'broad'
---@overload fun(value: nil, message?: string): 'nil'
local function run(...) end
return run(nil)
]], 'nil')

expectReturn([[
---@overload fun(value: number): 'short'
---@overload fun(value: integer, other?: string): 'narrow'
local function choose(value, other) end
return choose(1)
]], 'short')

expectReturnType([[
---@overload fun(value: 1, other: string): 'special'
---@overload fun(value: number, other: any): 'normal'
local function choose(value, other) end
---@type number
local value
return choose(value, 'text')
]], '"special" | "normal"')

expectReturn([[
---@overload fun(value: integer): 'whole'
---@overload fun(value: float): 'real'
local function choose(value) end
---@type float
local value
return choose(value)
]], 'real')

expectReturnType([[
---@overload fun(value: integer): 'integer'
---@overload fun(value: number): 'number'
local function choose(value) end
---@type integer
local value
return choose(value)
]], '"integer" | "number"')

expectReturnType([[
---@overload fun(value: integer): 'integer'
---@overload fun(value: number): 'number'
local function choose(value) end
---@type number
local value
return choose(value)
]], '"integer" | "number"')

expectReturnType([[
---@overload fun(value: integer, other: integer): 'integer'
---@overload fun(value: number, other: number): 'number'
local function choose(value, other) end
---@type number
local value
return choose(value, 1)
]], '"integer" | "number"')

expectReturnType([[
---@overload fun(value: false): 'false'
---@overload fun(value: nil): 'nil'
local function choose(value) end
---@type false | nil
local value
return choose(value)
]], '"false" | "nil"')

do
    local value, complete = evaluateReturn [[
    ---@overload fun(value: string): true
    ---@overload fun(value: integer): false
    local function choose(value) end
    return choose
    ]]
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.isOverloadSet(value), true)
    lt.assertEquals(ls.vm.asUnion(value), nil)
    lt.assertEquals(ls.vm.valueType(value), 'function')
end

for _, annotation in ipairs {
    '---@param item string?\n---@param flag false',
    '---@type fun(item: string?, flag: false)',
} do
    local signature, complete = evaluateReturn(([=[
{}
local function sample(item, flag) end
return sample
]=] % { annotation }))
    assert(complete and type(signature) == 'table', annotation)
    local item, flag = table.unpack(signature.parameters)
    lt.assertEquals(item.name, 'item', annotation)
    local union = assert(ls.vm.asUnion(item.value), annotation)
    lt.assertEquals(union.n, 2, annotation)
    lt.assertEquals(ls.vm.viewValue(union[1]), 'string', annotation)
    lt.assertEquals(union[2], nil, annotation)
    lt.assertEquals(flag.name, 'flag', annotation)
    lt.assertEquals(flag.value, false, annotation)
end

for _, annotation in ipairs {
    '---@param item? string\n---@param other string?',
    '---@type fun(item?: string, other: string?)',
} do
    local signature, complete = evaluateReturn(([[
{}
local function sample(item, other) end
return sample
]] % { annotation }))
    assert(complete and type(signature) == 'table', annotation)
    local item, other = table.unpack(signature.parameters)
    lt.assertEquals(item.optional, true, annotation)
    lt.assertEquals(item.type, 'string', annotation)
    lt.assertEquals(other.optional, nil, annotation)
    lt.assertEquals(ls.vm.viewValue(other.value), 'string | nil', annotation)
end

expectReturn([[
local function identity(value)
    return value
end
return identity(42)
]], 42)

expectReturn([[
---@type fun<T>(value: T): T
local function identity(value)
    return false
end
return identity(identity('text'))
]], 'text')

for _, case in ipairs {
    { 'false', false },
    { 'true', true },
    { '42', 42 },
    { "'ready'", 'ready' },
} do
    expectReturn(([[
---@type fun(): {}
local function sample() end
return sample()
]] % { case[1] }), case[2])
end

expectReturn([[
---@type fun<T>(value: (T)): ((T))
local function identity(value) end
return identity('text')
]], 'text')

do
    local value, complete = evaluateReturn [[
    ---@alias Status false
    ---@type fun<T>(value: T): (T, (Status))
    local function sample(value) end
    local results = { sample('text') }
    return results[2]
    ]]
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'Status')
    lt.assertEquals(ls.vm.canCast(value, false), true)
    lt.assertEquals(ls.vm.canCast(value, true), false)
end

do
    local value, complete = evaluateReturn [[
    ---@alias Status false | 'ok'
    ---@type Status
    local status
    if not status then
        return
    end
    return status
    ]]
    lt.assertEquals(complete, true)
    lt.assertEquals(value, 'ok')
end

expectReturnType([[
---@alias Status false | Missing
---@type Status
local status
return not status
]], 'boolean')

do
    local signature, complete = evaluateReturn [[
    ---@alias Status false
    ---@type fun<T>(status: Status, value: T): T
    local function sample(status, value) end
    return sample
    ]]
    assert(complete and type(signature) == 'table')
    lt.assertEquals(ls.vm.viewValue(signature.parameters[1].value), 'Status')
    lt.assertEquals(signature.parameters[2].type, 'T')
end

do
    local value, complete = evaluateReturn [[
    ---@type fun<T>(value: T): MissingResult
    local function sample(value) end
    return sample('text')
    ]]
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'MissingResult')
    lt.assertEquals(ls.vm.canCast(value, ls.vm.createType('MissingResult')), true)
    lt.assertEquals(ls.vm.canCast(value, ls.vm.typeValue('userdata')), false)
end

do
    local vm = newVM()
    local uri = 'test.lua'
    local ast = publishCode(vm, uri, [[
    ---@type fun<T>(value: T, other: T?): (T?, T | false, T & number, T)
    local function sample(value, other) end
    local a, b, c, d = sample(42, nil)
    local e, f, g, h = sample(false)
    local i, j, k, l = sample(nil)
    return a, b, c, d, e, f, g, h, i, j, k, l, sample
    ]])
    local read = returnRead(ast)
    for _, expected in ipairs {
        '42 | nil', '42 | false', '42', '42',
        'false | nil', 'false', 'never', 'false',
        'nil', 'nil | false', 'never', 'nil',
    } do
        local value, complete = vm:evaluate(uri, read)
        lt.assertEquals(complete, true, expected)
        lt.assertEquals(ls.vm.viewValue(value), expected)
        read = ast.next[read]
        assert(read)
    end
    local signature, complete = vm:evaluate(uri, read)
    assert(complete and type(signature) == 'table')
    lt.assertEquals(signature.parameters[1].type, 'T')
    lt.assertEquals(signature.returns[4].type, 'T')
end

expectReturnType([[
---@type fun<T>(value: T): T[]
local function wrap(value) end
return wrap(42)
]], '42[]')

expectReturnType([[
---@generic T: table
---@param value T
---@return T
local function keep(value) end

---@type table<string, integer> | nil
local value
return keep(value)
]], '{ [string]: integer }')

expectReturnType([[
---@type fun<T: table>(...: T): (...T)
local function keep(...) end

---@type table<string, integer> | nil
local value
return keep(value)
]], '{ [string]: integer }')

do
    local vm = newVM()
    local uri = 'test.lua'
    local ast = publishCode(vm, uri, [[
    ---@type fun<A, B>(first: A, second: B): (A[], B[])
    local function wrap(first, second) end
    ---@type number
    local numberValue
    ---@type string
    local stringValue
    local first, second = wrap(numberValue, stringValue)
    return first, second
    ]])
    local first = returnRead(ast)
    local firstValue, firstComplete = vm:evaluate(uri, first)
    local secondValue, secondComplete = vm:evaluate(uri, assert(ast.next[first]))
    lt.assertEquals(firstComplete, true)
    lt.assertEquals(secondComplete, true)
    lt.assertEquals(ls.vm.viewValue(firstValue), 'number[]')
    lt.assertEquals(ls.vm.viewValue(secondValue), 'string[]')
end

expectReturn([[
---@type fun<T>(value: T): T[]
local function wrap(value) end
return wrap(42)[1]
]], 42)

expectReturn([[
---@type fun<T>(values: T[]): T
local function first(values) end
---@alias Flags false[]
---@type Flags
local flags
return first(flags)
]], false)

expectReturnType([[
---@type fun<T>(values: T[][]): T
local function first(values) end
---@type string[][]
local values
return first(values)
]], 'string')

expectReturn([[
---@type fun<T>(values: T[][]): T
local function first(values) end
return first({ { 'a' } })
]], 'a')

expectReturnType([[
---@type fun<T>(values: T[][]): T
local function first(values) end
return first({ { 1, 2 }, { 2, 3 } })
]], '1 | 2 | 3')

expectReturnType([[
---@type fun<T>(values: T[][]): T
local function first(values) end
---@type [integer, integer]
local row
return first({ row })
]], 'integer')

expectReturnType([[
---@type fun<T>(values: T[][]): T
local function first(values) end
---@alias Row string[]
---@type Row
local text
---@type table<integer, boolean>
local flags
return first({ text, flags, {}, { 1, [3] = 2 } })
]], 'string | boolean | 1 | 2 | nil')

expectReturnType([[
---@type fun<T>(values: T[][]): T
local function first(values) end
local row = { 1 }
row[1] = 'changed'
return first({ row })
]], 'any')

expectReturnType([[
---@type fun<T>(values: T[], value: T): T
local function choose(values, value) end
---@type 42[]
local values
return choose(values, 21)
]], '42 | 21')

expectReturnType([[
---@type string[]
local values
---@type integer
local index
return values[index]
]], 'string')

expectReturnType([[
---@type thread[]
local needClose = {}
local m = { needClose = needClose }
---@type integer
local index
return m.needClose[index]
]], 'thread')

expectReturnType([[
---@type string[]
local values
local result = ''
for index = 1, #values do
    result = values[index]
end
return result
]], '"" | string')

expectReturnType([[
local result = 0
for index = 1.5, 2 do
    result = index
end
return result
]], '0 | number')

for _, version in ipairs { 'Lua 5.1', 'Lua 5.2', 'Lua 5.3', 'Lua 5.4', 'Lua 5.5' } do
    local integerLoop = version ~= 'Lua 5.1' and version ~= 'Lua 5.2'
    expectReturnType([[
local result = 0
for index = 1, 2.5 do
    result = index
end
return result
]], integerLoop and '0 | integer' or '0 | number', { version = version })
end

expectReturnType([[
---@type number
local limit
local result = 0
for index = 1, limit, 1.0 do
    result = index
end
return result
]], '0 | number')

expectReturnType([[
---@type number
local step
local result = 0
for index = 1, 10, step do
    result = index
end
return result
]], '0 | number')

expectReturnType([[
---@type [string, nil, string]
local values
---@type integer
local index
return values[index]
]], 'string | nil')

expectReturnType([[
---@type [string, string]
local values
---@type integer
local index
return values[index]
]], 'string')

expectReturnType([[
---@type [string, string, nil]
local values
---@type integer
local index
return values[index]
]], 'string | nil')

for _, key in ipairs { 'number', 'float', 'any', 'unknown' } do
    expectReturnType([[
    ---@type string[]
    local values
    ---@type {}
    local index
    return values[index]
    ]] % { key }, 'string')
end

expectReturnType([[
---@alias Index float
---@type string?[]
local values
---@type Index | 'missing'
local index
return values[index]
]], 'string | nil')

expectReturnType([[
---@type string[]
local values
return values[1.0]
]], 'string')

expectReturn([[
---@type string[]
local values
return values[1.5]
]], nil)

expectFieldStatuses([[
---@type false[]
local values
---@type number
local index
return values[index], values[1.5]
]], { { 'found', true, false }, { 'missing', true } })

expectReturnType([[
---@type string?[]
local values
return values[1]
]], 'string | nil')

expectReturn([[
---@type nil[]
local values
return values[1]
]], nil)

expectReturn([[
---@type string[]
local values
return values[0]
]], nil)

expectReturnType([[
---@type [nil] | [false] | [nil] | table
local values
return values
]], '[nil] | [false] | table')

expectReturnType([[
---@type fun<A, B>(values: [A, B]): [B, A]
local function swap(values) end
---@type [number, string]
local values
return swap(values)
]], '[string, number]')

expectReturnType([[
---@type fun<A, B>(values: [A, B]): [A, B]
local function infer(values) end
---@type string[]
local values
return infer(values)
]], '[string, string]')

expectReturnType([[
---@type fun<A, B, C>(values: [A, B, C]): [A, B, C]
local function infer(values) end
---@type [nil, false]
local values
return infer(values)
]], '[nil, false, any]')

expectReturnType([[
---@type fun<T>(values: [T, T]): T
local function infer(values) end
---@type [42, 21]
local values
return infer(values)
]], '42 | 21')

expectReturn([[
---@type fun<T: 42>(values: [T, T]): T
local function infer(values) end
---@type [21, 42]
local values
return infer(values)
]], 42)

expectReturnType([[
---@type fun<A, B>(values: [([A, B])]): [A, B]
local function infer(values) end
---@alias Pair [false, 42]
---@type [Pair]
local values
return infer(values)
]], '[false, 42]')

expectReturnType([[
---@type fun<A, B>(callback: fun(x: A): B): [A, B]
local function infer(callback) end
---@type fun(x: number): string
local function callback(x) end
return infer(callback)
]], '[number, string]')

expectReturnType([[
---@type fun<A, B, C>(callback: fun(x: A, y: B, z: C)): [A, B, C]
local function infer(callback) end
---@type fun(x: nil, y: false)
local function callback(x, y) end
return infer(callback)
]], '[nil, false, any]')

for _, example in ipairs {
    { 'number', 'string', 'never' },
    { 'number', 'integer', 'integer' },
    { 'integer', 'number', 'integer' },
} do
    expectReturnType([[
    ---@type fun<T>(callback: fun(x: T, y: T)): T
    local function infer(callback) end
    ---@type fun(x: {}, y: {})
    local function callback(x, y) end
    return infer(callback)
    ]] % { example[1], example[2] }, example[3])
end

expectReturnType([[
---@type fun<T>(callback: fun(): (T, T, T)): T
local function infer(callback) end
---@type fun(): (number, string, nil)
local function callback() end
return infer(callback)
]], 'number | string | nil')

expectReturnType([[
---@type fun<A, B>(callback: fun(): (A, B)): [A, B]
local function infer(callback) end
---@type fun(): nil
local function callback() end
return infer(callback)
]], '[nil, any]')

expectReturn([[
---@type fun<T>(callback: fun(): T): fun(): T
local function infer(callback) end
---@type fun(): false
local function callback() end
local result = infer(callback)
return result()
]], false)

expectReturn([[
---@type fun<V>(callback: fun(): V): V
local function infer(callback) end
local result = infer(function()
    return function(key) return 7 end
end)
return result('x')
]], 7)

expectReturn([[
---@type fun<V>(options: { handler: fun(): V }): V
local function infer(options) end
local result = infer({
    handler = function()
        return function(key) return 7 end
    end,
})
return result('x')
]], 7)

expectReturn([[
---@type fun<V>(options: { handler: fun(): V }): { [any]: V }
local function infer(options) end
local result = infer({
    handler = function()
        return function(key) return 7 end
    end,
})
return result.script('x')
]], 7)

expectReturnType([[
---@type { id: 42 } & { [string]: number }
local value
return value.name
]], 'number')

expectReturnType([[
---@type { [string]: number } & { id: 42 }
local value
return value.name
]], 'number')

expectReturnType([[
---@type { id: 42 } & { extra: 7, [string]: number }
local value
return value.name
]], 'number')

expectReturn([[
---@type fun<T, V>(target: T, options: { handler: fun(): V }): T & { [any]: V }
local function infer(target, options) end
local result = infer({ id = 42 }, {
    handler = function()
        return function(key) return 7 end
    end,
})
return result.script('x')
]], 7)

expectReturn([[
---@generic T: table, MT: table|nil, V
---@overload fun(t: T, mt: { __index: fun(self: T, key: any): V }): T & { [any]: V }
---@param t T
---@param mt MT
---@return T & MT['__index']
local function extend(t, mt) end
local result = extend({ id = 42 }, {
    __index = function(self, name)
        return function(key) return 7 end
    end,
})
return result.script('x')
]], 7)

do
    local value, complete = evaluateExpandedReturn([[
    ---@generic T: table, MT: table|nil, V
    ---@overload fun(t: T, mt: { __index: fun(self: T, key: any): V }): T & { [any]: V }
    ---@param t T
    ---@param mt MT
    ---@return T & MT['__index']
    local function extend(t, mt) end
    return extend({ id = 'en-us' }, {
        __index = function(self, name)
            return function(key) end
        end,
    })
    ]])
    lt.assertEquals(complete, true)
    local record = assert(ls.vm.asType(value))
    lt.assertEquals(record.fields?[1]?.name, 'id')
    lt.assertEquals(record.fields?[1]?.value, 'en-us')
    local callback, resolved, found = ls.vm.findIndexField(record, 'script')
    lt.assertEquals(resolved, true)
    lt.assertEquals(found, true)
    assert(ls.vm.isSignature(callback))
    lt.assertEquals(callback.parameters[1].name, 'key')
end

expectReturn([[
---@generic T: table, MT: table|nil, V
---@overload fun(t: T, mt: { __index: fun(self: T, key: any): V }): T & { [any]: V }
---@param t T
---@param mt MT
---@return T & MT['__index']
local function extend(t, mt) end
local mt = { inherited = 1 }
mt.__index = mt
local result = extend({}, mt)
return result.inherited
]], 1)

expectReturn([[
---@generic T, MT, V
---@overload fun(target: T, options: { handler: fun(): V }): 11
---@param target T
---@param options MT
---@return 22
local function choose(target, options) end
return choose({}, { handler = function() return 7 end })
]], 11)

expectReturn([[
---@generic T, MT, V
---@overload fun(target: T, options: { handler: fun(): V }): 11
---@param target T
---@param options MT
---@return 22
local function choose(target, options) end
return choose({}, { handler = {} })
]], 22)

expectReturnType([[
---@generic T, MT, V
---@overload fun(target: T, options: { handler: fun(): V }): 11
---@param target T
---@param options MT
---@return 22
local function choose(target, options) end
---@type any
local options
return choose({}, options)
]], '22 | 11')

expectReturnType([[
---@generic A, B
---@overload fun(a: { handler: fun(): A }, b: B): 11
---@overload fun(a: A, b: { handler: fun(): B }): 22
---@param a A
---@param b B
---@return 33
local function choose(a, b) end
local value = { handler = function() return 7 end }
return choose(value, value)
]], '11 | 22')

expectReturnType([[
---@generic T, MT, V
---@overload fun(target: T, options: { handler: fun(): V }): 11
---@param target T
---@param options MT
---@return 22
local function choose(target, options) end
---@type { handler: any }
local options
return choose({}, options)
]], '22 | 11')

expectReturnType([[
---@type fun<K, V>(values: { [K]: V }): [K, V]
local function infer(values) end
---@type { [number]: string }
local values
return infer(values)
]], '[number, string]')

expectReturnType([[
---@alias StringValues { [string]: number }
---@type fun<K, V>(values: { [K]: V }): [K, V]
local function infer(values) end
---@type StringValues
local values
return infer(values)
]], '[string, number]')

expectReturnType([[
---@class Map<K, V>
---@field [K] V
---@type fun<A, B>(value: Map<A, B>): [A, B]
local function infer(value) end
---@type { [number]: string }
local value
return infer(value)
]], '[number, string]')

expectReturnType([[
---@type fun<T>(values: { [T]: 2 }): [T]
local function infer(values) end
return infer({ x = 1, y = 2 })
]], '["y"]')

expectReturnType([[
---@alias Box<T> { value: T }
---@type Box<string>
local box
return box.value
]], 'string')

expectReturnType([[
---@alias Alias boolean
---@alias Alias<T> { [T]: boolean }
---@alias Alias<K, V> { [K]: V }
---@type Alias
local value
return value
]], 'boolean')

expectReturnType([[
---@type { [string]: boolean }
local value
return value.x
]], 'boolean')

expectReturnType([[
---@type [string, boolean]
local value
return value[1.0]
]], 'string')

expectReturn([[
---@type [string, boolean]
local value
return value[0]
]], nil)

expectReturn([[
---@type [string, boolean]
local value
return value[-1]
]], nil)

expectReturn([[
---@type [string, boolean]
local value
return value[1.5]
]], nil)

expectReturn([[
---@type [string, false]
local value
return value[2]
]], false)

expectReturn([[
---@type [string, boolean]
local value
return value[3]
]], nil)

expectReturn([[
---@type [string, boolean]
local value
return value.name
]], nil)

expectReturnType([[
---@type [string, boolean]
local value
---@type integer
local key
return value[key]
]], 'string | boolean')

expectReturnType([[
---@alias Pair [string, nil, false]
---@type Pair
local value
---@type number
local key
return value[key]
]], 'string | nil | false')

expectReturnType([[
---@type [string, boolean]
local value
---@type float
local key
return value[key]
]], 'string | boolean')

expectReturnType([[
---@type [string, boolean]
local value
---@type 1 | 3
local key
return value[key]
]], 'string | nil')

expectReturnType([[
---@type [string, boolean]?
local value
return value?[1]
]], 'string | nil', { nonestandardSymbols = { '?[' } })

expectFieldStatuses([[
---@type [nil, false]
local value
return value[1], value[2], value[3]
]], { { 'found', true }, { 'found', true, false }, { 'missing', true } })

expectReturn([[
---@type { [1]: false, [integer]: boolean, [number]: string }
local value
return value[1]
]], false)

expectReturnType([[
---@type { [1]: false, [integer]: boolean, [number]: string }
local value
return value[2]
]], 'boolean')

expectReturnType([[
---@type { [integer]: boolean, [number]: string }
local value
---@type number
local key
return value[key]
]], 'boolean | string')

for _, key in ipairs { 'number', 'float', 'any', 'unknown' } do
    local keyAlias = '---@alias Key {}\n' % { key }
    expectReturnType(keyAlias .. [[
    ---@type { [integer]: string }
    local value
    ---@type Key
    local key
    return value[key]
    ]], 'string')
    expectReturnType(keyAlias .. [[
    ---@class IntegerIndexed
    ---@field [integer] string
    ---@type IntegerIndexed
    local value
    ---@type Key
    local key
    return value[key]
    ]], 'string')
end

expectReturn([[
---@type { [integer]: string }
local value
return value[1.5]
]], nil)

expectIncomplete [[
---@class IntegerIndexed
---@field [integer] string
---@type IntegerIndexed
local value
return value[1.5]
]]

expectReturnType([[
---@type { [string]: boolean }?
local value
return value?['x']
]], 'boolean | nil', { nonestandardSymbols = { '?[' } })

expectReturnType([[
---@type { [string]: boolean }
local value
---@type 'x' | 1
local key
return value[key]
]], 'boolean | nil')

expectReturn([[
---@type { [string]: boolean }
local value
return value[1]
]], nil)

expectFieldStatuses([[
---@type { ['present']: false }
local value
return value.present, value.absent
]], { { 'found', true, false }, { 'missing', true } })

expectReturnType([[
---@alias Record { x: 'x', y?: false }
---@type Record
local value
---@type string
local key
return value[key]
]], '"x" | false | nil')

expectReturnType([[
---@type { x: 'x', y: false }
local value
---@type any
local key
return value[key]
]], '"x" | false')

expectReturnType([[
---@type { x: 'x', y: false }
local value
---@type unknown
local key
return value[key]
]], '"x" | false')

expectReturnType([[
---@type { x: 'x', y: false }
local value
---@type 'x' | 1
local key
return value[key]
]], '"x" | nil')

expectReturn([[
---@type { x: 'x', y: false }
local value
---@type integer
local key
return value[key]
]], nil)

expectFieldStatuses([[
---@type { x: false, y?: string }
local value
---@type integer
local key
return value.x, value.absent, value[key]
]], { { 'found', true, false }, { 'missing', true }, { 'missing', true } })

expectFieldStatuses([[
---@type { x: false }
local value
---@type string
local key
return value[key]
]], { { 'found', true, false } })

expectFieldStatuses([[
---@type [false] & { n: true }
local value
return value[1], value.n, value.missing, value[2]
]], { { 'found', true, false }, { 'found', true, true }, { 'missing', true }, { 'missing', true } })

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
---@type { x: false }
local value
---@type 'x' | 1
local choice
return value[choice]
]])
    local read = returnRead(ast)
    local value, complete = vm:evaluate('test.lua', read)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'false | nil')
    lt.assertEquals(vm:getFieldStatus('test.lua', read), 'unknown')
end

expectReturn([[
---@type { [Missing]: boolean }
local value
return value.x
]], nil)

expectIncomplete [[
---@type { [string]: boolean, [string]: number }
local value
return value.x
]]

expectReturnType([[
---@alias Alias { [any]: any }
---@alias Alias<T> { [T]: boolean }
---@alias Alias<K, V> { [K]: V }
---@type Alias<string>
local value
return value.x
]], 'boolean')

expectReturnType([[
---@alias Alias { [any]: any }
---@alias Alias<T> { [T]: boolean }
---@alias Alias<K, V> { [K]: V }
---@type Alias<string, integer>
local value
return value.x
]], 'integer')

expectReturnType([[
---@alias Alias<T> T[]
---@alias Alias<K, V> { [K]: V }
---@type fun<T>(value: Alias<T>): [T]
local function infer(value) end
return infer({ 42 })
]], '[42]')

expectReturnType([[
---@alias Alias<T> T[]
---@alias Alias<K, V> { [K]: V }
---@type fun<K, V>(value: Alias<K, V>): [K, V]
local function infer(value) end
---@type { [number]: string }
local value
return infer(value)
]], '[number, string]')

expectReturnType([[
---@alias Alias<T> T
---@alias Alias<U> U | boolean
---@alias Alias<K, V> V
---@type Alias<string>
local value
return value
]], 'string | boolean')

expectReturnType([[
---@alias Alias<T: number> T
---@alias Alias<K, V> V
---@type Alias<string, integer>
local value
return value
]], 'integer')

expectReturnType([[
---@alias Alias<T: number> T
---@alias Alias<K, V> V
---@type Alias<integer>
local value
return value
]], 'integer')

expectReturn([[
---@alias Alias<T: number> T
---@alias Alias<T: string> boolean
---@type Alias<42>
local value
return value
]], 42)

expectReturn([[
---@alias Choose<T: string> number
---@alias Choose<T: 'start'> T
---@type Choose<'start'>
local value
return value
]], 'start')

expectReturn([[
---@alias Limit<T: number = 42, U: T = T> U
---@type Limit
local value
return value
]], 42)

expectIncomplete [[
---@alias Limit<T: number> T
---@type Limit<string>
local value
return value
]]

expectIncomplete [[
---@alias Limit<T: number = string> T
---@type Limit
local value
return value
]]

expectReturn([[
---@alias Route<T: number> T
---@alias Route<T: string, U = T> U
---@type Route<'file'>
local value
return value
]], 'file')

expectReturnType([[
---@alias Row<K: 'id', T> [T, string]
---@alias Row<K: 'name', T> [integer, T]
---@type fun<T>(value: Row<'id', T>): T
local function id(value) end
---@type [integer, string]
local row
return id(row)
]], 'integer')

expectIncomplete [[
---@alias Limit<T: Limit<T>> T
---@type Limit<1>
local value
return value
]]

do
    local vm = newVM()
    publishCode(vm, 'types.lua', [[
    ---@alias Alias<T> { [T]: boolean }
    ---@alias Alias<K, V> { [K]: V }
    ]])
    local ast = publishCode(vm, 'usage.lua', [[
    ---@type Alias<string, integer>
    local value
    return value.x
    ]])
    local read = returnRead(ast)
    local value, complete = vm:evaluate('usage.lua', read)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'integer')
    publishCode(vm, 'types.lua', [[
    ---@alias Alias<T> { [T]: boolean }
    ---@alias Alias<K, V> { [K]: false }
    ]])
    value, complete = vm:evaluate('usage.lua', read)
    lt.assertEquals(complete, true)
    lt.assertEquals(value, false)
    vm:publish('types.lua', nil)
    value, complete = vm:evaluate('usage.lua', read)
    lt.assertEquals(complete, false)
    lt.assertEquals(value, nil)
end

expectReturn([[
---@alias Maybe<T> T
---@type Maybe<nil>
local value
return value
]], nil)

expectIncomplete([[
---@alias Box<T> T
---@type Box<string, number>
local value
return value
]])

expectReturnType([[
---@alias ABC<K> K
---@type fun<T>(value: ABC<T>): [T]
local function infer(value) end
return infer(1)
]], '[1]')

expectReturnType([[
---@alias Inner<U> U[]
---@alias Outer<T> Inner<T>
---@type fun<T>(value: Outer<T>): [T]
local function infer(value) end
return infer({ 42 })
]], '[42]')

expectIncomplete([[
---@alias Loop<T> Loop<T>
---@type fun<T>(value: Loop<T>): T
local function infer(value) end
return infer(1)
]])

expectIncomplete([[
---@alias Left<T> Right<T>
---@alias Right<T> Left<T>
---@type fun<T>(value: Left<T>): T
local function infer(value) end
return infer(1)
]])

expectReturnType([[
---@alias Wrap<T> { value: T }
---@type fun<T>(value: Wrap<T>): [T]
local function infer(value) end
return infer({ value = 1 })
]], '[1]')

expectReturnType([[
---@type fun<A, B>(values: { [A]: 1, [B]: 2 }): [A, B]
local function infer(values) end
return infer({ x = 2, y = 1 })
]], '["y", "x"]')

expectReturnType([[
---@type fun<A, B>(values: { [1]: A, [2]: B }): [A, B]
local function infer(values) end
return infer({ [1] = 'x', [2] = 'y' })
]], '["x", "y"]')

expectReturnType([[
---@type fun<A, B>(values: { [1]: A, [B]: 'y' }): [A, B]
local function infer(values) end
return infer({ [1] = 'x', [2] = 'y' })
]], '["x", 2]')

expectReturnType([[
---@type fun<K, V>(values: { [K]: V }): [K, V]
local function infer(values) end
return infer({ [2] = 'b', [1] = 'a' })
]], '[1 | 2, "a" | "b"]')

expectReturnType([[
---@type fun<A, B, C, D>(values: { [1]: 'a', [A]: 'b', [3]: B, [C]: D }): [A, B, C, D]
local function infer(values) end
return infer({ [1] = 'a', [2] = 'b', [3] = 'c', [4] = 'd', [5] = 'e' })
]], '[2, "c", 4 | 5, "d" | "e"]')

expectReturnType([[
---@class Map<K, V>
---@field [K] V
---@type fun<A, B>(value: Map<B, A>): [A, B]
local function infer(value) end
---@type { [number]: false | nil }
local value
return infer(value)
]], '[false | nil, number]')

expectReturnType([[
---@class Map<K, V>
---@field [K] V
---@type fun<A, B>(value: Map<A, B>): [A, B]
local function infer(value) end
---@type { [number]: nil }
local value
return infer(value)
]], '[number, nil]')

expectReturnType([[
---@class Map<K, V>
---@field [K] V
---@type fun<A, B>(value: Map<A, B>): Map<A, B>
local function infer(value) end
---@type Map<number, string>
local value
return infer(value)
]], 'Map<number, string>')

expectReturnType([[
---@class Map<K, V>
---@field [K] V
---@type Map<number, string> | Map<number, boolean>
local value
return value
]], 'Map<number, string> | Map<number, boolean>')

expectReturnType([[
---@class Map<K, V>
---@field [K] V
---@type fun<A, B>(value: Map<A, B>): [A, B]
local function infer(value) end
---@type { [number]: Missing }
local value
return infer(value)
]], '[number, Missing]')

expectReturnType([[
---@class Box<T>
---@field item T
---@type fun(): Box<string>
local function make() end
return make()
]], 'Box<string>')

expectReturnType([[
---@class Box<T>
---@field item T
---@field values T[]
---@type Box<string>
local box
return box.item
]], 'string')

expectReturnType([[
---@class Box<T>
---@field values T[]
---@type Box<string>
local box
return box.values[1]
]], 'string')

expectReturnType([[
---@class Box<T>
---@field first T
---@class Box<U>
---@field second U
---@type Box<string>
local box
return box.second
]], 'string')

expectReturnType([[
---@class Box<T: number>
---@field item T
---@type Box<integer>
local box
return box.item
]], 'integer')

expectReturn([[
---@class Box<T: number>
---@field kind 'number'
---@class Box<T: integer>
---@field kind 'integer'
---@type Box<1>
local box
return box.kind
]], 'integer')

expectReturn([[
---@class Pair<A: number, B: integer>
---@field kind 'first'
---@class Pair<A: integer, B: number>
---@field kind 'second'
---@type Pair<1, 1>
local pair
return pair.kind
]], 'second')

expectReturn([[
---@class Box<T: number>
---@field kind 'number'
---@class Box<T: integer>
---@field kind 'integer'
---@class Derived<T>: Box<T>
---@type Derived<1>
local box
return box.kind
]], 'integer')

expectReturn([[
---@class Pair<A, B: A>
---@field item B
---@type Pair<number, 1>
local pair
return pair.item
]], 1)

expectReturn([[
---@class Box<T: 1>
---@field literal true
---@class Box<T: number>
---@field wide true
---@type Box<number>
local box
return box.literal
]], true)

expectReturn([[
---@class Box<T: 1>
---@field literal true
---@class Box<T: number>
---@field wide true
---@type Box<number>
local box
return box.wide
]], true)

expectReturn([[
---@class Box<T: string>
---@field text true
---@class Box<T: integer>
---@field integer true
---@type Box<false>
local box
return box.integer
]], true)

expectReturnType([[
---@class Box<T: Missing>
---@field item T
---@type Box<number>
local box
return box.item
]], 'number')

expectReturnType([[
---@class Box<T>
---@field [number] string
---@class Box<U>
---@field [integer] U
---@type Box<boolean>
local box
return box[1]
]], 'boolean')

expectReturnType([[
---@class Box<T>
---@field get fun(): T
---@type Box<string>
local box
return box.get()
]], 'string')

expectReturn([[
---@class Box<T>
---@field choose fun<U>(value: U): U
---@type Box<string>
local box
return box.choose(false)
]], false)

expectReturnType([[
---@class Box<T>
---@field get fun<U>(value: U): T
---@type Box<string>
local box
return box.get(false)
]], 'string')

expectReturn([[
---@class Box<T>
---@field choose fun<T>(value: T): T
---@type Box<string>
local box
return box.choose(false)
]], false)

expectReturnType([[
---@class Box<T>
---@field pair fun<U>(value: U): [U, T]
---@type Box<string>
local box
return box.pair(false)
]], '[false, string]')

expectReturnType([[
---@class Box<T>
---@field choose fun<U: T>(value: U): U
---@type Box<string>
local box
return box.choose(1)
]], 'string')

expectReturn([[
---@class Box<T>
---@field choose fun<U>(value: T | U): U
---@type Box<string>
local box
return box.choose(1)
]], 1)

expectReturn([[
---@class Box<T>
---@field key fun<U>(value: { [U]: T }): U
---@type Box<string>
local box
return box.key({ [1] = 'x' })
]], 1)

expectReturn([[
---@alias Pair<K, V> { [K]: V }
---@class Box<T>
---@field key fun<U>(value: Pair<U, T>): U
---@type Box<string>
local box
return box.key({ [1] = 'x' })
]], 1)

expectReturnType([[
---@class Box<T>
---@field chain fun<U>(value: U): fun<V>(other: V): [T, U, V]
---@type Box<string>
local box
return box.chain(false)(1)
]], '[string, false, 1]')

expectReturnType([[
---@class Map<K, V>
---@field [K] V
---@type Map<string, number>
local map
return map.name
]], 'number')

expectReturn([[
---@class Map<K, V>
---@field [K] V
---@type Map<string, false>
local map
return map.name
]], false)

expectReturn([[
---@class Box<T>
---@field item T
---@type Box<nil>
local box
return box.item
]], nil)

expectReturnType([[
---@class Box<T>
---@field item T
---@type Box<Missing>
local box
return box.item
]], 'Missing')

expectReturnType([[
---@class Base<T>
---@field item T
---@class Child: Base<string>
---@type Child
local value
return value.item
]], 'string')

expectReturnType([[
---@alias Fields<T> { [T]: string }
---@class Child<T>: Fields<T>
---@type Child<number>
local value
return value[1]
]], 'string')

expectReturn([[
---@alias Fields<T> { [T]: nil }
---@class Child<T>: Fields<T>
---@type Child<number>
local value
return value[1]
]], nil)

expectReturnType([[
---@alias Fields<T> { item?: T }
---@class Child<T>: Fields<T>
---@type Child<string>
local value
return value.item
]], 'string | nil')

expectReturnType([[
---@alias Fields<T> { [T]: string }
---@class Child<T>: Fields<T>
---@type Child<number>
local value
---@type integer
local key
return value[key]
]], 'string')

do
    local vm = newVM()
    publishCode(vm, 'types.lua', [[
    ---@class Box<T>
    ---@field item T
    ]])
    local ast = publishCode(vm, 'usage.lua', [[
    ---@type Box<string>
    local box
    return box.item
    ]])
    local read = returnRead(ast)
    local value, complete = vm:evaluate('usage.lua', read)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'string')
    publishCode(vm, 'types.lua', [[
    ---@class Box<T>
    ---@field item T[]
    ]])
    value, complete = vm:evaluate('usage.lua', read)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'string[]')
end

expectReturnType([[
---@class Base<K, V>
---@field [K] V
---@class Child<T>: Base<integer, T>
---@type Child<string>
local value
return value[1]
]], 'string')

expectReturnType([[
---@class Base<T>
---@field item T
---@class Child<U>: Base<U[]>
---@type Child<string>
local value
return value.item[1]
]], 'string')

expectReturnType([[
---@class Base<K, V>
---@field [K] V
---@class Child: Base<integer, boolean>
---@field [number] string
---@type Child
local value
return value[1]
]], 'boolean')

expectReturnType([[
---@class Map<K, V>: { [K]: V }
---@type Map<string, number>
local value
return value.name
]], 'number')

expectReturnType([[
---@class Box<T>: { item: T }
---@type Box<string>
local value
return value.item
]], 'string')

expectReturnType([[
---@class Base<K>
---@field [K] K
---@class Left: Base<number>
---@class Right: Base<integer>
---@class Child: Left, Right
---@type Child
local value
return value[1]
]], 'integer')

expectReturnType([[
---@class Base<T>
---@field item T
---@class Left: Base<string>
---@class Right: Base<number>
---@class Child: Left, Right
---@type Child
local value
return value.item
]], 'string')

expectReturnType([[
---@class Base<K, V>
---@field [K] V
---@class Left: Base<integer, string>
---@class Right: Base<integer, string>
---@class Child: Left, Right
---@type Child
local value
---@type integer
local key
return value[key]
]], 'string')

expectFieldStatuses([[
---@class Loop<T>: Loop<T[]>
---@type Loop<string>
local value
return value.absent
]], { { 'missing', false } })

expectReturnType([[
---@class Base<T>
---@field item T
---@alias Parent<T> Base<T>
---@class Child: Parent<string>
---@type Child
local value
return value.item
]], 'string')

do
    local vm = newVM()
    publishCode(vm, 'types.lua', [[
    ---@class Map<K, V>
    ---@field [K] V
    ---@type fun<A, B>(value: Map<A, B>): [A, B]
    function infer(value) end
    ]])
    local ast = publishCode(vm, 'caller.lua', [[
    ---@type { [integer]: string }
    local value
    return infer(value)
    ]])
    local value, complete = vm:evaluate('caller.lua', returnRead(ast))
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), '[integer, string]')
end

expectReturnType([[
---@type fun<T1, T2>(values: { x: T1, y: T2 }): [T1, T2]
local function infer(values) end
return infer({ x = 42, y = 'ready' })
]], '[42, "ready"]')

expectReturnType([[
---@type fun<T1, T2>(values: { x: T1, y: T2 }): [T1, T2]
local function infer(values) end
---@type { x: number, y: string }
local values
return infer(values)
]], '[number, string]')

expectReturnType([[
---@type fun<A, B>(values: [A, B]): [A, B]
local function infer(values) end
---@type { [number]: string, [1]: number }
local values
return infer(values)
]], '[number, string]')

expectReturnType([[
---@alias Indexed { [integer]: string, [2]: false }
---@type fun<A, B, C>(values: [A, B, C]): [A, B, C]
local function infer(values) end
---@type Indexed
local values
return infer(values)
]], '[string, false, string]')

expectReturnType([[
---@alias First 1
---@type fun<A, B>(values: [A, B]): [A, B]
local function infer(values) end
---@type { [number]: string, [First]: number }
local values
return infer(values)
]], '[number, string]')

expectReturnType([[
---@type fun<A, B, C>(values: [A, B, C]): [A, B, C]
local function infer(values) end
---@type { [1]: number, [2]: boolean }
local values
return infer(values)
]], '[number, boolean, any]')

expectReturnType([[
---@type fun<A, B>(values: [A, B]): [A, B]
local function infer(values) end
---@type { [number]: string }
local values
return infer(values)
]], '[string, string]')

expectReturnType([[
---@type fun<A, B>(values: [A, B]): [A, B]
local function infer(values) end
---@type { [2]: nil }
local values
return infer(values)
]], '[any, nil]')

expectReturnType([[
---@type { [1]: number, [number]: string }
local values
return values
]], '{ [1]: number, [number]: string }')

expectReturnType([[
---@type { [1]: number, [number]: string } | { [number]: string, [1]: number }
local values
return values
]], '{ [1]: number, [number]: string }')

expectReturnType([[
---@type fun<A>(values: [A]): A
local function infer(values) end
---@type { [integer]: number, [number]: string }
local values
return infer(values)
]], 'number')

expectReturnType([[
---@type fun<A>(values: [A]): A
local function infer(values) end
---@type { [1]: Missing, [number]: string }
local values
return infer(values)
]], 'Missing')

expectReturnType([[
---@type fun<T>(values: { x: T }): { x: T }
local function infer(values) end
local values = infer({ x = 42 })
return values
]], '{ x: 42 }')

expectReturn([[
---@type fun<T>(values: { x: T }): { x: T }
local function infer(values) end
local values = infer({ x = 42 })
return values.x
]], 42)

expectReturnType([[
---@type { x?: string }
local values
return values.x
]], 'string | nil')

expectReturnType([[
---@type fun<T>(values: { x?: T }): T
local function infer(values) end
return infer({})
]], 'any')

expectReturnType([[
---@type fun<K, V>(values: { [K]: V }): [K, V]
local function infer(values) end
---@type string[]
local values
return infer(values)
]], '[integer, string]')

expectReturnType([[
---@type fun<K, V>(values: { [K]: V }): [K, V]
local function infer(values) end
---@type [string, boolean]
local values
return infer(values)
]], '[1 | 2, string | boolean]')

expectReturnType([[
---@type fun<K, V>(values: { [K]: V }): [K, V]
local function infer(values) end
---@type [nil, false]
local values
return infer(values)
]], '[1 | 2, nil | false]')

expectReturnType([[
---@type fun<K, V>(values: { [K]: V }): [K, V]
local function infer(values) end
---@type []
local values
return infer(values)
]], '[any, any]')

expectReturnType([[
---@type fun<K, V>(values: { [K]: V }): { [K]: V }
local function infer(values) end
---@type [nil, false]
local values
return infer(values)
]], '{ [1 | 2]: nil | false }')

expectReturnType([[
---@type fun<T>(values: T[]): T
local function infer(values) end
---@type [number, string]
local values
return infer(values)
]], 'number | string')

for _, key in ipairs { 'integer', 'number' } do
    expectReturnType([[
---@type fun<T>(values: T[]): T
local function infer(values) end
---@type { [{}]: string }
local values
return infer(values)
]] % { key }, 'string')
end

expectReturnType([[
---@alias NumericIndex integer
---@alias Indexed { [NumericIndex]: false | nil }
---@type fun<T>(values: T[]): T
local function infer(values) end
---@type Indexed
local values
return infer(values)
]], 'false | nil')

expectReturn([[
---@type fun<T>(values: T[]): T
local function infer(values) end
---@type { [integer]: nil }
local values
return infer(values)
]], nil)

expectReturnType([[
---@type fun<T>(values: T[]): T
local function infer(values) end
---@type { [string]: number }
local values
return infer(values)
]], 'any')

expectReturnType([[
---@alias Index Missing
---@type fun<T>(values: T[]): T
local function infer(values) end
---@type { [Index]: string }
local values
return infer(values)
]], 'any')

expectReturnType([[
---@type fun<T>(values: T[]?): T[]
local function infer(values) end
---@alias Slots [false, nil, 42]
---@type Slots
local values
return infer(values)
]], '(false | nil | 42)[]')

expectReturn([[
---@type fun<T>(value: T, values: T[]): T
local function infer(value, values) end
---@type []
local values
return infer(false, values)
]], false)

expectReturn([[
---@type fun<T>(values: T[]): T
local function infer(values) end
---@type [nil]
local values
return infer(values)
]], nil)

expectReturnType([[
---@type fun<T: number>(value: T, values: T[]): T
local function infer(value, values) end
---@type [21, false]
local values
return infer(42, values)
]], '42 | 21')

expectReturnType([[
---@type fun<T: number>(value: T, values: T[]): T
local function infer(value, values) end
---@type [21, 7]
local values
return infer(42, values)
]], '42 | 21 | 7')

expectReturnType([[
---@type fun<T>(values: T[]): T[]
local function infer(values) end
return infer({42, [4] = false, tag = 'x'})
]], '(42 | false | nil)[]')

expectReturnType([[
---@type fun<T>(values: T[]): T[]
local function infer(values) end
return infer({42, 21})
]], '(42 | 21)[]')

expectReturnType([[
---@type fun<T>(values: T[]?): T
local function infer(values) end
return infer(({[1000000000] = false}))
]], 'false | nil')

expectReturnType([[
---@type fun<T>(value: T, values: T[]): T
local function infer(value, values) end
return infer(42, {21})
]], '42 | 21')

expectReturnType([[
---@type fun<T>(values: T[]): T
local function infer(values) end
return infer({})
]], 'any')

expectReturnType([[
---@type fun<T>(values: T[]): T
local function infer(values) end
return infer({[0] = 42, [1.5] = 21, tag = 'x'})
]], 'any')

expectReturnType([[
---@type fun<T>(values: T[]): T
local function infer(values) end
local values = {42}
values[2] = 21
return infer(values)
]], '42 | 21')

expectReturnType([[
---@type fun<T>(value: T, other: T?): T
local function choose(value, other) end
return choose(42, 21)
]], '42 | 21')

expectReturn([[
---@type fun<T>(value: T?): T
local function choose(value) end
---@type false | nil
local value
return choose(value)
]], false)

expectReturnType([[
---@type fun<T>(value: T?): T
local function choose(value) end
return choose(nil)
]], 'any')

expectReturnType([[
---@type fun<T>(value: T, other: T | Missing): T
local function sample(value, other) end
return sample(42)
]], 'any')

do
    local value, complete = evaluateReturn [[
    ---@type fun<T>(value: T): (T | Missing)
    local function sample(value) end
    return sample(42)
    ]]
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), '42 | Missing')
    lt.assertEquals(select(2, ls.vm.expandAliases(value)), true)
    lt.assertEquals(ls.vm.canCast(value, ls.vm.typeValue('string')), false)
end

do
    local vm = newVM()
    publishCode(vm, 'types.lua', [[
    ---@alias(local) Status false
    ---@type fun<T>(value: T): (T | Status)
    function sample(value) end
    ]])
    local ast = publishCode(vm, 'caller.lua', [[
    ---@alias(local) Status string
    return sample(42)
    ]])
    local value, complete = vm:evaluate('caller.lua', returnRead(ast))
    lt.assertEquals(complete, true)
    local union = assert(ls.vm.asUnion(value))
    lt.assertEquals(union[1], 42)
    lt.assertEquals(ls.vm.viewValue(union[2]), 'Status')
    lt.assertEquals(ls.vm.canCast(union[2], false), true)
end

for _, annotation in ipairs {
    'fun(): string?',
    'fun<T>(value: T): string?',
} do
    expectReturnType(([[
---@type {}
local function sample(value) end
return sample(42)
]] % { annotation }), 'string | nil')
end

expectReturnType([[
---@type fun<T>(value: T): (string | UnresolvedResult)
local function sample(value) end
return sample(42)
]], 'string | UnresolvedResult')

expectReturnType([[
---@type fun(): (false | nil)
local function sample() end
return sample()
]], 'false | nil')

expectReturn([[
---@type fun(): ((nil & nil), false)
local function sample() end
return sample()
]], nil)

expectReturnType([[
---@type fun(): (string | UnresolvedResult)
local function sample() end
return sample()
]], 'string | UnresolvedResult')

expectReturnType([[
---@return string?
local function sample() end
return sample()
]], 'string | nil')

expectReturnType([[
---@return table first, string? second
local function sample() end
local a, b = sample()
return a
]], 'table')

expectReturnType([[
---@return table first, string? second
local function sample() end
local a, b = sample()
return b
]], 'string | nil')

expectReturn([[
---@return false
local function sample() end
return sample()
]], false)

expectReturn([[
---@return nil & nil
local function sample() end
return sample()
]], nil)

expectReturnType([[
---@return string | UnresolvedResult
local function sample() end
return sample()
]], 'string | UnresolvedResult')

expectReturnType([[
---@class Record
---@field id integer
---@type Record
local record
---@type fun<T>(value: T): T
local function identity(value) end
local copy = identity(record)
return copy.id
]], 'integer')

expectReturnType([[
---@class Record
---@field id integer
---@type Record
local record
---@type Record
local other
---@type fun<T>(left: T, right: T): T
local function choose(left, right) end
local copy = choose(record, other)
return copy.id
]], 'integer')

expectReturnType([[
---@type fun(value: number): boolean
local function check(value) end
return check(1)
]], 'boolean')

expectReturn([[
local first, second = 1
return second
]], nil)

expectReturn([[
local first, second = 1, 'text'
return second
]], 'text')

expectReturn([[
local first, second, third = 1, 'text'
return third
]], nil)

for _, case in ipairs {
    { 'fun<T>(value: T): T', 'identity(input)' },
    { 'fun<T>(left: T, right: T): T', 'identity(input, other)' },
    { 'fun<T>(...: T): (...T)', 'selectSecond(identity(nil, input))' },
} do
    local code = [[
    ---@type fun<A, B>(first: A, second: B): B
    local function selectSecond(first, second) end
    ---@type {}
    local function identity(...) end
    ---@type string | nil
    local input
    ---@type string | nil
    local other
    return {}
    ]] % case
    local value, complete = evaluateExpandedReturn(code)
    lt.assertEquals(complete, true, code)
    local union = assert(ls.vm.asUnion(value), code)
    lt.assertEquals(union.n, 2, code)
    lt.assertEquals(ls.vm.viewValue(union[1]), 'string', code)
    lt.assertEquals(union[2], nil, code)
end

expectReturnType([[
---@type fun<T>(left: T, right: T): T
local function choose(left, right) end
---@type string | nil | false
local first
---@type false | string | nil
local second
return choose(first, second)
]], 'false | string | nil')

expectReturnType([[
---@type fun<T>(left: T, right: T): T
local function choose(left, right) end
---@type string | nil
local first
---@type string | false
local second
return choose(first, second)
]], 'any')

expectReturnType([[
---@type fun<T>(a: T | number): T
local function choose(a) end
---@alias Input string | number
---@type Input
local input
return choose(input)
]], 'string')

expectReturnType([[
---@type fun<T>(a: T | number): T
local function choose(a) end
return choose(42)
]], 'any')

expectReturnType([[
---@type fun<T>(a: T | integer): T
local function choose(a) end
---@type number
local input
return choose(input)
]], 'number')

expectReturn([[
---@type fun<T>(a: nil | T): T
local function choose(a) end
---@type nil | false
local input
return choose(input)
]], false)

expectReturnType([[
---@type fun<T>(a: T & number, b: T): T
local function choose(a, b) end
return choose(42, 21)
]], '42 | 21')

expectReturn([[
---@type fun<T>(a: number & T, b: T): T
local function choose(a, b) end
return choose('ignored', 21)
]], 21)

expectReturn([[
---@type fun<T>(a: (T | string) & number): T
local function choose(a) end
return choose(42)
]], 42)

expectReturnType([[
---@type fun<T, U>(a: T | U): T
local function choose(a) end
return choose(42)
]], 'any')

expectReturnType([[
---@type fun<T>(a: T | false, b: T): T
local function choose(a, b) end
return choose(42, 21)
]], '42 | 21')

expectReturn([[
---@type fun<T: 42 | 7>(a: T | string, b: T): T
local function choose(a, b) end
return choose(21, 42)
]], 42)

expectReturnType([[
---@type fun<T>(a: T, b: T, c: T): T
local function choose(a, b, c) end
---@type 42
local a = 42
local b = 21
return choose(a, b, 7)
]], '42 | 21 | 7')

expectReturnType([[
---@type fun<T>(a: T, b: T): T
local function choose(a, b) end
return choose(42, 'text')
]], 'any')

expectReturnType([[
---@type fun<T: integer>(a: T, b: T): T
local function choose(a, b) end
return choose(42, 21)
]], '42 | 21')

do
    local overloads, complete = evaluateReturn([[
---@overload fun(v: true): string
---@overload fun(v: false): never
local function check(v) end
return check
]])
    lt.assertEquals(complete, true)
    lt.assertEquals(#overloads.signatures, 2)
    lt.assertEquals(overloads.signatures[1].noReturn, nil)
    lt.assertEquals(overloads.signatures[2].noReturn, true)
end

expectReturn([[
---@overload fun<T: truly>(v: T): T
---@overload fun(v: falsy): never
local function choose(v) end
return choose(true)
]], true)

expectReturn([[
---@alias Truth truly
---@type fun<T: Truth>(v: T): T
local choose
return choose(true)
]], true)

expectReturn([[
---@alias Truth truly
---@type fun<T: Truth>(v: T): T
local choose
---@type boolean
local value
return choose(value)
]], true)

expectReturnType([[
---@type fun<T: truly>(v: T): T
local choose
---@type unknown
local value
return choose(value)
]], 'truly')

expectReturnType([[
---@type fun<T: truly>(v: T): T
local choose
---@type any
local value
return choose(value)
]], 'truly')

expectIncomplete([[
---@type fun<T: truly>(v: T): T
local choose
---@type Undeclared
local value
return choose(value)
]])

expectReturn([[
---@overload fun<T: truly>(v: T): T
---@overload fun(v: falsy): never
local function choose(v) end
---@type boolean
local value
return choose(value)
]], true)

expectReturnType([[
---@overload fun<T: truly>(v: T): T
---@overload fun(v: falsy): never
local function choose(v) end
---@type integer | string | nil
local value
return choose(value)
]], 'integer | string')

expectReturn([[
---@overload fun<T: truly>(v: T): T
---@overload fun(v: falsy): never
local function choose(v) end
---@overload fun(v: integer): 1
---@overload fun(v: string): 2
local function use(v) end
---@type integer | nil
local value
return use(choose(value))
]], 1)

expectReturnType([[
---@overload fun<T: truly>(v: T): T
---@overload fun(v: falsy): never
local function choose(v) end
return choose(nil)
]], 'never')

expectReturn([[
---@type fun<T: 42 | 7>(a: T, b: T): T
local function choose(a, b) end
return choose(21, 42)
]], 42)

expectReturn([[
---@type fun<T: 42>(a: T): T
local function choose(a) end
return choose(21)
]], 42)

expectReturn([[
---@type fun<T: false>(a: T): T
local function choose(a) end
return choose(true)
]], false)

expectReturn([[
---@type fun<T: nil>(a: T): T
local function choose(a) end
return choose(21)
]], nil)

expectReturn([[
---@type fun<T: 42>(...: T): (...T)
local function values(...) end
local first, second = values(21, 42)
return first
]], 42)

expectReturnType([[
---@type fun<T: Missing>(a: T): T
local function choose(a) end
return choose(42)
]], 'Missing')

expectReturn([[
---@type fun<T>(...: T): (...T)
local function values(...) end
local items = { values(nil, 'text') }
return items[2]
]], 'text')

expectReturn([[
---@type fun<...R: number>(...R): (...R)
local function values(...) end
local first, second = values(1, 2)
return second
]], 2)

expectReturnType([[
---@type fun<...R: number>(...R): (...R)
local function values(...) end
local first, second = values(1, 'text')
return second
]], 'number')

expectReturn([[
---@type fun<R: number[]>(...R): (...R)
local function values(...) end
local first, second = values(1, 2)
return second
]], 2)

expectReturn([[
---@generic ...R: number
---@param ...R number
---@return ...R
local function values(...) end
local first, second = values(1, 2)
return second
]], 2)

expectReturn([[
---@generic R: any[]
---@param ...R any
---@return R & { n: integer }
local function values(...) end
local result = values(1, 'text')
return result[2]
]], 'text')

expectReturn([[
---@type fun<...R>(...R): (...R)
local function values(...) end
local first, second, third = values(false, nil, 'text')
return third
]], 'text')

expectReturn([[
---@type fun<...R>(...R): (...R)
local function values(...) end
local first = values()
return first
]], nil)

expectReturn([[
---@generic R: any[]
---@param input R
---@return ...R
local function values(input) end
local first, second = values({ 1, 'text' })
return second
]], 'text')

expectReturn([[
---@generic R: any[]
---@param input R
---@return ...R
local function values(input) end
local first, second = values({ [1] = 1, [2] = 'text' })
return second
]], 'text')

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
    ---@generic R: number[]
    ---@param input R
    ---@return ...R
    local function values(input) end
    ---@type fun<...T>(...T): (...T)
    local function identity(...) end
    ---@type number[]
    local input
    return identity(1, values(input))
    ]])
    local pack, complete = vm:evaluateReturns('test.lua', returnRead(ast))
    lt.assertEquals(complete, true)
    pack = assert(pack)
    lt.assertEquals(pack.n, 2)
    lt.assertEquals(pack[1], 1)
    lt.assertEquals(ls.vm.viewValue(pack[2]), 'number')
    lt.assertEquals(pack.variadic, true)
end

do
    local pack = ls.vm.mergeReturnPacks {
        { n = 1, [1] = ls.vm.typeValue('number'), variadic = true },
        { n = 3, 1, 2, 3 },
    }
    lt.assertEquals(pack.n, 3)
    lt.assertEquals(pack.variadic, true)
    lt.assertEquals(ls.vm.canCast(42, pack[3]), true)
end

expectReturnType([[
---@generic R: number[]
---@param input R
---@return ...R
local function values(input) end
---@type number[]
local input
local first, second, third = values(input)
return third
]], 'number')

expectReturnType([[
---@generic R: number[]
---@param input R
---@return ...R
local function values(input) end
---@type fun<T>(first: T, second: T): T
local function pair(first, second) end
---@type number[]
local input
return pair(values(input))
]], 'number')

expectReturn([[
---@generic R: number[]
---@param input R
---@return ...R
local function values(input) end
---@overload fun(first: number, second: string): 'text'
---@overload fun(first: number, second: number): 'number'
local function choose(first, second) end
---@type number[]
local input
return choose(values(input))
]], 'number')

expectReturnType([[
---@generic R: number[]
---@param input R
---@return ...R
local function values(input) end
---@type fun<...T>(first: number, second: number, ...T): (...T)
local function tail(first, second, ...) end
---@type number[]
local input
local first, second = tail(values(input))
return second
]], 'number')

expectReturnType([[
---@generic R: (number|nil)[]
---@param input R
---@return ...R
local function values(input) end
---@type (number|nil)[]
local input
local first, second, third = values(input)
return third
]], 'number | nil')

expectReturnType([[
---@return ...number
local function values() end
local first, second, third = values()
return third
]], 'number')

expectReturnType([[
---@return ...number?
local function values() end
local first, second, third = values()
return third
]], 'number | nil')

expectReturnType([[
---@type fun(): ...number
local function values() end
local first, second, third = values()
return third
]], 'number')

expectReturn([[
---@generic ...R: number
---@overload fun(...R): (...R)
local function values(...) end
local first, second = values(1, 2)
return second
]], 2)

expectReturn([[
---@param ...R any
---@return R & { n: integer }
local function values(...) end
local result = values(1, 'text')
return result[2]
]], 'text')

expectReturn([[
---@generic ...R: number[]
---@overload fun(...R): (...R)
local function values(...) end
local first = values({ 1, 2 })
return first[2]
]], 2)

do
    ---@async
    local function check(signature, body, count, variadic)
        local vm = newVM()
        local ast = publishCode(vm, 'forward.lua', [[
---@type {}
local function invoke(callback) end
{}
return invoke(callback)
]] % { signature, body })
        local pack, complete = vm:evaluateReturns('forward.lua', returnRead(ast))
        assert(complete and pack, body)
        lt.assertEquals(pack.n, count, signature)
        lt.assertEquals(not not pack.variadic, variadic, signature)
    end
    local unknown = [[
---@type any
local source
local function callback() return source() end]]
    local fixed = [[
---@return any
local function callback() end]]
    local empty = 'local function callback() end'
    local plain = 'fun<...R>(callback: fun(): (...R)): (...R)'
    local forward = 'async[callback] fun<...P, ...R>(callback: async fun(...P): (...R), ...P): (true, ...R)'
    check(plain, unknown, 1, true)
    check(plain, fixed, 1, false)
    check(plain, empty, 0, false)
    check(forward, unknown, 2, true)
    check(forward, fixed, 2, false)
    check(forward, empty, 1, false)
    check(forward, 'local function callback() return 1 end', 2, false)
end

expectReturn([[
---@type fun<...R: number>(callback: fun(): (...R)): (...R)
local function invoke(callback) end
---@type fun(): (1, 2)
local callback
local first, second = invoke(callback)
return second
]], 2)

expectReturnType([[
---@type fun<...R>(left: fun(): (...R), right: fun(): (...R)): (...R)
local function choose(left, right) end
---@type fun(): 1
local left
---@type fun(): 2
local right
return choose(left, right)
]], '1 | 2')

expectReturnType([[
---@return ...: [1, 2]
local function repeated() end
local _, second = repeated()
return second
]], '[1, 2]')

expectReturn([[
---@type fun(): ...: 1
local repeated
local _, _, third = repeated()
return third
]], 1)

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
    ---@type fun<...R>(left: fun(): (...R), right: fun(): (...R)): (...R)
    local function choose(left, right) end
    ---@type fun(): (1, 'a')
    local left
    ---@type fun(): 2
    local right
    return choose(left, right)
    ]])
    local pack, complete = vm:evaluateReturns('test.lua', returnRead(ast))
    lt.assertEquals(complete, true)
    local alternatives = assert(assert(pack).alternatives)
    lt.assertEquals(#alternatives, 2)
    lt.assertEquals(alternatives[1].n, 2)
    lt.assertEquals(alternatives[1][1], 1)
    lt.assertEquals(alternatives[1][2], 'a')
    lt.assertEquals(alternatives[2].n, 1)
    lt.assertEquals(alternatives[2][1], 2)
end

expectReturnType([[
---@type fun<...R>(left: fun(): (...R), right: fun(): (...R)): (...R)
local function choose(left, right) end
---@type fun(): (1, 'a')
local left
---@type fun(): 2
local right
---@overload fun(first: 1, second: 'a'): 'pair'
---@overload fun(first: 2): 'single'
local function route(...) end
return route(choose(left, right))
]], '"pair" | "single"')

expectReturn([[
---@type fun<...R>(callback: fun(): (...R)): (...R)
local function invoke(callback) end
---@type fun(): (false, nil)
local callback
return invoke(callback)
]], false)

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
    ---@type fun<...R: number>(left: fun(): (...R), right: fun(): (...R)): (...R)
    local function choose(left, right) end
    ---@type fun(): (1, 'a')
    local left
    ---@type fun(): 2
    local right
    return choose(left, right)
    ]])
    local pack, complete = vm:evaluateReturns('test.lua', returnRead(ast))
    lt.assertEquals(complete, true)
    local alternatives = assert(assert(pack).alternatives)
    lt.assertEquals(#alternatives, 2)
    lt.assertEquals(alternatives[1][1], 1)
    lt.assertEquals(ls.vm.viewValue(alternatives[1][2]), 'number')
    lt.assertEquals(alternatives[2][1], 2)
end

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
    ---@type fun<...R>(left: fun(): (...R), right: fun(): (...R)): fun(): (...R)
    local function choose(left, right) end
    ---@type fun<...P: number>(callback: fun(): (...P)): (...P)
    local function invoke(callback) end
    ---@type fun(): (1, 'a')
    local left
    ---@type fun(): 2
    local right
    return invoke(choose(left, right))
    ]])
    local pack, complete = vm:evaluateReturns('test.lua', returnRead(ast))
    lt.assertEquals(complete, true)
    local alternatives = assert(assert(pack).alternatives)
    lt.assertEquals(#alternatives, 2)
    lt.assertEquals(alternatives[1][1], 1)
    lt.assertEquals(ls.vm.viewValue(alternatives[1][2]), 'number')
    lt.assertEquals(alternatives[2].n, 1)
    lt.assertEquals(alternatives[2][1], 2)
end

expectReturn([[
---@generic R: any[]
---@param callback fun(): (...R)
---@return fun(): (...R)
local function wrap(callback) end
---@type fun(): (1, 'text')
local callback
local wrapped = wrap(callback)
local first, second = wrapped()
return second
]], 'text')

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
    ---@type fun<L, R>(left: L, right: R): (R, L)
    local function swap(left, right) end
    local first, second = swap(1, 'text')
    return first, second
    ]])
    local first = returnRead(ast)
    local second = assert(ast.next[first])
    local firstValue, firstComplete = vm:evaluate('test.lua', first)
    local secondValue, secondComplete = vm:evaluate('test.lua', second)
    lt.assertEquals(firstComplete, true)
    lt.assertEquals(secondComplete, true)
    lt.assertEquals(firstValue, 'text')
    lt.assertEquals(secondValue, 1)
end

do
    local vm = newVM()
    local ast = publishCode(vm, 'caller.lua', [[return identity(42)]])
    local call = returnRead(ast)
    local value, complete = vm:evaluate('caller.lua', call)
    lt.assertEquals(value, nil)
    lt.assertEquals(complete, false)
    lt.assertEquals(vm.values['caller.lua']?[call], nil)

    publishCode(vm, 'declaration.lua', [[
    ---@type fun<T>(value: T): T
    function identity(value) end
    ]])
    value, complete = vm:evaluate('caller.lua', call)
    lt.assertEquals(complete, true)
    lt.assertEquals(value, 42)
end

for _, assignment in ipairs {
    'firstValue, secondValue, _ENV.thirdValue, fourthValue, extra = first(), last()',
    'global firstValue, secondValue, thirdValue, fourthValue, extra = first(), last()',
} do
    local vm = newVM()
    local code = [[
    ---@type fun(): (1, 2)
    local function first() end
    ---@type fun(): (false, nil, 'last')
    local function last() end
    {}
    return firstValue, secondValue, thirdValue, fourthValue, extra
    ]] % { assignment }
    local ast = publishCode(vm, 'test.lua', code, { version = 'Lua 5.5' })
    local read = returnRead(ast)
    local expected = table.pack(1, false, nil, 'last', nil)
    for index = 1, expected.n do
        assert(read)
        local value, complete = vm:evaluate('test.lua', read)
        lt.assertEquals(complete, true, index)
        lt.assertEquals(value, expected[index], index)
        read = ast.next[read]
    end
end

for _, case in ipairs {
    {
        'local a, b, c, d, e = first(), last()',
        'a, b, c, d, e',
        true,
    },
    {
        'local t = { c = true, e = true }\n    t.a, t.b, t.c, t.d, t.e = first(), last()',
        't.a, t.b, t.c, t.d, t.e',
    },
    {
        'local t = { first(), last() }',
        't[1], t[2], t[3], t[4], t[5]',
    },
    {
        'local t = { first(), (last()) }',
        't[1], t[2], t[3], t[4], t[5]',
        false,
        table.pack(1, false, nil, nil, nil),
    },
} do
    local vm = newVM()
    local code = [[
    ---@type fun(): (1, 2)
    local function first() end
    ---@type fun(): (false, nil, 'last')
    local function last() end
    {}
    return {}
    ]] % case
    local ast = publishCode(vm, 'test.lua', code)
    local read = returnRead(ast)
    local expected = case[4] or table.pack(1, false, nil, 'last', nil)
    for index = 1, expected.n do
        assert(read)
        local value, complete = vm:evaluate('test.lua', read)
        lt.assertEquals(complete, true, code)
        lt.assertEquals(value, expected[index], code)
        read = ast.next[read]
    end
end

expectReturnType([[
---@type fun(): (nil, string)
local function pair() end
local first, second = pair()
return second
]], 'string')

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
    ---@return integer, nil
    ---@return string
    local function values(value)
        return value, true, value
    end
    local first, second, third = values(false)
    return first, second, third
    ]])
    local first = returnRead(ast)
    local second = assert(ast.next[first])
    local third = assert(ast.next[second])
    local firstValue, firstComplete = vm:evaluate('test.lua', first)
    local secondValue, secondComplete = vm:evaluate('test.lua', second)
    local thirdValue, thirdComplete = vm:evaluate('test.lua', third)
    assert(firstComplete and type(firstValue) == 'table')
    lt.assertEquals(firstValue.type, 'integer')
    lt.assertEquals(secondComplete, true)
    lt.assertEquals(secondValue, nil)
    assert(thirdComplete and type(thirdValue) == 'table')
    lt.assertEquals(thirdValue.type, 'string')
end

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
    ---@param left unknown
    ---@param right truly
    ---@param empty never
    ---@param flag falsy
    ---@return falsy, nil, never
    local function values(left, right, empty, flag)
        return left, right, flag
    end
    local first, second, third = values(true, 1, nil, false)
    return values, first, second, third
    ]])
    ---@async
    local function evaluate(node)
        local value, complete = vm:evaluate('test.lua', node)
        lt.assertEquals(complete, true)
        return value
    end
    local functionNode = returnRead(ast)
    local signature = evaluate(functionNode)
    assert(type(signature) == 'table')
    lt.assertEquals(signatureEntriesShape(signature.parameters), {
        { name = 'left', type = 'unknown' },
        { name = 'right', type = 'truly' },
        { name = 'empty', type = 'never' },
        { name = 'flag', type = 'falsy' },
    })
    lt.assertEquals(signature.returns, {
        { type = 'falsy' },
        { type = 'nil' },
        { type = 'never' },
    })
    local first = assert(ast.next[functionNode])
    local second = assert(ast.next[first])
    local third = assert(ast.next[second])
    expectFalsy(evaluate(first))
    lt.assertEquals(evaluate(second), nil)
    local empty = evaluate(third)
    assert(type(empty) == 'table')
    lt.assertEquals(empty.type, 'never')
end

for _, case in ipairs {
    { 'pick(pair())', 'string' },
    { 'pick(pair(), false)', false },
    { 'pick((pair()))' },
} do
    local code = [[
    ---@type fun(): (nil, string)
    local function pair() end
    ---@type fun<T>(first: any, second: T): T
    local function pick(first, second) end
    return {}
    ]] % case
    if type(case[2]) == 'string' then
        expectReturnType(code, case[2])
    else
        expectReturn(code, case[2])
    end
end

expectReturn([[
---@type fun(): (nil, string)
local function pair() end
local first, second = (pair())
return second
]], nil)

expectReturn([[
---@type fun<T>(...: T): (...T)
local function values(...) end
local first, second
first, second = values(nil, 'text')
return second
]], 'text')

-- 字面量与表达式
expectReturn([[return true]], true)
expectReturn([[return false]], false)
expectReturn([[return nil]], nil)
expectReturn([[return 123]], 123)
for _, case in ipairs {
    { '345', '345' },
    { '345.0', '345.0' },
    { '0xff', '255' },
    { '314.16e-2', '3.1416' },
    { '0.31416E1', '3.1416' },
    { '.31416E1', '3.1416' },
    { '34e1', '340.0' },
    { '0x0.1E', '0.1171875' },
    { '0xA23p-4', '162.1875' },
    { '0X1.921FB54442D18P+1', '3.1415926536' },
    { '-345', '-345' },
    { '0b110110', '54', { jit = true } },
} do
    local code = 'return {}' % { case[1] }
    local value, complete = evaluateReturn(code, case[3])
    lt.assertEquals(complete, true, code)
    lt.assertEquals(type(value), 'number', code)
    lt.assertEquals(ls.vm.viewValue(value), case[2], code)
end

expectReturn([[return 1.2345]], 1.2345)
expectReturn([[return 0xA23p-4]], 162.1875)
expectReturn([[local x = 42; return x]], 42)
expectReturn([[local x = 42; x = 7; return x]], 7)
expectReturn([[return 1 + 1]], 2)
expectReturn([[local x = 1; return x + 1]], 2)
expectReturn([[local x = 1; x = 2; return x + 1]], 3)
expectReturn([[local object = { count = 1 }; return (object.count) + 1]], 2)

expectReturnType([[
local x = 42
if flag then
    x = 7
end
return x
]], '42 | 7')

expectReturnType([[
local x = 42
while flag do
    x = 7
end
return x
]], '42 | 7')

expectReturn([[
local x = 42
if flag then
    x = 7
    return
end
return x
]], 42)

expectReturn([[
---@type fun<T>(value: T): T
local function identity(value) end
local x = 42
return identity(x)
]], 42)
for _, case in ipairs {
    { 'return 0 ^ 2', math.huge },
    { 'return 1.0 - 1.0', math.huge },
    { 'return -(0 ^ 2)', -math.huge },
} do
    local code, reciprocal = table.unpack(case)
    local value, complete = evaluateExpandedReturn(code)
    lt.assertEquals(complete, true, code)
    assert(type(value) == 'number', code)
    lt.assertEquals(math.type(value), 'float', code)
    lt.assertEquals(value, 0.0, code)
    lt.assertEquals(1 / value, reciprocal, code)
end

expectReturn([[return 1 / 0]], math.huge)
expectReturn([[return 1.0 // 0]], math.huge)
for _, code in ipairs { 'return 0 / 0', 'return 1.0 % 0' } do
    local value, complete = evaluateExpandedReturn(code)
    lt.assertEquals(complete, true, code)
    assert(type(value) == 'number', code)
    lt.assertEquals(math.type(value), 'float', code)
    lt.assertEquals(value ~= value, true, code)
end
expectIncomplete [[return 1 % 0]]
expectIncomplete [[return 1.5 & 1]]
expectIncomplete [[return 1 | 1.5]]
expectIncomplete [[return ~1.5]]
expectIncomplete [[return 1 << 1.5]]
expectReturn([[return 2.0 & 3]], 2)
expectReturn([[return 'a\x62']], 'ab')

for _, bytes in ipairs {
    '中文🐾', '\x80\xff', '\xc27', '\xe2\x82', '\xed\xa0\x80', '\xf4\x90\x80\x80',
    'one\ntwo\r\nthree\t9', 'a\\n\\t\\13\t1', 'a\\\nb\r\t\xff2', 'a\0\n\1\127\t"\'\\',
    '中\xff文\\194', '\xc2\xa2\x80', '"\'\0\xff9',
} do
    for _, single in ipairs { false, true } do
        local literal = ls.vm.viewValue(bytes, single)
        assert(utf8.len(literal))
        assert(not literal:find('[\r\n\t]'))
        expectReturn('return ' .. literal, bytes)
    end
end
lt.assertEquals(ls.vm.viewValue(ls.vm.createRecord {
    { name = '\xc2', value = true },
}), [[{ ["\194"]: true }]])
lt.assertEquals(ls.vm.viewValue('x\n\r\t9'), [["x\n\r\t9"]])
lt.assertEquals(ls.vm.viewValue('\a\7' .. '9'), [["\7\0079"]])
lt.assertEquals(ls.vm.viewValue('x\n\r\t9', true), [['x\n\r\t9']])
lt.assertEquals(ls.vm.viewValue(ls.vm.createRecord {
    { name = 'key\nname', value = 'one\ttwo' },
}), [[{ ["key\nname"]: "one\ttwo" }]])

expectReturn([[
local value = 1
local saved = ((value))
return (saved)
]], 1)

expectReturn([[
local value = 2
return -value^2 + 3 * value
]], 2.0)

for _, example in ipairs {
    { 'return 2^3^2', 512.0 },
    { 'return -1 ^ 2', -1.0 },
    { 'return (-1) ^ 2', 1.0 },
} do
    local code, expected = table.unpack(example)
    local value, complete = evaluateReturn(code)
    assert(complete and type(value) == 'number', code)
    lt.assertEquals(value, expected, code)
    lt.assertEquals(math.type(value), 'float', code)
end
expectReturn([[return 10 - 3 - 2]], 5)
expectReturn([[return 1 << 2 + 1]], 8)
expectReturn([[return false and require 'missing']], false)
expectReturn([[return 'ok' or require 'missing']], 'ok')
expectReturn([[return nil and missing()]], nil)
expectReturn([[return 0 and 'right']], 'right')
expectReturn([[return '' or missing()]], '')
expectReturn([[return false or 'right']], 'right')
expectReturn([[return (not false) or missing()]], true)
expectIncomplete [[return true and missing()]]

expectReturnType([[
---@alias Maybe string
---@alias Maybe nil
---@type Maybe
local value
return value or false
]], 'string | false')

do
    local save = [[
local function save(flag)
    if flag then
        return true
    end
end
]]
    expectReturn(save .. 'return save(true)', true)
    expectReturnType(save .. '---@type boolean\nlocal flag\nreturn save(flag)', 'true | nil')
end

expectReturnType([[
---@type any
local value
return value and 12
]], 'false | nil | 12')

expectReturnType([[
---@alias Maybe string
---@alias Maybe nil
---@type Maybe
local value
---@type fun<T>(value: T): T
local function identity(value) end
return value and identity(value)
]], 'nil | string')

do
    local value, complete = evaluateReturn [[
    ---@type boolean
    local flag
    return flag and { type = 'record', members = false }
    ]]
    lt.assertEquals(complete, true)
    assert(type(value) == 'table')
    local union = assert(ls.vm.asUnion(value))
    lt.assertEquals(union.n, 2)
    lt.assertEquals(union[1], false)
    lt.assertEquals(union[2], { type = 'record', members = false })
    lt.assertEquals(ls.vm.asUnion(union[2]), nil)
end

expectReturn([[
---@return nil, integer
local function pair() end
local first, second = true and pair()
return second
]], nil)

expectIncomplete [[return 1 // 0]]

-- 局部变量、遮蔽与块作用域
expectReturn([[
local value = 1
return value
]], 1)

expectReturn([[
local value = 1
local value = 'shadow'
return value
]], 'shadow')

expectReturn([[
local x = 1
local x
return x
]], nil)

expectReturnType([[
local value = 1
return missing
]], 'any')

expectReturn([[
local value = 1
local value = value
return value
]], 1)

expectReturnType([[
local value = value
return value
]], 'any')

expectReturn([[
local value = 1
local saved = value
local value = 'shadow'
return saved
]], 1)

expectReturn([[
local value = 1
do
    local value = 'shadow'
end
return value
]], 1)

expectReturn([[
local enabled = false
return enabled
]], false)

do
    local code = [[
    local value = 1
    do
        local saved = value
        local value = 2
        return saved
    end
    return saved
    ]]
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code)
    local outerDeclaration = ast.first[ast.root]
    local block = ast.next[outerDeclaration]
    local savedDeclaration = ast.first[block]
    local shadowingDeclaration = ast.next[savedDeclaration]
    local innerReturn = ast.next[shadowingDeclaration]
    local saved = vm:evaluate('test.lua', ast.first[innerReturn])
    lt.assertEquals(saved, 1)
    local value, complete = vm:evaluate('test.lua', returnRead(ast))
    lt.assertEquals(complete, true)
    lt.assertEquals(value, ls.vm.typeValue('any'))
end

do
    local code = [[
    local captured = 1
    local value = 2
    return function (value)
        return captured, value
    end
    ]]
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code)
    local capturedDeclaration = ast.first[ast.first[ast.root]]
    local functionNode = returnRead(ast)
    local parameters = ast.first[functionNode]
    local parameter = ast.first[parameters]
    local body = assert(ast.next[parameters])
    local returnStatement = ast.first[body]
    local capturedRead = ast.first[returnStatement]
    local parameterRead = assert(ast.next[capturedRead])
    local graph = assert(vm:getGraph('test.lua'))

    lt.assertEquals(graph.definitions[capturedRead], capturedDeclaration)
    lt.assertEquals(graph.definitions[parameterRead], parameter)
end

do
    local code = [[
    local value = 1
    local function recurse()
        value = 2
        return recurse
    end
    return value
    ]]
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code)
    local valueDeclaration = ast.first[ast.root]
    local functionDeclaration = assert(ast.next[valueDeclaration])
    local functionName = ast.first[functionDeclaration]
    local functionNode = assert(ast.next[functionName])
    local parameters = ast.first[functionNode]
    local body = assert(ast.next[parameters])
    local assignment = ast.first[body]
    local innerReturn = assert(ast.next[assignment])
    local graph = assert(vm:getGraph('test.lua'))

    lt.assertEquals(graph.definitions[ast.first[innerReturn]], functionName)
    local value, complete = vm:evaluate('test.lua', returnRead(ast))
    lt.assertEquals(complete, true)
    lt.assertEquals(value, 1)
end

local function expectReadBindings(code, name, expected)
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code)
    local graph = assert(vm:getGraph('test.lua'))
    local declarations = {}
    local reads = {}
    for nodeId, kind in ipairs(ast.kind) do
        if ast.data[nodeId] == name then
            if kind == 'name' then
                declarations[#declarations+1] = nodeId
            elseif kind == 'read' then
                reads[#reads+1] = nodeId
            end
        end
    end
    lt.assertEquals(#reads, #expected, code)
    for index, declaration in ipairs(expected) do
        local target = declaration and assert(declarations[declaration]) or nil
        lt.assertEquals(graph.definitions[reads[index]], target, code)
    end
end

expectReadBindings([[
local value = 1
if value then
    local value = 2
    use(value)
elseif value then
    use(value)
else
    local value = 3
    use(value)
end
return value
]], 'value', { 1, 2, 1, 1, 3, 1 })

expectReadBindings([[
local value = 1
for value = value, 2 do
    use(value)
end
for value in iterate(value) do
    use(value)
end
while value do
    local value = 2
    use(value)
end
repeat
    local value = 3
    use(value)
until value
return value
]], 'value', { 1, 2, 1, 3, 1, 4, 5, 5, 1 })

expectReturnType([[
---@generic K
---@param values table<K, number>
---@return K
local function inferKey(values) end
---@type number[]
local values
return inferKey(values)
]], 'integer')

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
---@generic K
---@param map table<K, number>
local function check(map) end
---@generic K: integer
---@param constrained table<K, string>
local function checkConstrained(constrained) end
]])
    local graph = assert(vm:getGraph('test.lua'))
    local parameters = {}
    for nodeId in pairs(graph.parameters) do
        parameters[ast.data[nodeId]] = nodeId
    end
    local map = parameters.map
    assert(map)
    local value, complete = vm:evaluateDeclaration('test.lua', map)
    lt.assertEquals(complete, true)
    local abstract = assert(ls.vm.asType(value))
    local indexer = assert(abstract.indexer)
    lt.assertEquals(ls.vm.viewValue(indexer[1]), 'any')
    lt.assertEquals(ls.vm.viewValue(indexer[2]), 'number')
    local constrained = parameters.constrained
    assert(constrained)
    local constrainedValue, constrainedComplete = vm:evaluateDeclaration('test.lua', constrained)
    lt.assertEquals(constrainedComplete, true)
    local constrainedType = assert(ls.vm.asType(constrainedValue))
    local constrainedIndexer = assert(constrainedType.indexer)
    lt.assertEquals(ls.vm.viewValue(constrainedIndexer[1]), 'integer')
    lt.assertEquals(ls.vm.viewValue(constrainedIndexer[2]), 'string')
    lt.assertEquals(#ast.errors, 0)
end

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
---@type table<string, integer>
local entries
---@generic T: table
---@param state T
---@return fun<K, V>(state: table<K, V>, control: K?): (K, V)
---@return T
---@return nil
local function iterate(state) end
for key, value in iterate(entries) do end
]])
    local graph = assert(vm:getGraph('test.lua'))
    local expected = { 'string', 'integer' }
    for nodeId, slot in pairs(graph.loopVariables) do
        local value, complete = vm:evaluateDeclaration('test.lua', nodeId)
        lt.assertEquals(complete, true, ast.data[nodeId])
        lt.assertEquals(ls.vm.viewValue(value), expected[slot.index], ast.data[nodeId])
    end
end

do
    local vm = newVM()
    publishCode(vm, 'test.lua', [[
---@type fun(): (false|nil)
local iterate
for flag in iterate do end
]])
    local graph = assert(vm:getGraph('test.lua'))
    local flag = assert(next(graph.loopVariables))
    local value, complete = vm:evaluateDeclaration('test.lua', flag)
    lt.assertEquals(complete, true)
    lt.assertEquals(value, false)
end

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
---@generic T: table, V
---@param t T
---@return fun<V>(table: V[], i?: integer): (integer, V)
---@return T
local function ipairs(t) end

---@class Uri
---@class Item
---@field uri? Uri

---@param items Item[]
local function filter(items)
    for _, item in ipairs(items) do
        Consume(item.uri)
    end
end
]])
    local graph = assert(vm:getGraph('test.lua'))
    local itemNode, fieldNode
    for nodeId, kind in ipairs(ast.kind) do
        if kind == 'name' and ast.data[nodeId] == 'item' and graph.loopVariables[nodeId] then
            itemNode = nodeId
        elseif kind == 'field' then
            fieldNode = nodeId
        end
    end
    local slot = graph.loopVariables[assert(itemNode)]
    lt.assertEquals(slot.index, 2)
    local iterators, iteratorsComplete = vm:evaluateReturns('test.lua', slot.iterator)
    lt.assertEquals(iteratorsComplete, true)
    iterators = assert(iterators)
    lt.assertEquals(iterators.n, 2)
    lt.assertEquals(ls.vm.viewValue(iterators[2]), 'Item[]')
    local item, itemComplete = vm:evaluateDeclaration('test.lua', assert(itemNode))
    lt.assertEquals(itemComplete, true)
    lt.assertEquals(ls.vm.viewValue(item), 'Item')
    local field, fieldComplete = vm:evaluate('test.lua', assert(fieldNode))
    lt.assertEquals(fieldComplete, true)
    lt.assertEquals(ls.vm.viewValue(field), 'Uri | nil')
end

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
---@generic T: table, K, V
---@param t T
---@return fun(table: table<K, V>, index?: K): (K, V)
---@return T
local function pairs(t) end

local function decode(flag)
    if flag then
        return {}
    end
    return nil
end
---@type boolean
local flag
local result = decode(flag)
for key, item in pairs(result) do end
]])
    local graph = assert(vm:getGraph('test.lua'))
    local itemNode
    for nodeId, kind in ipairs(ast.kind) do
        if kind == 'name' and ast.data[nodeId] == 'item' and graph.loopVariables[nodeId] then
            itemNode = nodeId
        end
    end
    local slot = graph.loopVariables[assert(itemNode)]
    local iterators, complete = vm:evaluateReturns('test.lua', slot.iterator)
    lt.assertEquals(complete, true)
    iterators = assert(iterators)
    lt.assertEquals(ls.vm.isFunctionSignature(iterators[1]), true)
    local item, itemComplete = vm:evaluateDeclaration('test.lua', assert(itemNode))
    lt.assertEquals(itemComplete, true)
    lt.assertEquals(ls.vm.viewValue(item), 'any')
end

expectReturn([[
---@class Foo
local Foo = {}
function Foo:run() return 42 end
---@type table<number, table<number, Foo>>
local v1
return v1[1][1]:run()
]], 42)

-- 多值声明、赋值与返回
expectReturn([[
local x = 1
local x, y = 2, x
return y
]], 1)

expectReturn([[
local x, y = 1
return y
]], nil)

expectReturn([[
local x, y = (f())
return y
]], nil)

expectIncomplete [[
local x, y = f()
return y
]]

expectReturn([[
local x, y = 1, 2
x, y = y, x
return x * 10 + y
]], 21)

expectReturn([[
local x = 1
local before = x
do
    x = 2
end
return before * 10 + x
]], 12)

expectReturn([[
local x, y = 1, 2
x, y = 3
return y
]], nil)

expectReturn([[
local <const> x, y = 1, 2
return y
]], 2, { version = 'Lua 5.5' })

do
    local code = [[
    local value = 2
    return 1, value
    ]]
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code)
    local secondResult = assert(ast.next[returnRead(ast)], 'missing second return expression')
    local value = vm:evaluate('test.lua', secondResult)
    lt.assertEquals(value, 2)
end

-- 表字段与对象身份
local function assertMembers(value, expected, code)
    local members = ls.vm.createUnion()
    members:add(value)
    lt.assertEquals(members.n, expected.n, code)
    for index = 1, expected.n do
        local found = false
        for _, member in members:each() do
            if ls.vm.sameTypeMember(member, expected[index]) then
                found = true
                break
            end
        end
        lt.assertEquals(found, true, code)
    end
end

---@async
local function expectMembers(code, expected)
    local value, complete = evaluateExpandedReturn(code)
    lt.assertEquals(complete, true, code)
    assertMembers(value, expected, code)
end

expectMembers([[
---@type boolean
local flag
local values = { 100, 200 }
if flag then
    values[1] = 300
end
return values[1]
]], table.pack(100, 300))

do
    local code = [[
    ---@type boolean
    local flag
    local values = { 100 }
    while flag do
        local current = values[1]
        values[1] = 300
    end
    ]]
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code)
    local readOffset = assert(code:find('values[1]', 1, true)) - 1
    local read
    for node, kind in ipairs(ast.kind) do
        if kind == 'field' and guide.getRange(ast, node) == readOffset then
            read = node
            break
        end
    end
    assert(read)
    local value, complete = vm:evaluate('test.lua', read)
    lt.assertEquals(complete, true)
    assertMembers(value, table.pack(100, 300), code)
end

expectMembers([[
local values = { 100, 200, label = 'name' }
---@type integer
local key
return values[key]
]], table.pack(100, 200))

expectMembers([[
---@type boolean
local flag
---@type integer
local key
local values = { 100, 200 }
if flag then
    values[1] = 300
end
return values[key]
]], table.pack(100, 200, 300))

expectMembers([[
---@type integer
local key
local values = { 100, 200 }
local alias = values
alias[1] = 300
return values[key]
]], table.pack(200, 300))

expectMembers([[
---@type integer
local key
local values = { 100, 200 }
values[key] = 300
return values[1]
]], table.pack(100, 300))

expectReturn([[
---@type any
local other
local values = { 100 }
other[1] = 300
return values[1]
]], 100)

expectMembers([[
---@type boolean
local flag
local values = { false }
if flag then
    values[1] = nil
end
return values[1]
]], table.pack(false, nil))

expectMembers([[
---@type boolean
local flag
local values = { 100 }
if flag then goto skip end
values[1] = 300
::skip::
return values[1]
]], table.pack(100, 300))

do
    local code = [[
    local values = { 100 }
    ::again::
    local result = values[1]
    values[1] = 300
    goto again
    ]]
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code)
    local readOffset = assert(code:find('values[1]', 1, true)) - 1
    local read
    for node, kind in ipairs(ast.kind) do
        if kind == 'field' and guide.getRange(ast, node) == readOffset then
            read = node
            break
        end
    end
    assert(read)
    local value, complete = vm:evaluate('test.lua', read)
    lt.assertEquals(complete, true)
    assertMembers(value, table.pack(100, 300), code)
end

expectReturn([[
---@type integer
local key
local values = {}
return values[key]
]], nil)

expectMembers([[
---@type string
local key
local values = { first = false, second = 2, [1] = 'number' }
return values[key]
]], table.pack(false, 2))

expectMembers([[
---@type integer
local key
---@type boolean
local flag
local values = { 100, 200 }
if flag then
    values[1] = 300
end
values[1] = 400
return values[key]
]], table.pack(200, 400))

expectMembers([[
---@type boolean
local flag
local values = { 100 }
while flag do
    local result = values[1]
    values[1] = 300
    return result
end
return values[1]
]], table.pack(100))

do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
    local values = { 100 }
    values[1] = 300
    local function f()
        return values[1]
    end
    local function g()
        local own = { 100 }
        own[1] = 300
        return own[1]
    end
    ]])
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' then
            local value, complete = vm:evaluate('test.lua', ast.first[node])
            lt.assertEquals(complete, true)
            lt.assertEquals(value, 300)
        end
    end
end

expectFieldStatuses([[
local values = { [1] = 100, [2] = 200 }
return values[1], values[2], values[3]
]], { { 'found', true, 100 }, { 'found', true, 200 }, { 'missing', true } })

expectFieldStatuses([=[
local values = { name = false, [ [[other]] ] = 2 }
return values['name'], values["other"], values.missing
]=], { { 'found', true, false }, { 'found', true, 2 }, { 'missing', true } })

expectReturnType([[
---@class Record
---@field value number
---@type Record
local record = { value = true }
return record.value
]], 'number')

expectIncomplete [[return setmetatable({}, {})]]

expectReturn([[
---@type fun<T, MT>(object: T, metatable: MT): T & MT['__index']
local function setmetatable(object, metatable) end
local object = { own = true }
local result = setmetatable(object, { __index = { inherited = 8 } })
return result.own
]], true)

expectReturn([[
---@generic T, M
---@param base T
---@param options M
---@return T & M['defaults']
local function extend(base, options) end
local defaults = { port = 10 }
defaults.port = 80
local result = extend({}, { defaults = defaults })
return result.port
]], 80)

expectReturn([[
---@type fun<T, MT>(object: T, metatable: MT): T & MT['__index']
local function setmetatable(object, metatable) end
local object = { own = true }
local result = setmetatable(object, { __index = { inherited = 8 } })
return result.inherited
]], 8)

expectReturn([[
---@type fun<MT>(metatable: MT): MT['__index']
local function getIndex(metatable) end
local result = getIndex({ __index = { inherited = 8 } })
return result.inherited
]], 8)

expectReturn([[
---@type fun<T, MT>(object: T, metatable: MT): T & MT['__index']
local function setmetatable(object, metatable) end
local metatable = {}
metatable.__index = metatable
metatable.inherited = 8
local object = setmetatable({}, metatable)
return object.inherited
]], 8)

expectReturn([[
---@type fun<T, MT>(object: T, metatable: MT): T & MT['__index']
local function setmetatable(object, metatable) end
local metatable = {}
metatable.__index = metatable
metatable.nested = { inherited = 8 }
local object = setmetatable({}, metatable)
return object.nested.inherited
]], 8)

expectReturn([[
local object = { flag = false }
setmetatable(object, { __index = { flag = true, count = 8 } })
return object.flag
]], false)

expectReturnType([[
local object = {}
setmetatable(object, { __index = { count = 8 } })
return object.count
]], 'any')

expectReturn([[
---@param (readonly) t table
local function inspect(t) end
local object = {}
inspect(object)
return object.count
]], nil)

expectReturnType([[
---@type fun(): string
function setmetatable() end
return setmetatable({}, {})
]], 'string')

expectReturnType([[
---@type fun<T>(value: T): T['item']
local function lookup(value) end
local node = {}
node.item = node
return lookup(node)
]], '{ item: table }')

expectReturn([[
---@type fun<T>(value: T): T['item']
local function lookup(value) end
local node = {}
node.item = 8
return lookup(node)
]], 8)

expectReturn([[
---@overload fun<T>(value: T): T['item']
local function lookup(value) end
local node = {}
node.item = 8
return lookup(node)
]], 8)

for _, call in ipairs { "object:accept('text')", "object.accept(object, 'text')" } do
    expectReturn([[
---@class Receiver
local object = {}
---@overload fun<T>(value: T): T
function object:accept(...) end
return ]] .. call, 'text')
end

expectReturn([[
local object = {}
---@type fun<T>(self: table, value: T): T
function object:accept(value)
    return false
end
return object:accept('text')
]], 'text')

expectReturn([[
a.b.c = 1
local t = a.b
return t.c
]], 1)

expectReturn([[
local a = { b = {} }
local t = a.b
t.c = 1
local before = a.b.c
a.b = { c = 2 }
return before * 100 + t.c * 10 + a.b.c
]], 112)

expectReturn([[
local values = { count = 1 }
local alias = values
local before = values.count
alias['count'] = 4
return before * 10 + values.count
]], 14)

expectReturn([[
local values = { count = 1 }
local alias = values
alias['count'] = 4
return values.count
]], 4)

expectReturn([=[
local values = { 2, ['size'] = 4, extra = { 8 }, 16 }
return values.size + values.extra[1] + values[2]
]=], 28)

expectReturnType([[
local values = {}
local alias = values
return alias == values
]], 'boolean')

expectReturnType([[
local values = {}
return values == {}
]], 'boolean')

expectReturn([[return ({ 1 }).missing]], nil)
expectIncomplete [[return { [nil] = 1 }]]

-- 声明索引与读取绑定
do
    local code = [[
    local x, y = f()
    ]]
    local vm = newVM()
    publishCode(vm, 'test.lua', code)

    local visible = vm:getVisibleLocals('test.lua', #code)
    local declarations = assert(vm:getDeclarations('y'))
    lt.assertEquals(declarations['test.lua'][1], assert(visible.y))
end

do
    local code = [[
    local value = 2
    emit(value)
    ]]
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code)

    local declaration = ast.first[ast.root]
    local call = ast.next[declaration]
    local callee = ast.first[call]
    local argument = ast.next[callee]
    local graph = assert(vm:getGraph('test.lua'))
    lt.assertEquals(graph.definitions[argument], ast.first[declaration])
end

do
    local code = [=[
    --[[---@class Ignored]]
    ---@class Project.Model
    local model = 1
    ]=]
    local vm = newVM()
    local ast = publishCode(vm, 'model.lua', code)

    local classes = assert(vm:getClassDeclarations('Project.Model'))
    local model = classes['model.lua'][1]
    lt.assertEquals(ast.kind[model], 'class')
    lt.assertEquals(ast.data[model], 'Project.Model')
    local start, finish = guide.getRange(ast, model)
    lt.assertEquals(finish - start, #'Project.Model')
    lt.assertEquals(vm:getClassDeclarations('Ignored'), nil)
    local declarations = assert(vm:getDeclarations('model'))
    assert(declarations['model.lua'])
end

do
    local vm = newVM()
    local missing, complete = vm:getMainReturn('module.lua')
    lt.assertEquals(missing, nil)
    lt.assertEquals(complete, false)

    publishCode(vm, 'module.lua', [[
    local value = 2
    return value, 3
    ]])
    local value, found = vm:getMainReturn('module.lua')
    lt.assertEquals(value, 2)
    lt.assertEquals(found, true)
end

do
    local vm = newVM()
    local types = publishCode(vm, 'types.lua', [[
    ---@class Project.Record
    ---@alias Project.Id integer
    ---@alias(local) PrivateId integer
    ]])
    publishCode(vm, 'usage.lua', [[
    ---@type Project.Id
    local id = 1
    ]])

    local classes = assert(vm:getClassDeclarations('Project.Record'))
    local aliases = assert(vm:getAliasDeclarations('Project.Id'))
    lt.assertEquals(types.kind[classes['types.lua'][1]], 'class')
    lt.assertEquals(types.kind[aliases['types.lua'][1]], 'cat-alias')
    lt.assertEquals(aliases['usage.lua'], nil)
    lt.assertEquals(vm:getAliasDeclarations('PrivateId'), nil)

    vm:publish('types.lua', nil)
    lt.assertEquals(vm:getClassDeclarations('Project.Record'), nil)
    lt.assertEquals(vm:getAliasDeclarations('Project.Id'), nil)
end

-- 跨文件共享默认环境，不共享局部变量或局部 _ENV。
do
    local vm = newVM()
    local source = publishCode(vm, 'source.lua', [[
    _ENV.answer = 42
    local private = 1
    private = 2
    do
        local _ENV = {}
        hidden = 3
    end
    return _ENV
    ]])
    local reader = publishCode(vm, 'reader.lua', [[
    return answer, _ENV.answer, _ENV, private, hidden
    ]])
    local answer = returnRead(reader)
    local field = assert(reader.next[answer])
    local environment = assert(reader.next[field])
    local private = assert(reader.next[environment])
    local hidden = assert(reader.next[private])
    local assignment = source.first[source.root]
    local target = source.first[assignment]

    lt.assertEquals(vm:getDefinitions('reader.lua', answer), { ['source.lua'] = { target } })
    lt.assertEquals(vm:getDefinitions('reader.lua', field), { ['source.lua'] = { target } })
    lt.assertEquals(vm:evaluate('reader.lua', answer), 42)
    lt.assertEquals(vm:evaluate('reader.lua', field), 42)
    local shared = assert(vm:getMainReturn('source.lua'))
    assert(vm:evaluate('reader.lua', environment) == shared)
    lt.assertEquals(vm:getDefinitions('reader.lua', private), nil)
    lt.assertEquals(vm:getDefinitions('reader.lua', hidden), nil)

    publishCode(vm, 'shadowed.lua', [[
    local _ENV = { answer = 7 }
    return answer
    ]])
    lt.assertEquals(vm:getMainReturn('shadowed.lua'), 7)

    local rebound = publishCode(vm, 'rebound.lua', [[
    _ENV = { answer = 8 }
    return answer, _ENV.answer
    ]])
    local reboundRead = returnRead(rebound)
    lt.assertEquals(vm:evaluate('rebound.lua', reboundRead), 8)
    lt.assertEquals(vm:evaluate('rebound.lua', assert(rebound.next[reboundRead])), 8)
    lt.assertEquals(vm:evaluate('reader.lua', answer), 42)

    publishCode(vm, 'source.lua', [[answer = 43]])
    lt.assertEquals(vm:evaluate('reader.lua', answer), 43)
    vm:publish('source.lua', nil)
    lt.assertEquals(vm:getDefinitions('reader.lua', answer), nil)
    lt.assertEquals(vm:evaluate('reader.lua', answer), ls.vm.typeValue('any'))
    lt.assertEquals(vm:evaluate('reader.lua', field), ls.vm.typeValue('any'))
end

do
    local vm = newVM()
    publishCode(vm, 'basic.lua', [[
    ---@class _G
    _G = _ENV
    ]])
    local source = publishCode(vm, 'source.lua', [[
    local first = _G
    local second = first
    second.answer = 42
    ]])
    local reader = publishCode(vm, 'reader.lua', [[return answer, _G.answer]])
    local bare = returnRead(reader)
    local field = assert(reader.next[bare])
    local first = assert(source.first[source.root])
    local second = assert(source.next[first])
    local write = assert(source.first[assert(source.next[second])])
    local key = assert(source.next[assert(source.first[write])])

    lt.assertEquals(vm:evaluate('reader.lua', bare), 42)
    lt.assertEquals(vm:evaluate('reader.lua', field), 42)
    lt.assertEquals(vm:getDefinitions('reader.lua', bare), { ['source.lua'] = { key } })
    lt.assertEquals(vm:getDefinitions('reader.lua', field), { ['source.lua'] = { key } })

    vm:publish('basic.lua', nil)
    lt.assertEquals(vm:evaluate('reader.lua', bare), ls.vm.typeValue('any'))
    lt.assertEquals(vm:getDefinitions('reader.lua', bare), nil)
end

do
    local vm = newVM()
    publishCode(vm, 'prototype.lua', [[
    ---@class Contributor
    local prototype = {}
    prototype.answer = 42
    ]])
    local reader = publishCode(vm, 'reader.lua', [[
    ---@type Contributor
    local instance = {}
    instance.private = 1
    ---@type Contributor
    local other = {}
    return other.answer, other.private
    ]])
    local public = returnRead(reader)
    local private = assert(reader.next[public])

    lt.assertEquals(vm:evaluate('reader.lua', public), 42)
    lt.assertEquals(vm:getFieldStatus('reader.lua', public), 'found')
    lt.assertEquals(vm:getFieldStatus('reader.lua', private), 'missing')
end

do
    local vm = newVM()
    local snapshot = publishCode(vm, 'cycle.lua', [[
    ---@class Contributor
    local prototype = {}
    ---@type Contributor
    local instance = {}
    prototype.answer = instance.answer
    return instance.answer
    ]])
    local value, complete = vm:evaluate('cycle.lua', returnRead(snapshot))

    lt.assertEquals(value, nil)
    lt.assertEquals(complete, false)
end

do
    local vm = newVM()
    local source = publishCode(vm, 'source.lua', [[global answer = 42]], { version = 'Lua 5.5' })
    local reader = publishCode(vm, 'reader.lua', [[return answer]])
    local declaration = source.first[source.first[source.root]]

    lt.assertEquals(vm:getDefinitions('reader.lua', returnRead(reader)), { ['source.lua'] = { declaration } })
    lt.assertEquals(vm:getMainReturn('reader.lua'), 42)

    publishCode(vm, 'other.lua', [[answer = 7]])
    local value, complete = vm:getMainReturn('reader.lua')
    lt.assertEquals(value, nil)
    lt.assertEquals(complete, false)
end

do
    local vm = newVM()
    local source = publishCode(vm, 'source.lua', [[
    function exported()
    end
    local private
    function private()
    end
    ]])
    local reader = publishCode(vm, 'reader.lua', [[return exported, private]])
    local exported = returnRead(reader)
    local private = assert(reader.next[exported])
    local declaration = source.first[source.first[source.root]]

    lt.assertEquals(vm:getDefinitions('reader.lua', exported), { ['source.lua'] = { declaration } })
    lt.assertEquals(vm:getDefinitions('reader.lua', private), nil)
end

-- 主块返回接口不依赖 require 特判。
do
    local vm = newVM()
    local entry = publishCode(vm, 'entry.lua', [[return require 'model']])
    local result = returnRead(entry)
    publishCode(vm, 'model.lua', [[return 21]])
    lt.assertEquals(vm:getMainReturn('model.lua'), 21)
    publishCode(vm, 'model.lua', [[return 22]])
    lt.assertEquals(vm:getMainReturn('model.lua'), 22)
    local value, complete = vm:evaluate('entry.lua', result)
    lt.assertEquals(complete, false)
    lt.assertEquals(value, nil)
    lt.assertEquals(vm.values['entry.lua'], { [entry.first[result]] = ls.vm.typeValue('any') })
end

expectReturnType([[
---@type fun(): integer
function require(name) end
return require 'model'
]], 'integer')

do
    local first = [[
---@generic T
---@param id T
---@param options table
---@return T
local function first(id, options) return id end
---@type any
local data
local options = { duration = data.duration }
]]
    expectReturn(first .. 'return first(1121, options)', 1121)
    expectReturn(first .. 'return first(1121, (missing()))', 1121)
    expectReturnType(first .. 'return first(data.duration, {})', 'any')
    expectReturn(first .. 'return first(false, options)', false)
    expectIncomplete(first .. 'return first(data.id, options)')
    expectIncomplete(first .. 'return first(1121, missing())')
    expectIncomplete([[
---@generic T
---@param x T
---@return T
local function identity(x) return x end
return identity(Host.value)
]])
    expectReturn([[
---@generic T
---@param a any
---@param b any
---@param id T
---@return T
local function last(a, b, id) end
return last(missing(), Host.value, 1121)
]], 1121)
    expectReturn([[
---@class Unit
local Unit = {}
---@generic T: integer | string | table
---@param id T
---@param options table
---@param source Unit
---@return T
function Unit:add(id, options, source) end
return Unit:add(1121, { duration = Host.data }, Unit)
]], 1121)
    expectReturn([[
---@class Factory
---@overload fun<T>(arg: T, options: table): T
---@type Factory
local factory
return factory(1121, { duration = Host.data })
]], 1121)
    expectIncomplete([[
---@class Factory
---@overload fun<T>(arg: T, options: string): T
---@overload fun<T>(arg: T, options: number): boolean
---@type Factory
local factory
return factory(1121, Host.data)
]])
end

-- 类声明上的 @overload（含父类继承、泛型类与可选调用）
expectReturnType([[
---@class Factory
---@overload fun(arg: string): integer
---@type Factory
local factory
return factory(unknown())
]], 'integer')

expectIncomplete([[
---@class Factory
---@overload fun<T>(arg: T): T
---@type Factory
local factory
return factory(unknown())
]])

expectIncomplete([[
---@class Factory
---@overload fun(arg: string): integer
---@overload fun(arg: number): boolean
---@type Factory
local factory
return factory(unknown())
]])

expectReturnType([[
---@class CallableClass
---@overload fun(x: { id: string }): integer
---@type CallableClass
local callable
return callable { id = 'ok' }
]], 'integer')

expectReturnType([[
---@class CallableBase
---@overload fun(x: string): number
---@class CallableSub : CallableBase
---@overload fun(x: integer): boolean
---@type CallableSub
local sub
return sub('a'), sub(1)
]], 'number')

expectReturnType([[
---@class CallableBase
---@overload fun(x: string): number
---@class CallableSub : CallableBase
---@overload fun(x: integer): boolean
---@type CallableSub
local sub
return sub(1)
]], 'boolean')

expectReturnType([[
---@class CallableBox<T>
---@overload fun(x: T): T
---@type CallableBox<string>
local box
return box('v')
]], 'string')

expectReturnType([[
---@class CallableOptional
---@overload fun(): integer
---@type CallableOptional?
local maybe
return maybe?()
]], 'integer | nil', { nonestandardSymbols = { '?(' } })

expectReturnType([[
---@class CallableTarget
---@overload fun(x: { id: string }): boolean

---@generic T
---@param t `T`
---@return T
local function new(t) end

return new 'CallableTarget' { id = 'ok' }
]], 'boolean')

for _, case in ipairs {
    { [[
---@overload fun(x: number, ...)
local function f(...)
    local a, b = ...
    return a
end
]], 'number' },
    { [[
---@overload fun(x: number, ...)
local function f(...)
    local a, b = ...
    return b
end
]], 'any | nil' },
} do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', case[1])
    local expr
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' then
            expr = assert(ast.first[node])
            break
        end
    end
    assert(expr)
    local value, complete = vm:evaluate('test.lua', expr)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), case[2])
end

do
    local generic = [[
---@generic T: unknown
---@param left T[]
---@param right T[]
---@return T[]
local function join(left, right) end
---@type integer[]
local numbers
]]
    expectReturnType(generic .. 'return join(numbers, {1})[1]', 'integer')
    expectReturnType(generic .. 'return join({1, 2}, numbers)[1]', 'integer')
    expectReturnType(generic .. 'return join({1}, {2})[1]', '1 | 2')
    expectReturnType(generic .. 'return join(numbers, {"a"})[1]', 'unknown')
    expectReturnType(generic:gsub('integer', 'string') .. 'return join(numbers, {"a"})[1]', 'string')
    expectReturnType(generic:gsub('integer', 'boolean') .. 'return join({false}, numbers)[1]', 'boolean')
    expectReturnType(generic:gsub('integer', 'number') .. 'return join({1}, numbers)[1]', 'number')
    expectReturnType(generic:gsub('integer', 'number') .. 'return join(numbers, {1, 0.5})[1]', 'number')
    expectReturnType(generic:gsub('integer', '(string | integer)') .. 'return join({"a"}, numbers)[1]', 'string | integer')
    expectReturnType(generic .. '---@type number[]\nlocal other\nreturn join(other, numbers)[1]', 'number')
end

expectReturnType([[
---@alias All "*"
---@alias Mode All
---@overload fun(mode: "*", options?: integer): integer
---@overload fun(mode: string): string
local function query(...) end
---@type Mode
local mode
return query(mode)
]], 'integer')

expectReturnType([[
---@alias Off false
---@type Off
local off
---@overload fun(enable: false, key?: string): integer
---@overload fun(enable: boolean): string
local function toggle(...) end
return toggle(off)
]], 'integer')

expectReturnType([[
---@alias Mode "first" | "second"
---@type Mode
local mode
---@overload fun(mode: "first", key?: integer): integer
---@overload fun(mode: string): string
local function query(...) end
return query(mode)
]], 'string')

expectReturnType([[
---@alias One "n"
---@type One
local mode
---@overload fun(mode: "n"): integer
---@overload fun(mode: "n" | "a"): string
local function selectMode(...) end
return selectMode(mode)
]], 'integer')
