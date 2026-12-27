local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'
local vm = ls.vm.create()
local uri = 'callbacks.lua'

---@async
local function check(code, expected, inputs)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    local function results() ---@async
        local values, complete = vm:evaluateReturns(uri, returnRead(ast))
        assert(complete and values, code)
        lt.assertEquals(values.n, #expected, code)
        for i, view in ipairs(expected) do
            lt.assertEquals(ls.vm.viewValue(values[i]), view, code)
        end
    end
    results()
    if not inputs then return end
    local count = 0
    for node, kind in ipairs(ast.kind) do
        local name = ast.data[node]
        if inputs[name] and (kind == 'param' or kind == 'read') then
            local value, complete
            if kind == 'param' then
                value, complete = vm:evaluateDeclaration(uri, node)
            else
                value, complete = vm:evaluate(uri, node)
            end
            lt.assertEquals(complete, true, code)
            lt.assertEquals(ls.vm.viewValue(value), inputs[name], code)
            count = count + 1
        end
    end
    lt.assertEquals(count, 4, code)
    results()
end

local api = [[
---@generic K, V
---@param step fun(): (K, V)
---@param pred fun(k: K, v: V): boolean
---@return fun(): (K, V)
local function filter(step, pred) end
---@generic K, V, R
---@param fn fun(k: K, v: V): R
---@param step fun(): (K, V)
---@return fun(): R
local function map(fn, step) end
---@type fun(): (string, integer)
local step
]]
local filtered = 'return filter(step, function(key, value) print(key, value) return true end)()'
local mapped = 'return map(function(key, value) print(key) return value end, step)()'
local inputs = { key = 'string', value = 'integer' }

check(api .. filtered, { 'string', 'integer' }, inputs)
check(api .. [[
---@type fun(key: string, value: number): boolean
local accept
return filter(step, accept)()
]], { 'string', 'integer' })
check(api .. [[
---@type fun(key: string, value: boolean): boolean
local wrong
return filter(step, wrong)()
]], { 'string', 'any' })

local function withStep(value)
    local code = api:gsub('type fun%(%)%: %(string, integer%)', 'type ' .. value)
    return code
end

local same = withStep('(fun(): string, integer) | (fun(): string, integer)')
check(same .. mapped, { 'integer' }, inputs)
check(same .. filtered, { 'string', 'integer' }, inputs)
local different = withStep('(fun(): string, integer) | (fun(): string, boolean)')
check(different .. mapped, { 'integer | boolean' }, { key = 'string', value = 'integer | boolean' })
check(different .. filtered, { 'string', 'integer | boolean' }, { key = 'string', value = 'integer | boolean' })
local short = withStep('(fun(): string, integer) | (fun(): string)')
check(short .. filtered, { 'string', 'integer | nil' }, { key = 'string', value = 'integer | nil' })

check(withStep('(fun(): string, integer) | false') .. filtered, { 'any', 'any' }, { key = 'any', value = 'any' })

check([[
---@generic T
---@param fn fun(value: T): T
---@return T
local function combine(fn) end
---@type fun(value: integer): integer
local same
return combine(same)
]], { 'integer' })

local sort = [[
---@overload fun(): fun(): (string, integer)
---@overload fun(): fun(): (string, integer)
local function sort() end
]]
local inline = mapped:gsub(', step%)', ', sort())')
check(api .. sort .. inline, { 'integer' }, inputs)
check(api .. sort .. mapped:gsub(', step%)', ', (sort()))'), { 'integer' }, inputs)
local mixed = sort:gsub('string, integer', 'number, integer', 1)
check(api .. mixed .. inline, { 'any' }, { key = 'any', value = 'any' })
local run = [[
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local run
]]
local forwarded = inline:gsub('map%(', 'run(run, map, ')
check(api .. sort .. run .. forwarded, { 'integer' }, inputs)
check(api .. mixed .. run .. forwarded, { 'any' }, { key = 'any', value = 'any' })

local shared = [[
local function pick(key, value) print(key) return value end
map(pick, step)
return run(run, map, pick, sort())()
]]
check(api .. sort .. run .. shared, { 'integer' }, { key = 'any', value = 'any' })
check(api .. mixed .. run .. shared, { 'any' }, { key = 'any', value = 'any' })

local function factory(parameter)
    return [[
---@generic T
---@param source ]] .. parameter .. '\n' .. [[
---@return T
local function make(source) end
]]
end

for _, parameter in ipairs { '(fun(i: integer): T) | T', 'T | (fun(i: integer): T)' } do
    local make = factory(parameter)
    check(make .. 'return make(function(i) return i end)', { 'integer' })
    check(make .. 'local function build(i) return i end\nreturn make(build)', { 'integer' })
    check(make .. 'return make(function() return "ok" end)', { '"ok"' })
    check(make .. 'return make(3)', { '3' })
    check(make .. 'return make(false)', { 'false' })
    check(make .. [[
---@type fun(i: integer): string
local generator
return make(generator)
]], { 'string' })
    check(make .. [[
---@type fun(i: string): boolean
local ordinary
return make(ordinary)
]], { 'function' })
end
for _, parameter in ipairs { 'T[] | T', 'T | T[]' } do
    check(factory(parameter) .. [[
---@type integer[]
local list
return make(list)
]], { 'integer' })
end
check([[
---@generic T, U
---@param item T | U
---@return T, U
local function make(item) end
return make(1)
]], { 'any', 'any' })

local callback = '(fun(i: integer): T)'
for _, parameter in ipairs {
    callback .. ' | T | T[]',
    'T | T[] | ' .. callback,
    'T[] | (' .. callback .. ' | T)',
    '(T[] | T) | ' .. callback,
} do
    local make = factory(parameter)
    check(make .. 'return make(function(i) return i end)', { 'integer' })
    check(make .. 'return make(false)', { 'false' })
    check(make .. [[
---@type string[]
local list
return make(list)
]], { 'string' })
end
for _, parameter in ipairs {
    'T | T[] | T[][]',
    'T[][] | T | T[]',
    'T[] | (T[][] | T)',
} do
    check(factory(parameter) .. [[
---@type integer[][]
local matrix
return make(matrix)
]], { 'integer' })
end
for _, parameter in ipairs {
    'T? | ' .. callback,
    callback .. ' | T?',
    'nil | T | ' .. callback,
    callback .. ' | nil | T',
    'T | (' .. callback .. ' | nil)',
} do
    check(factory(parameter) .. 'return make(function(i) return i end)', { 'integer' })
    check(factory(parameter) .. 'return make(nil)', { 'any' })
end
for _, parameter in ipairs {
    'T | (fun(i: string): T) | ' .. callback,
    callback .. ' | T | (fun(i: string): T)',
    'any | ' .. callback,
} do
    check(factory(parameter) .. 'return make(function(i) return i end)', { 'any' })
end

for _, parameter in ipairs { 'T | T[]', 'T[] | T' } do
    local constrained = factory(parameter):gsub('generic T', 'generic T: table')
    check(constrained .. [[
---@type integer[][]
local matrix
return make(matrix)
]], { 'integer[]' })
    check(constrained .. [[
---@type boolean[]
local vector
return make(vector)
]], { 'boolean[]' })
end
for _, parameter in ipairs { 'T | U', 'U | T' } do
    local choose = [[
---@generic T: integer, U: number
---@param source ]] .. parameter .. '\n' .. [[
---@return T, U
local function choose(source) end
]]
    check(choose .. 'return choose(1)', { '1', 'number' })
    check(choose .. 'return choose(2.5)', { 'integer', '2.5' })
end

for _, parameter in ipairs { 'table | T[]', 'T[] | table', 'T | T[] | table', 'T | (table | T[])' } do
    check(factory(parameter) .. [[
---@type integer[]
local list
return make(list)
]], { 'integer' })
end
for _, parameter in ipairs { 'T | number', 'number | T' } do
    local constrained = factory(parameter):gsub('generic T', 'generic T: integer')
    check(constrained .. 'return make(3)', { '3' })
    check(constrained .. 'return make(2.5)', { 'integer' })
    check(factory(parameter) .. 'return make(3)', { 'any' })
end
