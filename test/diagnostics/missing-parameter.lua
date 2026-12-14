
TEST [[
local function x(a, b)
    return a, b
end
x(1)
]]

TEST [[
---@param a integer
---@param b integer
local function x(a, b)
    return a, b
end
<!x(1)!>
]]

TEST [[
---@param a integer
---@param b integer
local function x(a, b)
    return a, b
end
<!x()!>
]]

TEST [[
---@param a integer
---@param b integer
---@param ... integer
local function x(a, b, ...)
    return a, b, ...
end
x(1, 2)
]]

TEST [[
---@param a integer
---@param b integer
local function f(a, b)
end

f(...)
]]

TEST [[
---@param a integer
---@param b integer
local function f(a, b)
end

local function return2Numbers()
    return 1, 2
end

f(return2Numbers())
]]

TEST [[
---@param a integer
---@param b? integer
local function x(a, b)
    return a, b
end
x(1)
]]

TEST [[
---@param b integer?
local function x(a, b)
    return a, b
end
x(1)
]]

TEST [[
---@param b integer|nil
local function x(a, b)
    return a, b
end
x(1)
]]

TEST [[
local t = {}

function t:init() end

<!t.init()!>
]]

-- Default values in @param (with and without `?`) imply optionality
TEST [[
---@param name string
---@param age? number = 18
---@param limit number = math.huge
local function addPerson(name, age, limit)
    return name, age, limit
end
addPerson("Alice")
addPerson("Alice", 20)
addPerson("Alice", 20, 100)
<!addPerson()!>
]]

-- Default values in fun(...) and @overload imply optionality
TEST [[
---@type fun(x: number, y: number = 0): number
local f
f(1)
f(1, 2)
<!f()!>
]]

TEST [[
---@overload fun(name: string, age: number = 18)
---@param name string
---@param age? number = 18
local function greet(name, age) end
greet("Alice")
greet("Alice", 30)
<!greet()!>
]]

-- Generic functions (`@generic T` and `fun<T>`) with omitted-`?` default values
TEST [[
---@generic T
---@param x T
---@param fallback T = nil
---@return T
local function getOr(x, fallback)
    return x or fallback
end
getOr("hello")
getOr("hello", "world")
<!getOr()!>
]]

TEST [[
---@type fun<T>(x: T, y: T = nil): T
local f
f("a")
f("a", "b")
<!f()!>
]]
