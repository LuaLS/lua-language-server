TEST_FRAME('', function (_, uri, scope)
    scope:buildRoots({})
    local root, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local packageUri = meta.uri / 'package.lua'
    local library <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    assert(scope:awaitSnapshot(packageUri))
    local source = root.uri / 'box.lua'
    local second = root.uri / 'other.lua'
    root.uriSet[source] = true
    root.uriSet[second] = true
    root.uriSet[uri] = true
    local code = [[
local box = require 'box'
local other = require 'other'
local value = box.send { data = { id = 1 } }
local unknown = box.unknown
box.send(false)
---@type boolean
local condition
local a = condition and box or other
local b = condition and other or box
local first = a.read()
local last = b.read()
]]
    local text = [[
---@meta box
---@class Detail
---@field id integer
---@type table
local box = {}
local alias = box
---@param options { data: Detail }
---@return string
function alias.send(options) end
---@return integer
function box.read() end
return box
]]
    local file <close> = ls.file.setServerText(source, text)
    local extra <close> = ls.file.setServerText(second, [[
---@meta other
---@type table
local other = {}
---@return boolean
function other.read() end
return other
]])
    local user <close> = ls.file.setServerText(uri, code)
    assert(scope:awaitSnapshot(source))
    assert(scope:awaitSnapshot(second))
    assert(scope:awaitSnapshot(uri))
    local function hover(name) ---@async
        return assert(ls.feature.hover(uri, assert(code:find(name, 1, true)) - 1)).value
    end
    local function field(name, declaration) ---@async
        local offset = assert(code:find(name, 1, true))
        local items = ls.feature.completion(uri, offset)
        local found
        for _, item in ipairs(items) do
            if item.label:match('^[%w_]+') == name then found = true end
        end
        assert(found, name)
        local definitions = ls.feature.definition(uri, offset)
        lt.assertEquals(#definitions, 1, name)
        lt.assertEquals(definitions[1].uri, source, name)
        lt.assertEquals(definitions[1].range[1], assert(text:find(declaration, 1, true)) - 1, name)
    end
    field('send', 'send(options)')
    field('id', 'id integer')
    assert(hover('value'):find('value: string', 1, true))
    for _, name in ipairs { 'first', 'last' } do
        local types = hover(name)
        assert(types:find('boolean', 1, true) and types:find('integer', 1, true), types)
    end
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code:find('^type%-') then
            errors[#errors+1] = diag.code .. '/' .. code:sub(diag.start+1, diag.finish)
        end
    end
    lt.assertEquals(errors, { 'type-param-mismatch/false' })
    file:setServerText((text:gsub('return string', 'return boolean')))
    assert(scope:awaitSnapshot(source))
    assert(hover('value'):find('value: boolean', 1, true))
    text = text:gsub('local box = {}', 'local box = { bad = unavailable() }')
    file:setServerText(text)
    assert(scope:awaitSnapshot(source))
    field('send', 'send(options)')
    assert(hover('value'):find('value: string', 1, true))
    text = text:gsub('type table', 'class PartialModule')
    file:setServerText(text)
    assert(scope:awaitSnapshot(source))
    field('send', 'send(options)')
    assert(hover('value'):find('value: string', 1, true))
    local mismatch
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-param-mismatch' then
            mismatch = code:sub(diag.start+1, diag.finish)
        end
    end
    lt.assertEquals(mismatch, 'false')
    file:setServerText((text:gsub('unavailable%(%)', 'true'):gsub('return string', 'return integer')))
    assert(scope:awaitSnapshot(source))
    assert(hover('value'):find('value: integer', 1, true))
    for _, path in ipairs { uri, source, second } do root.uriSet[path] = nil end
    for _, path in ipairs { packageUri, source, second } do scope.vm:publish(path, nil) end
end)

TEST_FRAME([[
---@class Required
---@field id integer
---@type table
local box = {
    ---@type string
    name = 'ok'
}
box.name = false
---@type Required
local value = box
local unknown = box.missing
]], function (_, uri, scope)
    local errors = {}
    local text = assert(scope:getDocument(uri)).text
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code:find('^type%-') then
            errors[#errors+1] = diag.code .. '/' .. text:sub(diag.start+1, diag.finish)
        end
    end
    lt.assertEquals(errors, { 'type-assign-mismatch/false' })
end)

TEST_FRAME([[
local t = {
    bad = unavailable(),
    ---@type integer
    count = 2,
    inner = { id = 0 },
}
local alias = t
---@param id integer
---@return string
function alias.find(id) return '' end
t.count = false
alias.inner.id = 9
t.inner.code = true
local id = t.inner.id
local code = alias.inner.code
local result = (t).find(false)
local missing = alias.typo
alias.find = nil
local deleted = t.find(1)
]], function (_, uri, scope)
    local code = assert(scope:getDocument(uri)).text
    local function hover(name, expected) ---@async
        local offset = assert(code:find('local ' .. name .. ' =', 1, true)) + 5
        local value = assert(ls.feature.hover(uri, offset)).value
        assert(value:find(name .. ': ' .. expected, 1, true), value)
    end
    hover('id', '9')
    hover('code', 'true')
    hover('result', 'string')
    local offset = assert(code:find('find(false)', 1, true))
    local definitions = ls.feature.definition(uri, offset)
    lt.assertEquals(#definitions, 1)
    lt.assertEquals(definitions[1].range[1], assert(code:find('find(id)', 1, true)) - 1)
    local found
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        if item.label:match('^find') then found = true end
    end
    assert(found)
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code:find('^type%-') then
            errors[#errors+1] = diag.code .. '/' .. code:sub(diag.start+1, diag.finish)
        end
    end
    table.sort(errors)
    lt.assertEquals(errors, {
        'type-assign-mismatch/false',
        'type-param-mismatch/false',
        'type-undefined-field/find',
        'type-undefined-field/typo',
    })
end)
