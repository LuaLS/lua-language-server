local config = { ['Lua.runtime.environment'] = 'Sandbox' }

TEST_FRAME([[
---@class Sandbox
---@field <!publish!> fun(name: string)
<?publish?>('valid')
publish(42)
_ENV.publish(42)
missing()
do
    local _ENV = { publish = function() end }
    publish()
end
]], function (marks, uri)
    local read = marks['?'][1][1]
    local codes = {}
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        if d.code ~= 'unused-local' then
            codes[#codes+1] = d.code
        end
    end
    table.sort(codes)
    lt.assertEquals(codes, { 'type-param-mismatch', 'type-param-mismatch', 'undefined-env-child' })
    local hover = assert(ls.feature.hover(uri, read))
    assert(hover.value:find('string', 1, true), hover.value)
    assert(hover.value:find('_ENV.publish', 1, true), hover.value)
    local definitions = ls.feature.definition(uri, read)
    lt.assertEquals(#definitions, 1)
    lt.assertEquals(definitions[1].range[1], marks['!'][1][1])
end, config)

TEST_FRAME([[
---@class ExplicitEnv
---@field publish fun(name: string)
---@type ExplicitEnv
local _ENV = ...
local function nested()
    publish(123)
end
nested()
]], function (_, uri)
    local codes = {}
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        if d.code == 'type-param-mismatch' then codes[#codes+1] = d.code end
    end
    lt.assertEquals(codes, { 'type-param-mismatch' })
end)

TEST_FRAME([[
---@class Sandbox
---@field publish fun(name: string)
<?publish?>('ok')
<?_ENV?>.<?publish?>('ok')
]], function (marks, uri, scope)
    local tokens = marks['?']
    local refs = ls.feature.references(uri, tokens[2][1], true)
    lt.assertEquals(#refs, 1)
    lt.assertEquals(refs[1].range[1], tokens[2][1])
    local ast = assert(scope.vm:getCurrentSnapshot(uri))
    local document = assert(scope.documents[uri])
    for _, mark in ipairs(tokens) do
        local target = assert(ls.feature.rename.target(scope, ast, document.text, mark[1]))
        local task <close> = ls.task.create()
        assert(not ls.feature.rename.locations(scope, uri, target, 'renamed', task))
    end
end, config)

TEST_FRAME('run()', function (_, uri)
    local diagnostics = ls.feature.diagnostic(uri)
    lt.assertEquals(#diagnostics, 1)
    lt.assertEquals(diagnostics[1].code, 'cats-undefined-name')
    assert(diagnostics[1].message:find('Sandbox', 1, true))
end, config)

TEST_FRAME([[
---@alias Sandbox { publish: fun(name: string) }
local function nested()
    publish(123)
end
nested()
]], function (_, uri)
    local diagnostics = ls.feature.diagnostic(uri)
    lt.assertEquals(#diagnostics, 1)
    lt.assertEquals(diagnostics[1].code, 'type-param-mismatch')
end, config)

TEST_FRAME([[
---@class Sandbox
---@field publish fun(name: string)
publish(123)
_ENV.publish(123)
_ENV = { publish = function(x) end }
publish(123)
_ENV.publish(123)
]], function (_, uri)
    local mismatches = 0
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        if d.code == 'type-param-mismatch' then mismatches = mismatches + 1 end
    end
    lt.assertEquals(mismatches, 2)
end, config)

for _, word in ipairs { 'pub', '' } do
    TEST_FRAME([[
---@class Sandbox
---@field publish fun(name: string)
---@field public_key string
---@field ['pub-invalid'] string
local public_key = 1
local value = ]] .. word .. '<??>', function (marks, uri)
        local found = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.label:match('^publish') then found.publish = true end
            assert(item.label ~= 'pub-invalid')
            assert(item.label ~= 'print')
        end
        assert(found.publish, word)
    end, config)
end

TEST_FRAME([[
local bare = <?player_min?>
local via = _ENV.<?player_min?>
local explicit = Host.<?player_min?>
local extra = player_more
local hidden = private_name
local typo = unlistedKey
do
    local _ENV = {}
    local isolated = player_min
end
]], function (marks, uri, scope)
    local library = scope.uri / 'host.lua'
    local host <close> = ls.file.setServerText(library, [[
---@class SharedHost: { [string]: any }
Host = _ENV
]])
    local extension = scope.uri / 'host-fields.lua'
    local code, fields = test.catch([[
---@class SharedHost
---@field <!player_min!> integer
---@field player_more? string
---@field private private_name boolean
]], '!')
    local file <close> = ls.file.setServerText(extension, code)
    assert(scope:awaitSnapshot(library))
    assert(scope:awaitSnapshot(extension))
    local doc = assert(scope:getDocument(uri))
    for _, mark in ipairs(marks['?']) do
        local hover = assert(ls.feature.hover(uri, mark[1]))
        assert(hover.value:find('integer', 1, true), hover.value)
        local defs = ls.feature.definition(uri, mark[1])
        lt.assertEquals(#defs, 1)
        lt.assertEquals(defs[1].uri, extension)
        lt.assertEquals(defs[1].range[1], fields['!'][1][1])
    end
    local extra = assert(ls.feature.hover(uri, assert(doc.text:find('extra', 1, true))))
    assert(extra.value:find('string | nil', 1, true), extra.value)
    local isolated = assert(ls.feature.hover(uri, assert(doc.text:find('isolated', 1, true))))
    assert(not isolated.value:find('integer', 1, true), isolated.value)
    local unknown = {}
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        if diagnostic.code == 'undefined-global' then
            unknown[doc.text:sub(diagnostic.start + 1, diagnostic.finish)] = true
        end
    end
    lt.assertEquals(unknown, { private_name = true, unlistedKey = true })
    file:setServerText('')
    assert(scope:awaitSnapshot(extension))
    lt.assertEquals(#ls.feature.definition(uri, marks['?'][1][1]), 0)
    local after = assert(ls.feature.hover(uri, marks['?'][1][1]))
    assert(not after.value:find('integer', 1, true), after.value)
end)

TEST_FRAME([[
---@class SharedHost
---@field player_min integer
Host = _ENV
<!player_min!> = 'actual'
local bare = <?player_min?>
local alias = Host.<?player_min?>
local via = _ENV.<?player_min?>
]], function (marks, uri)
    for _, mark in ipairs(marks['?']) do
        local hover = assert(ls.feature.hover(uri, mark[1]))
        assert(hover.value:find('actual', 1, true), hover.value)
        local defs = ls.feature.definition(uri, mark[1])
        lt.assertEquals(#defs, 1)
        lt.assertEquals(defs[1].range[1], marks['!'][1][1])
    end
end)

TEST_FRAME([[
---@class HostAPI
---@field publish fun(name: string)
---@field published integer
---@field private publishSecret boolean
Host = _ENV
publish(42)
_ENV.publish(42)
Host.publish(42)
local function use()
    local bare = publ<??>
    local explicit = Host.publ<??>
    local via = _ENV.publ<??>
end
]], function (marks, uri)
    local errors = 0
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        if diagnostic.code == 'type-param-mismatch' then errors = errors + 1 end
    end
    lt.assertEquals(errors, 3)
    for _, mark in ipairs(marks['?']) do
        local field, callback
        for _, item in ipairs(ls.feature.completion(uri, mark[1])) do
            if item.label == 'published' and item.kind ~= ls.spec.CompletionItemKind.Text then field = true end
            if item.label:match('^publish%(') or item.label == 'publish' then callback = true end
        end
        assert(field and callback, mark[1])
    end
end)

TEST_FRAME([[
---@class HostAPI
---@field version integer
Host = _ENV
local before = Host.<?version?>
version = 'updated'
local after = Host.<?version?>
]], function (marks, uri)
    local before = assert(ls.feature.hover(uri, marks['?'][1][1]))
    local after = assert(ls.feature.hover(uri, marks['?'][2][1]))
    assert(before.value:find('integer', 1, true), before.value)
    assert(after.value:find('updated', 1, true), after.value)
end)

TEST_FRAME([[
do
    local _ENV = {}
    ---@class SandboxHost
    ---@field hidden integer
    local host = _ENV
end
---@class Unrelated
---@field other integer
local unrelated = {}
return hidden, other
]], function (_, uri)
    local count = 0
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        if diagnostic.code == 'undefined-global' then count = count + 1 end
    end
    lt.assertEquals(count, 2)
end)

---@async
---@param marks table
---@param uri Uri
local function checkWrites(marks, uri)
    local reports = {}
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        if d.code == 'type-assign-mismatch' then
            reports[#reports+1] = d.start
        end
    end
    table.sort(reports)
    local expected = {}
    for _, token in ipairs(marks['?']) do
        expected[#expected+1] = token[1]
    end
    lt.assertEquals(reports, expected)
end

TEST_FRAME([[
---@class Sandbox
---@field Version string
---@field Enabled boolean
---@field Note? string
---@field (readonly) Id integer
Version = <?42?>
_ENV.Version = <?42?>
Version, Enabled = 'ok', <?1?>
Note = nil
Version = <?nil?>
<?Id?> = 1
local function nested()
    Enabled = 'yes'
    _ENV.Enabled = 'yes'
end
nested()
do
    local Version
    Version = 42
end
do
    local _ENV = {}
    Enabled = 1
end
_ENV = {}
Version = 42
]], checkWrites, config)

TEST_FRAME([[
---@alias Sandbox { Version: string }
Version = <?false?>
_ENV.Version = <?false?>
local function nested()
    Version = <?false?>
    _ENV.Version = <?false?>
end
nested()
]], checkWrites, config)

TEST_FRAME([[
---@class CustomEnv
---@field Enabled boolean
---@type CustomEnv
local _ENV = ...
Enabled = <?123?>
_ENV.Enabled = <?123?>
]], checkWrites)

TEST_FRAME([[
---@class Sandbox: { [string]: any }
---@field version string
---@field enabled? boolean
---@field (readonly) id integer
version = '1'
enabled = nil
id = 1
<?other?> = 11
do
    local _ENV = {}
    <?version?> = 42
end
_ENV = {}
<?version?> = 42
]], function (marks, uri)
    local seen = { ['global-element'] = {}, ['lowercase-global'] = {} }
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        local reports = seen[d.code]
        if reports then reports[#reports+1] = d.start end
    end
    local names = marks['?']
    for _, reports in pairs(seen) do
        table.sort(reports)
        lt.assertEquals(reports, { names[1][1], names[2][1], names[3][1] })
    end
end, {
    ['Lua.runtime.environment'] = 'Sandbox',
    ['Lua.diagnostics.neededFileStatus'] = { ['global-element'] = 'Any' },
})

TEST_FRAME([[
---@class ArgumentEnv
---@field Enabled boolean
---@param _ENV ArgumentEnv
local function run(_ENV)
    Enabled = <?1?>
    _ENV.Enabled = <?1?>
end
run(...)
]], checkWrites)

TEST_FRAME([[
---@class ReboundEnv
---@field Enabled boolean
---@type ReboundEnv
local env
_ENV = env
Enabled = <?1?>
_ENV.Enabled = <?1?>
]], checkWrites)
