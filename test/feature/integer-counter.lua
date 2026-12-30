TEST_FRAME([[
---@class CounterRow
local Row = {}
function Row:<!draw!>() end
---@type CounterRow[]
local rows
local i = 0
while i < #rows do
    local <?row?> = rows[<?i?> + 1]
    row:<?draw?>()
    ---@type string
    local invalid = <?i?>
    i = i + 1
end
]], function (marks, uri)
    local function expect(index, expected) ---@async
        local hover = assert(ls.feature.hover(uri, marks['?'][index][1]))
        lt.assertEquals(hover.items[1].label, expected)
    end
    expect(1, 'local row: CounterRow')
    expect(2, 'local i: integer')
    local offset = marks['?'][3][1]
    local definitions = ls.feature.definition(uri, offset)
    lt.assertEquals(#definitions, 1)
    lt.assertEquals(definitions[1].uri, uri)
    lt.assertEquals(definitions[1].range, marks['!'][1])
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        if item.label == 'draw' or item.label:match('^draw%(') then found = true end
    end
    assert(found)
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-assign-mismatch' then
            errors[#errors+1] = { diag.start, diag.finish }
        end
    end
    lt.assertEquals(errors, { marks['?'][4] })
end, {
    ['Lua.diagnostics.neededFileStatus'] = { ['type-assign-mismatch'] = 'Any' },
})
