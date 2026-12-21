local factory = [[
---@declareclass name
---@param name string
local function define(name) end
---@class Base
---@overload fun(): self
local Base = define('Base')
---@class More
---@overload fun(): self
local More = define('More')
---玩家
---@class Player: Base, More
---@overload fun(id: integer): self
local Player = define('Player')
---@private
Player.LOCAL_PLAYER = Player(1)
Player.visible = 42
]]

TEST_HOVER(factory .. [[
---@type Player
local player
return <?player?>.visible
]], function (hover)
    assert(hover)
    lt.assertEquals(hover.items[1].label, 'local player: Player')
    lt.assertEquals(#hover.items, 2, hover.value)
    assert(hover.items[2].label:find('visible', 1, true), hover.value)
    assert(not hover.value:find('LOCAL_PLAYER', 1, true), hover.value)
end)

TEST_HOVER(factory .. [[
return <?Player?>
]], function (hover)
    assert(hover)
    assert(hover.value:find('function (id: integer)', 1, true), hover.value)
    local _, count = hover.value:gsub('function %(%)', '')
    lt.assertEquals(count, 1, hover.value)
    assert(hover.value:find('玩家\n\n---', 1, true), hover.value)
end)

TEST_HOVER(factory .. [[
---@type Player & fun(flag: boolean): string
local player
return <?player?>
]], function (hover)
    assert(hover)
    assert(hover.value:find('function (flag: boolean)', 1, true), hover.value)
end)

TEST_HOVER([[
---@class Callable
---@overload fun(id: integer): self
---@type Callable
local f
return <?f?>
]], function (hover)
    assert(hover)
    assert(hover.value:find('function (id: integer)', 1, true), hover.value)
end)

TEST_HOVER([[
---本地计时器
---支持异步创建或回调
---同步创建时会同步回调
---@class Timer
---@overload fun(seconds: number): self
---@type Timer
local timer
return <?timer?>
]], function (hover)
    assert(hover)
    assert(hover.value:find('同步创建时会同步回调\n\n---', 1, true), hover.value)
end)

TEST_HOVER([[
---@declareclass name
---@param name string
local function define(name) end
---@class Handle
---@operator call(string): self
local Handle = define('Handle')
---@type Handle
local instance
return <?instance?>
]], function (hover)
    assert(hover)
    assert(hover.value:find('function (', 1, true) and hover.value:find('string', 1, true), hover.value)
end)

local stored = [[
---@class Animal
---@field name string
---@class Dog: Animal
---@field breed string
---@class Home
---@field (narrow) pet Animal
---@type Home
local home
---@param dog Dog
local function update(dog)
    home.pet = dog
end
]]

TEST_HOVER(stored .. [[
return home.<?pet?>
]], function (hover)
    assert(hover)
    assert(hover.items[1].label:find('Dog', 1, true), hover.value)
end)

TEST_FRAME(stored .. [[
return home.pet.<??>
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'breed' then found = true end
    end
    assert(found, 'home.pet.breed')
end)

TEST_FRAME(stored .. [[
home.pet = 'bad'
]], function (_, uri)
    local mismatches = 0
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-assign-mismatch' then
            mismatches = mismatches + 1
        end
    end
    lt.assertEquals(mismatches, 1)
end, {
    ['Lua.diagnostics.neededFileStatus'] = { ['type-assign-mismatch'] = 'Any' },
})
