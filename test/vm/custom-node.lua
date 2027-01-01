local parse = require 'parser'.parse
local vm = ls.vm.create(true)

---@async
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

expect([=[
--[[@@@function lua()
return false
]]
--[[@@@ alias(transparent) Context<T>
return lua.args.T
]]
---@type Context<42>
local value
return value
]=], '42')

expect([=[
--[[@@@function checkScope()
return X == nil
]]
--[[@@@ alias(transparent) Direct<X, Y = X>
assert(checkScope())
assert(X == lua.args.X and X == lua.args[1])
assert(Y == lua.args.Y and Y == lua.args[2])
local function read()
    return X:literal()
end
local X = lua.value(false)
assert(X:literal() == false and read() == 42)
return Y
]]
---@type Direct<42>
local value
return value
]=], '42')

expect([=[
--[[@@@ alias(transparent) Conflict<lua, api, args, string, _ENV>
assert(lua == api.lua and args == lua.args)
assert(type(string) == 'table' and string.sub('ok', 1) == 'ok')
assert(lua.args.lua == lua.args[1] and lua.args.api == lua.args[2])
assert(lua.args.args == lua.args[3] and lua.args.string == lua.args[4])
return lua.args._ENV
]]
---@type Conflict<1, 2, 3, 4, 5>
local value
return value
]=], '5')

expect([=[
---@alias Mode 'find'|'match'
--[[@@@ alias(transparent) Capture<P: string|number, M: Mode, B: boolean = false, I: integer = 1>
assert(P:literal() == 'text' and M:literal() == 'match')
assert(B:literal() == false and I:literal() == 1)
return P
]]
---@type Capture<'text', 'match'>
local value
return value
]=], '"text"')

local selectTypes = [=[
--[[@@@ alias(transparent) Slice<I, T>
local start = lua.args.I:literal()
local t = lua.args.T
local n = t:len()
if not n then return lua.type('any'):array() end
local result = {}
for i = start, n do
    result[#result+1] = t:get(i)
end
return lua.tuple(result)
]]
---@type fun<I: integer, ...T>(start: I, ...T): (...Slice<I, T>)
local slice
local a, b, d = slice(2, true, false, nil, 'last')
]=]
expect(selectTypes .. 'return a', 'false')
expect(selectTypes .. 'return b', 'nil')
expect(selectTypes .. 'return d', '"last"')

---@async
local function query(input, expression, expected, result)
    expect([=[
--[[@@@ alias(transparent) Query<T>
local t = lua.args.T
]=] .. expression .. [=[

]]
---@type Query<]=] .. input .. [=[>
local value
return ]=] .. (result or 'value'), expected)
end

query('integer', 'return lua.value(lua == api.lua and c == nil and api.c == nil)', 'true')
query('[1, nil, nil]', 'return lua.value(t:len())', '3')
query('{ [2]: string, [1]: false }', 'return lua.value(t:len())', '2')
query('{ [2]: string, [1]: false }', 'return t:slice(1)', '[false, string]')
query('{ [1]: false }', 'return t:slice(1)', '[false]')
query('{ [1]: integer, [3]: string }', 'return lua.value(t:len())', 'nil')
query('{ [1]: string, [1]: integer }', 'return lua.value(t:slice(1) == nil)', 'true')
query('{ [0]: integer }', 'return lua.value(t:len())', 'nil')
query('{ [1]?: string }', 'return lua.value(t:len())', 'nil')
query('{ [1]: string? }', 'return lua.value(t:len())', 'nil')
query('{ [1]: unknown }', 'return lua.value(t:len())', 'nil')
query('{ [1]: unknown | integer }', 'return lua.value(t:len())', 'nil')
query('{ [1]: false | integer }', 'return lua.value(t:len())', '1')
query('{ [1]: never }', 'return lua.value(t:len())', 'nil')
query('{ [1]: integer, [2147483647]: boolean }', 'return lua.value(t:len())', 'nil')
query('{ [1]: any }', 'return lua.value(t:len())', 'nil')
query('{ [integer]: boolean }', 'return lua.value(t:slice(1) == nil)', 'true')
query('integer', 'return lua.value(t:slice(2) == nil)', 'true')
query('[1, nil, false, 4]', 'return t:slice(2, 3)', '[nil, false]')
query('[1, 2, 3]', 'return t:slice(-2)', '[2, 3]')
query('[1, 2, 3]', 'return t:slice(-20, 12)', '[1, 2, 3]')
query('[1, 2, 3]', 'return t:slice(0, 1)', '[1]')
query('[1, 2, 3]', 'return lua.value(t:slice(3, 2):len())', '0')
query('[1, 2, 3]', 'return lua.value(t:slice(4):len())', '0')
query('fun(id: integer, ...: string)', 'return t:parameters():slice(1, 1)', '[integer]')
query('fun(id: integer, ...: string)', 'return t:parameters():slice(5):get(1)', 'string')
query('fun(id: integer, ...: string)', 'return lua.value(t:parameters():slice(-2) == nil)', 'true')
query('integer', 'return lua.value(t:parameters() == nil)', 'true')
query('fun()', 'return lua.value(t:parameters():len())', '0')
query('fun(id: integer, ...: string)', 'return t:parameters():get(6)', 'string')
query('fun(id: integer, ...: string)', 'return t:parameters()', '[integer, ...: string]')
query('fun(id: integer, ...: string)', 'return lua.value(t:parameters():len())', 'nil')
query('integer[]', 'return lua.value(t:len())', 'nil')
query('integer[]', 'return t:get(12)', 'integer')
query('integer[]', "local _, status = t:get(lua.type 'integer') return lua.value(status)", '"unknown"')
query('[1, nil]', 'return t:get(2) or lua.value(false)', 'nil')
query('[1, nil]', 'local _, reason = t:get(3) return lua.value(reason)', '"missing"')
query('table', "local _, reason = t:get('id') return lua.value(reason)", '"unknown"')
query('{ get: false, id?: integer }', "return t:get('get')", 'false')
query('{ get: false, id?: integer }', "return t:get(lua.value('id'))", 'integer | nil')
query('boolean', 'return lua.value(lua.tuple {}:len())', '0')
query('boolean', 'return lua.tuple { t }:get(lua.value(1))', 'boolean')
query('boolean', "return lua.table { inner = lua.table { id = t } }:get('inner'):get('id')", 'boolean')
query('boolean', "return t:array():get(1)", 'boolean')
query('boolean', "return lua.value(false):fallback(t):literal() == false and t or lua.value(0)", 'boolean')
query('{id: 1}', [=[
local value = t:fallback(lua.table { name = lua.value('item') })
local _, reason = value:raw():get('name')
if reason == 'missing' then return value:get('name') end
]=], '"item"')
query('{ id: integer, name: string }', [=[
local result = {}
for field in t:fields() do
    if field:matchesKey(lua.value('id')) then
        result[1] = field:readonly():optional():required()
    end
end
return lua.record(result):get('id')
]=], 'integer')
query('[1] | [2]', [=[
return t:every(function (branch)
    return branch:get(1)
end)
]=], '1 | 2')
query('integer', [=[
local record = lua.record { lua.field('a', t):optional() }
return record:get('a')
]=], 'integer | nil')

query('{ id: integer, name: string }', [=[
local result = {}
for field in lua.fields(t) do
    if lua.matchesKey(field, lua.value('id')) then
        result[1] = lua.required(lua.optional(lua.readonly(field)))
    end
end
return lua.member(lua.raw(lua.record(result)), lua.value('id'))
]=], 'integer')
query('false', 'return lua.value(lua.literal(t))', 'false')
query('[1]', 'local value, reason = lua.member(t, 1) return lua.value(value == nil and reason == nil)', 'true')
query('{ run: fun(): string }', "return lua.signature(lua.member(t, 'run'))", 'string', 'value()')
query('{ run: fun(): string }', "return t:get('run'):signature()", 'string', 'value()')

expect([=[
--[[@@@ alias(transparent) Inner
return lua.table { key = lua.value('id') }
]]
--[[@@@ alias(transparent) Outer<T>
local key = lua.type('Inner'):get('key')
return lua.args.T:get(key)
]]
---@type Outer<{ id: 17 }>
local result
return result
]=], '17')

do
    local ast = parse([=[
--[[@@@ alias(transparent) Cached<T>
if not cache.node then
    cache.node = lua.value(false)
    return lua.value(1)
end
for field in cache.node:fields() do
    return lua.value(2)
end
return lua.value(3)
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
