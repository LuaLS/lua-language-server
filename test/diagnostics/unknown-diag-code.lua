TEST [[
---@diagnostic disable-next-line: <!xxx!>
]]

TEST [[
---@diagnostic disable-next-line: luadoc-miss-default-value
---@param a number =
---@diagnostic disable-next-line: luadoc-vararg-default
---@param ... number = 18
---@diagnostic disable-next-line: default-type-mismatch
---@param b number = "bad"
local function f(a, b, ...) end
]]
