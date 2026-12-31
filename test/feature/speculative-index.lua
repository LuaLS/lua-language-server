local model = [[
---@class Row
---@field score integer
local Row = {}
---@param index integer
---@return string
function Row:name(index) return 'row' end
]]

TEST_FRAME(model .. [[
---@param rows table<integer, Row>
---@param data any
local function use(rows, data)
    local key = data.id
    local <?row?> = rows[key]
    local <?score?> = row.score
    local <?title?> = row:<?name?>(1)
    local <?direct?> = rows[data.id]:name(1)
    local <?checked?> = row and row:name(1)
    ---@type integer
    local uncertain = title
    ---@type integer
    local wrong = 'wrong'
end
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    ---@async
    local function diagnostics()
        local result = {}
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code:match('^type%-') then
                result[#result+1] = d.code .. '/' .. doc.text:sub(d.start + 1, d.finish)
            end
        end
        return result
    end
    local index = assert(doc:findSnapshotNode(assert(doc.text:find('rows[key]', 1, true)) + 4, 'field'))
    lt.assertEquals(scope.vm:getFieldStatus(uri, index), 'unknown')
    local before = diagnostics()
    lt.assertEquals(before, { "type-assign-mismatch/'wrong'" })
    local seen = {}
    for i, offsets in ipairs(marks['?']) do
        seen[i] = assert(ls.feature.hover(uri, offsets[1])).items[1].label
    end
    lt.assertEquals(seen, {
        'local row: (Row?)~',
        'local score: integer~',
        'local title: string~',
        '(method) row.name: function',
        'local direct: string~',
        'local checked: (string?)~',
    })
    local offset = marks['?'][4][1]
    local definitions = ls.feature.definition(uri, offset)
    lt.assertEquals(#definitions, 1)
    local declaration = definitions[1].range[1]
    lt.assertEquals(#ls.feature.references(uri, declaration, false), 0)
    local target = assert(ls.feature.rename.target(scope, ast, doc.text, declaration))
    local edits = assert(ls.feature.rename.locations(scope, uri, target, 'renamed', ls.task.create()))
    lt.assertEquals(#edits, 1)
    lt.assertEquals(edits[1].range, definitions[1].range)
    local help = assert(ls.feature.calls.help(scope, uri, ast, doc.text, offset + 5))
    assert(help.signatures[1].label:find('index: integer', 1, true))
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        if item.label:match('^name') then found = true end
    end
    assert(found)
    lt.assertEquals(scope.vm:getFieldStatus(uri, index), 'unknown')
    lt.assertEquals(diagnostics(), before)
end)

---@async
local function check(container, object, source, expected)
    TEST_FRAME(model .. [[
---@param rows {}
---@param data {}
local function get(rows, data)
    {}
    local <?item?> = rows[key]
    local <?value?> = item.score
end
]] % { container, object, source }, function (marks, uri)
        for i, offsets in ipairs(marks['?']) do
            local label = assert(ls.feature.hover(uri, offsets[1])).items[1].label
            lt.assertEquals(label:match(': (.*)'), expected[i], source)
        end
    end)
end

local map = 'table<integer, Row>'
local key = 'local key = data.id'
check('Row[]', 'any', key, { '(Row?)~', 'integer~' })
check('false[]', 'any', key, { '(false?)~', 'any' })
check(map, 'any', "local key = data['id']", { '(Row?)~', 'integer~' })
check(map, '{ id: integer }', key, { 'Row', 'integer' })
check(map, '{ id: string }', key, { 'nil', 'any' })
check(map .. ' | table<string, string>', 'any', key, { 'any', 'any' })
check('{ [integer]: Row, extra: integer }', 'any', key, { 'any', 'any' })
check(map, 'unknown', key, { 'Row | nil', 'any' })
for _, source in ipairs {
    'local key = missing()',
    'local key = missing.id',
    'local key = data.',
    'local key = data[id]',
    key .. '\n    key = data.other',
    key .. '\n    local function change() key = data.other end',
} do
    check(map, 'any', source, { 'Row | nil', 'any' })
end

TEST_FRAME([[
---@param rows Row[]
---@param data any
local function read(rows, data)
    local key = data.id
    local <?current?> = rows[key].score
    return function ()
        local <?nested?> = rows[key].score
        return nested
    end
end
]], function (marks, uri, scope)
    local parse = require 'parser'.parse
    local lib = scope.uri / 'row.lua'
    ---@async
    local function label(i)
        return assert(ls.feature.hover(uri, marks['?'][i][1])).items[1].label
    end
    scope.vm:publish(lib, parse(model))
    lt.assertEquals(label(1), 'local current: integer~')
    lt.assertEquals(label(2), 'local nested: any')
    scope.vm:publish(lib, parse((model:gsub('score integer', 'score boolean'))))
    lt.assertEquals(label(1), 'local current: boolean~')
    scope.vm:publish(lib, nil)
    lt.assertEquals(label(1), 'local current: any')
end)

local iterator = [[
---@generic K, V
---@param list table<K, V>
---@return fun(): K, V
local function entries(list) end
]]

TEST_FRAME(model .. iterator .. [[
---@param rows table<integer, Row>
---@param data any
local function sync(rows, data)
    local list = data and data.items
    if type(list) ~= 'table' then return end
    for key, item in entries(list) do
        local <?row?> = rows[key]
        if row then
            for _, index in ipairs(item.indices or {}) do
                local <?title?> = <?row?>:<?name?>(index)
                local <?score?> = row.score
            end
        end
    end
    for id in pairs(data.items) do
        local <?direct?> = rows[id]:name('wrong')
    end
    ---@type integer
    local independent = 'wrong'
end
]], function (marks, uri, scope)
    scope:buildRoots({})
    local dir = scope.roots[2].uri
    local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
    local tools <close> = test.openBuiltin(scope, dir / 'tools.lua')
    ---@async
    local function diagnostics()
        local result = {}
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code:match('^type%-') then
                result[#result+1] = d.code
            end
        end
        return result
    end
    local before = diagnostics()
    local labels = {}
    for i, offsets in ipairs(marks['?']) do
        labels[i] = assert(ls.feature.hover(uri, offsets[1])).items[1].label
    end
    lt.assertEquals(labels, {
        'local row: (Row?)~',
        'local title: string~',
        'local row: Row~',
        '(method) row.name: function',
        'local score: integer~',
        'local direct: string~',
    })
    local offset = marks['?'][4][1]
    lt.assertEquals(#ls.feature.definition(uri, offset), 1)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        if item.label:match('^name') then found = true end
    end
    assert(found)
    lt.assertEquals(before, { 'type-assign-mismatch' })
    lt.assertEquals(diagnostics(), before)
end)

TEST_FRAME(model .. iterator .. [[
---@generic V
---@param list table<string, V>
---@return fun(): string, V
local function names(list) end
---@generic K: string, V
---@param list table<K, V>
---@return fun(): K, V
local function texts(list) end
---@param rows table<integer, Row>
---@param data any
---@param typed table<string, Row>
---@param unknownInput unknown
local function check(rows, data, typed, unknownInput)
    for key in names(data.items) do
        local <?stringKey?> = rows[key]:name(1)
    end
    for key in texts(data.items) do
        local <?bounded?> = rows[key]:name(1)
    end
    for key in entries(typed) do
        local <?known?> = rows[key]:name(1)
    end
    for key in entries(unknownInput.items) do
        local <?unknownKey?> = rows[key]:name(1)
    end
    for key in missing(data.items) do
        local <?unknownCall?> = rows[key]:name(1)
    end
    for key in entries(missing()) do
        local <?unknownList?> = rows[key]:name(1)
    end
    for _, value in entries(data.items) do
        local <?second?> = rows[value]:name(1)
    end
    for key in entries(data.items) do
        local function read()
            local <?captured?> = rows[key]:name(1)
        end
    end
    local _, extra = unknownPair()
    for key in entries(extra) do
        local <?noInput?> = rows[key]:name(1)
    end
    local list = data.items
    list = data.other
    for key in entries(list) do
        local <?changed?> = rows[key]:name(1)
    end
end
]], function (marks, uri)
    local labels = {}
    for i, offsets in ipairs(marks['?']) do
        labels[i] = assert(ls.feature.hover(uri, offsets[1])).items[1].label
    end
    lt.assertEquals(labels, {
        'local stringKey: any',
        'local bounded: any',
        'local known: any',
        'local unknownKey: any',
        'local unknownCall: any',
        'local unknownList: any',
        'local second: any',
        'local captured: any',
        'local noInput: any',
        'local changed: any',
    })
end)

TEST_FRAME(model .. [[
---@param rows Row[]
---@param data any
local function visit(rows, data)
    for index in walk(data.items) do
        local <?score?> = rows[index].score
    end
end
]], function (marks, uri, scope)
    local lib = scope.uri / 'iterator.lua'
    local parse = require 'parser'.parse
    ---@async
    local function check(source, expected)
        scope.vm:publish(lib, source and parse(source) or nil)
        local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
        lt.assertEquals(hover.items[1].label, 'local score: ' .. expected)
    end
    local walk = iterator:gsub('local function entries', 'function walk')
    check(walk, 'integer~')
    check(walk:gsub('fun%(%)%: K', 'fun(): string'), 'any')
    check(walk, 'integer~')
    check(nil, 'any')
end)
