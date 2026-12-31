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

TEST_FRAME([[
---@param costs number[]
local function price(costs)
    local sum = 0
    for i = 1, #costs do
        sum = <?sum?> + costs[i]
    end
    return <?sum?>
end
---@param names string[]
local function describe(names)
    local result = ''
    for i = 1, #names do
        result = (result .. names[i]) .. '!'
    end
    return result
end
---@param item table
local function accumulate(item)
    local amount = 0
    while ready do
        amount = amount + (item.price or 0)
    end
    return amount * 2
end
local <?amount?> = price({ 1, 2 })
local <?description?> = describe({ 'a', 'b' })
local <?subtotal?> = accumulate({})
---@type boolean
local uncertain = amount
---@type boolean
local fromField = subtotal
---@type integer
local unrelated = 'wrong'
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    ---@async
    local function diagnostics()
        local errors = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code:match('^type%-') then
                errors[#errors+1] = diag.code .. '/' .. doc.text:sub(diag.start + 1, diag.finish)
            end
        end
        return errors
    end
    local before = diagnostics()
    local labels = {}
    for i, offsets in ipairs(marks['?']) do
        labels[i] = assert(ls.feature.hover(uri, offsets[1])).items[1].label
    end
    lt.assertEquals(labels, {
        'local sum: number~',
        'local sum: number~',
        'local amount: number~',
        'local description: string~',
        'local subtotal: number~',
    })
    lt.assertEquals(before, { "type-assign-mismatch/'wrong'" })
    lt.assertEquals(diagnostics(), before)
end)
