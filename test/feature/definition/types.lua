TEST_DEF [[
---@class <!A!>
---@class B : <?A?>
]]

TEST_DEF [[
---@class <!A!>
---@type <?A?>
]]

TEST_DEF [[
---@alias <!B!> string
---@type <?B?>
]]

TEST_DEF [[
---@class <!Class!>
---@param value <?Class?>
function f(value) end
]]
