local prefix = [[
---@param name string
local function use(name) end
---@return never
local function stop() end
]]

local checked = {
    ['type-param-mismatch'] = true,
    ['missing-parameter'] = true,
    ['redundant-parameter'] = true,
    ['type-return-mismatch'] = true,
    ['type-assign-mismatch'] = true,
    ['type-undefined-field'] = true,
    ['type-need-check-nil'] = true,
    ['undefined-global'] = true,
    ['cats-undefined-name'] = true,
    ['syntax-set-const'] = true,
}

---@async
local function check(text, expected, showDead)
    TEST_FRAME(prefix .. text, function (_, uri, scope)
        local source = assert(scope:getDocument(uri)).text
        local pushed = {}
        local function inspect(diag, result)
            if diag.code == 'unreachable-code' then
                result[#result+1] = diag.code
            elseif checked[diag.code] then
                result[#result+1] = diag.code .. ' ' .. source:sub(diag.start+1, diag.finish)
            end
        end
        local list = ls.feature.diagnostic(uri, function (diag)
            inspect(diag, pushed)
        end)
        local actual = {}
        for _, diag in ipairs(list) do inspect(diag, actual) end
        table.sort(expected)
        table.sort(pushed)
        table.sort(actual)
        lt.assertEquals(actual, expected, text)
        lt.assertEquals(pushed, expected, text)
    end, {
        ['Lua.diagnostics.neededFileStatus'] = { ['unreachable-code'] = 'Any' },
        ['Lua.diagnostics.disable'] = showDead and {} or { 'unreachable-code' },
    })
end

check([[
---@param name string?
local function restore(name)
    do return end
    for i = 1, 3 do
        use(name)
        use()
        use('a', i)
    end
end
]], {})

check([[
goto done
use(1) ::done:: use(2)
]], { 'type-param-mismatch 2', 'unreachable-code' }, true)

check([[
local function outer()
    do return end
    local function inner()
        use(3)
        stop()
        use(4)
    end
    use(5)
end
]], { 'type-param-mismatch 3' })

check([[
---@param obj { x: integer }
---@return integer
local function run(obj)
    if false then
        obj.x = 'bad'
        use(obj.noField)
        missing()
        return 'bad'
    end
    return 1
end
]], {})

check([[
---@param flag string
local function run(flag)
    if not flag then use(6) end
end
]], { 'type-param-mismatch 6' })

check([[
local x <const> = 1
do return end
---@type UnknownType
local y
x = 2
use(7)
]], { 'cats-undefined-name UnknownType', 'syntax-set-const x' })

check([=[
--[[@@@hover example
count('before')
do return end
missing()
count('after')
]]
--[[@@@function count(n: integer): integer
return n
]]
]=], { "type-param-mismatch 'before'" })
