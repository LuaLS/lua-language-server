TEST_HOVER([[
global answer
answer = 42
print(<?answer?>)
]], '42')

TEST_HOVER([[
---@type string | integer
local value
print(<?value?>)
]], 'string | integer')

TEST_HOVER([[
local source = 1
local value = source
print(<?value?>)
]], '1')
