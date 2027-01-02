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
    lt.assertEquals(ls.feature.declaration(uri, indirect)[1].range[1], assert(numbered:find('id = 1', 1, true)) - 1)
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

local registry = [[
---@class Entry
---@field <!name!> string
local Entry = {}
---@param count integer
function Entry:<!update!>(count) end

---@class Registry
local Registry = {}
function Registry:init(register)
    self.items = {}
    register(function (player)
        ---@type Entry
        local entry
        self.items[player.id] = entry
    end)
end
function Registry:get(id)
    return self.items[id]
end

---@type Registry
local obj
local key = ...
local x = obj:get(key)
]]

TEST_FRAME(registry .. [[
if x then
    x.<??>
end
]], function (marks, uri)
    local names = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind ~= ls.spec.CompletionItemKind.Text then
            names[item.label:gsub('%(.*$', '')] = true
        end
    end
    assert(names.name, 'missing Entry.name')
    assert(names.update, 'missing Entry.update')
end)

TEST_FRAME(registry .. [[
if <?x?> then
    local name = x.<?name?>
    x:<?update?>(false)
end
---@type Entry
local declared
declared:update(<?false?>)
]], function (marks, uri)
    local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
    lt.assertEquals(hover.items[1].label, 'local x: (Entry?)~')
    for i = 1, 2 do
        local locations = ls.feature.definition(uri, marks['?'][i+1][1])
        lt.assertEquals(#locations, 1)
        lt.assertEquals(locations[1].range, marks['!'][i])
    end
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code:find('^type%-') then
            lt.assertEquals(diag.code, 'type-param-mismatch')
            errors[#errors+1] = { diag.start, diag.finish }
        end
    end
    lt.assertEquals(errors, { marks['?'][4] })
end)

TEST_FRAME(registry .. [[
---@return any
local function lookup() end
if x then
    local data = x and lookup()
    if data ~= nil then data:run() end
    local missing = x.missing
end
---@type Entry | false
local known
local data = known and lookup()
if data ~= nil then <?data?>:run() end

---@param entry Entry
function Registry:resolve(id, entry)
    ---@type Entry?
    local cached = self.items[id]
    if cached then return cached end
    self.items[id] = entry
    return self.items[id]
end
---@type Entry
local fresh
local item = obj:resolve(key, fresh)
local missing = item.<?missing?>
]], function (marks, uri)
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code:find('^type%-') then
            errors[#errors+1] = { diag.code, diag.start, diag.finish }
        end
    end
    table.sort(errors, function (a, b) return a[2] < b[2] end)
    lt.assertEquals(errors, {
        { 'type-not-indexable', table.unpack(marks['?'][1]) },
        { 'type-undefined-field', table.unpack(marks['?'][2]) },
    })
end)

for _, registration in ipairs {
    '---@type Entry\n        local entry',
    '---@type { missing: string }\n        local entry',
    'local entry',
} do
    local source = registry:gsub('%-%-%-@type Entry\n        local entry', registration)
    TEST_FRAME(source .. [[
---@param entry Entry
function Registry:resolve(id, entry)
    local cached = self.items[id]
    if cached then return cached end
    self.items[id] = entry
    return self.items[id]
end
---@type Entry
local fresh
local <?item?> = obj:resolve(key, fresh)
local missing = item.missing
]], function (marks, uri, scope)
        assert(ls.feature.hover(uri, marks['?'][1][1]))
        for _ = 1, 2 do
            for _, diag in ipairs(ls.feature.diagnostic(uri)) do
                assert(diag.code ~= 'type-undefined-field', diag.message)
            end
            scope.vm:resetValues()
        end
    end)
end

local tree = [[
---@class Tree
---@field (get) [string] Tree
---@field (set) [string] integer
---@type Tree
local t
---@type string
local key
local dynamic = t[key]
local child = t.branch.next
t[key] = 1
t.branch = 2
t[key] = 'bad'
t.branch = t
t.branch = nil
]]

TEST_FRAME(tree, function (_, uri)
    for _, name in ipairs { 'dynamic', 'child' } do
        local offset = assert(tree:find(name .. ' =', 1, true))
        local label = assert(ls.feature.hover(uri, offset)).value
        assert(label:find(name .. ': Tree', 1, true) and not label:find('Tree |', 1, true), label)
    end
    local function checkTarget(text, expected) ---@async
        local offset = assert(tree:find(text, 1, true)) + 2
        local locations = ls.feature.definition(uri, offset)
        lt.assertEquals(#locations, 1, text)
        lt.assertEquals(locations[1].range[1], assert(tree:find(expected, 1, true)), text)
    end
    checkTarget('t.branch.next', '[string] Tree')
    checkTarget('t.branch = 2', '[string] integer')
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code:find('^type%-') then errors[diag.start+1] = diag.code end
    end
    lt.assertEquals(errors, {
        [tree:find("'bad'", 1, true)] = 'type-assign-mismatch',
        [assert(tree:find('= t\nt.branch', 1, true))+2] = 'type-assign-mismatch',
        [tree:find('nil', 1, true)] = 'type-assign-mismatch',
    })
end)

TEST_FRAME([[
---@class ReadIndex<T>
---@field (get) [string] T
---@class BothIndexes: ReadIndex<boolean>
---@field (set) [string] number
---@field label string
---@type BothIndexes
local t
---@type string
local k
---@type boolean
local a = t.flag
---@type string
local b = t.label
t.flag = 1
t.label = 'ok'
t[k] = 0
t.flag = <?false?>
---@type { [string]: number }
local map
map[k] = nil
]], function (marks, uri)
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code:find('^type%-') then
            errors[#errors+1] = { diag.start, diag.finish }
        end
    end
    lt.assertEquals(errors, marks['?'])
end)

TEST_FRAME([[
---@class BaseIndex
---@field (get) [string] integer
---@field (set) [string] boolean
---@class TextIndex: BaseIndex
---@field (get) [string] string
---@type TextIndex
local obj
---@type string
local key
---@type string
local read = obj[key]
obj[key] = true
obj.label = <?1?>
obj[key] = <?'bad'?>
]], function (marks, uri)
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code:find('^type%-') then
            lt.assertEquals(diag.code, 'type-assign-mismatch')
            errors[#errors+1] = { diag.start, diag.finish }
        end
    end
    lt.assertEquals(errors, marks['?'])
end)

TEST_FRAME([[
---@class ReadOnlyIndex
---@field (get) [string] string
---@field ['exact'] integer
---@field [integer] number
---@type ReadOnlyIndex
local t
t.exact = nil
t[1] = nil
t.<?name?> = 'abc'
t[<?false?>] = 1
---@class ReadOnlyName
---@field (get) name string
---@type ReadOnlyName
local named
named.<?name?> = 'abc'
named.<?extra?> = 'abc'
]], function (marks, uri)
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code:find('^type%-') then
            errors[#errors+1] = { diag.start, diag.finish, diag.code }
        end
    end
    local expected = {}
    for i, range in ipairs(marks['?']) do
        expected[i] = { range[1], range[2], i % 2 == 1 and 'type-assign-mismatch' or 'type-inject-field' }
    end
    table.sort(errors, function (a, b) return a[1] < b[1] end)
    lt.assertEquals(errors, expected)
end)
