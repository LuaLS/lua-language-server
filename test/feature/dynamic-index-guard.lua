local declarations = [[
---@class Entry
---@field id integer
---@type table<string, Entry | false | nil>
local rows
---@type table<string, Entry | false | nil>
local other
---@type string, string
local key, nextKey
]]

---@async
---@param source string
---@param expected string[]
local function check(source, expected)
    TEST_FRAME(declarations .. source, function (marks, uri, scope)
        scope:buildRoots({})
        local basic <close> = test.openBuiltin(scope, scope.roots[2].uri / 'basic.lua')
        local results = {}
        for i, mark in ipairs(marks['?']) do
            local item = assert(ls.feature.hover(uri, mark[1])).items[1]
            results[i] = item.label:match('^local [^:]+: (.+)$') or item.label
        end
        lt.assertEquals(results, expected, source)
        scope.roots = {}
    end)
end

check([[
if rows[key] then
    local <?entry?> = rows[key]
    local <?id?> = rows[key].id
else
    local <?missing?> = rows[key]
end
]], { 'Entry', 'integer', 'false | nil' })

check([[
if rows[key] ~= nil then
    local <?present?> = rows[key]
else
    local <?missing?> = rows[key]
end
]], { 'Entry | false', 'nil' })

check([[
if nil == rows[key] then return end
local <?present?> = rows[key]
]], { 'Entry | false' })

check([[
if not (rows)[(key)] then return end
local <?present?> = rows[key]
]], { 'Entry' })

check([[
if rows[key] and rows[nextKey] then
    local <?first?>, <?second?> = rows[key], rows[nextKey]
end
]], { 'Entry', 'Entry' })

check([[
while rows[key] do
    local <?first?> = rows[key]
    run()
    local <?late?> = rows[key]
end
]], { 'Entry', 'Entry | false | nil' })

check([[
if flag then
    if not rows[key] then return end
else
    if not rows[key] then return end
end
local <?entry?> = rows[key]
]], { 'Entry' })

check([[
if rows[key] then
    local <?before?>, _, <?after?> = rows[key], run(), rows[key]
end
]], { 'Entry', 'Entry | false | nil' })

check([[
if rows[key] then
    local <?differentKey?> = rows[nextKey]
    local <?differentTable?> = other[key]
    local key = nextKey
    local <?shadow?> = rows[key]
end
]], { 'Entry | false | nil', 'Entry | false | nil', 'Entry | false | nil' })

for _, change in ipairs {
    'key = nextKey',
    'rows = other',
    'rows[key] = nil',
    'rows[nextKey] = false',
    'local alias = rows\n    alias[key] = nil',
    'if flag then rows[key] = nil end',
    'if flag then run() end',
    'run()',
} do
    check(([[
if rows[key] then
    {}
    local <?after?> = rows[key]
end
]] % { change }), { 'Entry | false | nil' })
end

check([[
local function change() key = nextKey end
if rows[key] then local <?captured?> = rows[key] end
]], { 'Entry | false | nil' })

check([[
local function change() rows = other end
if rows[key] then local <?captured?> = rows[key] end
]], { 'Entry | false | nil' })

check([[
if rows[key] then
    local function later() local <?captured?> = rows[key] end
end
]], { 'Entry | false | nil' })

check([[
if rows[key] or flag then local <?possible?> = rows[key] end
]], { 'Entry | false | nil' })

check([[
local alias = key
if rows[alias] then local <?sameValue?> = rows[key] end
]], { 'Entry | false | nil' })

check([[
if rows[pick()] then local <?fresh?> = rows[pick()] end
]], { 'Entry | false | nil' })

check([[
assert(rows[key])
local <?possible?> = rows[key]
]], { 'Entry | false | nil' })

TEST_FRAME([[
local cache = {}
local function get(key, otherKey)
    if cache[key] then return cache[key] end
    cache[key] = { id = 1 }
    return cache[key]
end
local result = get('one', 'two')
local <?id?> = result.id
---@type string
local wrong = result.id
]], function (marks, uri, scope)
    ---@async
    local function checkResult()
        local item = assert(ls.feature.hover(uri, marks['?'][1][1])).items[1]
        lt.assertEquals(item.label, 'local id: 1')
        local codes = {}
        for _, report in ipairs(ls.feature.diagnostic(uri)) do
            if report.code:match('^type%-') then codes[#codes+1] = report.code end
        end
        lt.assertEquals(codes, { 'type-assign-mismatch' })
    end
    checkResult()
    local document = assert(scope:getDocument(uri))
    local text = document.text
    document.file:setServerText((text:gsub('if cache%[key%]', 'if cache[otherKey]')))
    assert(scope:awaitSnapshot(uri))
    local missing = false
    for _, report in ipairs(ls.feature.diagnostic(uri)) do
        if report.code == 'type-need-check-nil' then missing = true end
    end
    assert(missing)
    document.file:setServerText(text)
    assert(scope:awaitSnapshot(uri))
    checkResult()
end)
