TEST_DIAGNOSTIC [[
---@class A
---@field name string

---@return A | [A] | string | number | boolean | nil
local function g(x)
    return nil
end

---@return A | [A] | string | number | boolean | nil
local function f(source)
    local objs = {}
    objs[1] = g(source)
    return <?objs?>
end
f(1)
]] { 'return-type-mismatch' }

TEST_DIAGNOSTIC [[
---@class A
---@field name string

---@return A | [A] | string | number | boolean | nil
local function g(x)
    return nil
end

---@return A | [A] | string | number | boolean | nil
local function f(source)
    local obj = {
        name = g(source),
    }
    return obj
end
f(1)
]] { 'return-type-mismatch' }

-- 对照：没有 any 成员时必须报
TEST_DIAGNOSTIC [[
---@class NoAnyMemberNode
---@field n NoAnyMemberNode

---@param o NoAnyMemberNode
---@return string
local function f(o)
    return o.n
end
f({})
]] { 'return-type-mismatch' }
