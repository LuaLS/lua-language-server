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
