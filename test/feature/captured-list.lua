---@async
---@param code string
---@param expected string[]
---@param issues? string[]
local function check(code, expected, issues)
    TEST_FRAME(code, function (marks, uri, scope)
        scope:buildRoots({})
        local dir = scope.roots[2].uri
        local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
        local tools <close> = test.openBuiltin(scope, dir / 'tools.lua')
        local doc = assert(scope:getDocument(uri))
        ---@async
        local function diagnostics()
            local result = {}
            for _, diag in ipairs(ls.feature.diagnostic(uri)) do
                if diag.code == 'type-param-mismatch' then
                    result[#result+1] = doc.text:sub(diag.start + 1, diag.finish)
                end
            end
            return result
        end
        local before = diagnostics()
        for _, reverse in ipairs { false, true } do
            local labels = {}
            for i = 1, #marks['?'] do
                local slot = reverse and #marks['?'] - i + 1 or i
                labels[slot] = assert(ls.feature.hover(uri, marks['?'][slot][1])).items[1].label
            end
            lt.assertEquals(labels, expected, code)
        end
        lt.assertEquals(before, issues or {}, code)
        lt.assertEquals(diagnostics(), before)
    end)
end

check([[
local periods = { 'day', 'week' }
---@param period 'day'|'week'
local function accept(period) end
local function ensure()
    for _, period in ipairs(periods) do
        accept(<?period?>)
    end
    accept('month')
end
]], { "local period: 'day' | 'week'" }, { "'month'" })

check([[
local list = { 'day', 'week', 'day' }
---@param (readonly) values string[]
local function inspect(values) end
inspect(list)
local size = #list
local first = list[1]
local function visit()
    for _, a in ipairs(list) do print(<?a?>) end
    for _, b in pairs(list) do print(<?b?>) end
end
local function other()
    local list = { 1 }
    list[1] = 3
end
]], { "local a: 'day' | 'week'", "local b: 'day' | 'week'" })

check([[
---@type fun<V>((readonly) state: V[], index?: integer): (integer, V)
local nextItem
local list = { 'a', 'b' }
local function visit()
    for _, item in nextItem, list do print(<?item?>) end
end
]], { "local item: 'a' | 'b'" })

for _, edit in ipairs {
    "list[1] = 'other'",
    "local function edit(i) list[i] = 'other' end",
    "local alias = list; alias[1] = 'other'",
    "local function export() return list end",
    "local box = { list }",
    "local _, copy = ipairs(list); copy[1] = 'other'",
    "mutate(list)",
    "unknown(list)",
} do
    check([[
---@param (mutable) values string[]
local function mutate(values) end
local list = { 'day', 'week' }
local function visit()
    for _, item in ipairs(list) do print(<?item?>) end
end
]] .. edit, { 'local item: string' })
end

check([[
local list = { 'day', 'week' }
local function visit()
    for _, item in ipairs(list) do print(<?item?>) end
end
local function edit() list = { 'new' } end
]], { 'local item: unknown' })

TEST_FRAME([[
local list = { 'day', 'week' }
local function visit()
    for _, item in walk(list) do print(<?item?>) end
end
]], function (marks, uri, scope)
    local parse = require 'parser'.parse
    local lib = scope.uri / 'captured-list-iterator.lua'
    local walk = [[
---@generic T: table
---@param (readonly) list T
---@return fun<V>((readonly) state: V[], i?: integer): (integer, V)
---@return T
function walk(list) end
]]
    ---@async
    local function view(text, expected)
        scope.vm:publish(lib, parse(text))
        local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
        lt.assertEquals(hover.items[1].label, 'local item: ' .. expected)
    end
    view(walk, "'day' | 'week'")
    view(walk:gsub('%(readonly%) state', '(mutable) state'), 'string')
    view(walk:gsub('%(readonly%) list', '(mutable) list'), 'string')
    view(walk, "'day' | 'week'")
    scope.vm:publish(lib, nil)
end)
