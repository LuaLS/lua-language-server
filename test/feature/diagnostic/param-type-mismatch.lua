if false then
    TEST_DIAGNOSTIC [[
---@param x string
local function f(x) end
---@param x string?
local function check(x)
    return x and f(x)
end
]] { '-param-type-mismatch' }
end

if false then
    TEST_DIAGNOSTIC [[
---@param x string
local function f(x) end
---@param x string?
local function check(x)
    return not x or f(x)
end
]] { '-param-type-mismatch' }
end

if false then
    TEST_DIAGNOSTIC [[
---@param x string
local function f(x) end
---@param x string?
---@param y string?
local function check(x, y)
    return (x and y) and f(x) and f(y)
end
]] { '-param-type-mismatch' }
end

if false then
    TEST_DIAGNOSTIC [[
---@param x string
local function f(x) end
---@param t { value: string? }
local function check(t)
    return t.value and f(t.value)
end
]] { '-param-type-mismatch' }
end

-- [MIGRATED] 迭代器可选字段、重载的联合成员覆盖、可空表传入 pairs、跨函数数组写入及二元运算见 diagnostic-vm.lua。

-- 泛型 for 的第一个控制变量在循环体内恒非 nil（迭代器返回 `string?` 时不该带 nil）
if false then
    TEST_DIAGNOSTIC [[
---@return fun(): string?
local function each() end

---@param s string
local function needString(s) end

for s in each() do
    needString(s)
end
]] { '-param-type-mismatch' }
end

-- 经动态键读取得到的变量，其字面量字段在分支内仍应收窄
if false then
    TEST_DIAGNOSTIC [[
---@class S
---@field pattern? string

---@param s string
local function needString(s) end

---@param t S[]
---@param key string
local function f(t, key)
    local st = t[key]
    if st.pattern then
        needString(st.pattern)
    end
end
]] { '-param-type-mismatch' }
end

-- [MIGRATED] 未声明或其他类名的字符串字面量、字符串传给可选类形参见 diagnostic-vm.lua。

-- `---@cast x T` 之后按 T 使用
if false then
    TEST_DIAGNOSTIC [[
---@class A
---@field a integer

---@class B
---@field b integer

---@param x A
local function needA(x) end

---@param x A | B
local function f(x)
    ---@cast x A
    needA(x)
end
]] { '-param-type-mismatch' }

-- `---@cast x -T` 只去掉同名成员，T 的子类要保留
    TEST_DIAGNOSTIC [[
---@class Base
---@field id integer

---@class Derived: Base
---@field name string

---@param x Base | Derived
local function f(x, cond)
    if cond then
        ---@cast x -Base
        print(x.name)
    end
end
]] { '-undefined-field' }

-- else 分支里的 `---@cast` 也要生效（`else` 与首条语句之间的注解属于 else 块）
    TEST_DIAGNOSTIC [[
---@class A
---@field a integer

---@class B
---@field b integer

---@param x B
local function needB(x) end

---@param list (A | B)[]
local function f(list, cond)
    for _, x in ipairs(list) do
        if cond then
            print(x.a)
        else
            ---@cast x -A
            needB(x)
        end
    end
end
]] { '-param-type-mismatch' }

-- 条件里调用的参数要拿到短路收窄（`not x or f(x)` 里的 x 不该还带 nil）
    TEST_DIAGNOSTIC [[
---@param name string
---@param uri string
---@return boolean
local function isAlias(name, uri) end

---@param childName string?
---@param uri string
local function f(childName, uri)
    if childName == 'any' then
        return true
    end
    if not childName or isAlias(childName, uri) then
        return nil
    end
    return false
end
]] { '-param-type-mismatch' }

-- `goto` 守护：跳走的分支不落到 if 之后，守护后的实参不该还带 nil
    TEST_DIAGNOSTIC [[
---@param u string
---@return boolean
local function isOpen(u) end

---@param state string?
---@return boolean
local function f(state)
    if not state then
        goto CONTINUE
    end
    local ok = isOpen(state)
    ::CONTINUE::
    return ok
end
]] { '-param-type-mismatch' }

-- `break` / 循环里的 `goto continue` 守护同理
    TEST_DIAGNOSTIC [[
---@param u string
---@return boolean
local function isOpen(u) end

---@param state string?
local function f(state)
    for _ = 1, 3 do
        if not state then
            break
        end
        isOpen(state)
    end
    for _ = 1, 3 do
        if not state then
            goto CONTINUE
        end
        isOpen(state)
        ::CONTINUE::
    end
end
]] { '-param-type-mismatch' }

-- 内联 `--[[@as T]]` cast：作者用它覆盖推断出来的类型（实参位置）
    TEST_DIAGNOSTIC [==[
---@param s string
---@return integer
local function len(s) end

---@param v number|string
local function f(v)
    X = len(v --[[@as string]])
end
]==] { '-param-type-mismatch' }
end

-- 目标工程 tools/lua51.lua 的形状：`tonumber(v) or 0` 推出 number，用 cast 压回 integer
if false then
    TEST_DIAGNOSTIC [==[
---@param e string
---@param base? integer
---@return number?
local function tonumber(e, base) end

---@param code boolean|integer|nil
local function osExit(code) end

---@param v string
local function f(v)
    local code = tonumber(v) or 0
    osExit(code--[[@as integer]])
end
]==] { '-param-type-mismatch' }
end

-- [MIGRATED] number 默认值沿宽松转换不报；类字段含 any 与不含 any 的对照见 diagnostic-vm.lua。
