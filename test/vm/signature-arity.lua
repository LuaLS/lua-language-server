local snapshot = require 'parser'
local returnRead = require 'test.vm.return-read'

local types = [[
---@class Entry<T>
local Entry = {}
---@class Pair<K, V>
local Pair = {}
---@alias Dict<K, V> { [K]: V }
---@alias Slot<V> V
---@alias(partial) Choice<A> A
---@alias(partial) Choice<A, B, C> [A, B, C]
---@class Default<T = integer>
local Default = {}
]]

local function publish(vm, uri, code, invalid)
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors > 0, not not invalid, code)
    vm:publish(uri, ast)
    return ast
end

---@async
local function check(code, expected)
    local vm = ls.vm.create()
    local ast = publish(vm, 'use', types .. code)
    local node = returnRead(ast)
    for _, label in ipairs(expected) do
        local value, known = vm:evaluate('use', node)
        lt.assertEquals(known, true, code)
        lt.assertEquals(ls.vm.viewValue(value), label, code)
        node = ast.next[node]
    end
end

check([[
---@overload fun(): string
---@param value Entry
---@return integer
local function read(value) end
return read(), read(1)
]], { 'string', 'integer' })

check([[
---@overload fun(value: Entry<string, number>): string
---@param x integer
---@param y integer
---@return boolean
local function run(x, y) end
return run(1), run(1, 2)
]], { 'string', 'boolean' })

check([[
---@param label string
---@return Entry, boolean, Dict<string, Entry<number, nil>>, integer
local function split(label) end
local a, b, c, d = split('ok')
return a, b, c, d
]], { 'any', 'boolean', 'any', 'integer' })

check([[
---@generic T
---@param label T
---@param broken Pair<T>
---@return Pair<T>, T
local function pick(label, broken) end
local a, b = pick(42, true)
return a, b
]], { 'any', '42' })

check([[
---@type fun<T>(label: T, bad: Pair<T>): Pair<T>, T
local pick
local a, b = pick(false, 1)
return a, b
]], { 'any', 'false' })

check([[
---@generic Entry
---@param first Entry
---@param other Pair<Entry>
---@return Entry
local function pass(first, other) end
return pass(57, false)
]], { '57' })

check([[
---@param bad Slot
---@param ... Entry
---@return Choice<boolean, integer>, string
local function get(bad, ...) end
local a, b = get(1, 2, 3)
return a, b
]], { 'any', 'string' })

check([[
---@param broken Entry
---@return Default, Entry<integer>, MissingName<string>
local function read(broken) end
local a, b, c = read(false)
return a, b, c
]], { 'Default<integer>', 'Entry<integer>', 'MissingName<string>' })

do
    local vm = ls.vm.create()
    local source = 'declaration'
    local uri = 'caller'
    publish(vm, source, '---@class View<K, V>\n')
    local ast = publish(vm, uri, [[
---@return View<string>, number
local function make() end
local a, b = make()
return a, b
]])
    local first = returnRead(ast)
    local second = ast.next[first]
    local function expect(view) ---@async
        lt.assertEquals(ls.vm.viewValue(vm:evaluate(uri, first)), view)
        lt.assertEquals(ls.vm.viewValue(vm:evaluate(uri, second)), 'number')
    end
    expect('any')
    publish(vm, source, '---@class View<K, V = boolean>\n')
    expect('View<string, boolean>')
    publish(vm, source, '---@class View<K>\n')
    expect('View<string>')
    publish(vm, source, '---@class View<K, V>\n')
    expect('any')
end

for _, fragment in ipairs {
    'Pair<',
    'Pair<integer',
    'Pair<integer,',
    'Pair<Entry<string>',
} do
    local vm = ls.vm.create()
    local ast = publish(vm, 'editing', types .. '---@param x ' .. fragment .. [[

---@return string
local function read(x) end
return read(1)
]], true)
    local node = assert(next(assert(ast.incompleteTypeArguments)))
    lt.assertEquals(ast.kind[node], 'cat-generic')
    lt.assertEquals(ast.data[ast.first[node]], 'Pair')
    local _, ready = vm:evaluate('editing', returnRead(ast))
    lt.assertEquals(ready, false, fragment)
end

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'nested', types .. [[
---@type fun(cb: fun(item: Entry, ok: boolean): integer, label: string): boolean
local run
return run
]])
    local value = vm:evaluate('nested', returnRead(ast))
    assert(ls.vm.isSignature(value))
    local inner = value.parameters[1].value
    assert(ls.vm.isSignature(inner))
    lt.assertEquals(inner.parameters[1].type, 'any')
    lt.assertEquals(inner.parameters[2].type, 'boolean')
    lt.assertEquals(inner.returns[1].type, 'integer')
    lt.assertEquals(value.parameters[2].type, 'string')
    lt.assertEquals(value.returns[1].type, 'boolean')
end

check([[
---@overload fun(x: string): string
---@param x Entry
---@return boolean
local function a(x) end
---@overload fun(x: Entry): boolean
---@param x string
---@return string
local function b(x) end
return a('text'), b('text'), a(true), b(true)
]], { 'string', 'string', 'boolean', 'boolean' })

check([[
---@alias BadCall<T> fun(x: Pair<T>, y: T): T
---@type BadCall<integer>
local invoke
---@type fun(first: integer): Choice<integer, string>, boolean
local split
local a, b = split(1)
return invoke(1, 2), a, b
]], { 'integer', 'any', 'boolean' })

check([[
---@return Choice<integer>, Choice<string, boolean, number>
local function pick() end
local first, second = pick()
return first, second
]], { 'Choice<integer>', 'Choice<string, boolean, number>' })

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'constraint', [[
---@alias IntegerOnly<T: integer> T
---@param x IntegerOnly<string>
---@return boolean
local function run(x) end
return run(3)
]])
    local _, ready = vm:evaluate('constraint', returnRead(ast))
    lt.assertEquals(ready, false)
end
