TEST_IMPL [[
local mt
mt.<!x!> = 1
print(mt.<?x?>)
]]

TEST_IMPL [[
local mt = {}
function mt.<!draw!>() end
print(mt.<?draw?>)
]]

TEST_IMPL [[
local mt = {
    <!draw!> = <!function () end!>,
}
print(mt.<?draw?>)
]]

TEST_IMPL [[
local mt = {
    <!draw!> = <!function () end!>,
}
mt.<?draw?>()
]]

TEST_IMPL [[
mt.<!x!> = 1
mt.<!x!> = 2
print(mt.<?x?>)
]]

TEST_IMPL [[
local t = {}
t.<!x!> = 1
local alias = t
alias.<?<!x!>?> = 2
]]

TEST_IMPL [[
local t = {}
t.a = {}
function t.a.<!run!>() end
local alias = t.a
print(alias.<?run?>)
]]

TEST_IMPL [[
local first, second = { x = 1 }, { <!x!> = 2 }
print(first.x, second.<?x?>)
]]
