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
