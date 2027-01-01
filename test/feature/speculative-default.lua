local sample = [[
---@param cache table
---@param id integer
local function get(cache, id)
    if not cache[id] then
        cache[id] = {score = 0, completed = false, entries = {}}
    end
    return cache[id]
end
local record = get({}, 1)
local score = record.score
local done = record.completed
]]

---@async
local function check(text, expected)
    TEST_FRAME(text, function (_, uri, scope)
        local source = assert(scope:getDocument(uri)).text
        for name, view in pairs(expected) do
            local offset = assert(source:find('local ' .. name .. ' =', 1, true), name) + 6
            local hover = assert(ls.feature.hover(uri, offset))
            lt.assertEquals(hover.items[1].label, 'local ' .. name .. ': ' .. view, source)
        end
    end)
end

check(sample, { score = 'integer~', done = 'boolean~' })
check(sample:gsub('score = 0', "['score'] = -1"), { score = 'integer~' })
check(sample:gsub('score = 0', 'score = nil'), { score = 'any', done = 'boolean~' })
check(sample:gsub('cache%[id%]', 'cache.levels[id]'), { score = 'integer~', done = 'boolean~' })
check(sample:gsub('cache table', 'cache any'), { score = 'integer~' })
check(sample:gsub('cache table', 'cache table<integer, string>'), { record = 'string' })
check(sample:gsub('cache table', 'cache { [integer]: { score: string } }'), { score = 'string' })
check(sample:gsub('cache table', 'cache unknown'), { score = 'any' })

TEST_FRAME(sample, function (_, uri, scope)
    local code = assert(scope:getDocument(uri)).text
    local point = assert(code:find('record.score', 1, true)) + 7
    local defs = ls.feature.definition(uri, point)
    lt.assertEquals(#defs, 1)
    lt.assertEquals(defs[1].uri, uri)
    lt.assertEquals(defs[1].range[1], assert(code:find('score = 0', 1, true)) - 1)
    local found = {}
    for _, entry in ipairs(ls.feature.completion(uri, point - 1)) do
        found[entry.label:match('^%w+')] = true
    end
    assert(found.score and found.completed and found.entries)
end)

check([[
---@param rows table
---@param key integer
---@param other integer
local function find(rows, key, other)
    local before = rows[key].score
    if not rows[key] then rows[key] = { score = 0 } end
    local current = rows[key].score
    local after = rows[other].score
end
]], { before = 'any', current = 'integer~', after = 'any' })

local maybe = [[
---@param rows table
---@param key integer
local function find(rows, key)
    if key < 1 then return nil end
    if not rows[key] then rows[key] = { id = key, text = 'initial' } end
    local candidate = rows[key]
    return candidate
end
local row = find({}, 2)
if not row then return end
local id = row.id
local text = row.text
]]
check(maybe, { id = 'integer~', text = 'string~' })
TEST_FRAME(maybe, function (_, uri, scope)
    local code = assert(scope:getDocument(uri)).text
    local offset = assert(code:find('local row =', 1, true)) + 6
    local hover = assert(ls.feature.hover(uri, offset))
    assert(hover.items[1].label:find('nil | {', 1, true), hover.items[1].label)
    local point = assert(code:find('row.text', 1, true)) + 4
    local defs = ls.feature.definition(uri, point)
    lt.assertEquals(#defs, 1)
    lt.assertEquals(defs[1].range[1], assert(code:find('text = ', 1, true)) - 1)
end)

for _, change in ipairs {
    { 'if not cache%[id%]', 'if not cache[other]' },
    { 'cache%[id%] = {', 'cache[other] = {' },
    { 'return cache%[id%]', 'return cache[other]' },
    { 'return cache%[id%]', 'consume(cache)\n    return cache[id]' },
    { 'return cache%[id%]', 'id = id + 1\n    return cache[id]' },
    { 'cache%[id%] = {', 'local id = 2\n        cache[id] = {' },
    { 'score = 0', 'score = compute(cache)' },
    { 'score = 0', '[id] = 0' },
    { 'score = 0', 'score = 0, score = 1' },
    { 'score = 0', "score = 0, ['score'] = 1" },
    { 'cache%[id%] = {', 'cache.extra[id] = {' },
    { 'return cache%[id%]', 'return cache.extra[id]' },
    { 'if not cache%[id%]', 'if cache[id] == nil' },
    { 'if not cache', 'cache[id] = 5\n    if not cache' },
    { 'if not cache', 'local alias = cache\n    alias[id] = 5\n    if not cache' },
    { 'if not cache', 'local function change() cache[id] = true end\n    if not cache' },
    { '    end\n    return cache', '    else\n        cache[id] = false\n    end\n    return cache' },
    { 'cache%[id%] = {', 'cache[id], cache.extra = {}, {' },
    { 'if not cache', 'local function swap() cache = {} end\n    if not cache' },
    { 'if not cache', 'local other = cache\n    local function overwrite() other[id] = 5 end\n    if not cache' },
    { 'if not cache', 'cache = cache or {}\n    if not cache' },
    { 'if not cache', 'local function mutate() id = 3 end\n    if not cache' },
} do
    local text = sample:gsub(change[1], change[2])
    check(text, { score = 'any' })
end

check(sample:gsub('cache%[id%]', 'cache.data[id]'):gsub('    if not cache', '    if not cache.data then cache.data = {} end\n    if not cache'), { score = 'integer~' })

TEST_FRAME(sample .. [[
record.score = 'not a score'
record.extra = true
]], function (_, uri)
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        assert(d.code ~= 'type-assign-mismatch' and d.code ~= 'type-inject-field', d.code)
    end
end)

TEST_FRAME([[
---@type Database
local db
local row = db:query({}, 123)
local read = row.value
]], function (_, uri, scope)
    local parse = require 'parser'.parse
    local other = scope.uri / 'database.lua'
    local raw = [[
---@class Database
local Database = {}
---@param rows table
---@param id integer
function Database:query(rows, id)
    if not rows[id] then rows[id] = { value = 1 } end
    return rows[id]
end
]]
    local document = assert(scope:getDocument(uri))
    local offset = assert(document.text:find('local read =', 1, true)) + 6
    local function verify(code, expected) ---@async
        scope.vm:publish(other, parse(code))
        local hover = assert(ls.feature.hover(uri, offset))
        lt.assertEquals(hover.items[1].label, 'local read: ' .. expected)
    end
    verify(raw, 'integer~')
    verify(raw:gsub('value = 1', 'value = "old"'), 'string~')
    verify(raw:gsub('rows%[id%] =', 'rows[1] ='), 'any')
    scope.vm:publish(other, nil)
end)
