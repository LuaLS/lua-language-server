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
