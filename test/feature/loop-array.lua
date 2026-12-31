TEST_FRAME([[
---@class Source
---@field id integer
---@generic T
---@param (readonly) list T[]
---@param compare fun(a: T, b: T): boolean
local function order(list, compare) end
---@generic T
---@param (readonly) list T[]
---@return fun(): (integer, T)
local function iter(list) end
---@type Source[]
local rows
local records = {}
for i, row in iter(rows) do
    records[i] = { <!key!> = row.id, object = row }
end
order(<?records?>, function(left, right)
    return <?left?>.<?key?> < <?right?>.key
end)
for _, current in iter(records) do
    local <?source?> = current.object
end
]], function (marks, uri)
    local function expect(index, expected) ---@async
        local hover = assert(ls.feature.hover(uri, marks['?'][index][1]))
        assert(hover.value:find(expected, 1, true), hover.value)
    end
    expect(2, 'key: integer')
    expect(4, 'key: integer')
    expect(3, 'integer~')
    expect(5, 'Source~')
    expect(1, '}~[]')
    local offset = marks['?'][3][1]
    local definitions = ls.feature.definition(uri, offset)
    lt.assertEquals(#definitions, 1)
    lt.assertEquals(definitions[1].uri, uri)
    lt.assertEquals(definitions[1].range, marks['!'][1])
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        if item.label == 'key' then found = true end
    end
    assert(found)
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'type-param-mismatch' and diag.code ~= 'undefined-field', diag.code)
    end
end)

---@async
local function checkLocalRecord(append)
    TEST_FRAME([[
---@generic T
---@param (mutable) list T[]
---@param compare fun(a: T, b: T): boolean
local function order(list, compare) end
---@generic T
---@param list T[]
---@param value T
---@writes list[]: T
local function push(list, value) end
---@generic T
---@param (readonly) list T[]
---@return fun(): (integer, T)
local function iter(list) end
local list, index = {}, {}
for i = 1, 3 do
    if i > 1 then
        local item = { <!rank!> = i, text = unknown() }
        index[i] = item
        ]] .. append .. '\n' .. [[
    end
end
order(<?list?>, function(<?a?>, b)
    return a.<?rank?> < b.rank
end)
for _, row in iter(list) do
    local <?rank?> = row.rank
    local <?text?> = row.text
    ---@type string
    local unchecked = row.rank
end
]], function (marks, uri)
        local before = ls.feature.diagnostic(uri)
        local labels = {}
        for i, mark in ipairs(marks['?']) do
            labels[i] = assert(ls.feature.hover(uri, mark[1])).items[1].label
        end
        local summary = append .. '\n' .. table.concat(labels, '\n')
        assert(labels[1]:find('~', 1, true), summary)
        assert(labels[2]:find('rank: integer', 1, true), summary)
        assert(labels[3]:find('integer~', 1, true), summary)
        lt.assertEquals(labels[4], 'local rank: integer~', summary)
        lt.assertEquals(labels[5], 'local text: any', summary)
        local offset = marks['?'][3][1]
        local definitions = ls.feature.definition(uri, offset)
        lt.assertEquals(#definitions, 1)
        lt.assertEquals(definitions[1].uri, uri)
        lt.assertEquals(definitions[1].range, marks['!'][1])
        local names = {}
        for _, item in ipairs(ls.feature.completion(uri, offset)) do
            names[item.label] = true
        end
        assert(names.rank)
        lt.assertEquals(ls.feature.diagnostic(uri), before)
        for _, diagnostic in ipairs(before) do
            assert(diagnostic.code ~= 'type-assign-mismatch', diagnostic.message)
        end
    end)
end

checkLocalRecord('list[#list+1] = item')
checkLocalRecord('push(list, item)')
