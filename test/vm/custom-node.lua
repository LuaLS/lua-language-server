local parse = require 'parser'.parse
local vm = ls.vm.create(true)

local function expect(code, expected)
    local ast = parse(code)
    lt.assertEquals(ast.errors, {}, code)
    vm:publish('nodes.lua', ast)
    local value, complete = vm:getMainReturn('nodes.lua')
    assert(complete, code)
    value, complete = ls.vm.expandAliases(value)
    assert(complete, code)
    lt.assertEquals(ls.vm.viewValue(value), expected, code)
end

local selectTypes = [=[
--[[@@@ alias(transparent) Slice<I, T>
local start = c.args.I:literal()
local t = c.args.T
local n = t:len()
if not n then return c.type('any'):array() end
local result = {}
for i = start, n do
    result[#result+1] = t:get(i)
end
return c.tuple(result)
]]
---@type fun<I: integer, ...T>(start: I, ...T): (...Slice<I, T>)
local slice
local a, b, d = slice(2, true, false, nil, 'last')
]=]
expect(selectTypes .. 'return a', 'false')
expect(selectTypes .. 'return b', 'nil')
expect(selectTypes .. 'return d', '"last"')

local function query(input, expression, expected, result)
    expect([=[
--[[@@@ alias(transparent) Query<T>
local t = c.args.T
]=] .. expression .. [=[

]]
---@type Query<]=] .. input .. [=[>
local value
return ]=] .. (result or 'value'), expected)
end

query('[1, nil, nil]', 'return c.value(t:len())', '3')
query('integer[]', 'return c.value(t:len())', 'nil')
query('integer[]', 'return t:get(12)', 'integer')
query('integer[]', "local _, status = t:get(c.type 'integer') return c.value(status)", '"unknown"')
query('[1, nil]', 'return t:get(2) or c.value(false)', 'nil')
query('[1, nil]', 'local _, reason = t:get(3) return c.value(reason)', '"missing"')
query('table', "local _, reason = t:get('id') return c.value(reason)", '"unknown"')
query('{ get: false, id?: integer }', "return t:get('get')", 'false')
query('{ get: false, id?: integer }', "return t:get(c.value('id'))", 'integer | nil')
query('boolean', 'return c.value(c.tuple {}:len())', '0')
query('boolean', 'return c.tuple { t }:get(c.value(1))', 'boolean')
query('boolean', "return c.table { inner = c.table { id = t } }:get('inner'):get('id')", 'boolean')
query('boolean', "return t:array():get(1)", 'boolean')
query('boolean', "return c.value(false):fallback(t):literal() == false and t or c.value(0)", 'boolean')
query('{id: 1}', [=[
local value = t:fallback(c.table { name = c.value('item') })
local _, reason = value:raw():get('name')
if reason == 'missing' then return value:get('name') end
]=], '"item"')
query('{ id: integer, name: string }', [=[
local result = {}
for field in t:fields() do
    if field:matchesKey(c.value('id')) then
        result[1] = field:readonly():optional():required()
    end
end
return c.record(result):get('id')
]=], 'integer')
query('[1] | [2]', [=[
return t:every(function (branch)
    return branch:get(1)
end)
]=], '1 | 2')
query('integer', [=[
local record = c.record { c.field('a', t):optional() }
return record:get('a')
]=], 'integer | nil')

query('{ id: integer, name: string }', [=[
local result = {}
for field in c.fields(t) do
    if c.matchesKey(field, c.value('id')) then
        result[1] = c.required(c.optional(c.readonly(field)))
    end
end
return c.member(c.raw(c.record(result)), c.value('id'))
]=], 'integer')
query('false', 'return c.value(c.literal(t))', 'false')
query('[1]', 'local value, reason = c.member(t, 1) return c.value(value == nil and reason == nil)', 'true')
query('{ run: fun(): string }', "return c.signature(c.member(t, 'run'))", 'string', 'value()')
query('{ run: fun(): string }', "return t:get('run'):signature()", 'string', 'value()')

expect([=[
--[[@@@ alias(transparent) Inner
return c.table { key = c.value('id') }
]]
--[[@@@ alias(transparent) Outer<T>
local key = c.type('Inner'):get('key')
return c.args.T:get(key)
]]
---@type Outer<{ id: 17 }>
local result
return result
]=], '17')

do
    local ast = parse([=[
--[[@@@ alias(transparent) Cached<T>
if not cache.node then
    cache.node = c.value(false)
    return c.value(1)
end
for field in cache.node:fields() do
    return c.value(2)
end
return c.value(3)
]]
---@type Cached<1>
local first
---@type Cached<2>
local second
return first, second
]=])
    lt.assertEquals(ast.errors, {})
    vm:publish('cached.lua', ast)
    local first, complete = vm:getMainReturn('cached.lua')
    assert(complete)
    lt.assertEquals(ls.vm.expandAliases(first), 1)
    local statement = ast.first[ast.root]
    while ast.kind[statement] ~= 'return' do statement = ast.next[statement] end
    local second, ready = vm:evaluate('cached.lua', ast.next[ast.first[statement]])
    assert(ready)
    local _, resolved = ls.vm.expandAliases(second)
    assert(not resolved)
end
