local config = require 'config'

TEST [[
local <!function x()
end!>
]]

TEST [[
local x = <!function () end!>
]]

TEST [[
local x
x = <!function () end!>
]]

TEST [[
local <!function x()
end!>
local <!function y()
    x()
end!>
]]

TEST [[
local f = <!function () end!>
]]

TEST [[
local f;f = <!function () end!>
]]

TEST [[
local <!function f() end!>
]]

TEST [[
local <!function f()
    f()
end!>
]]


TEST [[
local <!function test()
end!>

local <!function foo ()
end!>
]]

config.add(nil, 'Lua.diagnostics.unusedLocalExclude', 'test_*')

TEST [[
local function helper() end
local function setup() helper() end
local function test_case() setup() end
local <!function unused() test_case() end!>
]]

TEST [[
local test_hook
test_hook = function () end
]]

config.remove(nil, 'Lua.diagnostics.unusedLocalExclude', 'test_*')

TEST [[
local <!function test_case() end!>
]]
