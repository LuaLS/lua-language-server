-- [MIGRATED] 现行诊断回归区分确定的表字段缺失、实际表字段与 __index 的具体返回值。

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

-- [MIGRATED] 未调用闭包的外层读取、写入其他字段后的缺失，以及嵌套写入的中间表正反例已迁入。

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

-- [MIGRATED] 直接调用原型时，方法中的 self 不借用同类其他实例的独有字段。
