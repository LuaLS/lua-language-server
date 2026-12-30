local parse = require 'parser'.parse
local vm = ls.vm.create()

local function publish(uri, text)
    local ast = parse(text)
    lt.assertEquals(ast.errors, {}, text)
    vm:publish(uri, ast)
    return ast
end

local function reader(body, input, suffix, uri)
    uri = uri or 'use'
    local ast = publish(uri, (input or '') .. '\nlocal function f(obj)\n' .. body .. '\nreturn obj\nend\n' .. (suffix or ''))
    local result
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' then result = ast.first[node] end
    end
    local target = assert(result)
    return function (expected) ---@async
        local value, complete = vm:evaluate(uri, target)
        assert(complete, body)
        lt.assertEquals(ls.vm.viewValue(value), expected, body)
    end
end

local unit = [[
---@class Unit
local Unit = {}
function Unit:getOwner() end
function Unit:getAbility() end
]]
local calls = [[
obj:getOwner()
obj:getAbility()
]]
local check = reader(calls)
check('any')
publish('unit', unit)
check('Unit~')
publish('conflict', [[
---@class Player
local Player = {}
function Player:getAbility() end
function Player:getOwner() end
]])
check('any')
vm:publish('conflict', nil)
check('Unit~')
publish('unrelated', [[
local other = {}
function other:getOwner() end
function other:getAbility() end
]])
check('Unit~')
vm:publish('unrelated', nil)
assert(vm:releaseValues())
check('Unit~')
vm:setTypeRootResolver(function (uri)
    return { priority = uri == 'use' and -1 or 0 }
end)
check('any')
vm:setTypeRootResolver(function () return { priority = 0 } end)
check('Unit~')
publish('unit', (unit:gsub('class Unit', 'class(local) Unit')))
check('any')
vm:publish('unit', nil)
check('any')

reader(calls, unit)('Unit~')
reader(calls, [[
---@class Unit
---@field getOwner fun(self: Unit)
---@field getAbility fun(self: Unit)
]])('any')
local single = 'obj:getAbility()'
reader(single, unit)('Unit~')
reader('obj:getOwner()\nobj:getOwner()', unit)('Unit~')
reader(single, unit .. '---@param obj any')('any')
reader(single, unit, 'f(1)')('1')
reader(single, unit .. [[
---@class string
---@field getAbility fun(self: string)
]])('string~')
reader(single, [[
---@class Unit
---@field getAbility fun(self: Unit)
]])('any')
reader(single, [[
---@class Unit
local Unit = {}
---@private
function Unit:getAbility() end
]])('any')
reader(single, [[
---@class Unit
local Unit = {}
Unit.getAbility = 1
]])('any')
reader(single, [[
---@class Codec
local Codec = {}
---@param bytes string
function Codec.getAbility(bytes) end
]])('any')
reader(single, [[
---@class Util
local Util = {}
function Util.getAbility() end
]])('any')
reader(single, [[
---@class Codec
local Codec = {}
---@param bytes string
function Codec.getAbility(bytes) end
---@class Unit
local Unit = {}
---@param receiver Unit
function Unit.getAbility(receiver) end
]])('Unit~')
reader(single, [[
---@class Unit
local Unit = {}
---@overload fun(receiver: Unit)
---@param bytes string
function Unit.getAbility(bytes) end
]])('Unit~')

local outside = reader(single)
local inside = reader(single, (unit:gsub('class Unit', 'class(local) Unit')), nil, 'local')
outside('any')
inside('Unit~')
assert(vm:releaseValues())
inside('Unit~')
outside('any')
vm:publish('local', nil)

local one = reader(single, unit)
local both = reader(calls, nil, nil, 'both')
one('Unit~')
publish('rival', [[
---@class Player
local Player = {}
function Player:getAbility() end
]])
one('any')
both('Unit~')
vm:publish('rival', nil)
one('Unit~')
vm:publish('both', nil)
reader(calls .. 'obj:unknown()', unit)('any')
reader('obj:unknown()\n' .. calls, unit)('any')
reader(calls, [[
---@class Unit
local Unit = {}
Unit.getAbility = function (self) end
Unit.getOwner = function (self) end
]])('Unit~')
reader(calls, unit .. '---@param obj any')('any')
reader(calls, unit .. '---@param obj number')('number')
reader(calls, unit, 'f(1)')('1')
reader(calls .. 'obj = 1', unit)('1')
reader(calls, unit .. [[
---@class string
---@field getAbility fun(self: string)
---@field getOwner fun(self: string)
]])('string~')
reader(calls, [[
---@class Unit
local Unit = {}
function Unit:getOwner() end
---@private
function Unit:getAbility() end
]])('any')
reader(calls, [[
---@class Unit
local Unit = {}
function Unit:getOwner() end
Unit.getAbility = 1
]])('any')
reader(calls, [[
---@class Unit
---@field getAbility fun(self: Unit)
local Unit = {}
function Unit:getOwner() end
]])('Unit~')
reader(calls, [[
---@class Base
local Base = {}
function Base:getOwner() end
---@class Unit: Base
local Unit = {}
function Unit:getAbility() end
]])('Unit~')
reader(calls, [[
---@declareclass name
---@param name string
local function define(name) end
local unit = define('Unit')
function unit:getOwner() end
function unit:getAbility() end
]])('Unit~')

local function crowded(n, commonOnly)
    local writes = {}
    for i = 1, n do
        writes[#writes+1] = 'function Other{}:getOwner() end' % { i }
        if not commonOnly then
            writes[#writes+1] = 'function Other{}:getAbility() end' % { i }
        end
    end
    publish('other', table.concat(writes, '\n'))
end
do
    local factory = unit .. [[
---@return any, any
local function lookup() end
]]
    local inferred = reader([[
local obj = lookup()
obj:getAbility()
]], factory)
    inferred('Unit~')
    publish('rival', [[
---@class Player
local Player = {}
function Player:getAbility() end
]])
    inferred('any')
    vm:publish('rival', nil)
    inferred('Unit~')
    reader([[
local obj = resolve()
obj:getOwner()
]], unit .. [[
---@generic T
---@param name? T
---@return T
local function resolve(name) end
]])('any')
    reader([[
local _, obj = resolve()
obj:getOwner()
]], unit .. [[
---@generic T
---@param name? T
---@return T, any
local function resolve(name) end
]])('Unit~')
    reader([[
local obj = lookup()
if not obj then return end
obj:getOwner()
]], factory)('Unit~')
    reader([[
local obj = lookup()
if obj and obj:getOwner() then
    obj:getAbility()
end
]], factory .. [[
---@class Rival
local Rival = {}
function Rival:getOwner() end
]])('Unit~')
    reader([[
local obj = lookup()
obj:getOwner()
]], unit .. [[
---@return any | nil
local function lookup() end
]])('Unit~ | nil')
    reader([[
local obj = lookup()
obj:getOwner()
]], unit .. [[
---@return any | false
local function lookup() end
]])('Unit~ | false')
    reader([[
local obj = lookup()
obj:getOwner()
]], unit .. [[
---@return any | string
local function lookup() end
]])('any | string')
    reader([[
local _, obj = lookup()
local function use()
    obj:getOwner()
end
]], factory)('Unit~')
    reader([[
local obj = lookup()
obj:getAbility()
obj:unknown()
]], factory)('any')
    reader([[
---@type any
local obj = lookup()
obj:getOwner()
]], factory)('any')
    reader([=[
local obj = lookup() --[[@as any]]
obj:getOwner()
]=], factory)('any')
    reader([[
local obj = lookup()
local function change()
    obj = lookup()
end
obj:getAbility()
]], factory)('any')
    reader([[
local obj = lookup()
obj:getAbility()
obj = lookup()
]], factory)('any')
    reader([[
local obj = lookup()
do
    local obj = lookup()
    obj:getAbility()
end
]], factory)('any')
    reader([[
local obj = 42
obj:getAbility()
]], factory)('42')
    reader([[
local obj = lookup()
---@cast obj any
obj:getAbility()
]], factory)('any')
    reader([[
local obj = lookup()
obj:getOwner()
]], unit .. [[
---@return unknown
local function lookup() end
]])('unknown')
    local ast = publish('iterator', unit .. [[
---@return any
local function nextItem() end
for item in nextItem do
    item:getAbility()
    return item
end
]])
    local checked = false
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' then
            local target = assert(ast.first[node])
            local value, complete = vm:evaluate('iterator', target)
            assert(complete)
            lt.assertEquals(ls.vm.viewValue(value), 'Unit~')
            local binding = assert(vm:getBindings('iterator')).definitions[target]
            local declared = vm:evaluateDeclaration('iterator', assert(binding))
            lt.assertEquals(ls.vm.viewValue(declared), 'Unit~')
            checked = true
        end
    end
    assert(checked)
    vm:publish('iterator', nil)
end
do
    local pack = { n = 2, alternatives = { { n = 2, 1, 'ok' }, { n = 1, false } } }
    local weak = ls.vm.speculatePack(pack)
    lt.assertEquals(ls.vm.viewValue(ls.vm.selectPackValue(weak, 2)), '("ok"?)~')
    lt.assertEquals(ls.vm.viewValue(ls.vm.selectPackValue(weak, 3)), 'nil~')
    lt.assertEquals(ls.vm.viewValue(ls.vm.selectPackValue(pack, 3)), 'nil')
    lt.assertEquals(ls.vm.viewValue(ls.vm.selectPackValue(pack, 2)), '"ok" | nil')
end

do
    local tuple = ls.vm.createTuple { n = 2, 1, false }
    local known = assert(ls.vm.expandSequence(tuple, true))
    local weak = assert(ls.vm.expandSequence(ls.vm.speculate(tuple), true))
    lt.assertEquals(ls.vm.viewValue(known[2]), 'false')
    lt.assertEquals(ls.vm.viewValue(weak[2]), 'false~')
    lt.assertEquals(ls.vm.viewValue(ls.vm.selectPackValue(weak, 3)), 'nil~')
    local names = ls.vm.createArray(ls.vm.typeValue('string'))
    local array = assert(ls.vm.expandSequence(ls.vm.speculate(names), true))
    lt.assertEquals(ls.vm.viewValue(ls.vm.selectPackValue(array, 3)), 'string~')
end
publish('unit', unit)
local after = reader(calls)
local owner = reader('obj:getOwner()', nil, nil, 'owner')
crowded(32)
owner('any')
after('any')
assert(not vm.graphs.other)
crowded(32, true)
after('Unit~')
crowded(31)
owner('Unit~')
after('Unit~')
