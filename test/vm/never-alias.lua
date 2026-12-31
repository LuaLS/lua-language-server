local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'
local vm = test.newIndexVM(true)

---@async
local function check(skip)
    local code = [=[
---@alias Skip never
---@alias Wrapped<T> T
--[[@@@ alias(transparent, local) Omit<T, N = never>
    return N
]]
---@class Dict
---@field [string] integer
---@class Create
---@overload fun(input: integer): Dict
---@overload fun(input: integer): ]=] .. skip .. [=[

local Create = {}
---@class Read
---@overload fun<K, V>(t: { [K]: V }): V
local Read = {}
return Read(Create(1))
]=]
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('main', ast)
    local value, ready = vm:evaluate('main', returnRead(ast))
    lt.assertEquals(ready, true, skip)
    lt.assertEquals(ls.vm.viewValue(value), 'integer', skip)
end

check('never')
check('Skip')
check('Wrapped<Skip>')
check('Omit<integer>')

local declarations = [[
---@alias Skip never
---@alias Some never | integer
---@alias Loop Loop
---@alias Unresolved Missing
---@type Skip, Some, Loop, Unresolved
local skip, some, loop, unresolved
return skip, some, loop, unresolved
]]
local ast = parse(declarations)
lt.assertEquals(#ast.errors, 0)
vm:publish('main', ast)
local node = returnRead(ast)
---@async
local function nextType()
    local value, ready = vm:evaluate('main', node)
    assert(ready and value)
    node = ast.next[node]
    return value
end
local skip, some, loop, unresolved = nextType(), nextType(), nextType(), nextType()
local normal = { 1, n = 1 }
local stopped = { 2, skip, n = 2 }
local merged = ls.vm.mergeReturnPacks { normal, stopped }
lt.assertEquals(#assert(merged.alternatives), 1)
lt.assertEquals(merged[1], 1)
lt.assertEquals(merged.n, 1)
for _, other in ipairs {
    { 2, some, n = 2 },
    { 2, loop, n = 2 },
    { 2, unresolved, n = 2 },
    { 2, skip, n = 2, variadic = true },
    { 2, false, n = 2 },
    { n = 0 },
} do
    local result = ls.vm.mergeReturnPacks { normal, other }
    lt.assertEquals(#assert(result.alternatives), 2)
end
local only = ls.vm.mergeReturnPacks { stopped, { skip, n = 1 } }
lt.assertEquals(#assert(only.alternatives), 2)
