local config = { ['Lua.runtime.nonstandardSymbol'] = { 'in' } }

TEST_FRAME([[
---@class Player
---@field <!name!> string
---@field score integer
---@type Player
local player
local <?name?>, score in player
local result = <?name?>
---@type string
local invalid = score
]], function (marks, uri)
    local key, declaration, read = marks['!'][1], marks['?'][1], marks['?'][2]
    local hover = assert(ls.feature.hover(uri, read[1]))
    assert(hover.value:find('string', 1, true), hover.value)
    local source = ls.feature.definition(uri, declaration[1])
    lt.assertEquals(#source, 1)
    lt.assertEquals(source[1].range[1], key[1])
    local definitions = ls.feature.definition(uri, read[1])
    lt.assertEquals(definitions[1].range[1], declaration[1])
    local codes = {}
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        if d.code:find('^type%-') or d.code == 'undefined-field' then
            codes[#codes+1] = d.code
        end
    end
    lt.assertEquals(codes, { 'type-assign-mismatch' })
end, config)

TEST_FRAME([[
local data = { <!port!> = 80 }
local <?port?> in data
]], function (marks, uri)
    local definitions = ls.feature.definition(uri, marks['?'][1][1])
    lt.assertEquals(#definitions, 1)
    lt.assertEquals(definitions[1].range[1], marks['!'][1][1])
end, config)

for _, line in ipairs {
    'local name, sc<??> in player',
    'local name, <??> in player',
    'local <??> in player',
    'local name, score; name, sc<??> in player',
} do
    TEST_FRAME([[
---@class Data
---@field name string
---@field score integer
---@field ['bad-key'] number
---@type Data
local player
]] .. line, function (marks, uri)
        local offset = marks['?'][1][1]
        local found = {}
        for _, item in ipairs(ls.feature.completion(uri, offset)) do
            found[item.label] = item
        end
        assert(found.score, line)
        assert(not found['bad-key'], line)
        if line:find('name,', 1, true) then assert(not found.name, line) end
        lt.assertEquals(found.score.textEdit.newText, 'score')
    end, config)
end

TEST_FRAME([[
---@class Point
---@field x integer
---@param p Point
local function use(p)
    ---@type string
    local x
    x in p
    local missing in p
    return x, missing
end
]], function (_, uri)
    local codes = {}
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        if d.code:find('^type%-') or d.code == 'undefined-field' then
            codes[#codes+1] = d.code
        end
    end
    table.sort(codes)
    lt.assertEquals(codes, { 'type-assign-mismatch', 'type-undefined-field' })
end, config)

TEST_FRAME([[
local function load(id)
    return { id = id, name = 'ok' }
end
local id, name in load(<?42?>)
return id, name
]], function (marks, uri, scope)
    local refs = 0
    local ast = assert(scope.vm.files[uri])
    for _, kind in ipairs(ast.kind) do
        if kind == 'call' then refs = refs + 1 end
    end
    lt.assertEquals(refs, 1)
    local hints = ls.feature.calls.help(scope, uri, ast, assert(scope:getDocument(uri)).text, marks['?'][1][1])
    assert(hints and #hints.signatures == 1)
end, config)

TEST_FRAME([[
local <?key?>, value in ({ <!key!> = 1, value = 2 })
return key + value
]], function (marks, uri)
    local locations = ls.feature.definition(uri, marks['?'][1][1])
    lt.assertEquals(locations[1].range[1], marks['!'][1][1])
end, config)

TEST_FRAME([[
local source = { <!name!> = 'Ada' }
local <?name?> in source
return <?name?>, source.<!name!>
]], function (marks, uri, scope)
    local document = assert(scope:getDocument(uri))
    local ast = assert(document.ast)
    local first = marks['?'][1][1]
    local tokens = require 'feature.semantic'.tokens(scope, uri, ast, document.text, 0, #document.text)
    local count, keywords = 0, 0
    for _, token in ipairs(tokens) do
        if token.start == first then count = count + 1 end
        if document.text:sub(token.start + 1, token.finish) == 'in' then
            keywords = keywords + 1
        end
    end
    lt.assertEquals(count, 1)
    lt.assertEquals(keywords, 1)
    local locals = ls.feature.references(uri, first, true)
    lt.assertEquals(#locals, 2)
    lt.assertEquals(locals[2].range[1], marks['?'][2][1])
    local fields = ls.feature.references(uri, marks['!'][2][1], true)
    lt.assertEquals(#fields, 3)
    assert(not ls.feature.rename.target(scope, ast, document.text, first))
    for _, offset in ipairs { marks['?'][2][1], marks['!'][2][1] } do
        local target = assert(ls.feature.rename.target(scope, ast, document.text, offset))
        local task <close> = ls.task.create()
        assert(not ls.feature.rename.locations(scope, uri, target, 'title', task))
    end
end, {
    ['Lua.runtime.nonstandardSymbol'] = { 'in' },
    ['Lua.semantic.variable'] = true,
    ['Lua.semantic.keyword'] = true,
})

for _, case in ipairs {
    { 'false', 'type-not-indexable' },
    { '{ x: integer, y: integer }?', 'type-need-check-nil' },
} do
    TEST_FRAME('---@param p ' .. case[1] .. [[

local function use(p)
    local x, y in <?p?>
    return x, y
end
]], function (marks, uri)
        local warnings = {}
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code == case[2] then warnings[#warnings+1] = d.start end
        end
        lt.assertEquals(warnings, { marks['?'][1][1] }, case[1])
    end, config)
end
