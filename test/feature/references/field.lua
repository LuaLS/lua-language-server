TEST_REF [[
local mt = {}
mt.<!x!> = 1
print(mt.<!x!>)
mt.<?<!x!>?> = 2
]]

TEST_REF [[
local mt = {}
mt.<!a!> = {}
mt.<!a!>.b = 1
print(mt.<?<!a!>?>.b)
]]

TEST_REF [[
local t = {
    <!k!> = 1,
}
print(t.<!k!>)
print(t.<?<!k!>?>)
]]

TEST_REF [[
y = {
    <?insert?> = 1,
}
]]

TEST_REF [[
local t = {}
t.<!x!> = 1
local alias = t
alias.<?<!x!>?> = 2
]]

TEST_REF [[
local t = {}
t.<!x!> = 1
local first = t
local second = first
first.<!x!> = 2
second.<?<!x!>?> = 3
]]

TEST_REF [[
local t = {}
t.a = {}
t.a.<!b!> = 1
local alias = t.a
print(alias.<?<!b!>?>)
]]

TEST_REF [[
local first, second = { x = 1 }, { <!x!> = 2 }
print(first.x, second.<?<!x!>?>)
]]

TEST_REF [[
SharedTableImpl = { sub = { <!run!> = function () end } }
SharedTableImpl.sub.<?<!run!>?>()
]]

TEST_REF [[
local obj = { run = 0, sub = { <!run!> = function () end } }
obj.sub.<?<!run!>?>()
]]

TEST_REF [[
local obj = { run = 0, sub = {} }
function obj.sub.<!run!>() end
obj.sub.<?<!run!>?>()
]]

TEST_REF [[
local obj = { [<!'run'!>] = function () end }
obj.<?<!run!>?>()
]]

TEST_REF [[
OuterNav = {}
OuterNav.run = 1
local _ENV = {}
OuterNav = {}
OuterNav.<!run!> = 2
print(OuterNav.<?<!run!>?>)
]]

TEST_REF [[
OuterNav = {}
OuterNav.<!run!> = 1
print(OuterNav.<?<!run!>?>)
local _ENV = {}
OuterNav = {}
OuterNav.run = 2
]]

TEST_REF [[
OuterNav.child = {}
OuterNav.child.<!run!> = 1
print(OuterNav.child.<?<!run!>?>)
]]

TEST_REF [[
local service = {}
service.<!run!> = 1
do
    local service = {}
    service.run = 2
end
print(service.<?<!run!>?>)
]]

TEST_REF [[
local service = { [<?<!'run'!>?>] = 1 }
service.<!run!> = 2
print(service.<!run!>)
]]

TEST_REF([[
local obj = { value = 1 }
obj.value = 2
return obj.<?<!value!>?>
]], false)

TEST_REF([[
local obj = { [<?'value'?>] = 1 }
obj['value'] = 2
return obj.<!value!>
]], false)

TEST_REF([[
local obj = {}
function obj:<?show?>() end
obj:<!show!>()
obj.<!show!>(obj)
]], false)

TEST_REF([[
SharedNav = { child = {} }
SharedNav.child = {}
SharedNav.<!child!>.value = 1
return SharedNav.<?<!child!>?>
]], false)

TEST_REF([[
SharedNav = {}
function SharedNav:<?show?>() end
SharedNav:<!show!>()
local alias = SharedNav
alias[<!'show'!>]()
]], false)
