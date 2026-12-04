TEST_DEF [[
X.<!y!> = 1

print(X.<?y?>)
]]

TEST_DEF [[
local x = {}
x.<!y!> = 1

print(x.<?y?>)
]]

TEST_DEF [[
X.<!y!> = 1

local t = X

print(t.<?y?>)
]]

TEST_DEF [[
X.x.<!y!> = 1

local t = X.x

print(t.<?y?>)
]]

TEST_DEF [[
X.x.<!y!> = 1

local t = X

print(t.x.<?y?>)
]]

TEST_DEF [[
local a = { b = {} }
local t = a.b
t.<!c!> = 1
local before = a.b.<?c?>
a.b = { c = 2 }
return before, t.c, a.b.c
]]

TEST_DEF [[
local a = { b = {} }
local t = a.b
t.<!c!> = 1
a.b = { c = 2 }
return t.<?c?>
]]

TEST_DEF [[
local a = { b = {} }
local t = a.b
t.c = 1
a.b = { <!c!> = 2 }
return a.b.<?c?>
]]
