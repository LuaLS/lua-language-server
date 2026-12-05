if false then
    TEST_DIAGNOSTIC [[
---@param key string?
local function check(key)
    local target = {}
    if key then
        target[key:upper():gsub('-', '_')] = true
    end
end
]] { '-need-check-nil' }
end

if false then
    TEST_DIAGNOSTIC [[
---@param first { finish: integer }
---@param rest { finish: integer }[]?
---@param values { finish: integer }[]?
---@param value { finish: integer }?
local function check(first, rest, values, value)
    local lastValue = value
    local lastVar = first
    if rest then
        for i = 1, #rest do
            local n = rest[i]
            local v = values and values[i]
            lastValue = v or lastValue
            lastVar = n
        end
    end
    return lastValue and lastValue.finish or lastVar.finish
end
]] { '-need-check-nil' }

    TEST_DIAGNOSTIC [[
---@class shortCircuitGuard
---@field finish integer
---@param x shortCircuitGuard?
local function check(x)
    return x and x.finish
end
]] { '-need-check-nil' }
end

if false then
    TEST_DIAGNOSTIC [[
---@param has_seen table?
local function f(has_seen)
    if not has_seen then
        has_seen = {}
    end
    local x = has_seen[1]
end
]] { '-need-check-nil' }

    TEST_DIAGNOSTIC [[
---@param has_seen table?
local function f(has_seen)
    if has_seen == nil then
        has_seen = {}
    end
    local x = has_seen[1]
end
]] { '-need-check-nil' }

    TEST_DIAGNOSTIC [[
---@type table?
local t
if not t then
    t = {}
end
t.x = 1
local y = t.x
]] { '-need-check-nil' }
end

-- 短路：`or` 右侧只在左侧为假时求值，此时左侧已确定非 nil
if false then
    TEST_DIAGNOSTIC [[
---@class A
---@field type string

---@param a A?
local function f(a)
    if not a or a.type ~= 'string' then
        return
    end
    print(a.type)
end
]] { '-need-check-nil' }

    TEST_DIAGNOSTIC [[
---@class A
---@field type string

---@param a A?
local function f(a)
    if a == nil or a.type ~= 'string' then
        return
    end
    print(a.type)
end
]] { '-need-check-nil' }

-- 短路：`and` 右侧只在左侧为真时求值
    TEST_DIAGNOSTIC [[
---@class A
---@field type string

---@param a A?
local function f(a)
    if a and a.type == 'string' then
        print(a.type)
    end
end
]] { '-need-check-nil' }
end

-- 探针：`---@cast` 之后不应丢掉守卫得到的非 nil 收窄
if false then
    TEST_DIAGNOSTIC [[
---@class A
---@field k integer
---@field other integer

---@param x A?
local function f(x)
    if not x then
        return
    end
    if x.k == 1 then
        ---@cast x A
        print(x.other)
    end
end
]] { '-need-check-nil' }

-- 探针：多个「以 return 结尾」的分支之后，守卫得到的收窄不应丢失
    TEST_DIAGNOSTIC [[
---@class R
---@field a? boolean
---@field b? boolean
---@field c? string

---@param x R?
---@return boolean
local function f(x)
    if not x then
        return false
    end
    if x.a then
        return true
    end
    if x.b then
        return true
    end
    print(x.c)
    return false
end
]] { '-need-check-nil' }
end

-- 探针：动态键写入 nil 不应让基变量变成可能 nil
TEST_DIAGNOSTIC [[
---@param mark table
---@param k string
local function f(mark, k)
    if mark[k] then
        return
    end
    mark[k] = true
    for _, v in ipairs({ 1, 2 }) do
        if v == 3 then
            mark[k] = nil
            return
        end
    end
    mark[k] = nil
end
]] { '-need-check-nil' }

-- 探针：闭包赋值得到的局部变量 + `or` 守卫
if false then
    TEST_DIAGNOSTIC [[
---@class P
---@field type string

---@param list P[]
local function f(list)
    local near
    local function each(cb)
        for _, source in ipairs(list) do
            cb(source)
        end
    end
    each(function (source)
        near = source
    end)
    if not near or near.type ~= 'string' then
        return
    end
    print(near.type)
end
]] { '-need-check-nil' }
end

-- 闭包里对外层变量（upvalue）的守卫收窄：注解值作为收窄基值
if false then
    TEST_DIAGNOSTIC [[
---@class timer
---@field restart fun(self: timer)

---@type timer?
local delayTimer

local function f()
    if delayTimer then
        delayTimer:restart()
    end
end
]] { '-need-check-nil' }

    TEST_DIAGNOSTIC [[
---@class timer
---@field restart fun(self: timer)

---@type timer?
local delayTimer

local function f()
    if not delayTimer then
        return
    end
    delayTimer:restart()
end
]] { '-need-check-nil' }
end

-- 同一次调用的多个返回值之间不做「无信息」的间接窄化：
-- 对任一返回值做真值判断，不该把其他返回值的守卫收窄（如 t 的非 nil）覆盖掉
if false then
    TEST_DIAGNOSTIC [[
---@return table?, string?, boolean?, string?
local function query(a, b) end

---@param a any
---@param b any
local function f(a, b)
    local t, k, isarray, lastpath = query(a, b)
    if not t then
        error(k)
        return
    end
    if lastpath then
        print(lastpath)
    end
    if isarray then
        if t.v[k] then
            return t.v[k]
        elseif k == 1 then
            return t
        else
            return t.v[k - 1]
        end
    else
        if t.v[k] then
            return t.v[k]
        else
            return t
        end
    end
end
]] { '-need-check-nil' }
end
