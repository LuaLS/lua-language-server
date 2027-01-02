TEST_FRAME([[
--!include type
---@class PacketData
---@class Packet
---@field body PacketData
---@field dynamic any
---@param text string
local function decode(text) end
---@param packet Packet
local function receive(packet)
    local raw = packet.body
    if type(<?raw?>) ~= 'string' then return end
    decode(<?raw?>)
end
---@param packet Packet
local function dynamic(packet)
    local raw = packet.dynamic
    if type(raw) ~= 'string' then return end
    decode(<?raw?>)
end
]], function (marks, uri)
    for i, expected in ipairs { 'PacketData', 'never', 'string' } do
        local hover = assert(ls.feature.hover(uri, marks['?'][i][1]))
        lt.assertEquals(hover.items[1].label, 'local raw: ' .. expected)
    end
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        assert(diagnostic.code ~= 'type-param-mismatch', diagnostic.message)
    end
end)

TEST_FRAME([[
--!include type
--!include assert
---@alias Payload number | string | boolean | table | nil
---@param callback? fun(value: Payload - nil, tag?: string)
---@return Payload | nil
local function decode(callback) end
---@param t table
local function entries(t) end
local function dec(v, tag)
    if tag == 'custom' then return <?v?>.id end
end
local result = decode(dec)
assert(type(<?result?>) == 'table')
local id = <?result?>.id
entries(<?result?>)
]], function (marks, uri)
    ---@async
    local function label(index)
        return assert(ls.feature.hover(uri, marks['?'][index][1])).items[1].label
    end
    lt.assertEquals(label(2), 'local result: Payload | nil')
    lt.assertEquals(label(3), 'local result: table')
    lt.assertEquals(label(4), 'local result: table')
    lt.assertEquals(label(1), '(parameter) v: number | string | boolean | table')
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'type-need-check-nil' and diag.code ~= 'type-param-mismatch', diag.message)
    end
end)

TEST_FRAME([[
--!include type
local kind = type
---@overload fun(v: function): table
---@overload fun(v: integer): table?
local function info(v) end
local function inspect(obj)
    local tp = kind(obj)
    if tp == 'nil' then return end
    if <?tp?> == 'function' then
        local result = info(<?obj?>)
        use(<?tp?>, result.what)
    elseif tp == 'table' then
        use(<?obj?>)
    end
end
]], function (marks, uri)
    ---@async
    local function hover(index)
        return assert(ls.feature.hover(uri, marks['?'][index][1])).items[1]
    end
    local test = hover(1)
    assert(test.description and test.description:find('obj', 1, true) and test.description:find('function', 1, true))
    local value = hover(2)
    lt.assertEquals(value.label, '(parameter) obj: function')
    assert(value.description and value.description:find('tp', 1, true) and value.description:find('9', 1, true))
    lt.assertEquals(hover(3).label, "local tp: 'function'")
    lt.assertEquals(hover(4).label, '(parameter) obj: table')
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'type-need-check-nil', diag.message)
    end
end)

TEST_FRAME([[
---@overload fun(x: number): 'num'
---@overload fun(x: string): 'text'
local function classify(x) end
---@param value number | string
local function show(value)
    local tag = classify(value)
    local spare
    if 'text' ~= <?tag?> then
        use(<?value?>)
    else
        use(<?value?>)
    end
end
]], function (marks, uri, scope)
    ---@async
    local function hover(index)
        return assert(ls.feature.hover(uri, marks['?'][index][1])).items[1]
    end
    local test = hover(1)
    assert(test.description and test.description:find('value', 1, true) and test.description:find('number', 1, true))
    lt.assertEquals(hover(2).label, '(parameter) value: number')
    lt.assertEquals(hover(3).label, '(parameter) value: string')
    for index = 2, 3 do
        local item = hover(index)
        assert(item.description and item.description:find('tag', 1, true) and item.description:find('8', 1, true))
    end
    local text = assert(scope:getDocument(uri)).text
    ls.file.setServerText(uri, (text:gsub('local spare', 'tag = other')))
    assert(scope:awaitSnapshot(uri))
    for index = 1, 3 do
        lt.assertEquals(hover(index).description, nil)
    end
end)

TEST_FRAME([[
---@class Base
local Base = {}
---@overload fun(self: Hero): true
---@overload fun(self: Base): false
function Base:isHero() return false end
---@class Unit: Base
---@field attack? fun(self: Unit)
local Unit = {}
---@class Hero: Unit
local Hero = {}
function Hero:attack() end
function Hero:counter() end
---@return boolean
function Hero:isHero() return true end
function Unit:act(target)
    if self:isHero() and target == nil then
        self:attack()
    else
        self:attack()
    end
end
]], function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local first, last = text:find('self:attack()', 1, true)
    assert(first and last)
    local other = assert(text:find('self:attack()', last + 1, true))
    ---@async
    local function checkHover(position, expected)
        local result = assert(ls.feature.hover(uri, position))
        assert(result.value:find(expected, 1, true), result.value)
    end
    checkHover(first, 'local self: Hero')
    checkHover(other, 'local self: Unit')
    ---@async
    local function hasCounter(position)
        for _, item in ipairs(ls.feature.completion(uri, position + 4)) do
            if item.label:match('^counter%f[%W]') then return true end
        end
        return false
    end
    lt.assertEquals(hasCounter(first), true)
    lt.assertEquals(hasCounter(other), false)
    local warnings = {}
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        if diagnostic.code == 'type-need-check-nil' then
            warnings[#warnings+1] = diagnostic.start
        end
    end
    lt.assertEquals(warnings, { other - 1 })
end, {
    ['Lua.diagnostics.neededFileStatus'] = { ['type-need-check-nil'] = 'Any' },
})

TEST_FRAME([=[
---@class Actor
---@field act? fun(self: Actor)
---@class Hero: Actor
local Hero = {}
function Hero:act() end
---@class Pet: Actor
---@generic T, C = any
---@param obj T
---@param name `C`
---@return Is<T, C>
local function hasClass(obj, name) end
---@param x Hero | Pet
local function inspect(x)
    if hasClass(x, 'Hero') then
        <?x?>:act()
    else
        <?x?>:act()
    end
end
]=], function (marks, uri, scope)
    scope:buildRoots({})
    local globals <close> = test.openBuiltin(scope, scope.roots[2].uri / 'tools.lua')
    for i, expected in ipairs { 'Hero', 'Pet' } do
        local hover = assert(ls.feature.hover(uri, marks['?'][i][1]))
        lt.assertEquals(hover.items[1].label, '(parameter) x: ' .. expected)
    end
    local warnings = {}
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        if diagnostic.code == 'type-need-check-nil' then
            warnings[#warnings+1] = diagnostic.start
        end
    end
    lt.assertEquals(warnings, { marks['?'][2][1] })
end, {
    ['Lua.diagnostics.neededFileStatus'] = { ['type-need-check-nil'] = 'Any' },
})

TEST_FRAME([[
--!include type
---@alias Key string | number | boolean
---@param s string
local function accept(s) end
---@return Key?
local function fallback() end
---@param data table<integer, any>
---@param owner integer?
local function inspect(data, owner)
    local key = owner and data[1] or fallback()
    if type(key) ~= 'string' then return end
    accept(<?key?>)
    return function () accept(<?key?>) end
end
]], function (marks, uri)
    for _, mark in ipairs(marks['?']) do
        local hover = assert(ls.feature.hover(uri, mark[1]))
        lt.assertEquals(hover.items[1].label, 'local key: string')
    end
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        assert(diagnostic.code ~= 'type-param-mismatch', diagnostic.message)
    end
end)

TEST_FRAME([[
--!include type
--!include assert
---@class Position
---@field x number
---@field y number
local Position = {}
---@param x number
---@param y number
---@return number
---@overload fun(self: Position, pos: Position): number
function Position:distance(x, y)
    if type(x) == 'table' then
        return self:distance(x.x, x.y)
    end
    return <?y?> - self.y
end
---@type fun(): ...[number, number] | Position
local f
local x, y = f()
if type(x) == 'table' then return end
local delta = <?y?> - x
local a, b = f()
assert(type(a) == 'number')
local dz = <?b?> - 2
---@param opt? number
local function subtract(opt)
    return opt <?-?> 1
end
]], function (marks, uri)
    local found = {}
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        if diagnostic.code == 'type-invalid-operator' then
            found[#found+1] = diagnostic.start
        end
    end
    lt.assertEquals(found, { marks['?'][4][1] })
    for i, expected in ipairs { '(parameter) y: number', 'local y: number', 'local b: number' } do
        local hover = assert(ls.feature.hover(uri, marks['?'][i][1]))
        lt.assertEquals(hover.items[1].label, expected)
    end
end)

TEST_FRAME([[
---@overload fun(event: 'say', data: string)
---@overload fun(event: 'hit', data: integer)
local function receive(event, data)
    if event == 'say' then
        local text = data:upper()
    else
        local amount = data + 1
    end
end
receive('hit', 1)
receive('say', 'hi')
receive('say', <?1?>)
]], function (marks, uri)
    local found = {}
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        if diagnostic.code == 'type-param-mismatch' then
            found[#found+1] = diagnostic.start
        end
    end
    lt.assertEquals(found, { marks['?'][1][1] })
end)
