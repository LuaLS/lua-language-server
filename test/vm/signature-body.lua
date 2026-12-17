local parse = require 'parser'.parse
local uri = 'body.lua'
local vm = ls.vm.create()

local function publish(text)
    local ast = parse(text)
    lt.assertEquals(#ast.errors, 0, text)
    vm:publish(uri, ast)
    return ast
end

local function expect(text, expected)
    publish(text)
    local value, complete = vm:getMainReturn(uri)
    lt.assertEquals(complete, true, text)
    lt.assertEquals(ls.vm.viewValue(value), expected, text)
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
expect("---@type string | table\nlocal x\n" .. reset, 'string | table')
expect(contract .. wrapper .. calls .. reset, 'string | table')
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

local function signature(text)
    publish(text .. '\nreturn get')
    local fn = vm:getMainReturn(uri)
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
