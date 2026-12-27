local parse = require 'parser'.parse
local uri = 'body.lua'
local vm = ls.vm.create()

local function publish(text)
    local ast = parse(text)
    lt.assertEquals(#ast.errors, 0, text)
    vm:publish(uri, ast)
    return ast
end

---@async
local function expect(text, expected)
    publish(text)
    local value, complete = vm:getMainReturn(uri)
    lt.assertEquals(complete, true, text)
    lt.assertEquals(ls.vm.viewValue(value), expected, text)
end

vm:publish('index.lua', parse(test.includeCodes.indexTable))
for _, parameter in ipairs { 'table<K, V>', '{ [K]: V }' } do
    local declaration = [[
---@generic K, V
---@param items ]] .. parameter .. '\n' .. [[
---@return K, V
local function entry(items) end
]]
    local typed = declaration .. [[
---@type table<string, integer>
local items
local key, value = entry(items)
]]
    expect(typed .. 'return key', 'string')
    expect(typed .. 'return value', 'integer')
    expect(declaration .. [[
local items = { x = 1 }
local alias = items
alias.x = 'new'
local _, value = entry(items)
items.x = false
return value
]], '"new"')
    expect(declaration .. [[
local items = { x = 1 }
---@type string
local name
items[name] = 'new'
local _, value = entry(items)
return value
]], 'any')
    expect(declaration .. [[
local items = { x = 1 }
local function change()
    items.x = false
end
change()
local _, value = entry(items)
return value
]], 'any')
    expect(declaration .. [[
local items = { config = { x = 1 } }
local function change()
    items.config.x = false
end
change()
return entry(items)
]], '"config"')
    for _, case in ipairs {
        { '{ 42 }', '1', '42' },
        { '{ x = false }', '"x"', 'false' },
        { '{ x = 42 }', '"x"', '42' },
    } do
        local literal, key, value = table.unpack(case)
        local direct = declaration .. 'local key, value = entry(' .. literal .. ')\n'
        local indirect = declaration .. 'local items = ' .. literal .. '\nlocal key, value = entry(items)\n'
        expect(direct .. 'return key', key)
        expect(direct .. 'return value', value)
        expect(indirect .. 'return key', key)
        expect(indirect .. 'return value', value)
    end
end
vm:publish('index.lua', nil)

local array = [[
---@generic T
---@param xs T[]
---@return T
local function first(xs) end
]]
expect(array .. [[
local xs = { 10, 20 }
---@type integer
local index
xs[index] = 'changed'
return first(xs)
]], 'any')
expect(array .. [[
local xs = { 10, 20 }
change(xs)
return first(xs)
]], 'any')
expect(array .. [[
local xs = { 10, 20 }
local alias = xs
change(xs)
return first(alias)
]], 'any')
expect(array .. 'return first({ 10, 20 })', '10 | 20')
expect(array .. [[
local xs = { 10, 20 }
return first(xs)
]], '10 | 20')

expect(array .. [[
local xs = { 10, 20 }
xs[1] = 30
return first(xs)
]], '30 | 20')

expect(array .. [[
---@param (readonly) list number[]
local function inspect(list) end
local xs = { 10, 20 }
inspect(xs)
print(xs[1])
local value = first(xs)
xs[1] = false
return value
]], '10 | 20')
expect(array .. [[
---@param (mutable) list number[]
local function change(list) end
local xs = { 10, 20 }
change(xs)
return first(xs)
]], 'any')

local matrix = [[
---@generic T
---@param xs T[][]
---@return T
local function first(xs) end
]]
expect(matrix .. 'return first({ { 1, 2 }, { 2, 3 } })', '1 | 2 | 3')
expect(matrix .. [[
local xs = { { 1, 2 }, { 2, 3 } }
return first(xs)
]], '1 | 2 | 3')
expect(matrix .. [[
local xs = { { 1, 2 }, { 2, 3 } }
xs[1][1] = 4
return first(xs)
]], '4 | 2 | 3')
for _, change in ipairs {
    'change(xs[1])',
    'local row = xs[1]; change(row)',
    'local function mutate() xs[1][1] = false end; mutate()',
} do
    expect(matrix .. 'local xs = { { 1, 2 } }\n' .. change .. '\nreturn first(xs)', 'any')
end

for _, parameter in ipairs { 'T[] | (fun(): T)', '(fun(): T) | T[]' } do
    local declaration = [[
---@generic T
---@param source ]] .. parameter .. '\n' .. [[
---@return T
local function first(source) end
]]
    expect(declaration .. [[
local items = { 10, 20 }
return first(items)
]], '10 | 20')
    expect(declaration .. [[
---@type integer[]
local items
return first(items)
]], 'integer')
    expect(declaration .. [[
---@type fun(): integer
local get
return first(get)
]], 'integer')
end

local nested = [[
---@generic T
---@param source T[] | T[][]
---@return T
local function element(source) end
]]
expect(nested .. [[
---@type integer[]
local items
return element(items)
]], 'integer')
expect(nested .. [[
---@type integer[][]
local items
return element(items)
]], 'integer')
expect(nested:gsub('T%[%] | T%[%]%[%]', 'T[][] | T[]') .. [[
---@type integer[][]
local items
return element(items)
]], 'integer')

local recursive = [[
local function build(depth, width)
    if depth == 0 then return 1 end
    local t = {}
    for i = 1, width do
        t[i] = build(depth - 1, width)
    end
    return t
end
local data = build(5, 8)
local leaf = build(0, 8)
]]
expect(recursive .. 'return data', 'table')
expect(recursive .. 'return leaf', '1')
expect(recursive .. 'return build(0, missing())', '1')
local second = [[
local function pick(_, depth)
    if depth == 0 then return 1 end
    return 2
end
]]
expect(second .. 'return pick(missing(), 0)', '1')
expect(second .. 'local function pair() return 8, 0 end return pick(pair())', '1')

local choose = [[
local function choose(value)
    if 'ok' ~= value then return false, 'missing' end
    return true, 42
end
]]
expect(choose .. "local _, x = choose('ok') return x", '42')
expect(choose .. "local _, x = choose('bad') return x", '"missing"')
expect(choose .. "---@type string\nlocal key\nlocal _, x = choose(key) return x", '"missing" | 42')
expect(choose .. "local key = 'ok' return choose(key)", 'true')
expect(choose:gsub("'ok'", "'no'") .. "return choose('ok')", 'false')
expect(choose .. "return choose('ok')", 'true')
expect([[
local function f(v)
    if v == false then return 2 end
end
return f(false)
]], '2')
expect([[
local function f(v)
    if v == false then return 2 end
end
local x = f(true)
return x
]], 'nil')
expect([[
local function f(v, other)
    v = other
    if v == 0 then return 2 end
    return 3
end
return f(0, 1)
]], '2 | 3')
expect([[
---@return integer
local function f(v)
    if v == 0 then return 2 end
    return 3
end
return f(0)
]], 'integer')
expect([[
local obj = {}
function obj:read(v)
    if v == -1 then return 2 end
    return 3
end
return obj:read(-1)
]], '2')

expect([[
local function pick(k, value)
    if k == 'stop' then return 0, value end
    if k == 'start' then return 1, value end
    return 2, value
end
local code, data = pick('start', 'go')
return data
]], '"go"')
expect([[
local function pick(k, flag)
    if k == 'stop' then return 0 end
    if flag then return 1 end
    return 2
end
---@type boolean
local flag
return pick('start', flag)
]], '1 | 2')
expect([[
local function f(v)
    local function reset() v = 0 end
    reset()
    if v == 0 then return 2 end
    return 3
end
return f(1)
]], '2 | 3')
expect([[
local function f(v)
    if v == 'a' then return 2 end
    return 3
end
---@type any
local v
return f(v)
]], '2 | 3')

do
    local copy = [[
---@class Vector
---@return Vector
local function make() end
local function copy(p)
    return p and make() or nil
end
local a = copy({})
local b = copy(nil)
]]
    expect(copy .. 'return a', 'Vector')
    expect(copy .. 'return b', 'nil')
    expect(copy .. 'return copy(unresolved())', 'Vector | nil')
    expect(copy .. '---@type boolean\nlocal p\nreturn copy(p)', 'Vector | nil')
    expect(copy .. '---@type falsy\nlocal p\nreturn copy(p)', 'nil')
    expect(copy .. '---@type truly\nlocal p\nreturn copy(p)', 'Vector')
    expect(copy .. 'return copy(false)', 'nil')
    expect(copy .. 'return copy()', 'Vector | nil')
    expect(copy .. 'return copy(0)', 'Vector')
    expect(copy .. 'return copy("")', 'Vector')
    expect(copy .. '---@type Vector?\nlocal p\nreturn copy(p)', 'Vector | nil')
    expect(copy .. '---@type any\nlocal p\nreturn copy(p)', 'Vector | nil')
    expect(copy .. '---@type Vector\nlocal p\nreturn copy(p)', 'Vector')
    expect(copy .. 'local _, x = copy({}), copy(nil) return x', 'nil')
    expect(copy .. 'local _, x = copy(nil), copy({}) return x', 'Vector')
    expect(copy:gsub('return p and make%(%) or nil', 'if not p then return nil end return make()') .. 'return a', 'Vector')
    expect(copy:gsub('return p and make%(%) or nil', 'if not p then return nil end return make()') .. 'return b', 'nil')
    expect(copy:gsub('return p and', 'p = replacement return p and') .. 'return a', 'Vector | nil')
    expect(copy:gsub('return p and', '---@cast p any\n    return p and') .. 'return a', 'Vector | nil')
    expect([[
local function pick(a, b)
    if a and b then return 1 end
    return 2
end
return pick(true, true)
]], '1 | 2')
    expect(copy:gsub('return p and', 'local function reset() p = nil end return p and') .. 'return a', 'Vector | nil')
    expect(copy:gsub('local function copy', '---@return Vector?\nlocal function copy') .. 'return a', 'Vector | nil')
    expect([[
---@return string?
local function name() end
local function pick(p) return p and name() or 42 end
return pick(true)
]], 'string | 42')
    expect([[
local function pick(p) return p and false or 42 end
return pick(true)
]], '42')
    expect([[
local function pick(p) return p and 42 end
return pick(false)
]], 'false')
    expect([[
local function pick(p) return p or 42 end
return pick(0)
]], '0')
    expect([[
local function pick(p) if p then return 42 end end
local a = pick(false)
return a
]], 'nil')
    expect([[
local function pick(p) if p then return 42 end end
return pick(true)
]], '42')
    expect([[
local t = {}
function t:pick(_, p)
    if p then return true, 42 end
    return false, 'empty'
end
local function pair() return 0, false end
local _, result = t:pick(pair())
return result
]], '"empty"')
    expect([[
local function pick(p)
    if not p then return false, 'empty' end
    return true, 42
end
local _, result = pick({})
return result
]], '42')
end

do
    local source = [[
---@class Point
---@return Point
local function make() end
local function copy(p) return p and make() or nil end
---@class Unit
---@field origin fun(self: Unit): Point
local M = {}
]]
    local launch = [[
function M:launch(target, position)
    local first = position or (enabled and target:origin())
    if not first then return end
    local initial = copy(first)
    local later = copy(target:origin())
    return initial, later
end
]]
    local target = '---@param target Unit\n'
    local typed = target .. '---@param position? Point\n'
    for _, params in ipairs { '', target, typed } do
        local ast = publish(source .. params .. launch)
        local checked = 0
        for i, kind in ipairs(ast.kind) do
            local argument = kind == 'call' and ast.next[ast.first[i]]
            if argument and ast.kind[argument] == 'read' and ast.data[argument] == 'first' then
                local value, complete = vm:evaluate(uri, argument)
                lt.assertEquals(complete, params ~= '', params)
                if params == typed then lt.assertEquals(ls.vm.viewValue(value), 'Point') end
                checked = checked + 1
            elseif kind == 'read' and (ast.data[i] == 'initial' or ast.data[i] == 'later') then
                local value, complete = vm:evaluate(uri, i)
                lt.assertEquals(complete, true)
                lt.assertEquals(ls.vm.viewValue(value), params ~= '' and 'Point' or 'Point | nil', params)
                checked = checked + 1
            end
        end
        lt.assertEquals(checked, 3)
    end
end

local getter = [[
local function get(data) return data.id end
local a = get { id = 42 }
local b = get { id = 'text' }
]]
expect(getter .. 'return a', '42')
expect(getter .. 'return b', '"text"')
expect(getter .. 'return get { id = false }', 'false')
expect(getter .. [[
---@type { id: integer }
local row
return get(row)
]], 'integer')

local contract = [[
---@overload fun<T: truly, ...R>(v: T, ...R): (T, ...R)
---@overload fun(v: falsy, msg?: any, ...): never
---@narrow v
local function check(v, ...) end
---@overload fun(v: string): 'text'
---@overload fun(v: table): 'map'
local function classify(v) end
]]
local wrapper = [[
local function verify(t, msg)
    return check(classify(t) == 'map', msg)
end
]]
local calls = [[
---@type string | table
local x
verify(x, 'bad')
local ok, msg = verify({}, 'message')
local _, omitted = verify({})
local _, flag = verify({}, false)
]]
for _, case in ipairs {
    { 'x', 'table' },
    { 'ok', 'true' },
    { 'msg', '"message"' },
    { 'omitted', 'nil' },
    { 'flag', 'false' },
} do
    expect(contract .. wrapper .. calls .. 'return ' .. case[1], case[2])
end
local reset = "x = 'after' return x"
expect("---@type string | table\nlocal x\n" .. reset, '"after"')
expect(contract .. wrapper .. calls .. reset, '"after"')
local uncertain = [[
---@type string | table
local x
if enabled then verify(x) end
return x
]]
expect(contract .. wrapper .. uncertain, 'string | table')
for _, shadow in ipairs {
    'local function check(value, msg) return value, msg end',
    'local function classify(t) return "map" end',
    '---@overload fun(v: string): "map"\n---@overload fun(v: table): "map"\nlocal function classify(v) end',
} do
    expect(contract .. shadow .. '\n' .. wrapper .. calls .. 'return x', 'string | table')
end
expect(contract .. wrapper .. calls .. 'return x', 'table')

---@async
local function signature(text)
    publish(text .. '\nreturn get')
    local fn = vm:getMainReturn(uri)
    assert(ls.vm.isSignature(fn))
    return ls.vm.signatureForDisplay(vm, fn)
end
for _, body in ipairs {
    'data.id = 0 return data.id',
    'return data[k]',
    'if cond then return data.id end return data.name',
    'return data.id, data',
} do
    local view = signature('local function get(data) ' .. body .. ' end')
    lt.assertEquals(view.projectedField, nil, body)
end
local explicit = signature([[
---@param data any
---@return number
local function get(data) return data.id end
]])
lt.assertEquals(explicit.parameters[1].type, 'any')
lt.assertEquals(explicit.returns[1].type, 'number')

local multi = [[
local function positive(value)
    return value > 0
end
positive(1)
positive(2)
]]
for _, tail in ipairs {
    '',
    'positive("skip")',
    'positive()',
    'local other = positive',
    'positive = function () end',
    '',
} do
    local ast = publish(multi .. tail)
    local expected = tail == '' and 'integer' or 'any'
    for node, kind in ipairs(ast.kind) do
        if kind == 'param' then
            lt.assertEquals(ls.vm.viewValue(vm:evaluateDeclaration(uri, node)), expected, tail)
        elseif kind == 'function' then
            local fn = vm:evaluate(uri, node)
            assert(ls.vm.isSignature(fn))
            if fn.name == 'positive' then
                local view = ls.vm.signatureForDisplay(vm, fn)
                lt.assertEquals(view.parameters[1].type, expected, tail)
                lt.assertEquals(fn.parameters[1].type, 'any')
            end
        end
    end
end
expect([[
---@class Row
---@field id integer
---@type Row
local x
---@type Row
local y
local function read(row) return row.id + 0 end
local a = read(x)
local b = read(y)
return b
]], 'integer')
expect([[
local function same(x) return x end
local a = same(1)
local b = same(2)
return b
]], '2')

local captured = [[
---@class Resource
---@field enabled boolean
local function use(resource) return resource.enabled == true end
---@param value Resource
local function make(value)
    return function () use(value) end, function () use(value) end
end
]]
---@async
local function firstParameter(text)
    local ast = publish(text)
    for id, kind in ipairs(ast.kind) do
        if kind == 'param' then
            return ls.vm.viewValue(vm:evaluateDeclaration(uri, id))
        end
    end
end
lt.assertEquals(firstParameter(captured), 'Resource')
lt.assertEquals(firstParameter(captured:gsub('value Resource', 'value? Resource')), 'any')
lt.assertEquals(firstParameter(captured:gsub('return function', 'value = replacement return function')), 'any')

local forwarded = [[
---@param name string
---@return string
local function normalize(name) return name end
function formatName(value)
    return normalize(value)
end
]]
---@async
local function lastParameter(text)
    local ast = publish(text)
    for id = #ast.kind, 1, -1 do
        if ast.kind[id] == 'param' then
            return ls.vm.viewValue(vm:evaluateDeclaration(uri, id))
        end
    end
end
lt.assertEquals(lastParameter(forwarded), 'string')
lt.assertEquals(lastParameter(forwarded:gsub('return normalize', 'if flag then return normalize') .. 'end'), 'any')
lt.assertEquals(lastParameter(forwarded:gsub('function formatName', 'local function formatName') .. 'return formatName'), 'any')
lt.assertEquals(lastParameter(forwarded:gsub('name string', 'name? string')), 'any')
lt.assertEquals(lastParameter(forwarded:gsub('function formatName', '---@param value any\nfunction formatName')), 'any')

local preheat = publish(getter)
vm:getGraph(uri)
local visits = 0
ls.vm.prepareFunctionSignatures(vm, uri, function () visits = visits + 1 end)
ls.vm.prepareFunctionSignatures(vm, uri, function () visits = visits + 1 end)
lt.assertEquals(visits, 1)
for id, kind in ipairs(preheat.kind) do
    if kind == 'function' then
        lt.assertEquals(vm.values[uri][id].projectedField, 'id')
    end
end
publish(getter)
vm:getGraph(uri)
ls.vm.prepareFunctionSignatures(vm, uri, function ()
    publish('return 31')
end)
lt.assertEquals(vm:getMainReturn(uri), 31)

expect(getter .. [[
local data = { id = 1 }
data.id = 'updated'
return get(data)
]], '"updated"')

local shared = [[
---@overload fun<T: truly, ...R>(v: T, ...R): (T, ...R)
---@overload fun(v: falsy, msg?: any, ...): never
---@narrow v
function check(v, ...) end
---@overload fun(v: string): 'text'
---@overload fun(v: table): 'map'
function classify(v) end
]]
publish(wrapper .. calls .. 'return x')
for _, step in ipairs {
    { shared, 'table' },
    { 'function check(v) return v end', 'string | table' },
    { shared, 'table' },
} do
    vm:publish('shared.lua', parse(step[1]))
    local value, ready = vm:getMainReturn(uri)
    lt.assertEquals(ready, true)
    lt.assertEquals(ls.vm.viewValue(value), step[2])
end

require 'scope.meta-builder'
local basic = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/basic.lua'))
vm:publish('basic.lua', parse(New 'MetaBuilder' ('Lua 5.5', 'auto', 'utf-8'):compileFile(basic)))
local assertTable = [[
local function assertTable(t, msg)
    return assert(type(t) == 'table', msg)
end
---@type string | table
local x
assertTable(x)
local ok, omitted = assertTable({})
local _, msg = assertTable({}, false)
]]
expect(assertTable .. 'return x', 'table')
expect(assertTable .. 'return ok', 'true')
expect(assertTable .. 'return omitted', 'nil')
expect(assertTable .. 'return msg', 'false')
