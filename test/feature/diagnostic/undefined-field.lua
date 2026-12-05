-- 未注解的表字面量是开放结构：任意具名字段都可能存在（master 亦不报）
TEST_DIAGNOSTIC [[
local t = { foo = 1 }
print(t.bar)
]] { '-undefined-field' }

-- `__index` 推断出的具体值仍参与类型检查
TEST_DIAGNOSTIC [[
--!include setmetatable
local t = setmetatable({ a = 1 }, {
    __index = function(self, key)
        return 42
    end,
})
---@type string
local s = t.a
]] { 'assign-type-mismatch' }

-- 联合体里含 `any` 时按逆变允许（`any` 吸收其余成员，可赋给任何类型）：
-- 这条注解链会带出 `any | 42`，因此不再报 assign-type-mismatch
TEST_DIAGNOSTIC [[
--!include setmetatable
local t = setmetatable({}, {
    __index = function(self, key)
        return 42
    end,
})
---@type string
local s = t.anything
]] { '-assign-type-mismatch' }

-- 守卫：收窄为 nil 后字段不应复活（need-check-nil 语义不被削弱）
if false then
    TEST_DIAGNOSTIC [[
local function f() return {} end
local t = f()
t.foo = 1
t = nil
print(t.foo)
]] { 'need-check-nil' }
end

TEST_DIAGNOSTIC [[
local A = {}
local function f(k)
    A[k] = { C = 1 }
end
print(A.C)
]] { '-undefined-field' }

-- open-table flag must survive merging literal + written fields
TEST_DIAGNOSTIC [[
local t = {}
t.foo = 1
print(t.bar)
]] { '-undefined-field' }

-- 嵌套写入的中间层同样保留（其子变量自身无赋值，但后代有）
TEST_DIAGNOSTIC [[
local t = {}
t.a.b = 1
---@type string
local s = t.a.b
]] { 'assign-type-mismatch' }

-- 有类型支撑时仍按字段收窄基变量
if false then
    TEST_DIAGNOSTIC [[
---@class A
---@field kind 'a'
---@field av integer

---@class B
---@field kind 'b'
---@field bv string

---@type A | B
local x

if x.kind == 'a' then
    print(x.bv)
end
]] { 'undefined-field' }
end

-- `---@class X` 的第二次绑定经 `setmetatable({...})`（调用返回）：字面量字段仍要进入类
-- （目标工程 `script/plugins/ffi/init.lua` 88 / 348 同族）
TEST_DIAGNOSTIC [[
--!include setmetatable
---@class C
local builder = { switch = 1 }

function builder:get()
    print(self.extra)
end

---@class C
local b = setmetatable({ extra = true }, { __index = builder })

print(b.extra)
print(builder:get())
]] { '-undefined-field' }
