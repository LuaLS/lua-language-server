---@async
local function check(text, expected, settings)
    local config = settings or {}
    config['Lua.diagnostics.neededFileStatus'] = {
        ['type-assign-mismatch'] = 'Any',
        ['type-param-mismatch'] = 'Any',
        ['type-return-mismatch'] = 'Any',
    }
    TEST_FRAME(text, function (_, uri, scope)
        local found = {}
        local source = scope:getDocument(uri).text
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if config['Lua.diagnostics.neededFileStatus'][d.code] then
                found[#found+1] = d.code .. '/' .. source:sub(d.start+1, d.finish)
            end
        end
        table.sort(found)
        table.sort(expected)
        lt.assertEquals(found, expected)
    end, config)
end

check([[
---@type { timeout?: integer, [any]: never }
local opts = {}
opts.timeout = 3
opts.timout = 4
opts['other'] = true
opts.timeout = 'bad'
opts.timout = nil
local open = {}
open.extra = true
]], { 'type-assign-mismatch/timout', "type-assign-mismatch/'other'", 'type-assign-mismatch/timeout' })

check([[
---@alias Options { timeout?: integer, [any]: never }
---@param opts Options
local function use(opts) end
local wrong = { timeout = 5, debug = true }
---@type Options
local a = wrong
---@type Options
local b = { timeout = 4 }
use(wrong)
use({ timeout = 5, debug = true })
---@return Options
local function get() return wrong end
---@param opts { timeout: integer }
---@return Options
local function pass(opts)
    use(opts)
    return opts
end
]], {
    'type-assign-mismatch/a', 'type-param-mismatch/wrong',
    'type-param-mismatch/{ timeout = 5, debug = true }', 'type-return-mismatch/wrong',
})

local number = [[
---@param i integer
local function take(i) return i end
---@param n number
local function f(n) return take(n) end
]]
check(number, {}, { ['Lua.type.castNumberToInteger'] = true })
check(number, { 'type-param-mismatch/n' }, { ['Lua.type.castNumberToInteger'] = false })

local union = [[
---@param n integer
local function take(n) end
---@param maybe integer?
---@param mixed integer|string
local function use(maybe, mixed)
    take(maybe)
    take(mixed)
end
]]
check(union, { 'type-param-mismatch/maybe', 'type-param-mismatch/mixed' })
check(union, { 'type-param-mismatch/mixed' }, { ['Lua.type.weakNilCheck'] = true })
check(union, {}, { ['Lua.type.weakUnionCheck'] = true })

TEST_FRAME(number, function (_, uri, scope)
    local text = scope:getDocument(uri).text
    local n = assert(text:find('return take(n)', 1, true)) + 11
    local first = assert(ls.feature.hover(uri, n)).value
    assert(first:find('number', 1, true))
    for _, allow in ipairs { true, false, true } do
        scope.config:set(scope.uri, 'Lua.type.castNumberToInteger', allow)
        local mismatch = false
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code == 'type-param-mismatch' then mismatch = true end
        end
        lt.assertEquals(mismatch, not allow)
        lt.assertEquals(ls.feature.hover(uri, n).value, first)
    end
end, {
    ['Lua.type.castNumberToInteger'] = true,
    ['Lua.diagnostics.neededFileStatus'] = { ['type-param-mismatch'] = 'Any' },
})
