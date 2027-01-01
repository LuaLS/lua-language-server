TEST_FRAME([[
---@class Row
---@field <!id!> integer
---@type Row[]?
local rows
---@type {[string]: Row}?
local dict
for _, <?a?> in ipairs(rows or {}) do
    local <?value?> = a.<?id?>
end
for <?key?>, <?row?> in pairs(dict or {}) do end
for _, <?item?> in pairs(rows or {}) do end
local <?list?> = rows or {}
for _, <?entry?> in ipairs(list) do end

---@generic T
---@param values T[]
---@return T?
local function first(values) end
local <?head?> = first(rows or {})
---@generic K, V
---@param values { [K]: V }
---@return K, V
local function one(values) end
local <?k?>, <?v?> = one(dict or {})
---@generic T
---@param values T[]
---@param check fun(row: T)
local function visit(values, check) end
visit(rows or {}, function(<?element?>) end)

---@generic C: table
---@param (readonly) items C
---@return fun<T>(state: T[], i?: integer): (integer, T), C
local function iter(items) end
for _, <?mine?> in iter(rows or {}) do end
if rows then
    for _, <?known?> in ipairs(rows) do end
end
]], function (marks, uri, scope)
    scope:buildRoots({})
    local dir = scope.roots[2].uri
    local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
    local tools <close> = test.openBuiltin(scope, dir / 'tools.lua')
    local results = {}
    for i, mark in ipairs(marks['?']) do
        results[i] = assert(ls.feature.hover(uri, mark[1])).items[1].label
    end
    lt.assertEquals(results, {
        'local a: Row~',
        'local value: integer~',
        '(field) a.id: integer~',
        'local key: string~',
        'local row: Row~',
        'local item: Row~',
        'local list: Row[] | {}',
        'local entry: Row~',
        'local head: Row~ | nil',
        'local k: string~',
        'local v: Row~',
        '(parameter) element: Row~',
        'local mine: Row~',
        'local known: Row',
    })
    local locations = ls.feature.definition(uri, marks['?'][3][1])
    lt.assertEquals(#locations, 1)
    lt.assertEquals(locations[1].range, marks['!'][1])
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        assert(not d.code:match('^type%-'), d.message)
    end
    scope.roots = {}
end)

TEST_FRAME([[
---@class Row
---@field id integer
---@type Row[]?
local rows
local changed = rows or {}
changed[1] = false
for _, <?dirty?> in ipairs(changed) do end
local other = {}
other[1] = 'oops'
for _, <?escaped?> in ipairs(rows or other) do end
for _, <?different?> in ipairs(rows or {false}) do end
local copy = rows or {}
local alias = copy
alias[1] = false
for _, <?throughAlias?> in ipairs(copy) do end
local captured = rows or {}
local function update() captured[1] = 'a' end
update()
for _, <?closure?> in ipairs(captured) do end
local sent = rows or {}
mutate(sent)
for _, <?later?> in ipairs(sent) do end
---@generic C: table
---@param items C
---@return fun<T>(state: T[], i?: integer): (integer, T), C
local function change(items) end
for _, <?uncertain?> in change(rows or {}) do end
---@generic T
---@param rows T[]
---@return T
local function peek(rows) end
---@type integer[] | Row[] | nil
local mixed
local <?multiple?> = peek(mixed or {})
---@type Row[] | {}
local declared
local <?explicit?> = peek(declared)
local twice = rows or {}
for _, <?once?> in ipairs(twice) do end
for _, <?again?> in ipairs(twice) do end
local changedLater = rows or {}
changedLater = rows or {}
for _, <?rebound?> in ipairs(changedLater) do end
local shared = rows or {}
local function closure()
    for _, <?outside?> in ipairs(shared) do end
end
---@type Row[] | {}
local asserted = rows or {}
for _, <?contract?> in ipairs(asserted) do end
---@type { [string]: Row }?
local byName
for _, <?notArray?> in ipairs(byName or {}) do end
]], function (marks, uri, scope)
    scope:buildRoots({})
    local dir = scope.roots[2].uri
    local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
    local tools <close> = test.openBuiltin(scope, dir / 'tools.lua')
    for _, mark in ipairs(marks['?']) do
        local label = assert(ls.feature.hover(uri, mark[1])).items[1].label
        assert(not label:find('~', 1, true), label)
    end
    scope.roots = {}
end)

TEST_FRAME([[
---@class Item
---@field id integer
---@alias List Item[]
---@type List?
local source
local list = ((source or ({})))
for _, <?row?> in ipairs((list)) do end
---@type (Item?)[]?
local optional
---@generic T
---@param values T[]
---@return T
local function first(values) end
local <?result?> = first(optional or {})
---@type List[]?
local groups
for _, <?nested?> in ipairs(groups or {}) do end
]], function (marks, uri, scope)
    scope:buildRoots({})
    local dir = scope.roots[2].uri
    local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
    local tools <close> = test.openBuiltin(scope, dir / 'tools.lua')
    local document = assert(scope:getDocument(uri))
    local source = document.text
    ---@async
    local function hover(index)
        return assert(ls.feature.hover(uri, marks['?'][index][1])).items[1].label
    end
    lt.assertEquals(hover(1), 'local row: Item~')
    lt.assertEquals(hover(2), 'local result: (Item?)~')
    lt.assertEquals(hover(3), 'local nested: List~')
    document.file:setServerText(source .. '\nlist[1] = false')
    assert(scope:awaitSnapshot(uri))
    assert(not hover(1):find('~', 1, true))
    document.file:setServerText(source)
    assert(scope:awaitSnapshot(uri))
    lt.assertEquals(hover(1), 'local row: Item~')
    scope.roots = {}
end)


for _, hoverFirst in ipairs { false, true } do
    TEST_FRAME([[
---@class Row
---@field id integer
---@type Row[]?
local rows
---@type string
local definite = false
for _, <?item?> in ipairs(rows or {}) do
    ---@type boolean
    local assumed = item.id
    local field = item.absent
end
---@generic T
---@param collection T[]
---@return T
local function first(collection) end
local <?selected?> = first(rows or {})
---@type string
local id = selected.id
]], function (marks, uri, scope)
        scope:buildRoots({})
        local dir = scope.roots[2].uri
        local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
        local tools <close> = test.openBuiltin(scope, dir / 'tools.lua')
        ---@async
        local function hover()
            for i, name in ipairs { 'item', 'selected' } do
                local result = assert(ls.feature.hover(uri, marks['?'][i][1]))
                lt.assertEquals(result.items[1].label, 'local ' .. name .. ': Row~')
            end
        end
        ---@async
        local function check()
            local errors = {}
            local text = assert(scope:getDocument(uri)).text
            for _, diag in ipairs(ls.feature.diagnostic(uri)) do
                if diag.code:match('^type%-') then
                    errors[#errors+1] = diag.code .. '/' .. text:sub(diag.start+1, diag.finish)
                end
            end
            lt.assertEquals(errors, { 'type-assign-mismatch/false' })
        end
        if not hoverFirst then check() end
        hover()
        check()
        scope.roots = {}
    end)
end
