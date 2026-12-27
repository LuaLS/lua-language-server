local parse = require 'parser'.parse

---@async
local function check(code, expected)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    local vm = ls.vm.create()
    vm:publish('iterator.lua', ast)
    local graph = assert(vm:getGraph('iterator.lua'))
    local count = 0
    for node, slot in pairs(graph.loopVariables) do
        count = count + 1
        local value, complete = vm:evaluateDeclaration('iterator.lua', node)
        lt.assertEquals(complete, expected ~= nil, code)
        if expected then
            lt.assertEquals(ls.vm.viewValue(value), expected[slot.index], code .. ast.data[node])
        end
    end
    lt.assertEquals(count, expected and #expected or 1, code)
end

check([[
---@generic T
---@param rows T[][]
---@return (fun(): integer, integer, T) | (fun(): T)
local function entries(rows) end
---@type string[][]
local rows
for key, column, value in entries(rows) do end
]], { 'integer | string', 'integer | nil', 'string | nil' })

check([[
---@alias Step (fun(): nil, string) | (fun(): false, integer)
---@type Step
local step
for flag, value in step do end
]], { 'false', 'integer' })

check([[
---@alias Done fun(): nil, boolean
---@type (fun(): string, false) | Done
local step
for key, value in step do end
]], { 'string', 'false' })

check([[
---@type (fun(): nil, string) | (fun(): nil, boolean)
local step
for key, value in step do end
]], { 'never', 'never' })

check([[
---@type fun(): nil, boolean
local step
for key, value in step do end
]], { 'never', 'never' })

check([[
---@type (fun<T>(state: T[], index?: integer): (integer, T)) | (fun(): nil, string)
local step
local list = { 1, 2 }
for key, value in step, list do end
]], { 'integer', '1 | 2' })

check([[
---@alias Stop nil
---@type (fun(): Stop, number) | (fun(): false, boolean)
local step
for key, value in step do end
]], { 'false', 'boolean' })

check([[
---@class Reader
---@operator call(): integer
local Reader = {}
---@type Reader | (fun(): string)
local step
for key in step do end
]], { 'integer | string' })

check([[
---@type (fun(): string) | boolean
local step
for key in step do end
]])

check([[
---@type (fun(): string)?
local step
for key in step do end
]])
