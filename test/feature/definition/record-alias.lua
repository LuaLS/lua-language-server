TEST_DEF [[
---@alias Record<V> { <!x!>: V }
---@type Record<A>
local value

---@class A: <!{}!>

value.<?x?>
]]

TEST_DEF [[
---@class Record<V>: { <!x!>: V }
---@type Record<A>
local value

---@class A: <!{}!>

value.<?x?>
]]
