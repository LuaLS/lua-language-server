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
    <?<!insert!>?> = 1,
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

TEST_REF [[
local rows = { { <?<!type!>?> = ENUM.VALUE1 }, { type = ENUM.VALUE1 } }
local first = rows[1]
print(rows[1].<!type!>, first.<!type!>, rows[2].type)
]]

TEST_REF([[
local rows = { { <?type?> = 1 }, { type = 2 } }
rows[1].type = 3
print(rows[1].<!type!>, rows[2].type)
]], false)

TEST_REF [[
local rows = { tag = {}, { type = 1 }, { <?<!type!>?> = 2 } }
print(rows[2].<!type!>, rows[1].type, rows.tag.type)
]]

TEST_REF [[
local data = { [key] = { <?type?> = 1 } }
print(data.a.type, data[key].type)
]]

TEST_REF [[
ENUM = { <?<!VALUE1!>?> = 1, VALUE2 = 2 }
local alias = ENUM
print(ENUM.<!VALUE1!>, alias.<!VALUE1!>)
do
    local ENUM = {}
    print(ENUM.VALUE1)
end
]]

TEST_FRAME([[
Rows = { data = { { <!type!> = 1 }, { type = 2 } } }
]], function (marks, uri, scope)
    local reader = scope.uri / 'nested-rows.lua'
    local text, uses = test.catch([[
local first = Rows.data[1]
print(first.<!type!>, Rows.data[2].type)
]], '!')
    local file <close> = ls.file.setServerText(reader, text)
    assert(scope:awaitSnapshot(reader))
    local offset = marks['!'][1][1]
    local reads = ls.feature.references(uri, offset, false)
    lt.assertEquals(#reads, 1)
    lt.assertEquals(reads[1].uri, reader)
    lt.assertEquals(reads[1].range, uses['!'][1])
    lt.assertEquals(#ls.feature.references(uri, offset, true), 2)
    scope.vm:publish(reader, nil)
end)

TEST_REF [[
local function read()
    local first, second = { data = { x = 1 } }, { data = { <?<!x!>?> = 2 } }
    return first.data.x, second.data.<!x!>
end
]]

TEST_REF [[
local parent = {
    run = function()
        local rows = { { <?<!type!>?> = 1 } }
        return rows[1].<!type!>
    end,
}
]]
