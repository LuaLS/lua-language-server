---@diagnostic disable: await-in-sync

TEST_FRAME([[
---@class Base<E: Base<E>>
local Base = {}
---@return string
function Base:name() end
---@class Child: Base<Child>
local Child = {}
---@type Child
local <?child?>
local <?name?> = child:name()
]], function (marks, uri)
    local child = assert(ls.feature.hover(uri, marks['?'][1][1]))
    lt.assertEquals(child.items[1].label, 'local child: Child')
    local name = assert(ls.feature.hover(uri, marks['?'][2][1]))
    lt.assertEquals(name.items[1].label, 'local name: string')
end)

TEST_HOVER([[
---@class Base<T>
local Base = {}
---@class Child: Base<string, integer>
local Child = {}
---@type Child
local <?child?>
]], 'local child: Child')

TEST_FRAME([=[
---@class Logger
---@field levels string[]
---@field tag string
---@field private secret boolean
---@alias Log fun(self: Logger, msg: string)
--[[@@@ alias(transparent) LoggerOf<K>
    local fields = { [K:literal()] = lua.type('Log'), tag = lua.type('integer'), secret = lua.type('boolean') }
    return lua.table(fields):fallback(lua.type('Logger'))
]]
---@type LoggerOf<'info'>
local <?a?>
---@type LoggerOf<'warn'>
local <?b?>
---@type Logger
local <?base?>
]=], function (marks, uri)
    ---@async
    local function labels(index)
        local items = assert(ls.feature.hover(uri, marks['?'][index][1])).items
        return { items[1].label, items[2].label }
    end
    lt.assertEquals(labels(1), { 'local a: Logger', '(class) Logger {\n    info: Log,\n    levels: string[],\n    tag: integer,\n}' })
    lt.assertEquals(labels(2), { 'local b: Logger', '(class) Logger {\n    levels: string[],\n    tag: integer,\n    warn: Log,\n}' })
    lt.assertEquals(labels(3), { 'local base: Logger', '(class) Logger {\n    levels: string[],\n    tag: string,\n}' })
end)

TEST_FRAME([[
--!include print
--!include setmetatable
print('value')
]], function (_, _, scope)
    local declarations = scope.vm:getDeclarations('global:print')
    assert(declarations)
    local locations = declarations[scope.uri / '__test_include.lua']
    lt.assertEquals(#locations, 1)
    local otherDeclarations = assert(scope.vm:getDeclarations('global:setmetatable'))
    lt.assertEquals(#otherDeclarations[scope.uri / '__test_include.lua'], 1)
end)

TEST_HOVER([[
local map
local function reset() map = nil end
local function build(list)
    if map then return end
    map = {}
    for i, k in ipairs(list()) do
        map[k] = i
    end
    consume(<?map?>)
end
]], 'local map: table')

TEST_FRAME([[
local decode
register(function () return <?decode?>(1) end)
---@param code integer
---@return string
function decode(code) end
]], function (marks, uri)
    local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
    assert(hover.value:find('code: integer', 1, true), hover.value)
    assert(hover.value:find('string', 1, true), hover.value)
    assert(not hover.value:find('nil', 1, true), hover.value)
end)

TEST_FRAME([[
local function outer()
    return <?function?>(arg)
        <?if?> <?arg?> <?then?> return arg <?end?>
    <?end?>
end
]], function (marks, uri)
    local positions = marks['?']
    for i, mark in ipairs(positions) do
        local result = ls.feature.hover(uri, mark[1])
        if i == 1 or i == 3 then
            assert(result and result.value:find('arg', 1, true))
        else
            lt.assertEquals(result, nil, i)
        end
    end
end)

TEST_FRAME('', function (_, _, scope)
    lt.assertEquals(scope.vm:getDeclarations('global:print'), nil)
    lt.assertEquals(scope.vm:getDeclarations('global:setmetatable'), nil)
end)

do
    local result, message = TEST_FRAME('--!include missing_include', function () end)
    lt.assertEquals(result, nil)
    lt.assertEquals(message, 'Include file not found: missing_include')
    local success, hoverMessage = TEST_HOVER('--!include missing_include', '')
    lt.assertEquals(success, false)
    lt.assertEquals(hoverMessage, message)
    lt.assertEquals(table.remove(test.failures), message)
    lt.assertEquals(table.remove(test.failures), message)
end

do
    local ok, message = pcall(TEST_FRAME, '--!include print', function ()
        error('include cleanup test')
    end)
    lt.assertEquals(ok, false)
    assert(message:find('include cleanup test', 1, true))
end

TEST_FRAME('', function (_, _, scope)
    lt.assertEquals(scope.vm:getDeclarations('global:print'), nil)
    lt.assertEquals(ls.file.get(scope.uri / '__test_include.lua'), nil)
end)

TEST_FRAME([[
---@alias Option 'collect' | 'stop'
---@param option Option
local function choose(option) end
choose('collect<??>')
]], function (catched, uri, scope)
    local ast = assert(scope.vm:getCurrentSnapshot(uri))
    local declaration
    for node, kind in ipairs(ast.kind) do
        local name = kind == 'cat-alias' and ast.first[node]
        if name and ast.kind[name] == 'cat-entry-name' and ast.data[name] == 'Option' then
            declaration = node
            break
        end
    end
    assert(declaration)
    ls.feature.helper.customAlias(ast, declaration):onHover(function (context)
        return { label = 'Option', description = 'Option: ' .. context.text }
    end)
    local removeFirst = ls.feature.provider.hover(function (_, action)
        action.push { label = 'first' }
    end, 1)
    local removeLast = ls.feature.provider.hover(function (_, action)
        action.push { label = 'last' }
    end)
    local hover = ls.feature.hover(uri, catched['?'][1][1])
    removeLast()
    removeFirst()
    assert(hover)
    lt.assertEquals(hover.items, {
        { label = 'first' },
        { label = '7 个字节' },
        { label = 'Option', description = 'Option: collect' },
        { label = 'last' },
    })
    local description = assert(hover.value:find('Option: collect', 1, true))
    assert(assert(hover.value:find('7 个字节', 1, true)) < description)
    assert(description < assert(hover.value:find('last', description, true)))
end)

TEST_FRAME('', function (_, _, scope)
    scope:buildRoots({})
    local uri = scope.roots[2].uri / 'basic.lua'
    local basic <close> = test.openBuiltin(scope, uri)
    local text = assert(scope:getDocument(uri)).text
    local pos = assert(text:find('function print(', 1, true)) + #'function '
    lt.assertEquals(scope.config:get(scope.uri, 'Lua.hover.enable'), false)
    lt.assertEquals(ls.feature.hover(uri, pos), nil)
end, { ['Lua.hover.enable'] = false })

TEST_FRAME('', function (_, _, scope)
    scope:buildRoots({})
    local workspace, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local packageUri = meta.uri / 'package.lua'
    local moduleUri = workspace.uri / 'test.lua'
    local packageFile <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    local moduleFile <close> = ls.file.setServerText(moduleUri, 'return 1')
    workspace.uriSet[moduleUri] = true
    assert(scope:awaitSnapshot(packageUri))
    assert(scope:awaitSnapshot(moduleUri))

    local results = {}
    for index, script in ipairs {
        [[
require = function () end
local x = require 'te<??>st'
]],
        [[
local originRequire = require
require = function (n)
    local v, p = originRequire(n)
    if p and p:find 'test/' then
        package.loaded[n] = nil
    end
    return v, p
end
require 'te<??>st'
require = originRequire
]],
        [[
local require = function () end
require 'te<??>st'
]],
    } do
        local uri = workspace.uri / ('hover-require-{}.lua' % { index })
        local text, marks = test.catch(script, '!?')
        local file <close> = ls.file.setServerText(uri, text)
        workspace.uriSet[uri] = true
        assert(scope:awaitSnapshot(uri))
        results[index] = assert(ls.feature.hover(uri, marks['?'][1][1])).items
        scope.vm:publish(uri, nil)
    end
    scope.vm:publish(packageUri, nil)
    scope.vm:publish(moduleUri, nil)
    scope.vm:flushPublications()
    scope.roots = {}

    local literal = { label = '4 个字节' }
    local expected = {
        literal,
        { label = '模块', description = '* [test.lua]({}) （搜索路径：`?.lua`）' % { moduleUri } },
    }
    lt.assertEquals(results, { expected, expected, { literal } })
end, {
    ['Lua.runtime.path'] = { '?.lua' },
    ['Lua.runtime.pathStrict'] = true,
})

TEST_FRAME([=[
--[[@@@ alias Option string
@hover
return { label = 'Option', description = lua.text }
]]
--[[@@@ alias Count integer
@hover
return { label = 'Count', description = lua.text }
]]
local <?untyped?> = 'hello<??>'
---@type string, Option
local plain, <?option?> = 'plain<??>', 'collect<??>'
---@type Count
local count = 4<?2?>
---@type Count
local floating = 4.<?2?>
---@type Count
local hex = 0x<?2a?>
option = 'stop<??>'
---@type Option
local assigned
assigned = 'later<??>'
---@type Option, Option
local first, second
first, second = 'first', 'two<??>'
local holder = {}
holder.field = 'outside<??>'
]=], function (catched, uri)
    local positions = catched['?']
    lt.assertEquals(#(ls.feature.hover(uri, positions[1][1])?.items or {}), 1)
    lt.assertEquals(ls.feature.hover(uri, positions[2][1])?.items, { { label = '5 个字节' } })
    local variableHover = ls.feature.hover(uri, positions[3][1])
    assert(variableHover)
    lt.assertEquals(variableHover.items, {
        { label = 'local option: Option' },
        { label = 'Option', description = 'option' },
    })
    lt.assertEquals(ls.feature.hover(uri, positions[4][1])?.items, { { label = '5 个字节' } })
    lt.assertEquals(ls.feature.hover(uri, positions[5][1])?.items, {
        { label = '7 个字节' },
        { label = 'Option', description = 'collect' },
    })
    lt.assertEquals(ls.feature.hover(uri, positions[6][1])?.items, {
        { label = 'Count', description = '42' },
    })
    lt.assertEquals(ls.feature.hover(uri, positions[7][1])?.items, {
        { label = 'Count', description = '4.2' },
    })
    lt.assertEquals(ls.feature.hover(uri, positions[8][1])?.items, {
        { label = '42' },
        { label = 'Count', description = '42' },
    })
    lt.assertEquals(ls.feature.hover(uri, positions[9][1])?.items, {
        { label = '4 个字节' },
        { label = 'Option', description = 'stop' },
    })
    lt.assertEquals(ls.feature.hover(uri, positions[10][1])?.items, {
        { label = '5 个字节' },
        { label = 'Option', description = 'later' },
    })
    lt.assertEquals(ls.feature.hover(uri, positions[11][1])?.items, {
        { label = '3 个字节' },
        { label = 'Option', description = 'two' },
    })
    lt.assertEquals(ls.feature.hover(uri, positions[12][1])?.items, { { label = '7 个字节' } })
end)

TEST_FRAME('', function (_, uri, scope)
    local types = scope.uri / 'cross-class-types.lua'
    local usage = scope.uri / 'cross-class-usage.lua'
    local typesFile <close> = ls.file.setServerText(types, [[
---@class M
---@field xxx integer
M = {}
]])
    local usageText, usageMarks = test.catch([[
M.<?xxx?> = 1
]], '!?')
    local usageFile <close> = ls.file.setServerText(usage, usageText)
    assert(scope:awaitSnapshot(types))
    assert(scope:awaitSnapshot(usage))
    local hover = ls.feature.hover(usage, usageMarks['?'][1][1])
    lt.assertEquals(hover?.items?[1]?.label, '(field) M.xxx: 1')
end)

TEST_FRAME([[
---@class PublicStore
local M = { count = 1 }
function M.get() end
<?Public?> = M
]], function (catched, uri, scope)
    local hover = assert(ls.feature.hover(uri, catched['?'][1][1]))
    lt.assertEquals(hover.items[1].label, 'global Public: PublicStore')
end)

TEST_FRAME([[
return <?Public?>.<?get?>()
]], function (catched, uri, scope)
    local source = scope.uri / 'public-store.lua'
    local file <close> = ls.file.setServerText(source, [[
---@class PublicStore
local M = { count = 1 }
function M.get() end
Public = M
]])
    assert(scope:awaitSnapshot(source))
    local hover = assert(ls.feature.hover(uri, catched['?'][1][1]))
    lt.assertEquals(hover.items[1].label, 'global Public: PublicStore')
    local names = {}
    for _, item in ipairs(ls.feature.completion(uri, catched['?'][2][1])) do
        names[item.label] = true
    end
    lt.assertEquals(names, { ['get()'] = true, count = true })
    scope.vm:publish(source, nil)
end)

TEST_FRAME([[
return <?engine?>, engine.<?version?>
]], function (catched, uri, scope)
    local first = scope.uri / 'engine-main.lua'
    local second = scope.uri / 'engine-test.lua'
    local a <close> = ls.file.setServerText(first, '---@class Engine\nengine = {}\nengine.version = 42')
    local b <close> = ls.file.setServerText(second, '---@class Engine\nengine = {}')
    assert(scope:awaitSnapshot(first))
    assert(scope:awaitSnapshot(second))
    local hover = assert(ls.feature.hover(uri, catched['?'][1][1]))
    lt.assertEquals(hover.items[1].label, 'global engine: Engine')
    local field = assert(ls.feature.hover(uri, catched['?'][2][1]))
    lt.assertEquals(field.items[1].label, 'global engine.version: 42')
    local names = {}
    for _, item in ipairs(ls.feature.completion(uri, catched['?'][2][1])) do
        names[item.label] = true
    end
    assert(names.version)
    b:setServerText('engine = {}')
    assert(scope:awaitSnapshot(second))
    local mixed = assert(ls.feature.hover(uri, catched['?'][1][1]))
    lt.assertEquals(mixed.items[1].label, 'global engine: Engine')
    lt.assertEquals(#ls.feature.definition(uri, catched['?'][1][1]), 2)
    scope.vm:publish(first, nil)
    scope.vm:publish(second, nil)
end)

TEST_FRAME([[
---@class CrossFilePrototype
local M = ...
---@class(local) FileLocalPrototype
local N = ...
return M.<?xxx?>, N.<?xxx?>
]], function (catched, uri, scope)
    local other = scope.uri / 'cross-file-prototype.lua'
    local file <close> = ls.file.setServerText(other, [[
---@class CrossFilePrototype
local M
M.xxx = 1
---@class(local) FileLocalPrototype
local N
N.xxx = 1
]])
    assert(scope:awaitSnapshot(other))
    local hover = assert(ls.feature.hover(uri, catched['?'][1][1]))
    lt.assertEquals(hover.items[1]?.label, '(field) M.xxx: 1')
    local localHover = assert(ls.feature.hover(uri, catched['?'][2][1]))
    lt.assertEquals(localHover.items[1]?.label, '(field) N.xxx: any')
end)

TEST_HOVER([[
---@class TreeNode
---@field private getters table<string, fun(self: TreeNode): string>
local Node = Define('TreeNode')
Node.<?getters?>.name = function (self) return 'name' end
]], '(field) Node.getters: { [string]: function }')

TEST_HOVER([[
---@class TreeNode
---@field private getters table
local Node = Define('TreeNode')
Node = { getters = 42 }
return Node.<?getters?>
]], '(field) Node.getters: 42')

TEST_HOVER([[
local M = {}
---@generic T
---@param input T
---@return T
function M.start(input) return input end
local old = M.start
---@type $old
function M.start(...) return old(...) end
return M.<?start?>('hello')
]], {
    '(field) M.start: function',
    "function M.start(input: 'hello')\n  -> 'hello'",
})

TEST_HOVER([[
---@generic T
---@param x T
---@return T
local function identity(x) end
return (<?identity?>)('hello')
]], {
    'local identity: function',
    "function identity(x: 'hello')\n  -> 'hello'",
})

TEST_FRAME('return <?BoundGeneric?>', function (catched, uri, scope)
    local other = scope.uri / 'generic-signature.lua'
    local file <close> = ls.file.setServerText(other, [[
---@generic T: number, U
---@param a T
---@param b U
---@return U
function BoundGeneric(a, b) end
]])
    assert(scope:awaitSnapshot(other))
    local hover = assert(ls.feature.hover(uri, catched['?'][1][1]))
    lt.assertEquals(hover.items[2]?.label, 'function BoundGeneric<T: number, U>(a: T, b: U)\n  -> U')
end)

TEST_FRAME([[
---@param (mutable) t table
---@param (mutable) ... table
local function change(t, ...) end
return <?change?>
]], function (marks, uri)
    local offset = marks['?'][1][1]
    local hover = assert(ls.feature.hover(uri, offset))
    lt.assertEquals(hover.items[2].label, 'function change(t: table, ...: table)')
    local expanded = assert(ls.feature.helper.hoverAtLevel(uri, offset, 2))
    lt.assertEquals(expanded.items[2].label, 'function change((mutable) t: table, (mutable) ...: table)')
end)

TEST_FRAME([[
--!include print
<?print?>('value')
]], function (marks, uri)
    local offset = marks['?'][1][1]
    local hover = assert(ls.feature.hover(uri, offset))
    lt.assertEquals(hover.items[1].label, 'global print: function')
    lt.assertEquals(hover.items[2].label, 'function print(...: any)')
    local expanded = assert(ls.feature.helper.hoverAtLevel(uri, offset, 2))
    lt.assertEquals(expanded.items[2].label, 'function print((readonly) ...: any)')
end)

TEST_FRAME('', function (_, _, scope)
    lt.assertEquals(scope.vm:getDeclarations('global:print'), nil)
end)

TEST_HOVER([[
global answer
answer = 42
print(<?answer?>)
]], 'global answer: 42')

TEST_HOVER([[
local mt = {}
mt.__index = mt
mt.xxx = 1
MT = mt
return <?MT?>
]], [[
global MT: {
    xxx: 1,
    __index: { ... },
}]])

TEST_HOVER([[
local mt = {}
MT = mt
if flag then
    mt.x = 1
end
return <?MT?>
]], 'global MT: { x?: 1 }')

TEST_HOVER([[
local function build(key)
    local t = { name = 'old', dead = true }
    t[key] = 1
    t.name = 'new'
    t.dead = nil
    t.ok = false
    function t:run() end
    consume(<?t?>)
    t.later = true
end
]], [[
local t: {
    name: 'new',
    ok: false,
    run: function,
}]])

TEST_HOVER([[
local function build(key)
    local t = {}
    t[key] = 1
    return <?t?>
end
]], 'local t: table')

TEST_HOVER([[
local function fill(key)
    local t = {}
    t[key] = true
    return t
end
local <?data?> = fill(key)
data.later = 1
]], 'local data: table')

TEST_FRAME([[
local function fill()
    local <?t?> = {}
    t.x = 1
    return t
end
local <?data?> = fill()
data.x = 2
return <?data?>
]], function (marks, uri)
    ---@async
    local function label(index)
        return assert(ls.feature.hover(uri, marks['?'][index][1])).items[1].label
    end
    lt.assertEquals(label(2), 'local data: { x: 1 }')
    lt.assertEquals(label(3), 'local data: { x: 2 }')
    lt.assertEquals(label(1), 'local t: {}')
    lt.assertEquals(label(2), 'local data: { x: 1 }')
end)

TEST_HOVER([[
local function build(depth, width)
    if depth == 0 then return 1 end
    local t = {}
    for i = 1, width do
        t[i] = build(depth - 1, width)
    end
    return t
end
local data = build(5, 8)
return <?data?>
]], 'local data: table')

TEST_HOVER([[
local function create(key)
    local t = { removed = 1 }
    t[key] = 1
    t.name = 'inside'
    t.keep = false
    return t
end
local data = create(key)
data.name = 'outside'
data.removed = nil
return <?data?>
]], [[
local data: {
    keep: false,
    name: 'outside',
}]])

TEST_HOVER([[
local function create(flag)
    local t = {}
    t.a = 1
    if flag then return t end
    t.b = 2
    return t
end
local data = create(flag)
return <?data?>
]], [[
local data: {
    a: 1,
    b?: 2,
}]])

TEST_HOVER([[
local function create(flag)
    local t = {}
    if flag then return t end
    t.b = 2
    return t
end
local data = create(flag)
return <?data?>
]], 'local data: { b?: 2 }')

TEST_HOVER([[
local function build(depth)
    if depth == 0 then return 1 end
    local t = {}
    t[1] = build(depth - 1)
    return t
end
local data = build(5)
return <?data?>
]], 'local data: { [1]: 1 | table }')

TEST_HOVER([[
local function empty()
    local t = {}
    return t
end
local data = empty()
return <?data?>
]], 'local data: {}')

TEST_HOVER([[
local function find(k)
    if k == 0 then return nil end
    if k == 1 then return {} end
    if k == 2 then return {} end
    if k == 3 then return {} end
    return {}
end
local root = { info = find(key) }
return root.<?info?>
]], '(field) root.info: nil | {}')

TEST_HOVER([[
local t = { id = 1, data = missing() }
t.new = false
return <?t?>
]], [[
local t: {
    data: any,
    id: 1,
    new: false,
}]])

TEST_HOVER([[
local t = { id = 1 }
t = missing()
return <?t?>
]], 'local t: any')

TEST_HOVER([[
local t = { nested = { [missing()] = 1 } }
return <?t?>
]], 'local t: { nested: table }')

TEST_HOVER([[
local function build(key)
    local t = { id = 1, child = {} }
    t.child[key] = true
    t.self = t
    return <?t?>
end
]], [[
local t: {
    child: table,
    id: 1,
    self: { ... },
}]])

TEST_HOVER([[
local t = { child = { id = 1 } }
t.child.id = nil
t.child.name = 'now'
if flag then t.child.enabled = false end
return t.<?child?>
]], [[
(field) t.child: {
    enabled?: false,
    name: 'now',
}]])

TEST_HOVER([[
local t = { [1000000] = 2, ok = false }
return <?t?>
]], [[
local t: {
    [1000000]: 2,
    ok: false,
}]])

TEST_FRAME([[
local t = {}
consume(<?t?>)
if flag then t.x = 1 end
return <?t?>
]], function (marks, uri, scope)
    local first, last = marks['?'][1][1], marks['?'][2][1]
    local vm = scope.vm
    local ast = assert(vm.files[uri])
    local document = assert(scope:getDocument(uri))
    local read = assert(document:findSnapshotNode(last, 'read'))
    local value, complete = vm:evaluate(uri, read)
    assert(complete and type(value) == 'table')
    ---@async
    local function verify()
        local _, ready = vm:withEvaluation(ls.vm.evaluateTableValue, uri, ast, value, nil, nil, read)
        lt.assertEquals(ready, false)
        lt.assertEquals(next(assert(value)), nil)
    end
    verify()
    lt.assertEquals(ls.feature.hover(uri, last)?.items[1].label, 'local t: { x?: 1 }')
    lt.assertEquals(ls.feature.hover(uri, first)?.items[1].label, 'local t: {}')
    verify()
end)

TEST_HOVER([[
---@type string | integer
local value
print(<?value?>)
]], 'local value: string | integer')

TEST_HOVER([[
local source = 1
local value = source
print(<?value?>)
]], 'local value: 1')

TEST_HOVER([[
--!include tablepack
local <?n?>
table.pack(n)
]], { 'local n: nil' })

TEST_HOVER([[
--!include tablepack

local <?t?> = table.pack(1, 2, 3)
]], [[
local t: {
    [1]: 1,
    [2]: 2,
    [3]: 3,
    n: integer,
}]])

TEST_HOVER([[
---@generic T: any[]
---@param ...T any
---@return T & { n: integer }
local function pack(...) end
local <?t?> = pack(1, 'a')
]], [[
local t: {
    [1]: 1,
    [2]: 'a',
    n: integer,
}]])

TEST_HOVER([[
---@generic T: any[]
---@param ...T any
---@return T & { n: integer }
local function <?pack?>(...) end
]], {
    'local pack: function',
    'function pack<T:any[]>(...T: any)\n  -> { n: integer } & T',
})

TEST_HOVER([[
---@param ...T any
---@return T & { n: integer }
local function <?pack?>(...) end
]], {
    'local pack: function',
    'function pack(...T: any)\n  -> { n: integer } & T',
})

TEST_HOVER([[
---@param ...T any
---@return T & { n: integer }
local function pack(...) end
local <?t?> = pack(1, 'a')
]], [[
local t: {
    [1]: 1,
    [2]: 'a',
    n: integer,
}]])

TEST_HOVER([[
---@type [number, string]
local <?t?>
]], 'local t: [number, string]')

TEST_HOVER([[
---@class Left
---@class Right
---@type Left & Right
local <?t?>
]], 'local t: Left & Right')

TEST_FRAME([[
--!include tablepack
--!include tableunpack

local t = table.pack(1, 2, 3)
local x, y, z = table.unpack(t)
return <?x?>, <?y?>, <?z?>
]], function (catched, uri)
    for index, expected in ipairs { 'local x: 1', 'local y: 2', 'local z: 3' } do
        local hover = ls.feature.hover(uri, catched['?'][index][1])
        lt.assertEquals(hover?.items?[1]?.label, expected)
    end
end)

TEST_HOVER([[
--!include tablepack
--!include tableunpack

local x, y, z = table.unpack { 1, 2, 3 }
return <?x?>
]], 'local x: 1')

TEST_HOVER([[
--!include tablepack
--!include tableunpack

local x, y, z = table.unpack({ 1, 2, 3 })
return <?y?>
]], 'local y: 2')

TEST_HOVER([[
local <?x?>--测试
]], { 'local x: nil' })

TEST_HOVER([[
local f
<?f?>()
]], { 'local f: nil' })

TEST_HOVER([[
--!include print
local x
x = 1
x = 1.0
print(<?x?>)
]], { 'local x: 1.0' })

TEST_HOVER([[
function literal(value)
    return 'a'
end
local <?result?> = literal(1)
]], { 'local result: \'a\'' })

TEST_HOVER([[
local <?items?> = {
    'aaa',
    'bbb',
    'ccc',
}
]], [[
local items: {
    [1]: 'aaa',
    [2]: 'bbb',
    [3]: 'ccc',
}]])

TEST_HOVER([[
local items = { 'aaa', 'bbb' }
return <?items?>
]], [[
local items: {
    [1]: 'aaa',
    [2]: 'bbb',
}]])

TEST_HOVER([[
--!include setmetatable
local mt = {}
mt.a = 1
mt.b = 2
mt.c = 3
local <?obj?> = setmetatable({}, { __index = mt })
]], [[
local obj: {
    a: 1,
    b: 2,
    c: 3,
}]])

TEST_HOVER([[
--!include setmetatable
local mt = {}
mt.__index = mt
mt.__name = 'obj'

function mt:remove()
end

local <?self?> = setmetatable({
    id = 1,
}, mt)
]], [[
local self: {
    id: 1,
    remove: function,
    __index: { ... },
    __name: 'obj',
}]])

TEST_HOVER([[
--!include setmetatable
local shared = { x = 1 }
local distinct = { x = 1 }
local mt = { a = shared, b = shared, c = distinct }
local <?obj?> = setmetatable({}, { __index = mt })
]], [[
local obj: {
    a: { x: 1 },
    b: { ... },
    c: { x: 1 },
}]])

TEST_HOVER([[
---@type {}
local <?value?>
]], 'local value: {}')

TEST_HOVER([[
---@type { name: string }
local <?value?>
]], 'local value: { name: string }')

TEST_HOVER([[
---@type { [number]: string, flag?: boolean }
local <?value?>
]], 'local value: {\n    [number]: string,\n    flag?: boolean,\n}')

TEST_HOVER([[
---@type { [number]: string, [boolean]: integer }
local <?value?>
]], 'local value: {\n    [number]: string,\n    [boolean]: integer,\n}')

-- 声明位置
TEST_HOVER([[
local <?x?> = 1
]], 'local x: 1')

TEST_HOVER([[
<?x?> = 1
]], 'global x: 1')

TEST_HOVER([[
local function <?x?>(a, b)
end
]], {
    'local x: function',
    'function x(a: any, b: any)',
})

TEST_HOVER([[
local <?function?> x(a, b)
end
]], 'function x(a: any, b: any)')

TEST_HOVER([[
local function x(a, b)
end
<?x?>(1, 2)
]], {
    'local x: function',
    'function x(a: integer, b: integer)',
})

TEST_HOVER([[
local function <?get?>(data) return data.id end
local a = get { id = 1 }
local b = get { id = 'text' }
]], {
    'local get: function',
    'function get<T>(data: { id: T })\n  -> T',
})

TEST_HOVER([[
local function <?get?>(data) return data.id end
local a = get { id = 1 }
]], {
    'local get: function',
    'function get(data: { id: 1 })\n  -> 1',
})

TEST_HOVER([[
local function <?identity?>(x)
    print(x.id)
    return x
end
identity { id = 1 }
]], {
    'local identity: function',
    'function identity(x: { id: 1 })\n  -> { id: 1 }',
})

TEST_HOVER([[
local function wrap()
    return unresolved()
end

<?wrap?>()
]], {
    'local wrap: function',
    'function wrap()\n  -> unknown?',
})

TEST_HOVER([[
function <?x?>(a, b)
end
]], {
    'global x: function',
    'function x(a: any, b: any)',
})

TEST_HOVER([[
function M.<?x?>(a, b)
end
]], {
    'global M.x: function',
    'function M.x(a: any, b: any)',
})

TEST_HOVER([[
function M:<?x?>(a, b)
end
]], {
    'global M.x: function',
    'function M:x(a: any, b: any)',
})

-- 字段读取
TEST_HOVER([[
GlobalConfig.section.value = 1
print(<?GlobalConfig?>.section)
]], 'global GlobalConfig: { section: { value: 1 } }')

TEST_HOVER([[
local t = {}
t.<?x?> = 1
]], '(field) t.x: 1')

TEST_HOVER([[
t = {}
t.<?x?> = 1
]], 'global t.x: 1')

TEST_HOVER([[
GlobalConfig.section.value = 1
print(<?GlobalConfig?>)
]], 'global GlobalConfig: { section: { value: 1 } }')

TEST_HOVER([[
GlobalConfig.section.value = 1
print(GlobalConfig.<?section?>)
]], 'global GlobalConfig.section: { value: 1 }')

TEST_HOVER([[
<?a?>.b = 10 * 60
]], 'global a: { b: 600 }')

TEST_HOVER([[
a.<?b?>.c = 1 * 1
]], 'global a.b: { c: 1 }')

TEST_HOVER([[
M = {}
function M.<?run?>() end
]], {
    'global M.run: function',
    'function M.run()',
})

TEST_HOVER([[
M = {}
function M.run() end
print(M.<?run?>())
]], {
    'global M.run: function',
    'function M.run()',
})

TEST_HOVER([[
M = { nested = {} }
function M.nested.<?run?>() end
]], {
    'global M.nested.run: function',
    'function M.nested.run()',
})

TEST_HOVER([[
t = {
    <?x?> = 1,
}
]], '(field) x: 1')

TEST_HOVER([[
---@type any
local x

print(x.<?y?>)
]], '(field) x.y: any')

TEST_HOVER([[
local mt = {}

function mt:add(a, b)
end

local function init()
    return mt
end

local t = init()
t:<?add?>()
]], {
    '(method) t.add: function',
    'function mt:add(a: any, b: any)',
})

-- 形参
TEST_HOVER([[
local function f(<?a?>, b)
end
]], '(parameter) a: any')

-- vararg 形参与 `...` 解构
TEST_HOVER([[
---@param ... boolean
local function f(<?...?>)
end
]], '(parameter) ...: boolean')

TEST_HOVER([[
---@param ... boolean
local function f(...)
    local <?a?> = ...
end
]], 'local a: boolean')

TEST_HOVER([[
---@param ... boolean
local function f(...)
    local value = <?...?>
end
]], '...: boolean')

TEST_HOVER([[
---@param ... boolean
---@return number ...
local function <?f?>(...) end
]], {
    'local f: function',
    'function f(...: boolean)\n  -> ...: number',
})

TEST_HOVER([[
---@return string, integer ...
local function <?f?>() end
]], {
    'local f: function',
    'function f()\n  -> string\n  2. ...: integer',
})

TEST_FRAME([[
---@type fun(): ...[1, 2]
local f
<?f?>(<??>)
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, marks['?'][2][1]))
    for _, label in ipairs { hover.value, help.signatures[1].label } do
        assert(label:find('  -> 1\n  2. 2', 1, true), label)
    end
end)

TEST_HOVER([[
---@return ...[1, 2]
local function <?f?>() end
]], {
    'local f: function',
    'function f()\n  -> 1\n  2. 2',
})

TEST_HOVER([[
---@alias Captures [string, integer, string] | [nil]
---@type fun(): ...Captures
local <?f?>
]], {
    'local f: function',
    'function ()\n  -> ...[string, integer, string] | nil',
})

TEST_FRAME([[
---@type fun(): (boolean, ...([1, 2] | [nil]), string)
local f
<?f?>(<??>)
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, marks['?'][2][1]))
    for _, label in ipairs { hover.value, help.signatures[1].label } do
        assert(label:find('  -> boolean\n  2. ...[1, 2] | nil\n  4. string', 1, true), label)
    end
end)

TEST_HOVER([[
---@return ...([1, 2, 3, 4] | [nil])
local function <?f?>() end
]], {
    'local f: function',
    'function f()\n  -> ...[1, 2, 3, 4] | nil',
})

for _, group in ipairs {
    '...[number, number] | nil',
    '...[true, table] | ...[false, string]',
    '...[true, integer] | false | nil',
    'nil | ...[number, number]',
} do
    TEST_FRAME([[
---@return {}
local function <?lookup?>() end
lookup(<??>)
]] % { group }, function (marks, uri, scope)
        local doc = assert(scope:getDocument(uri))
        local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
        local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, marks['?'][2][1]))
        for _, label in ipairs { hover.value, help.signatures[1].label } do
            assert(label:find('  -> ' .. group, 1, true), label)
        end
    end)
end

TEST_HOVER([[
---@return ...([true, integer] | [false, string])
local function <?f?>() end
]], {
    'local f: function',
    'function f()\n  -> ...[true, integer] | ...[false, string]',
})

TEST_HOVER([=[
---@return ...([ [integer, string] ] | [false] | [nil])
local function <?f?>() end
]=], {
    'local f: function',
    'function f()\n  -> [integer, string] | false | nil',
})

TEST_FRAME([[
---@param value (integer | string)?~
local function <?f?>(value) end
]], function (marks, uri)
    local offset = marks['?'][1][1]
    local compact, level = ls.feature.helper.hoverAtLevel(uri, offset, 1)
    assert(compact and compact.value:find('value: (integer | ...(+1))?~', 1, true), compact?.value)
    local full = assert(ls.feature.helper.hoverAtLevel(uri, offset, level))
    assert(full.value:find('value: (integer | string)?~', 1, true), full.value)
end, { ['Lua.hover.maxTypes'] = 1 })

TEST_FRAME([[
---@return ...([1, 2] | [3, 4] | [nil])
local function <?f?>() end
]], function (marks, uri)
    local offset = marks['?'][1][1]
    local compact, level = ls.feature.helper.hoverAtLevel(uri, offset, 1)
    assert(compact and compact.value:find('...[1, 2] | nil | ...(+1)', 1, true), compact?.value)
    local full = assert(ls.feature.helper.hoverAtLevel(uri, offset, level))
    assert(full.value:find('...[1, 2] | ...[3, 4] | nil', 1, true), full.value)
end, { ['Lua.hover.maxTypes'] = 1 })

TEST_HOVER([[
---@return boolean, ...[false, nil], string name
local function <?f?>() end
]], {
    'local f: function',
    'function f()\n  -> boolean\n  2. false\n  3. nil\n  4. name: string',
})

TEST_HOVER([[
---@return ...integer[]
local function <?f?>() end
]], {
    'local f: function',
    'function f()\n  -> ...: integer',
})

TEST_HOVER([[
---@type fun(): ...: [1, 2]
local <?f?>
]], {
    'local f: function',
    'function ()\n  -> ...: [1, 2]',
})

TEST_HOVER([[
---@param ... boolean
---@return ... number
local function <?f?>(...) end
]], {
    'local f: function',
    'function f(...: boolean)\n  -> ...: number',
})

TEST_HOVER([[
---@param ... boolean
---@return ...
local function <?f?>(...) end
]], {
    'local f: function',
    'function f(...: boolean)\n  -> ...: any',
})

TEST_HOVER([[
---@return ... any
local function <?f?>() end
]], {
    'local f: function',
    'function f()\n  -> ...: any',
})

TEST_HOVER([[
---@type fun(...: boolean):...: number
local <?f?>
]], {
    'local f: function',
    'function (...: boolean)\n  -> ...: number',
})

TEST_HOVER([[
---@param ... boolean
local function f(...)
    local _, <?x?> = ...
end
]], 'local x: boolean')

TEST_HOVER([[
---@vararg boolean
local function f(...)
    local <?t?> = {...}
end
]], 'local t: boolean[]')

TEST_HOVER([[
---@param ... boolean
local function <?f?>(...)
end
]], {
    'local f: function',
    'function f(...: boolean)',
})

TEST_HOVER([[
local <?t?> = - 1000
]], 'local t: -1000')

TEST_HOVER([[
local <?x?> = 1 << 2
]], 'local x: 4')

TEST_HOVER([[
local function x(a, ...)
end
<?x?>(1, 2, 3)
]], {
    'local x: function',
    'function x(a: integer, ...: any)',
})

TEST_HOVER([[
local function f()
    return nil
end
local <?x?> = f()
]], 'local x: nil')

TEST_HOVER([[
---@type string[]
local <?x?>
]], 'local x: string[]')

TEST_HOVER([[
---@type string[]
local t
local <?x?> = t[1]
]], 'local x: string')

TEST_HOVER([[
---@return number
local function f()
end

local <?r?> = f()
]], 'local r: number')

TEST_HOVER([[
---@param x number
---@param y boolean
local function <?f?>(x, y)
end
]], {
    'local f: function',
    'function f(x: number, y: boolean)',
})

TEST_HOVER([[
---@generic T
---@param x T
---@return T
local function f(x)
end

local <?r?> = f(1)
]], 'local r: 1')

TEST_HOVER([[
---@type fun():boolean
local f
local <?r?> = f()
]], 'local r: boolean')

TEST_HOVER([[
obj.<?xxx?>()
]], 'global obj.xxx: any')

TEST_HOVER([[
function obj.xxx()
end

obj.<?xxx?>()
]], {
    'global obj.xxx: function',
    'function obj.xxx()',
})

TEST_HOVER([[
---@class Class
local mt = {}

---@param t Class
function f(<?t?>)
end
]], '(parameter) t: Class')

TEST_HOVER([[
---@class Class
local mt = {}

---@param t Class
function f(t)
    print(<?t?>)
end
]], '(parameter) t: Class')

TEST_HOVER([[
---@param names string[]
local function f(<?names?>)
end
]], '(parameter) names: string[]')

TEST_HOVER([[
local <?x?> <close> = 1
]], 'local x: 1')

TEST_HOVER([[
local x <close> = 1
print(<?x?>)
]], 'local x: 1')

TEST_HOVER([[
---@class A
---@class B
---@class C

---@return A|B
---@return C
local function <?f?>()
end
]], {
    'local f: function',
    'function f()\n  -> A | B\n  2. C',
})

TEST_HOVER([[
---@type string[]|boolean
local <?x?>
]], 'local x: string[] | boolean')

TEST_HOVER([[
---@type fun(x: number, y: number):boolean
local <?f?>
]], 'local f: function')

TEST_HOVER([[
local function f()
    return ...
end
local <?n?> = f()
]], 'local n: any')

TEST_HOVER([[
---@overload fun(y: boolean)
---@param x number
---@param y boolean
---@param z string
function f(x, y, z) end

print(<?f?>)
]], {
    'global f: function',
    'function f(x: number, y: boolean, z: string)',
    'function f(y: boolean)',
})

TEST_HOVER([[
---@return table first, string? second
local function <?f?>(x, y)
end
]], {
    'local f: function',
    'function f(x: any, y: any)\n  -> first: table\n  2. second: string | nil',
})

TEST_HOVER([[
---@param x? number
local function <?f?>(x)
end
]], {
    'local f: function',
    'function f(x?: number)',
})

TEST_HOVER([[
---@generic T
---@param x T
---@return T
local function <?f?>(x)
end
]], {
    'local f: function',
    'function f<T>(x: T)\n  -> T',
})

TEST_HOVER([[
---@class void

---@param f fun():void
function t(<?f?>) end
]], {
    '(parameter) f: function',
    'function ()\n  -> void',
})

TEST_HOVER([[
---@type fun(a:any, b:any)
local f
local t = {f = f}
t:<?f?>()
]], {
    '(method) t.f: function',
    'function (a: any, b: any)',
})

TEST_HOVER([[
local function <?f?>()
    return nil, nil
end
]], {
    'local f: function',
    'function f()\n  -> nil\n  2. nil',
})

TEST_HOVER([[
---@class ClassA
---@class ClassB

---@type [ClassA, ClassB]
local <?x?>
]], 'local x: [ClassA, ClassB]')

TEST_HOVER([[
---@class Class

---@param k Class
for <?k?> in pairs(t) do
end
]], 'local k: Class')

TEST_HOVER([[
---@class Class

---@param v Class
for k, <?v?> in pairs(t) do
end
]], 'local v: Class')

TEST_HOVER([[
local mt = {}
mt.__index = {}

function mt:test(a, b)
    self:<?test?>()
end
]], {
    '(method) mt.test: function',
    'function mt:test(a: any, b: any)',
})

TEST_HOVER([[
---@class A
---@field x integer
local t

function t:test()
    print(<?self?>)
end
]], {
    'local self: A',
    '(class) A {\n    test: function,\n    x: integer,\n}',
})

TEST_HOVER([[
---@class A

---@type <?A?>
]], '(class) A')

TEST_HOVER([[
---@alias A string | 'enum1' | 'enum2'

---@type <?A?>
]], '(alias) A 展开为 \'enum1\' | \'enum2\' | string')

TEST_HOVER([[
---@alias A string | 'enum1' | 'enum2'

---@type A
local <?t?>
]], 'local t: A')

TEST_HOVER([[
---@type string | 'enum1' | 'enum2'
local <?t?>
]], 'local t: string | \'enum1\' | \'enum2\'')

TEST_HOVER([[
local <?t?> = {
    'aaa',
    'bbb',
}
]], 'local t: {\n    [1]: \'aaa\',\n    [2]: \'bbb\',\n}')

TEST_HOVER([[
---@type { [string]: string }[]
local t

print(<?t?>.foo)
]], { 'local t: { [string]: string }[]' })

TEST_HOVER([[
---@class A
---@field x fun(): string

---@type table<string, A>
local obj

local x = obj[''].<?x?>()
]], {
    "(field) obj[''].x: function",
    'function ()\n  -> string',
})

TEST_HOVER([[
---@class Class
---@field x number
---@field y number
---@field z string
local <?t?>
]], {
    'local t: Class',
    '(class) Class {\n    x: number,\n    y: number,\n    z: string,\n}',
})

TEST_HOVER([[
---@class Class
local <?x?> = {
    b = 1
}
]], {
    'local x: Class',
    '(class) Class {\n    b: 1,\n}',
})

TEST_HOVER([[
---@class Class
---@field a number
local <?x?> = {
    b = 1
}
]], {
    'local x: Class',
    '(class) Class {\n    a: number,\n    b: 1,\n}',
})

TEST_HOVER([[
---@class C
---@field field any

---@type C
local <?c?>
]], {
    'local c: C',
    '(class) C {\n    field: any,\n}',
})

TEST_HOVER([[
---@class Base
---@field id integer

---@class Child: Base
---@field name string

---@type Child
local <?x?>
]], {
    'local x: Child',
    '(class) Child {\n    id: integer,\n    name: string,\n}',
})

TEST_HOVER([[
local <?obj?> = {}
]], 'local obj: {}')

TEST_HOVER([[
local <?t?> = {
    b = 1,
    c = 2,
    d = 3,
}
local e = t.b
]], 'local t: {\n    b: 1,\n    c: 2,\n    d: 3,\n}')

TEST_HOVER([[
local <?t?> = {
    a = true,
}
local t2 = {
    [t.a] = 1,
}
]], 'local t: { a: true }')

TEST_HOVER([[
local <?t?> = {
    3,
    2,
    1,
}
]], 'local t: {\n    [1]: 3,\n    [2]: 2,\n    [3]: 1,\n}')

TEST_HOVER([[
local <?n?> = table.unpack(t)
]], 'local n: any')

TEST_HOVER([[
local <?t?> = {
    b = 1,
    c = 2,
    d = 3,
}
g.e = t.b
]], 'local t: {\n    b: 1,\n    c: 2,\n    d: 3,\n}')

TEST_HOVER([[
---@return any
function <?f?>()
    ---@type integer
    local a
    return a
end
]], {
    'global f: function',
    'function f()\n  -> any',
})

TEST_HOVER([[
---@return any
function f()
    ---@type integer
    local a
    return a
end

local <?x?> = f()
]], 'local x: any')

TEST_HOVER([[
---@param x? number
---@param y? boolean
---@return table?, string?
local function <?f?>(x, y)
end
]], {
    'local f: function',
    'function f(x?: number, y?: boolean)\n  -> table | nil\n  2. string | nil',
})

TEST_HOVER([[
---@async
local function <?f?>() end
]], {
    'local f: function',
    'async function f()',
})

TEST_HOVER([[
---@alias Task<T> async fun(id: integer): T
---@type Task<string>
local function load(id) return 'ok' end
<?load?>(1)
]], {
    'local load: function',
    'async function load(id: integer)\n  -> string',
})

TEST_HOVER([[
---@return nil
local function <?f?>() end
]], {
    'local f: function',
    'function f()\n  -> nil',
})

TEST_HOVER([[
---@type unknown
local <?t?>
t.a = 1
]], 'local t: unknown')

TEST_HOVER([[
---@return number
local function f() end
local <?u?> = f()
print(u.x)
]], 'local u: number')

TEST_HOVER([[
---@type function
local <?f?>
]], 'local f: function')

TEST_HOVER([[
---@alias UserId integer
---@alias(transparent) Resolved UserId
---@param id Resolved
---@return Resolved
local function <?find?>(id) end
]], {
    'local find: function',
    'function find(id: UserId)\n  -> UserId',
})

TEST_HOVER([[
---@alias UserId integer
---@alias(transparent) Resolved UserId
---@class User
---@field id Resolved
---@type User
local <?user?>
]], {
    'local user: User',
    '(class) User {\n    id: UserId,\n}',
})

TEST_HOVER([[
---@alias uri string

---@type uri
local <?uri?>
]], 'local uri: uri')

TEST_HOVER([[
local function x(a, b)
end
<?x?>()
]], {
    'local x: function',
    'function x(a: any, b: any)',
})

TEST_HOVER([[
t = {
    <?x?> = 1
}
]], '(field) x: 1')

TEST_HOVER([[
local function x(a, ...)
end

<?x?>(1, 2, 3, 4, 5, 6, 7)
]], {
    'local x: function',
    'function x(a: integer, ...: any)',
})

TEST_HOVER([[
local <?t?> = {
    [-1] = -1,
    [0]  = 0,
    [1]  = 1,
}
]], 'local t: {\n    [-1]: -1,\n    [0]: 0,\n    [1]: 1,\n}')

TEST_HOVER([[
local <?t?> = {
    a = true
}

local t2 = {
    [t.a] = function () end,
}
]], 'local t: { a: true }')

TEST_HOVER([[
---@class C
---@field field any

---@return C
local function f() end

local <?c?> = f()
]], {
    'local c: C',
    '(class) C {\n    field: any,\n}',
})

TEST_HOVER([[
---@param callback fun(x: integer, ...)
local function f(<?callback?>) end
]], {
    '(parameter) callback: function',
    'function (x: integer, ...: any)',
})

TEST_HOVER([[
---@class Object
---@field a string

---@type Object[]
local t

local <?v?> = t[1]

print(v.a)
]], {
    'local v: Object',
    '(class) Object {\n    a: string,\n}',
})

TEST_HOVER([[
---@class Object
---@field a string

---@type Object[]
local t

local <?v?> = t[i]
]], {
    'local v: Object',
    '(class) Object {\n    a: string,\n}',
})

TEST_HOVER([[
---@type string[]
local t
local <?v?> = t[nil]
]], { 'local v: nil' })

TEST_HOVER([[
---@type string[]
local t
i = nil
local <?v?> = t[i]
]], { 'local v: nil' })

TEST_HOVER([[
---@type string[]
local t
local <?v?> = t[i]
i = nil
]], { 'local v: nil' })

TEST_HOVER([[
---@type string[]
local t
local i
local <?v?> = t[i]
]], { 'local v: nil' })

TEST_HOVER([[
---@type string[]
local t
local _ENV = {}
local <?v?> = t[i]
]], { 'local v: nil' })

TEST_HOVER([[
return <?HostName?>
]], { 'global HostName: any' })

TEST_HOVER([[
local t = { 1 }
local <?v?> = t[i]
]], { 'local v: 1' })

TEST_HOVER([[
local t = { 1 }
local i
local <?v?> = t[i]
]], { 'local v: nil' })

TEST_HOVER([[
---@class Class
local <?x?> = class()
]], 'local x: Class')

TEST_HOVER([[
---@class BaseBus
---@field on fun(self: self, event: string): integer
---@class Bus: BaseBus
---@field on fun(self: self, event: string): integer
---@type Bus
local bus
bus:<?on?>('ready')
]], {
    '(method) bus.on: function',
    'function (self: Bus, event: string)\n  -> integer',
})

TEST_HOVER([[
---@overload fun(x: number, y: number): string
---@overload fun(x: number): number
---@return boolean
local function f() end
local value = <?f?>()
]], {
    'local f: function',
    'function f()\n  -> boolean',
})

TEST_HOVER([[
---@overload fun(x: number, y: number): string
---@overload fun(x: number): number
---@return boolean
local function f() end
local value = <?f?>(0)
]], {
    'local f: function',
    'function f(x: number)\n  -> number',
})

TEST_HOVER([[
---@overload fun(x: number, y: number): string
---@overload fun(x: number): number
---@return boolean
local function f() end
local value = <?f?>(0, 0)
]], {
    'local f: function',
    'function f(x: number, y: number)\n  -> string',
})

TEST_HOVER([[
---@overload fun(x: number): string
---@overload fun(x: string): number
local function <?f?>(x) end
]], {
    'local f: function',
    'function f(x: number)\n  -> string',
    'function f(x: string)\n  -> number',
})

for _, example in ipairs {
    { 'function() return 7 end', '11' },
    { '{}', '22' },
} do
    TEST_FRAME([[
    ---@generic T, MT, V
    ---@overload fun(target: T, options: { handler: fun(): V }): 11
    ---@param target T
    ---@param options MT
    ---@return 22
    local function choose(target, options) end
    <?choose?>({}, { handler = ]] .. example[1] .. [[ })
    ]], function (marks, uri, scope)
        local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
        lt.assertEquals(#hover.items, 2)
        assert(hover.items[2].label:find('-> ' .. example[2], 1, true), hover.items[2].label)
    end)
end

TEST_HOVER([[
---@overload fun(x: number): string
---@overload fun(x: string): number
local function f(x) end
local value = (<?f?>)(1)
]], {
    'local f: function',
    'function f(x: number)\n  -> string',
})

TEST_HOVER([[
---@overload fun(x: number): string
---@overload fun(x: string): number
local function f(x) end
local t = { f = f }
local value = t.<?f?>(1)
]], {
    '(field) t.f: function',
    'function f(x: number)\n  -> string',
})

TEST_HOVER([[
---@overload fun(self: table, x: number): string
---@overload fun(self: table, x: string): number
local function f(self, x) end
local t = { f = f }
local value = t:<?f?>(1)
]], {
    '(method) t.f: function',
    'function f(self: table, x: number)\n  -> string',
})

TEST_HOVER([[
---@overload fun(x: number): string
---@overload fun(x: string): number
local function f(x) end
local value = <?f?>(false)
]], {
    'local f: function',
    'function f(x: number)\n  -> string',
    'function f(x: string)\n  -> number',
})

TEST_HOVER([[
---@overload fun(): number
---@overload fun(): string
local function source() end
---@overload fun(x: number): boolean
---@overload fun(x: string): boolean
---@overload fun(x: boolean): boolean
local function f(x) end
local value = <?f?>(source())
]], {
    'local f: function',
    'function f(x: number)\n  -> boolean',
    'function f(x: string)\n  -> boolean',
})

TEST_HOVER([[
---@overload fun(x: number): string
---@overload fun(x: string): number
local function f(x) end
consume(<?f?>)
]], {
    'local f: function',
    'function f(x: number)\n  -> string',
    'function f(x: string)\n  -> number',
})

TEST_HOVER([[
---@class Class
<?x?> = class()
]], 'global x: Class')

TEST_HOVER([[
---@class c
t = {}

---@overload fun()
function <?t?>.f() end
]], {
    'global t: c',
    '(class) c {\n    f: function,\n}',
})

TEST_HOVER([[
local t = {
    ---@class Class
    <?x?> = class()
}
]], '(field) x: Class')

TEST_HOVER([[
local t = {
    ---@class Class
    ---@field value string
    <?x?> = class()
}
]], {
    '(field) x: Class',
    '(class) Class {\n    value: string,\n}',
})

TEST_HOVER([[
local t = {
    ---@class Class
    x = class(),
    <?y?> = class(),
}
]], '(field) y: any')

TEST_HOVER([[
---@type async fun()
local <?f?>
]], {
    'local f: function',
    'async function ()',
})

TEST_HOVER([[
---@param cb async fun()
local function consume(cb) end

consume(---@async
    <?function?>() end
)
]], {
    'async function ()',
})

TEST_HOVER([[
---@async
x({}, <?function?> () end)
]], 'async function ()')

TEST_HOVER([[
---@class A
---@overload fun(x: number): boolean
local <?x?>
]], 'local x: A')

TEST_HOVER([[
---@enum <?Values?>
local t = { x = 1, y = 2 }
]], '(enum) Values')

TEST_HOVER([[
---@enum(key) <?Keys?>
local t = { ["\xC2"] = 1 }
]], '(enum) Keys')

TEST_HOVER([[
---@enum <?Pending?>
]], '(enum) Pending')

TEST_HOVER([[
---@alias <?Plain?> 1|2
]], '(alias) Plain 展开为 1 | 2')

TEST_HOVER([[
---@type A
local <?f?>

---@enum A
local t = {
    x = f,
}
]], 'local f: A')

TEST_HOVER([[
---@type fun():x: number
local <?f?>
]], {
    'local f: function',
    'function ()\n  -> x: number',
})

TEST_HOVER([[
---@type fun():x: number, y: boolean
local <?f?>
]], {
    'local f: function',
    'function ()\n  -> x: number\n  2. y: boolean',
})

TEST_HOVER([[
local <?x?> = 1 // 2
]], 'local x: 0')

TEST_HOVER([[
---@type fun(x?: boolean):boolean?
local <?f?>
]], {
    'local f: function',
    'function (x?: boolean)\n  -> boolean | nil',
})

TEST_HOVER([[
---@type fun(x: number, y: number):boolean
local f
local <?r?> = f()
]], 'local r: boolean')

TEST_HOVER([[
---@class Class

---@vararg Class
local function f(...)
    local _, <?x?> = ...
end
f(1, 2, 3)
]], 'local x: Class')

TEST_HOVER([[
---@class Class

---@vararg Class
local function f(...)
    local <?t?> = {...}
end
]], 'local t: Class[]')

TEST_HOVER([[
---@class Class

---@vararg Class
local function f(...)
    local t = {...}
    local <?v?> = t[1]
end
]], 'local v: Class')

TEST_HOVER([[
---@class Class

---@vararg Class
local function f(...)
    local <?t?> = {...}
end
f(1, 2, 3)
]], 'local t: Class[]')

TEST_HOVER([[
---@class Class

---@param ... Class
local function f(...)
    local _, <?x?> = ...
end
f(1, 2, 3)
]], 'local x: Class')

TEST_HOVER([[
---@class Class

---@param ... Class
local function f(...)
    local t = {...}
    local <?v?> = t[1]
end
]], 'local v: Class')

TEST_HOVER([[
---@class Class

---@param ... Class
local function f(...)
    local <?t?> = {...}
end
f(1, 2, 3)
]], 'local t: Class[]')

TEST_HOVER([[
local t = nil
t.<?x?>()
]], '(field) t.x: any')

TEST_HOVER([[
--!include select

local <?n?> = select('#', 1, 2, 3)
]], 'local n: integer')

TEST_HOVER([[
--!include tonumber

local <?n?> = tonumber(3)
]], 'local n: 3')

TEST_HOVER([[
--!include tonumber

local <?n?> = tonumber('10', 16)
]], 'local n: number | nil')

TEST_HOVER([[
---@class c
local t = {}

---@overload fun()
function t.<?f?>() end
]], {
    '(field) t.f: function',
    'function t.f()',
})

TEST_HOVER([[
---@class c
t = {}

---@overload fun()
function t.<?f?>() end
]], {
    'global t.f: function',
    'function t.f()',
})

TEST_HOVER([[
---@class C
---@field x string
local t

---@generic T
---@param v T
---@param message any
---@return T
local function assert(v, message) end

local <?v?> = assert(t)
]], {
    'local v: C',
    '(class) C {\n    x: string,\n}',
})

TEST_HOVER([[
---@class A
---@field private x number
---@field y number
local <?t?>
]], {
    'local t: A',
    '(class) A {\n    y: number,\n}',
})

TEST_HOVER([[
local x = 1
local y = x
print(<?y?>)
]], 'local y: 1')

TEST_HOVER([[
---@type integer|string|nil
local x
print(x<??>)
]], 'local x: integer | string | nil')

TEST_HOVER([[
local <?t?> = {
    a = 1,
    b = 2,
    c = 3,
}
]], 'local t: {\n    a: 1,\n    b: 2,\n    c: 3,\n}')

TEST_HOVER([[
a.<?b?> = 10 * 60
]], 'global a.b: 600')

TEST_HOVER([[
---@type { z: boolean, y: number, x: string }
local <?t?>
]], 'local t: {\n    x: string,\n    y: number,\n    z: boolean,\n}')

TEST_HOVER([[
---@type { z: { y: integer, b?: boolean }, _last: string, a: integer }
local <?r?>
]], 'local r: {\n    a: integer,\n    z: { b?: boolean, y: integer },\n    _last: string,\n}')

TEST_HOVER([[
local <?x?> = {
    x = '',
    _y = '',
    y = '',
    _x = '',
}
]], [[
local x: {
    _x: '',
    _y: '',
    x: '',
    y: '',
}]])

TEST_HOVER([[
---@type string|integer
local x
print(x<??>)
]], 'local x: string | integer')

TEST_HOVER([[
---@class A
---@field x string

---@class B: A
---@field x integer
---@field y string

---@type B
local <?t?>
]], {
    'local t: B',
    '(class) B {\n    x: integer,\n    y: string,\n}',
})

---@async
---@param script string
---@param expected string
local function expectLua55Hover(script, expected)
    local hover = TEST_FRAME(script, function (catched, uri)
        ---@diagnostic disable-next-line: await-in-sync
        return ls.feature.hover(uri, catched['?'][1][1])
    end, { ['Lua.runtime.version'] = 'Lua 5.5' })
    lt.assertEquals(hover?.items?[1]?.label, expected, script)
end

expectLua55Hover([[
global answer
answer = 42
print(answer<??>)
]], 'global answer: 42')

expectLua55Hover([[
---@overload fun(...)
function new(...)
	local a = ...
	print(<?a?>)
end
]], 'local a: any')

expectLua55Hover([[
function named(...args)
	print(<?args?>)
end
]], 'local args: {\n    [integer]: any,\n    n: integer,\n}')

expectLua55Hover([[
function named(...args)
	print(args.<?n?>)
end
]], '(field) args.n: integer')


expectLua55Hover([[
---@overload fun(x: number, y: number, z: number)
---@overload fun(v: string)
function new(...args)
	print(<?args?>)
end
]], 'local args: {\n    [1]: number,\n    [2]: number,\n    [3]: number,\n    n: 3,\n} | {\n    [1]: string,\n    n: 1,\n}')

expectLua55Hover([[
---@overload fun(x: number, ...)
function new(...args)
	print(<?args?>)
end
]], 'local args: {\n    [1]: number,\n    [integer]: any,\n    n: integer,\n}')

expectLua55Hover([[
---@overload fun(prefix: string, ...)
function named(prefix, ...args)
	print(<?args?>)
end
]], 'local args: {\n    [integer]: any,\n    n: integer,\n}')

expectLua55Hover([[
---@overload fun(x: number, y: number, z: number)
---@overload fun(v: string)
function new(...)
	local x, y, z = ...
	print(<?x?>)
end
]], 'local x: number | string')

expectLua55Hover([[
---@overload fun(x: number, y: number, z: number)
---@overload fun(v: string)
function new(...)
	local x, y, z = ...
	print(<?y?>)
]], 'local y: number | nil')

expectLua55Hover([[
---@overload fun(x: number, y: number, z: number)
---@overload fun(v: string)
function new(...)
	local x, y, z = ...
	print(<?z?>)
]], 'local z: number | nil')

expectLua55Hover([[
---@overload fun(x: number, ...)
function new(...)
    local a, b = ...
    print(<?a?>)
end
]], 'local a: number')

expectLua55Hover([[
---@overload fun(x: number, ...)
function new(...)
    local a, b = ...
    print(<?b?>)
end
]], 'local b: any | nil')

TEST_HOVER([[
--!include tableremove
local <?v?> = table.remove({ 1, 2, 3 })
]], 'local v: 1 | 2 | 3')

TEST_HOVER([[
--!include tablemove
local t = { a = 1 }
local <?r?> = table.move(t, 1, 2, 1)
]], 'local r: { a: 1 }')

TEST_HOVER([[
--!include mathmaxmin
local <?m?> = math.max(1, 2, 3)
]], 'local m: 1')

TEST_HOVER([[
--!include mathmaxmin
local <?m?> = math.max(1.5, 2)
]], 'local m: 1.5')

TEST_HOVER([[
--!include pcall
local function f()
    return 1, 'a'
end
local ok, a, b = pcall(f)
print(<?ok?>)
]], 'local ok: true | false')

TEST_HOVER([[
--!include pcall
local function f()
    return 1, 'a'
end
local ok, a, b = pcall(f)
print(<?a?>)
]], 'local a: 1 | any')

TEST_HOVER([[
--!include pcall
local function f()
    return 1, 'a'
end
local ok, a, b = pcall(f)
print(<?b?>)
]], 'local b: \'a\' | nil')

TEST_HOVER([[
--!include pcall
local function f()
    return 1, 'a'
end
local function msgh(err) end
local ok, a, b = xpcall(f, msgh)
print(<?a?>)
]], 'local a: 1 | any')

TEST_HOVER([[
--!include cowrap
local function f()
    return 1, 'a'
end
local co = coroutine.wrap(f)
local <?x?>, y = co()
]], 'local x: 1')

TEST_HOVER([[
--!include osdate
local <?d?> = os.date("*t")
]], 'local d: osdate')

TEST_HOVER([[
local function f()
    return 1
    return nil
end
local <?x?> = f()
]], 'local x: 1')

TEST_HOVER([[
local function <?f?>()
    return 1
    return nil
end
]], {
    'local f: function',
    'function f()\n  -> 1',
})

TEST_HOVER([[
local <?x?> = '1' .. '2'
]], 'local x: string')

TEST_HOVER([[
---@alias Choice string | 'enum1' | 'enum2'
---@type Choice
local <?v?>
]], 'local v: Choice')

TEST_HOVER([[
---@type string
---| 'enum1'
---| 'enum2'
local <?v?>
]], 'local v: string | \'enum1\' | \'enum2\'')

TEST_HOVER([[
---@overload fun<T: truly>(v: T): T
---@overload fun(v: falsy): never
local function f(v) end
local <?v?> = f(true)
]], 'local v: true')

TEST_HOVER([[
---@overload fun<T: truly>(v: T): T
---@overload fun(v: falsy): never
local function f(v) end
---@type boolean
local input
local <?v?> = f(input)
]], 'local v: true')

TEST_HOVER([[
---@type integer|string|nil
local input
---@overload fun<T: truly>(v: T): T
---@overload fun(v: falsy): never
local function f(v) end
local <?v?> = f(input)
]], 'local v: integer | string')

TEST_HOVER([[
---@overload fun<T: truly, R: any[]>(v: T, ...R): T, ...R
---@overload fun(v: falsy, msg: any, ...): never
local function assert_(v, ...) end
local <?x?>, y, z = assert_(true, 1, 'a')
]], 'local x: true')

TEST_HOVER([[
---@overload fun<T: truly, R: any[]>(v: T, ...R): T, ...R
---@overload fun(v: falsy, msg: any, ...): never
local function assert_(v, ...) end
local x, <?y?>, z = assert_(true, 1, 'a')
]], 'local y: 1')

TEST_HOVER([[
---@overload fun<T: truly, R: any[]>(v: T, ...R): T, ...R
---@overload fun(v: falsy, msg: any, ...): never
local function assert_(v, ...) end
local x, y, <?z?> = assert_(true, 1, 'a')
]], 'local z: \'a\'')

TEST_HOVER([[
---@overload fun<T: truly, R: any[]>(v: T, ...R): T, ...R
---@overload fun(v: falsy, msg: any, ...): never
local function assert_(v, ...) end
local <?v?> = assert_(nil)
]], 'local v: never')

TEST_HOVER([[
---@overload fun<T: truly, R: any[]>(v: T, ...R): T, ...R
---@overload fun(v: falsy, msg: any, ...): never
local function assert_(v, ...) end
local <?v?> = assert_()
]], 'local v: never')

TEST_HOVER([[
---@overload fun(value: number, extra: string): 'two'
---@overload fun(value: number, extra: any, ...): 'optional'
local function f(...) end
local <?v?> = f(1)
]], 'local v: \'optional\'')

TEST_HOVER([[
---@type boolean
local <?v?>
]], 'local v: boolean')

TEST_HOVER([[
---@generic T: any[]
---@param t T
---@return ...T
local function unpack(t) end
local <?a?>, <?b?> = unpack(t)
]], 'local a: any')

TEST_HOVER([[
---@class A
local M = {}

---@private
M.x = 0

---@private
function M:init()
    self.x = 1
end

---@type A
local <?a?>
]], 'local a: A')

TEST_HOVER([[
---@class Visible
---@field private hidden number
---@field protected guarded string
---@field public visible boolean
local <?t?>
]], {
    'local t: Visible',
    '(class) Visible {\n    guarded: string,\n    visible: boolean,\n}',
})

TEST_FRAME([[
---@class Base
local mt = {}

---@private
function mt:init() end

---@protected
function mt:update() end

function mt:get() end

---@class PlainChild: Base
local <?plain?>

---@class Child: Base
---@field private own number
local <?class?>

---@type Base
local <?instance?>

---@type Child
local <?derived?>

print(<?mt?>)
]], function (catched, uri)
    local expected = {
        { 'local plain: PlainChild', '(class) PlainChild {\n    get: function,\n    update: function,\n}' },
        { 'local class: Child', '(class) Child {\n    get: function,\n    own: number,\n    update: function,\n}' },
        { 'local instance: Base', '(class) Base {\n    get: function,\n}' },
        { 'local derived: Child', '(class) Child {\n    get: function,\n}' },
        { 'local mt: Base', '(class) Base {\n    get: function,\n    init: function,\n    update: function,\n}' },
    }
    for index, mark in ipairs(catched['?']) do
        local hover = assert(ls.feature.hover(uri, mark[1]))
        lt.assertEquals(#hover.items, #expected[index])
        for i, label in ipairs(expected[index]) do
            lt.assertEquals(hover.items[i].label, label)
        end
    end
end)

TEST_HOVER([[
---@class MyClass
local MyClass = {
    a = 1,
}

function MyClass:Test()
    return <?self?>
end
]], {
    'local self: MyClass',
    '(class) MyClass {\n    Test: function,\n    a: 1,\n}',
})

TEST_HOVER([[
---@class A
---@class B: A
---@class C: B
---@class D: C
---@class E: D
local m

function m:f()
    return <?self?>
end
]], {
    'local self: E',
    '(class) E {\n    f: function,\n}',
})

TEST_HOVER([[
---@class A
---@field x string

---@class B: A
---@field y string

---@type B
local <?t?>
]], {
    'local t: B',
    '(class) B {\n    x: string,\n    y: string,\n}',
})

TEST_HOVER([[
---@class A
---@field private x number
---@field y number

---@type A
local <?t?>
]], {
    'local t: A',
    '(class) A {\n    y: number,\n}',
})

TEST_HOVER([[
---@class A
---@field private x number
---@field protected y number
---@field z number

---@type A
local <?t?>
]], {
    'local t: A',
    '(class) A {\n    z: number,\n}',
})

TEST_HOVER([[
---@class A
---@field private x number
---@field y number

---@type <?A?>
]], {
    '(class) A {\n    y: number,\n}',
})

TEST_HOVER([[
---@class A
---@field protected y number

---@type <?A?>
local t
]], {
    '(class) A {\n    y: number,\n}',
})

TEST_HOVER([[
---@class Base
---@field protected hidden number
---@field protected exposed number
---@field visible boolean

---@class Child: Base
---@field public exposed string

---@type Child
local <?t?>
]], {
    'local t: Child',
    '(class) Child {\n    exposed: string,\n    visible: boolean,\n}',
})

TEST_HOVER([[
---@class A
---@field private x number
---@field protected y number
---@field z number

---@class B: A
---@field private a number

---@type B
local <?t?>
]], {
    'local t: B',
    '(class) B {\n    z: number,\n}',
})

TEST_HOVER([[
---@class A
---@field private x number
---@field y number

---@type A
<?t?> = {}
]], {
    'global t: A',
    '(class) A {\n    y: number,\n}',
})

TEST_HOVER([[
---@class Base
---@field private inherited boolean
---@field protected shared string

---@class A: Base
---@field private x number
---@field y number
<?t?> = {}
]], {
    'global t: A',
    '(class) A {\n    shared: string,\n    x: number,\n    y: number,\n}',
})

TEST_HOVER([[
---@class A
---@field private x number
---@field y number
<?t?> = {}
]], {
    'global t: A',
    '(class) A {\n    x: number,\n    y: number,\n}',
})

TEST_HOVER([[
local <?x?>
]], 'local x: nil')

TEST_FRAME([[
local <?x?>
local function f()
    return <?x?>
end
]], function (catched, uri)
    for _, mark in ipairs(catched['?']) do
        local hover = ls.feature.hover(uri, mark[1])
        lt.assertEquals(hover?.items?[1]?.label, 'local x: nil')
    end
end)

TEST_HOVER([[
local type
w2l:get_default()[<?type?>]
]], 'local type: nil')

TEST_HOVER([[
local <?x?> = {}
]], 'local x: {}')

TEST_FRAME([[
local <?t?> = {}
t.a = 1
t.a = true
return <?t?>
]], function (catched, uri)
    for index, expected in ipairs { 'local t: {}', 'local t: { a: true }' } do
        local hover = ls.feature.hover(uri, catched['?'][index][1])
        lt.assertEquals(hover?.items?[1]?.label, expected)
    end
end)

TEST_HOVER([[
local <?x?> = {
    a = 1,
}
]], 'local x: { a: 1 }')

TEST_HOVER([[
local <?t?> = {
    a = 1,
    [1] = 1,
    [true] = 1,
    [5.5] = 1,
    [{}] = 1,
    [function () end] = 1,
    ["b"] = 1,
    ["012"] = 1,
}
]], [[
local t: {
    [1]: 1,
    [5.5]: 1,
    ['012']: 1,
    a: 1,
    b: 1,
    [true]: 1,
    [function]: 1,
    [table]: 1,
}]])

TEST_HOVER([[
local <?n?> = 0xff
]], 'local n: 255')

TEST_HOVER([[
local <?s?> = 'abc中文'
]], 'local s: \'abc中文\'')
TEST_HOVER([[local s = <?'abc中文'?>]], { '9 个字节，5 个字符' })
TEST_HOVER([[local s = <?'\n'?>]], { '1 个字节' })
TEST_HOVER([[local n = <?0xff?>]], { '255' })
TEST_HOVER([[local n = <?255?>]], {})
TEST_HOVER([[local <?x?> = '\a']], "local x: '\\7'")
TEST_HOVER([[function f1.f2.<?f3?>() end]], {
    'global f1.f2.f3: function',
    'function f1.f2.f3()',
})
TEST_HOVER([[
local <?s?> = 'it\'s "quoted"'
]], [[local s: 'it\'s "quoted"']])

TEST_HOVER([[
---@type unknown
local <?x?>
]], 'local x: unknown')

TEST_HOVER([[
---@type [MissingA, MissingB]
local <?x?>
]], 'local x: [MissingA, MissingB]')

TEST_HOVER([[
---@type [<?MissingA?>, MissingB]
local x
]], {})

TEST_HOVER([[
---@class A
---@field a string
local <?x?> = {}
]], 'local x: A')

TEST_HOVER([[
---@class A
---@field x number
---@protected
---@field y string
local <?x?>
]], 'local x: A')

TEST_HOVER([[
---@alias A string | integer
---@type A
local <?x?>
]], 'local x: A')

TEST_HOVER([[
---@type 'a'
local <?s?>
]], "local s: 'a'")

TEST_HOVER([[
---@class A
---@field x number

---@see <?A.x?>
]], { '(field) A.x: number' })

TEST_HOVER([[
---@class A
---@field x number

---@see <?A.missing?>
]], {})

TEST_HOVER([[
---@type string|integer
local <?x?>
]], 'local x: string | integer')

TEST_HOVER([[
---@generic K, V
---@param t table<K, V>
---@return K
---@return V
local function next(t) end

---@type table<string, boolean>
local t
local k, v = next(<?t?>)
]], 'local t: table<string, boolean>')

TEST_HOVER([[
local <?t?> = {
    b = 1,
    c = 2,
    d = 3,
    a = 4,
    s = 5,
    y = 6,
    z = 7,
    q = 8,
    g = 9,
    p = 10,
    l = 11,
}
]], [[
local t: {
    a: 4,
    b: 1,
    c: 2,
    d: 3,
    g: 9,
    l: 11,
    p: 10,
    q: 8,
    s: 5,
    y: 6,
    z: 7,
}]])

TEST_HOVER([[
local enum = { a = 1, b = 2 }
local <?t?> = {
    [enum.a] = true,
    [enum.b] = 2,
    [3] = {},
}
]], 'local t: {\n    [1]: true,\n    [2]: 2,\n    [3]: {},\n}')

TEST_HOVER([[
local t = {
    ['x'] = 1,
    ['y'] = 2,
}

local x, y = t.x, <?t?>.y
]], 'local t: {\n    x: 1,\n    y: 2,\n}')

TEST_HOVER([[
local x = {
    a = 1,
    b = 2,
    [1] = 10,
}

local y = {
    a = x.a,
    b = x.b,
    [1] = <?x?>,
}
]], 'local x: {\n    [1]: 10,\n    a: 1,\n    b: 2,\n}')

TEST_HOVER([[
---@param a number
---@param b string
---@param ... boolean
function <?f?>(a, b, ...args)
end
]], {
    'global f: function',
    'function f(a: number, b: string, ...args: boolean)',
})

TEST_HOVER([[
---@class A
---@field private x number
---@field protected y number
---@field z number

---@class B: A
local <?t?>
]], {
    'local t: B',
    '(class) B {\n    y: number,\n    z: number,\n}',
})

TEST_HOVER([[
---@class A
---@field private x number
---@field protected y number
---@field z number

---@class B: A
---@field private a number
local <?t?>
]], {
    'local t: B',
    '(class) B {\n    a: number,\n    y: number,\n    z: number,\n}',
})

TEST_HOVER([[
---@class Left
---@field private value number

---@class Right
---@field value string

---@class Child: Left, Right
local <?obj?>
]], {
    'local obj: Child',
    '(class) Child {\n    value: string,\n}',
})

TEST_HOVER([[
---@class Record
---@field a integer
---@field b string
---@field c boolean
local <?x?>
]], 'local x: Record')

TEST_HOVER([[
local <?t?> = {
    'a', 'b', 'c',
    [10] = 'd',
    x = 'e',
    y = 'f',
    ['z'] = 'g',
    [3] = 'h',
}
]], 'local t: {\n    [1]: \'a\',\n    [2]: \'b\',\n    [3]: \'h\',\n    [10]: \'d\',\n    x: \'e\',\n    y: \'f\',\n    z: \'g\',\n}')

TEST_HOVER([[
local <?x?> = {
    a = 1,
    b = 2,
    c = 3,
}
]], 'local x: {\n    a: 1,\n    b: 2,\n    c: 3,\n}')

TEST_HOVER([[
---@type boolean
local <?x?> 
]], 'local x: boolean')

TEST_HOVER([[
local x
---@type string
local <?y?>
]], 'local y: string')

TEST_HOVER([[
local <?x?> = 1
]], 'local x: 1')

TEST_HOVER([[
---@type table<string, integer>
local <?x?>
]], 'local x: table<string, integer>')

TEST_HOVER([[
---@type table<ClassA, ClassB>
local <?x?>
]], 'local x: table<ClassA, ClassB>')

TEST_HOVER([[
local <?x?> --- @type boolean
]], 'local x: boolean')

TEST_HOVER([[
local x --- @type boolean
local <?y?>
]], { 'local y: nil' })

TEST_HOVER([[
local callback --- @type fun(): boolean
local function nextValue()
    return 1
end
local <?result?> = nextValue()
]], { 'local result: 1' })

TEST_HOVER([[local <?x?> = 0]], 'local x: 0')
TEST_HOVER([[local <?x?> = 1.25]], 'local x: 1.25')
TEST_HOVER([[local <?x?> = 'batch']], 'local x: \'batch\'')
TEST_HOVER([[local <?x?> = true]], 'local x: true')
TEST_HOVER([[local <?x?> = false]], 'local x: false')
TEST_HOVER([[local <?x?> = nil]], 'local x: nil')
TEST_HOVER([[local <?x?> = {}]], 'local x: {}')
TEST_HOVER([[local <?x?> = { a = 1 }]], 'local x: { a: 1 }')
TEST_HOVER([[local <?x?> = { 1, 2 }]], 'local x: {\n    [1]: 1,\n    [2]: 2,\n}')
TEST_HOVER([[local t = { v = 7 }; local <?x?> = t.v]], 'local x: 7')
TEST_HOVER([[local t = { nested = { v = 8 } }; local <?x?> = t.nested.v]], 'local x: 8')
TEST_HOVER([[
---@type number
local <?x?>
]], 'local x: number')

TEST_HOVER([[
---@type string
local <?x?>
]], 'local x: string')

TEST_HOVER([[
---@type boolean
local <?x?>
]], 'local x: boolean')

TEST_HOVER([[
---@type integer
local <?x?>
]], 'local x: integer')

TEST_HOVER([[
---@type number?
local <?x?>
]], 'local x: number | nil')

TEST_HOVER([[
---@type string[]
local <?x?>
]], 'local x: string[]')

TEST_HOVER([[
---@type integer[]
local <?x?>
]], 'local x: integer[]')

TEST_HOVER([[
---@type table<string, integer>
local <?x?>
]], 'local x: table<string, integer>')
TEST_HOVER([[
---@class BatchParent
---@field parent integer
---@class BatchChild: BatchParent
---@field child string
local <?x?>
]], 'local x: BatchChild')
TEST_HOVER([[local function <?f?>() end]], 'local f: function')
TEST_HOVER([[function <?f?>() end]], {
    'global f: function',
    'function f()',
})
TEST_HOVER([[
---@param x number
---@return boolean
local function <?f?>(
    x
)
end
]], {
    'local f: function',
    [[function f(x: number)
  -> boolean]],
})
TEST_HOVER([[
---@param x number
local function f(x) end
print(<?f?>)
]], {
    'local f: function',
    'function f(x: number)',
})
TEST_HOVER([[
---@param x? number
local function f(x) end
print(<?f?>)
]], {
    'local f: function',
    'function f(x?: number)',
})
TEST_HOVER([[
---@return integer
local function f() end
local <?x?> = f()
]], 'local x: integer')

TEST_HOVER([[
---@return string
local function f() end
local <?x?> = f()
]], 'local x: string')

TEST_HOVER([[
---@return boolean
local function f() end
local <?x?> = f()
]], 'local x: boolean')

TEST_HOVER([[
---@return nil
local function f() end
local <?x?> = f()
]], 'local x: nil')
TEST_HOVER([[
---@generic T
---@param v T
---@return T
local function identity(v) end
local <?x?> = identity(42)
]], 'local x: 42')

TEST_HOVER([[
---@generic T
---@param v T
---@return T
local function identity(v) end
---@type string
local s
local <?x?> = identity(s)
]], 'local x: string')
TEST_HOVER([[
---@overload fun(x: integer): string
---@overload fun(x: string): integer
local function f(x) end
local <?x?> = f(1)
]], 'local x: string')

TEST_HOVER([[
---@overload fun(x: integer): string
---@overload fun(x: string): integer
local function f(x) end
local <?x?> = f('x')
]], 'local x: integer')
TEST_HOVER([[local <?x?> = 1 + 2]], 'local x: 3')
TEST_HOVER([[local <?x?> = 10 - 3]], 'local x: 7')
TEST_HOVER([[local <?x?> = 3 * 4]], 'local x: 12')
TEST_HOVER([[local <?x?> = 8 / 2]], 'local x: 4.0')
TEST_HOVER([[local <?x?> = 'a' .. 'b']], 'local x: string')
TEST_HOVER([[local <?x?> = 1 == 1]], 'local x: boolean')
TEST_HOVER([[local <?x?> = 1 < 2]], 'local x: boolean')
TEST_HOVER([[local <?x?> = not true]], 'local x: false')
TEST_HOVER([[local t = { a = 1, b = 2 }; local <?x?> = t.a]], 'local x: 1')
TEST_HOVER([[local t = { nested = { v = 3 } }; local <?x?> = t.nested.v]], 'local x: 3')
TEST_HOVER([[
local t = { [1] = 'x', [2] = 'y' }
local <?x?> = t[1]
]], 'local x: \'x\'')
TEST_HOVER([[local <?x?> = # { 1, 2, 3 }]], 'local x: integer')
TEST_HOVER([[local function f() return 1, 'a' end local x, <?y?> = f()]], 'local y: \'a\'')

TEST_HOVER([[
local <?x?> = 1
]], 'local x: 1')

TEST_HOVER([[
local <?x?> = 1.5
]], 'local x: 1.5')

TEST_HOVER([[
local <?x?> = true
]], 'local x: true')

TEST_HOVER([[
local <?x?> = false
]], 'local x: false')

TEST_HOVER([[
local <?x?> = nil
]], 'local x: nil')

TEST_HOVER([[
local <?x?> = { 1, 2, 3 }
]], 'local x: {\n    [1]: 1,\n    [2]: 2,\n    [3]: 3,\n}')

TEST_HOVER([[
local t = { a = 1 }
local <?x?> = t.a
]], 'local x: 1')

TEST_HOVER([[
local t = { nested = { value = 42 } }
local <?x?> = t.nested.value
]], 'local x: 42')

TEST_HOVER([[
---@type integer
local <?x?>
]], 'local x: integer')

TEST_HOVER([[
---@type boolean?
local <?x?>
]], 'local x: boolean | nil')

TEST_HOVER([[
---@type nil
local <?x?>
]], 'local x: nil')

TEST_HOVER([[
---@type never
local <?x?>
]], 'local x: never')

TEST_HOVER([[
---@type any
local <?x?>
]], 'local x: any')

TEST_HOVER([[
---@type number|string
local <?x?>
]], 'local x: number | string')

TEST_HOVER([[
---@type { name: string, count: integer }
local <?x?>
]], 'local x: {\n    count: integer,\n    name: string,\n}')

TEST_HOVER([[
---@type [string, integer]
local <?x?>
]], 'local x: [string, integer]')

TEST_HOVER([[
---@type string[]
local <?x?>
]], 'local x: string[]')

TEST_HOVER([[
---@type table<string, integer>
local <?x?>
]], 'local x: table<string, integer>')

TEST_HOVER([[
---@class BatchClass
---@field value number
local <?x?>
]], 'local x: BatchClass')

TEST_HOVER([[
---@class BatchParent
---@field parent string
---@class BatchChild: BatchParent
---@field child integer
local <?x?>
]], 'local x: BatchChild')

TEST_HOVER([[
---@alias BatchAlias string|integer
---@type BatchAlias
local <?x?>
]], 'local x: BatchAlias')

TEST_HOVER([[local <?x?> = 0]], 'local x: 0')
TEST_HOVER([[local <?x?> = 1]], 'local x: 1')
TEST_HOVER([[local <?x?> = 1.25]], 'local x: 1.25')
TEST_HOVER([[local <?x?> = true]], 'local x: true')
TEST_HOVER([[local <?x?> = false]], 'local x: false')
TEST_HOVER([[local <?x?> = nil]], 'local x: nil')
TEST_HOVER([[local <?x?> = 'batch']], 'local x: \'batch\'')
TEST_HOVER([[local <?x?> = {}]], 'local x: {}')
TEST_HOVER([[local <?x?> = { a = 1 }]], 'local x: { a: 1 }')
TEST_HOVER([[local <?x?> = { 1, 2 }]], 'local x: {\n    [1]: 1,\n    [2]: 2,\n}')
TEST_HOVER([[local t = { v = 7 }; local <?x?> = t.v]], 'local x: 7')
TEST_HOVER([[local t = { nested = { v = 8 } }; local <?x?> = t.nested.v]], 'local x: 8')
TEST_HOVER([[
---@type number
local <?x?>
]], 'local x: number')

TEST_HOVER([[
---@type string
local <?x?>
]], 'local x: string')

TEST_HOVER([[
---@type boolean
local <?x?>
]], 'local x: boolean')

TEST_HOVER([[
---@type integer
local <?x?>
]], 'local x: integer')

TEST_HOVER([[
---@type number?
local <?x?>
]], 'local x: number | nil')

TEST_HOVER([[
---@type string[]
local <?x?>
]], 'local x: string[]')

TEST_HOVER([[
---@type integer[]
local <?x?>
]], 'local x: integer[]')

TEST_HOVER([[
---@type table<string, integer>
local <?x?>
]], 'local x: table<string, integer>')
TEST_HOVER([[
---@type { name: string, count: integer }
local <?x?>
]], 'local x: {\n    count: integer,\n    name: string,\n}')
TEST_HOVER([[
---@type [string, integer]
local <?x?>
]], 'local x: [string, integer]')
TEST_HOVER([[
---@alias BatchAlias string | integer
---@type BatchAlias
local <?x?>
]], 'local x: BatchAlias')

TEST_HOVER([[
---@class BatchA
---@field a integer
local <?x?>
]], 'local x: BatchA')
TEST_HOVER([[
---@class BatchParent
---@field parent integer
---@class BatchChild: BatchParent
---@field child string
local <?x?>
]], 'local x: BatchChild')
TEST_HOVER([[
---@param x number
local function f(x) end
print(<?f?>)
]], {
    'local f: function',
    'function f(x: number)',
})
TEST_HOVER([[
---@param x? number
local function f(x) end
print(<?f?>)
]], {
    'local f: function',
    'function f(x?: number)',
})
TEST_HOVER([[
---@return integer
local function f() end
local <?x?> = f()
]], 'local x: integer')
TEST_HOVER([[
---@return string
local function f() end
local <?x?> = f()
]], 'local x: string')
TEST_HOVER([[
---@return boolean
local function f() end
local <?x?> = f()
]], 'local x: boolean')
TEST_HOVER([[
---@generic T
---@param v T
---@return T
local function identity(v) end
local <?x?> = identity(42)
]], 'local x: 42')
TEST_HOVER([[
---@generic T
---@param v T
---@return T
local function identity(v) end
---@type string
local s
local <?x?> = identity(s)
]], 'local x: string')
TEST_HOVER([[
---@overload fun(x: integer): string
---@overload fun(x: string): integer
local function f(x) end
local <?x?> = f(1)
]], 'local x: string')
TEST_HOVER([[
---@overload fun(x: integer): string
---@overload fun(x: string): integer
local function f(x) end
local <?x?> = f('x')
]], 'local x: integer')
TEST_HOVER([[local <?x?> = 1 + 2]], 'local x: 3')
TEST_HOVER([[local <?x?> = 10 - 3]], 'local x: 7')
TEST_HOVER([[local <?x?> = 3 * 4]], 'local x: 12')
TEST_HOVER([[local <?x?> = 8 / 2]], 'local x: 4.0')
TEST_HOVER([[local <?x?> = 'a' .. 'b']], 'local x: string')
TEST_HOVER([[local <?x?> = 1 == 1]], 'local x: boolean')
TEST_HOVER([[local <?x?> = 1 < 2]], 'local x: boolean')
TEST_HOVER([[local <?x?> = not true]], 'local x: false')
TEST_HOVER([[local t = { a = 1, b = 2 }; local <?x?> = t.a]], 'local x: 1')
TEST_HOVER([[local t = { nested = { v = 3 } }; local <?x?> = t.nested.v]], 'local x: 3')
TEST_HOVER([[
local t = { [1] = 'x', [2] = 'y' }
local <?x?> = t[1]
]], 'local x: \'x\'')
TEST_HOVER([[local <?x?> = # { 1, 2, 3 }]], 'local x: integer')
TEST_HOVER([[
---@return integer, string
local function f() end
local x, <?y?> = f()
]], 'local y: string')
TEST_HOVER([[local function <?f?>() end]], 'local f: function')
TEST_HOVER([[function <?f?>(x) end]], {
    'global f: function',
    'function f(x: any)',
})
TEST_HOVER([[local t = {}; function t.<?m?>() end]], '(field) t.m: function')
TEST_HOVER([[local t = {}; function t:<?m?>() end]], '(method) t.m: function')

TEST_HOVER([[
---@param x number
local function f(x) end
print(<?f?>)
]], {
    'local f: function',
    'function f(x: number)',
})

TEST_HOVER([[
---@param x? number
---@return string
local function <?f?>(x) end
]], {
    'local f: function',
    'function f(x?: number)\n  -> string',
})

TEST_HOVER([[
---@return boolean
local function f()
    return true
end
local <?x?> = f()
]], 'local x: boolean')

TEST_HOVER([[
---@return 1
local function f()
    return 1
end
local <?x?> = f()
]], 'local x: 1')

TEST_HOVER([[
---@return 'ok'
local function f()
    return 'ok'
end
local <?x?> = f()
]], 'local x: \'ok\'')

TEST_HOVER([[
---@generic T
---@param v T
---@return T
local function identity(v) end
local <?x?> = identity(42)
]], 'local x: 42')

TEST_HOVER([[
---@generic T
---@param v T
---@return T
local function identity(v) end
---@type string
local s
local <?x?> = identity(s)
]], 'local x: string')

TEST_HOVER([[
local function <?f?>()
end
]], 'local f: function')

TEST_HOVER([[
function <?f?>(x)
end
]], {
    'global f: function',
    'function f(x: any)',
})

TEST_HOVER([[
local t = {}
function t.<?m?>() end
]], '(field) t.m: function')

TEST_HOVER([[
local t = {}
function t:<?m?>() end
]], '(method) t.m: function')

TEST_HOVER([[
local <?x?> = 1 + 2
]], 'local x: 3')

TEST_HOVER([[
local <?x?> = 10 - 3
]], 'local x: 7')

TEST_HOVER([[
local <?x?> = 3 * 4
]], 'local x: 12')

TEST_HOVER([[
local <?x?> = 8 / 2
]], 'local x: 4.0')

TEST_HOVER([[
local <?x?> = 'a' .. 'b'
]], 'local x: string')

TEST_HOVER([[
local <?x?> = 1 == 1
]], 'local x: boolean')

TEST_HOVER([[
local <?x?> = 1 < 2
]], 'local x: boolean')

TEST_HOVER([[
local <?x?> = not true
]], 'local x: false')

TEST_HOVER([[
local t = { a = 1, b = 2 }
local <?x?> = t.a
]], 'local x: 1')

TEST_HOVER([[
local t = { a = { b = 3 } }
local <?x?> = t.a.b
]], 'local x: 3')

TEST_HOVER([[
local t = { [1] = 'x', [2] = 'y' }
local <?x?> = t[1]
]], 'local x: \'x\'')

TEST_HOVER([[
local <?x?> = # { 1, 2, 3 }
]], 'local x: integer')

TEST_HOVER([[
---@overload fun(x: integer): string
---@overload fun(x: string): integer
local function f(x) end
local <?x?> = f(1)
]], 'local x: string')

TEST_HOVER([[
---@overload fun(x: integer): string
---@overload fun(x: string): integer
local function f(x) end
local <?x?> = f('x')
]], 'local x: integer')

TEST_HOVER([[
---@param x integer
local function f(x)
    return x
end
local <?x?> = f(1)
]], 'local x: integer')

TEST_HOVER([[
local function f()
    return 1, 'a'
end
local x, <?y?> = f()
]], 'local y: \'a\'')

TEST_HOVER([[
local function test1()
    return 1, 2, 3
end

local <?v?> = test1()
]], 'local v: 1')

TEST_HOVER([[
local function test1()
    return 1, 2, 3
end

local function <?test2?>()
    return test1()
end
]], {
    'local test2: function',
    'function test2()\n  -> 1\n  2. 2\n  3. 3',
})

test.require 'test.feature.hover.types'
test.require 'test.feature.hover.stdlib'
TEST_HOVER([[
---@class PrototypeFields
local mt

---@type integer
mt.x = 1
mt.y = true

---@type PrototypeFields
local other = {}
other.extra = false

---@type PrototypeFields
local <?t?>
]], {
    'local t: PrototypeFields',
    '(class) PrototypeFields {\n    x: integer,\n    y: true,\n}',
})
