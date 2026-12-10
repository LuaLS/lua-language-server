if false then
    TEST_DIAGNOSTIC [[
---@noreturn
local function fatal(msg) end

---@param v integer?
---@return {f: integer}
local function f(v)
    if not v then
        fatal("no")
    end
    return {f = v}
end
f()
]] { '-return-type-mismatch', '-need-check-nil' }

    TEST_DIAGNOSTIC [[
---@noreturn
local function fatal(msg) end

local function err(msg)
    fatal(msg)
end

---@param v integer?
---@return {f: integer}
local function f(v)
    if not v then
        err("no")
    end
    return {f = v}
end
f()
]] { '-return-type-mismatch', '-need-check-nil' }
end

-- [MIGRATED][noreturn] 3 条活跃 return-type-mismatch 回归见 test/feature/diagnostic-vm.lua。
