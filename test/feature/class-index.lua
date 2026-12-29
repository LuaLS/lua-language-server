local text = [[
---@class Switches
local C = {
    ---@type boolean
    [0] = true,
    ---@type number
    [false] = 1,
}
C[2] = "label"
---@type Switches
local item
local enabled = item[0]
local count = item[false]
local name = item[2]
item[0] = false
item[false] = 2
item[0] = 41
item[false] = "oops"
]]

TEST_FRAME(text, function (_, uri)
    local function verify(name, key, target, expected) ---@async
        local nameAt = assert(text:find('local ' .. name, 1, true)) + 6
        local label = assert(ls.feature.hover(uri, nameAt)).value
        assert(label:find(name .. ': ' .. expected, 1, true), label)
        local use = assert(text:find('item[' .. key, nameAt, true)) + 5
        local locations = ls.feature.definition(uri, use)
        lt.assertEquals(#locations, 1, name)
        lt.assertEquals(locations[1].range[1], assert(text:find(target, 1, true)), name)
    end
    verify('enabled', '0', '[0] = true', 'boolean')
    verify('count', 'false', '[false] = 1', 'number')
    verify('name', '2', '[2] = "label"', "'label'")
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code:find('^type%-') then
            errors[diag.start+1] = diag.code
        end
    end
    lt.assertEquals(errors, {
        [text:find('41', 1, true)] = 'type-assign-mismatch',
        [text:find('"oops"', 1, true)] = 'type-assign-mismatch',
    })
end)

local arrayClasses = [[
---@alias Words string[]
---@class GenericList<T>: T[]
---@field first? T
---@class Commands: GenericList<string>
---@field env? table
---@class DirectList: string[]
---@field env? table
---@class AliasedList: Words
---@field env? table
---@class FirstSpecial: Commands
---@field [1] boolean
---@class OverrideList: Commands
---@field [number] boolean
---@class ConflictingList: string[], integer[]
---@field env? table
]]

for _, name in ipairs { 'DirectList', 'AliasedList', 'Commands' } do
    TEST_FRAME(arrayClasses .. [[
---@type ]] .. name .. '\n' .. [[
local list
---@type integer
local i
---@type number
local j
local <?first?> = list[1]
local <?dynamic?> = list[i]
local <?zero?> = list[0]
local <?negative?> = list[-1]
local <?fraction?> = list[1.5]
list[2] = <!false!>
list[i] = <!42!>
list[j] = false
list[2] = nil
list[0] = true
list[1.5] = true
]], function (marks, uri)
        for index, expected in ipairs { 'first: string', 'dynamic: string', 'zero: nil', 'negative: nil', 'fraction: nil' } do
            local hover = assert(ls.feature.hover(uri, marks['?'][index][1]))
            lt.assertEquals(hover.items[1].label, 'local ' .. expected, name)
        end
        local errors = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code:find('^type%-') then
                lt.assertEquals(diag.code, 'type-assign-mismatch', name)
                errors[#errors+1] = { diag.start, diag.finish }
            end
        end
        lt.assertEquals(errors, marks['!'], name)
    end)
    for _, suffix in ipairs {
        '---@type ' .. name .. '\nlocal list\nlist.<??>',
        '---@type ' .. name .. '\nlocal list = { "one", <??> }',
        '---@param data ' .. name .. '\nlocal function run(data) end\nrun { <??> }',
        '---@return ' .. name .. '\nlocal function make() return { <??> } end',
    } do
        TEST_FRAME(arrayClasses .. suffix, function (marks, uri)
            local names = {}
            for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
                names[item.label] = true
            end
            local ending = suffix:find('.<??>', 1, true) and '' or '?'
            assert(names['env' .. ending], suffix)
            if name == 'Commands' then assert(names['first' .. ending], suffix) end
        end)
    end
end

TEST_FRAME(arrayClasses .. [[
---@type FirstSpecial
local special
---@type OverrideList
local override
---@type ConflictingList
local conflict
---@type integer
local i
local <?first?> = special[1]
local <?second?> = special[2]
local <?dynamic?> = special[i]
local <?all?> = override[2]
local <?uncertain?> = conflict[1]
special[1] = true
special[2] = 'ok'
override[2] = false
conflict[1] = 1
]], function (marks, uri)
    for index, expected in ipairs {
        'first: boolean', 'second: string', 'dynamic: boolean | string', 'all: boolean', 'uncertain: any',
    } do
        local hover = assert(ls.feature.hover(uri, marks['?'][index][1]))
        lt.assertEquals(hover.items[1].label, 'local ' .. expected)
    end
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(not diag.code:find('^type%-'), diag.message)
    end
end)

local numbered = [[
---@class Numbered
---@field [1] integer
---@field ['1'] boolean
---@field [2] string
---@class DerivedNumbered: Numbered
---@type DerivedNumbered
local data
local first = data[1]
local second = data[(2)]
local hex = data[0x1]
local computed = data[1 + 1]
local id = 1
local indirect = data[id]
]]

TEST_FRAME(numbered, function (_, uri)
    local function check(key, target, expected) ---@async
        local use = assert(numbered:find('data[' .. key .. ']', 1, true)) + 4
        if key == '(2)' then use = use + 1 end
        local hover = assert(ls.feature.hover(uri, use))
        local label = hover.value
        assert(label:find('data[' .. key .. ']: ' .. expected, 1, true), label)
        local locations = ls.feature.declaration(uri, use)
        lt.assertEquals(#locations, 1, key)
        lt.assertEquals(locations[1].range[1], numbered:find(target, 1, true))
        local origin = assert(numbered:find('data[' .. key .. ']', 1, true)) + 4
        lt.assertEquals(locations[1].originRange, { origin, origin + #key })
        return hover.items
    end
    check('1', '[1] integer', 'integer')
    check('(2)', '[2] string', 'string')
    local hex = check('0x1', '[1] integer', 'integer')
    assert(hex[1].label == '1' or hex[2]?.label == '1')
    local computed = assert(numbered:find('data[1 + 1]', 1, true)) + 4
    assert(not ls.feature.hover(uri, computed))
    lt.assertEquals(#ls.feature.declaration(uri, computed), 0)
    local indirect = assert(numbered:find('data[id]', 1, true)) + 4
    lt.assertEquals(ls.feature.declaration(uri, indirect)[1].range[1], numbered:find('id = 1', 1, true) - 1)
end)

TEST_FRAME([[
local list = { [-1] = 'last', [0.5] = true }
local a = list[-<?1?>]
local b = list[<?0.5?>]
]], function (marks, uri)
    ---@async
    local function hover(index)
        return assert(ls.feature.hover(uri, marks['?'][index][1])).value
    end
    assert(hover(1):find("list[-1]: 'last'", 1, true), hover(1))
    assert(hover(2):find('list[0.5]: true', 1, true), hover(2))
end)
