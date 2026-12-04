TEST_DEF [[
_ENV.<!x!> = 1
print(<?x?>)
]]

TEST_DEF [[
---@class _G
_G = _ENV
_G.<!x!> = 1
print(<?x?>)
]]

TEST_DEF [[
---@class _G
_G = _ENV
<!x!> = 1
print(_G.<?x?>)
]]

TEST_DEF [[
---@class _G
_G = _ENV
local first = _G
local second = first
second.<!x!> = 1
print(<?x?>)
]]

TEST_DEF [[
---@class _G
_G = _ENV
local env = _G
env = {}
env.x = 1
print(<?x?>)
]]

TEST_DEF [[
---@class _G
_G = _ENV
do
    local _G = {}
    _G.x = 1
end
print(<?x?>)
]]

TEST_DEF [[
---@class _G
_G = _ENV
do
    local _ENV = { _G = {} }
    _G.x = 1
end
print(<?x?>)
]]

TEST_DEF [[
---@class _G
_G = _ENV
local env = _G
if condition then
    env = {}
end
env.x = 1
print(<?x?>)
]]

TEST_DEF [[
---@class DefinitionContributor
local prototype = {}
prototype.<!x!> = 1
---@type DefinitionContributor
local instance = {}
print(instance.<?x?>)
]]

TEST_DEF [[
---@class DefinitionContributor
local prototype = {}
---@type DefinitionContributor
local instance = {}
instance.x = 1
---@type DefinitionContributor
local other = {}
print(other.<?x?>)
]]

TEST_DEF [[
---@class DefinitionContributor
local prototype = {}
function prototype:<!run!>() end
---@type DefinitionContributor
local instance = {}
instance:<?run?>()
]]

-- TEST [[
-- <!rawset(_G, 'x', 1)!>
-- print(<?x?>)
-- ]]

-- 暂缓：当前 VM 字段求值不保留 `__index` 字段的来源位置，待通用来源查询设计后恢复。
--TEST_DEF [[
-----@generic T, MT
-----@param t T
-----@param mt MT
-----@return T & MT['__index']
--function setmetatable(t, mt) return end
--
--local mt = {}
--mt.__index = mt
--
--mt.<!xxx!> = 1
--
--obj = setmetatable({}, mt)
--value = obj.<?xxx?>
--]]

--TEST_DEF [[
--!include setmetatable
--local mt
--mt.__index = mt
--function mt:<!method1!>()
--end
--
--local obj = setmetatable({}, mt)
--obj:<?method1?>()
--]]

--TEST_DEF [[
--!include setmetatable
--local mt
--function mt:<!method1!>()
--end
--
--local obj = setmetatable({}, { __index = mt })
--obj:<?method1?>()
--]]

-- 不再支持在变量的引用中使用 setmetatable 操作。
-- 这会将引用转换为定义，为了搜索定义去检查引用性价比太差了。
-- 如果有必要，请使用 ---@class 系统。

--TEST [[
--local mt
--function mt:<!method1!>()
--end
--
--setmetatable(api, { __index = mt })
--api:<?method1?>()
--]]

--TEST [[
--local mt
--local api
--function mt:<!method1!>()
--end
--
--setmetatable(api, { __index = mt })
--api:<?method1?>()
--]]

-- TODO 不支持从方法内部找外部的赋值
--TEST [[
--local mt
--function mt:x()
--    self.<?init?>()
--end
--
--local obj, _ = setmetatable({}, { __index = mt })
--obj.<!init!> = 1
--obj:x()
--]]

-- TODO 不支持从方法内部找外部的赋值
--TEST [[
--local mt
--function mt:x()
--    self.<?init?>()
--end
--
--local obj = setmetatable({ <!init!> = 1 }, { __index = mt })
--obj:x()
--]]

-- TODO 不支持从方法内部找外部的赋值
--TEST [[
--local mt
--function mt:x()
--    self.a.<?out?>()
--end
--
--local obj = setmetatable({
--    a = {
--        <!out!> = 1,
--    }
--}, { __index = mt })
--obj:x()
--]]

--TEST_DEF [[
--!include setmetatable
--local sm = setmetatable
--local mt
--mt.__index = mt
--function mt:<!method1!>()
--end
--
--local obj = sm({}, mt)
--obj:<?method1?>()
--]]

TEST_DEF [[
--!include setmetatable
local mt = {}
function mt:<!x!>()
end

local obj = setmetatable({}, {__index = mt})
function obj:x()
end

mt:<?x?>()
]]

--TEST_DEF [[
--!include setmetatable
--local mt = {}
--function mt:<!x!>()
--end
--
--local obj = setmetatable({}, {__index = mt})
--function obj:<!x!>()
--end
--
--obj:<?x?>()
--]]

TEST_DEF [[
local mt = {}

mt.<!xx!> = 1

mt.yy = function (self)
    print(self.<?xx?>)
end
]]
