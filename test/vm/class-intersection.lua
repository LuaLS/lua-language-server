local vm = test.newIndexVM(true)
local uri = 'class-intersection.lua'
local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'
local ast = parse [[
---@class Rotation
---@field enabled boolean
---@class MyRotation
---@field name string
---@class Both: Rotation, MyRotation
---@class Other
---@class Box<T>
---@field value T
---@class Pair<K, V>
---@field left K
---@field right V
---@generic T
---@param name `T`
---@return T & Rotation
local function make(name) end
local result = make('MyRotation')
---@type Rotation, MyRotation, Both, Other
local base, own, both, other
---@type Rotation & MyRotation, MyRotation & Rotation & Other
local reverse, large
---@type Rotation & { tag: string }, MyRotation & Rotation & { tag: string }
local tagged, withTag
---@type Box<integer>, Box<string>
local int, text
---@type Box<integer> & Rotation, Box<string> & Rotation, Rotation & Box<integer>
local combined, wrong, swapped
---@type Pair<boolean, string> & Box<integer>
local mixed
return result, base, own, both, other, reverse, large, tagged, withTag,
    int, text, combined, wrong, swapped, mixed.left, mixed.right, mixed.value,
    result.enabled, result.name
]]
lt.assertEquals(#ast.errors, 0)
vm:publish(uri, ast)
local values = {}
local node = returnRead(ast)
while node do
    local value, complete = vm:evaluate(uri, node)
    assert(complete and value)
    values[#values+1] = value
    node = ast.next[node]
end
lt.assertEquals(#values, 19)
local result, base, own, both, other, reverse, large, tagged, withTag,
      int, text, combined, wrong, swapped = table.unpack(values, 1, 14)
for _, testType in ipairs { ls.vm.canCast, ls.vm.isSubtype } do
    lt.assertEquals(testType(result, base), true)
    lt.assertEquals(testType(result, own), true)
    lt.assertEquals(testType(result, other), false)
    lt.assertEquals(testType(base, result), false)
    lt.assertEquals(testType(own, result), false)
    lt.assertEquals(testType(both, result), true)
    lt.assertEquals(testType(result, reverse), true)
    lt.assertEquals(testType(large, reverse), true)
    lt.assertEquals(testType(reverse, large), false)
    lt.assertEquals(testType(result, tagged), false)
    lt.assertEquals(testType(withTag, tagged), true)
    lt.assertEquals(testType(withTag, result), true)
    lt.assertEquals(testType(result, withTag), false)
    lt.assertEquals(testType(combined, int), true)
    lt.assertEquals(testType(combined, text), false)
    lt.assertEquals(testType(combined, wrong), false)
    lt.assertEquals(testType(combined, swapped), true)
end
lt.assertEquals(ls.vm.sameTypeMember(combined, wrong), false)
lt.assertEquals(ls.vm.viewValue(combined), 'Box<integer> & Rotation')
lt.assertEquals(ls.vm.viewValue(withTag), 'MyRotation & Rotation & { tag: string }')
for offset, expected in ipairs { 'boolean', 'string', 'integer', 'boolean', 'string' } do
    lt.assertEquals(ls.vm.viewValue(values[14 + offset]), expected)
end
