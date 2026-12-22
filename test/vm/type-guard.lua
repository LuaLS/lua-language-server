local parser = require 'parser'

local types = [[
---@class Unit
---@field attack? fun(self: Unit)
local Unit = {}
---@class Hero: Unit
local Hero = {}
function Hero:attack() end
---@class Knight: Hero
---@class Pet: Unit

---@overload fun(self: Hero): true
---@overload fun(self: Unit): false
function Unit:isHero() end
---@overload fun(self: Hero): 'hero'
---@overload fun(self: Pet): 'pet'
function Unit:kind() end
---@overload fun(value: Hero): true
---@overload fun(value: Pet): false
local function isHero(value) end
]]

local function check(source, expected)
    local vm = ls.vm.create()
    local ast = parser.parse(types .. source)
    lt.assertEquals(#ast.errors, 0, source)
    vm:publish('guard', ast)
    local found = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' and ast.first[node] then
            local value, complete = vm:evaluate('guard', ast.first[node])
            lt.assertEquals(complete, true, source)
            local members = ls.vm.asUnion(value) or { value, n = 1 }
            local names = {}
            for index = 1, members.n do
                names[index] = ls.vm.viewValue(members[index])
            end
            table.sort(names)
            found[#found+1] = table.concat(names, ' | ')
        end
    end
    lt.assertEquals(found, expected, source)
end

check([[
---@overload fun(v: number): 'num'
---@overload fun(v: string): 'text'
local function classify(v) end
---@param value any
local function test(value)
    if classify(value) ~= 'num' then return value end
    return value
end
]], { 'any', 'number' })

check([[
function Unit:test(other)
    if self:isHero() and other == nil then
        return self
    end
    return self
end
---@param unit Unit
local function test(unit)
    if not unit:isHero() then return unit end
    return unit
end
]], { 'Hero', 'table', 'Unit', 'Hero' })

check([[
---@param unit Knight | Pet
local function test(unit)
    if isHero(unit) then return unit end
    return unit
end
---@param unit Hero | Pet
local function method(unit)
    if unit:kind() == 'hero' then return unit end
    return unit
end
---@param unit Unit
local function explicit(unit)
    if Unit.isHero(unit) == true then return unit end
    return unit
end
]], { 'Knight', 'Pet', 'Hero', 'Pet', 'Hero', 'Unit' })

check([[
---@param unit Unit
local function incomplete(unit)
    if isHero(unit) then return unit end
    return unit
end
---@overload fun(value: Hero): true
---@overload fun(value: Unit): boolean
local function broad(value) end
---@param unit Unit
local function wide(unit)
    if broad(unit) then return unit end
    return unit
end
---@param unit Hero | Pet
local function tag(unit)
    if unit:kind() then return unit end
    return unit
end
]], { 'Unit', 'Unit', 'Unit', 'Unit', 'Hero | Pet', 'Hero | Pet' })

check([[
---@param unit Unit
---@param replacement Unit
local function changed(unit, replacement)
    if unit:isHero() then
        unit = replacement
        return unit
    end
    return unit
end
---@param unit Unit
local function saved(unit)
    local ok = unit:isHero()
    if ok then return unit end
    return unit
end
]], { 'Unit', 'Unit', 'Unit', 'Unit' })

check([[
---@param unit Knight | Pet
local function classify(unit)
    if unit:isHero() then return unit end
    return unit
end
---@param unit Hero | Pet
local function compare(unit)
    if 'hero' ~= unit:kind() then return unit end
    return unit
end
---@param unit Unit
local function negative(unit)
    if unit:isHero() == false then return unit end
    return unit
end
]], { 'Knight', 'Knight | Pet', 'Pet', 'Hero', 'Unit', 'Hero' })

check([[
---@overload fun(value: Hero): true
---@overload fun(value: Unit): 'other'
local function mixed(value) end
---@param unit Unit
local function truth(unit)
    if mixed(unit) then return unit end
    return unit
end
---@param box { value: Hero | Pet }
---@param replacement Hero | Pet
local function field(box, replacement)
    if isHero(box.value) then
        local before = box.value
        box.value = replacement
        if more then return before end
        return box.value
    end
    return box.value
end
]], { 'Unit', 'Unit', 'Hero', 'Hero | Pet', 'Pet' })

check(('---@overload fun(value: Hero): true\n'):rep(64) .. [[
---@overload fun(value: Unit): false
local function many(value) end
---@param unit Unit
local function test(unit)
    if many(unit) then return unit end
    return unit
end
]], { 'Unit', 'Unit' })

check([[
---@overload fun(value: Hero): true
---@overload fun(value: Unit): 'other'
local function mixed(value) end
---@param unit Unit
local function closure(unit)
    if mixed(unit) then
        local function capture()
            return unit
        end
    end
    if unit:isHero() then
        local function capture()
            return unit
        end
    end
end
---@param unit Unit
local function capturedWrite(unit)
    local function replace(other)
        unit = other
    end
    if unit:isHero() then
        replace(other)
        return unit
    end
end
]], { 'Unit', 'Hero', 'Unit' })

check([[
function Unit:test()
    if self:isHero() then return self end
    return self
end
---@overload fun(value: Hero): true
---@overload fun(value: Unit): false
---@return boolean
local function open(value) end
---@param unit Unit
local function test(unit)
    if open(unit) then return unit end
    return unit
end
]], { 'Hero', 'table', 'Unit', 'Unit' })
