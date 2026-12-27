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

TEST_IMPL [[
ServiceImpl = {}
function ServiceImpl.<!run!>() end
local copy = ServiceImpl
local read = copy.run
copy.run()
ServiceImpl.<?run?>()
]]

TEST_IMPL [[
local service = {}
service.<!run!> = 1
do
    local service = {}
    service.run = 2
end
print(service.<?run?>)
]]

TEST_IMPL [[
local service = {}
service[<!'run'!>] = 1
print(service.<?run?>)
]]

TEST_IMPL [[
local api = {}
api.<!run!> = 1
print(api[<?'run'?>])
]]

TEST_IMPL [[
local service = {}
service.run = 1
local part = service
part = {}
part.<!run!> = 2
print(part.<?run?>)
]]

TEST_IMPL [[
SharedTableImpl = { sub = { <!run!> = <!function () end!> } }
SharedTableImpl.sub.<?run?>()
]]

TEST_IMPL [[
local obj = { run = 0, sub = { <!run!> = <!function () end!> } }
obj.sub.<?run?>()
]]

TEST_IMPL [[
local obj = { run = 0, sub = {} }
function obj.sub.<!run!>() end
obj.sub.<?run?>()
]]

TEST_IMPL [[
local obj = { [<!'run'!>] = <!function () end!> }
obj.<?run?>()
]]

TEST_IMPL [[
OuterNav = {}
OuterNav.run = 1
local _ENV = {}
OuterNav = {}
OuterNav.<!run!> = 2
print(OuterNav.<?run?>)
]]

TEST_IMPL [[
OuterNav = {}
OuterNav.<!run!> = 1
print(OuterNav.<?run?>)
local _ENV = {}
OuterNav = {}
OuterNav.run = 2
]]

TEST_IMPL [[
OuterNav.child = {}
OuterNav.child.<!run!> = 1
print(OuterNav.child.<?run?>)
]]

TEST_IMPL [[
GlobalNav = {}
GlobalNav.<!run!> = 1
_ENV.GlobalNav.<?run?>()
]]

TEST_IMPL [[
local service = { [<?<!'run'!>?>] = <!function () end!> }
service.<!run!> = 2
print(service.run)
]]
