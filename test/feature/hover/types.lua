TEST_HOVER([[
---@class A
---@class B
---@class C

---@type A|B|C
local <?x?> = class()
]], 'local x: A | B | C')

TEST_HOVER([[
---@overload fun<T: truly>(v: T): T
---@overload fun(v: falsy): never
local function f(v) end
local <?x?> = f(false)
]], 'local x: never')
