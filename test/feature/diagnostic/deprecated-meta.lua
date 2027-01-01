---@diagnostic disable: await-in-sync

TEST_FRAME([[
print('hello')
MissingFromStandardLibrary()
---@param value string?
---@param flag boolean
local function check(value, flag)
    assert(value)
    assert(flag)
end

---@param value string?
---@return string
local function read(value)
    if value then
        return value
    end
    error('missing value')
end

local function abort()
    error('missing value')
end
local stop = error
local function relay()
    abort()
end
---@param value string?
---@return string
local function wrapped(value)
    if value then
        return value
    end
    relay()
end

---@param value string?
---@param fail boolean
---@return string
local function maybeRead(value, fail)
    if value then
        return value
    end
    if fail then
        error('missing value')
    end<??>
end

local function error(_) end
---@param value string?
---@return string
local function shadowed(value)
    if value then
        return value
    end
    error('missing value')<??>
end

local function mayReturn(fail)
    if not fail then
        return
    end
    abort()
end
---@param value string?
---@param fail boolean
---@return string
local function returningWrapper(value, fail)
    if value then
        return value
    end
    mayReturn(fail)<??>
end

local function recursive()
    recursive()
end
---@param value string?
---@return string
local function unresolvedWrapper(value)
    if value then
        return value
    end
    recursive()<??>
end

---@param value string
local function text(value) end
---@param value integer
local function number(value) end
---@param value table
local function tableValue(value) end

local inspectType = type
---@param value string|table
local function checkType(value)
    if inspectType(value) ~= 'table' then
        text(value)
        return
    end
    tableValue(value)
end

---@param list string[]
---@param dictionary table<string, integer>
---@param optional table<string, integer>?
local function iterate(list, dictionary, optional)
    for index, item in ipairs(list) do
        number(index)
        text(item)
        number(<?item?>)
    end
    for key, value in pairs(dictionary) do
        text(key)
        number(<?key?>)
        number(value)
        text(<?value?>)
    end
    for key, value in pairs(optional or {}) do
        text(key)
        number(value)
    end
end

local ensure = assert
---@param left string?
---@param right table?
local function both(left, right)
    ensure(left and right)
    text(left)
    tableValue(right)
    left = nil
    text(<?left?>)
end

---@param flag boolean
---@param value string?
local function notAlways(flag, value)
    if flag then
        ensure(value)
    end
    text(<?value?>)
end

local inspect = type
---@param value string?
local function noAssertion(value)
    inspect(value)
    text(<?value?>)
end

---@param left string?
---@param right table?
local function either(left, right)
    ensure(left or right)
    text(<?left?>)
end

---@param value string?
---@param failed boolean
local function guard(value, failed)
    if failed or not value then
        stop('missing value')
    end
    text(value)
end

---@param value string?
local function returnsNormally(value)
    if not value then
        error('missing value')
    end
    text(<?value?>)
end

---@param value string?
local function reassignedAfterGuard(value)
    if not value then
        stop('missing value')
    end
    value = nil
    text(<?value?>)
end

---@param value string?
---@param abort (fun(message: string))?
local function optionalCall(value, abort)
    if not value then
        abort?('missing value')
    end
    text(<?value?>)
end

---@param value string|false
local function textOrFalse(value) end

---@param value string|false|nil
local function nilGuard(value)
    if value == nil then
        stop('missing value')
    end
    textOrFalse(value)
    text(<?value?>)
end
]], function (catched, uri, scope)
    scope:buildRoots({})
    local metaRoot
    for _, root in ipairs(scope.roots) do
        if root.kind == 'builtin' then
            metaRoot = root
        end
    end
    assert(metaRoot, 'meta root not built')
    local globals <close> = test.openBuiltin(scope, metaRoot.uri / 'tools.lua')
    local baseUri = metaRoot.uri / 'basic.lua'
    local content = assert(ls.afs.read(baseUri))
    local metaFile <close> = ls.file.setServerText(baseUri, content)
    metaRoot.uriSet[baseUri] = true
    assert(scope:awaitSnapshot(baseUri))
    local file = assert(ls.file.get(uri))
    ls.file.setClientText(uri, assert(file.serverText), file.clientVersion + 1)
    assert(scope:awaitSnapshot(uri))
    local errors = {}
    local missing = {}
    local mismatches = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'undefined-global' then
            errors[#errors+1] = diag.message
        elseif diag.code == 'missing-return' then
            missing[#missing+1] = { diag.start, diag.finish }
        elseif diag.code == 'type-param-mismatch' then
            mismatches[#mismatches+1] = { diag.start, diag.finish }
        end
    end
    lt.assertEquals(errors, { 'Undefined global `MissingFromStandardLibrary`.' })
    local marks = catched['?']
    lt.assertEquals(missing, { marks[1], marks[2], marks[3], marks[4] })
    lt.assertEquals(mismatches, {
        marks[5], marks[6], marks[7], marks[8], marks[9], marks[10], marks[11],
        marks[12], marks[13], marks[14], marks[15],
    })
    scope.vm:publish(baseUri, nil)
    metaRoot.uriSet[baseUri] = nil
    scope.roots = {}
end)

TEST_FRAME([[
---@type DeprecatedShell
local shell
local old = shell.old
local current = shell.current
]], function (_, uri, scope)
    scope.config:set(scope.uri, 'Lua.runtime.version', 'Lua 5.5')
    scope:buildRoots({})
    local metaRoot
    for _, root in ipairs(scope.roots) do
        if root.kind == 'builtin' then
            metaRoot = root
        end
    end
    assert(metaRoot, 'meta root not built')

    local metaUri = metaRoot.uri / 'deprecated-shell.lua'
    local metaText = [[
---@meta _
---@class DeprecatedShell
---@deprecated
---@field old number
---@field current number
DeprecatedShell = {}
]]
    local metaFile <close> = ls.file.setServerText(metaUri, metaText)
    metaRoot.uriSet[metaUri] = true
    assert(scope:awaitSnapshot(metaUri))
    assert(scope:awaitSnapshot(uri))

    local deprecated = 0
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'deprecated' then
            deprecated = deprecated + 1
        end
    end
    assert(deprecated == 1, ('expected one deprecated field read, actual %d'):format(deprecated))

    scope.vm:publish(metaUri, nil)
    metaRoot.uriSet[metaUri] = nil
    scope.config:set(scope.uri, 'Lua.runtime.version', nil)
    scope.roots = {}
end)

for _, version in ipairs { 'Lua 5.4', 'Lua 5.5' } do
    TEST_FRAME([[
local values = table.<?create?>(8)
return values, table.<?create?>(<?'invalid'?>, 2)
]], function (catched, uri, scope)
        scope.config:set(scope.uri, 'Lua.runtime.version', version)
        scope:buildRoots({})
        local metaRoot
        for _, root in ipairs(scope.roots) do
            if root.kind == 'builtin' then
                metaRoot = root
            end
        end
        assert(metaRoot, 'meta root not built')

        local tableUri = metaRoot.uri / 'table.lua'
        local metaFile <close> = ls.file.setServerText(tableUri, assert(ls.afs.read(tableUri)))
        metaRoot.uriSet[tableUri] = true
        assert(scope:awaitSnapshot(tableUri))
        local file = assert(ls.file.get(uri))
        ls.file.setClientText(uri, assert(file.serverText), file.clientVersion + 1)
        assert(scope:awaitSnapshot(uri))

        local missing, mismatches = {}, {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            assert(diag.code ~= 'type-undefined-field')
            if diag.code == 'version-mismatch' then
                missing[#missing+1] = { diag.start, diag.finish }
            elseif diag.code == 'type-param-mismatch' then
                mismatches[#mismatches+1] = { diag.start, diag.finish }
            end
        end
        local marks = catched['?']
        if version == 'Lua 5.5' then
            lt.assertEquals(missing, {})
            lt.assertEquals(mismatches, { marks[3] })
        else
            lt.assertEquals(missing, { marks[1], marks[2] })
            lt.assertEquals(mismatches, {})
        end

        scope.vm:publish(tableUri, nil)
        metaRoot.uriSet[tableUri] = nil
        scope.config:set(scope.uri, 'Lua.runtime.version', nil)
        scope.roots = {}
    end)
end

TEST_FRAME([[
local function count(...)
    return select('#', ...)
end
local n = select('#', 1, 2)
]], function (_, uri, scope)
    scope:buildRoots({})
    local root
    for _, item in ipairs(scope.roots) do
        if item.kind == 'builtin' then
            root = item
            break
        end
    end
    local basic <close> = test.openBuiltin(scope, assert(root).uri / 'basic.lua')
    local ast = assert(scope:awaitSnapshot(uri))
    local calls = 0
    for node, kind in ipairs(ast.kind) do
        if kind == 'call' then
            local value, complete = scope.vm:evaluate(uri, node)
            lt.assertEquals(complete, true)
            lt.assertEquals(ls.vm.valueType(value), 'integer')
            calls = calls + 1
        end
    end
    lt.assertEquals(calls, 2)
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'redundant-parameter', diag.message)
    end
    scope.roots = {}
end)

TEST_FRAME([[
collectgarbage('param', 'pause', 200)
collectgarbage('incremental', 200, 200)
collectgarbage('stop')
collectgarbage('not-an-opt')
]], function (_, uri, scope)
    scope.config:set(scope.uri, 'Lua.runtime.version', 'Lua 5.5')
    scope:buildRoots({})
    local metaRoot
    for _, root in ipairs(scope.roots) do
        if root.kind == 'builtin' then
            metaRoot = root
        end
    end
    assert(metaRoot, 'meta root not built')

    local baseUri = metaRoot.uri / 'basic.lua'
    local content = assert(ls.afs.read(baseUri))
    assert(content:find('"param"', 1, true), '5.5 meta basic.lua should contain param')
    local metaFile <close> = ls.file.setServerText(baseUri, content)
    metaRoot.uriSet[baseUri] = true
    assert(scope:awaitSnapshot(baseUri))
    assert(scope:awaitSnapshot(uri))

    local file = ls.file.get(uri)
    if file then
        ls.file.setClientText(uri, assert(file.serverText), file.clientVersion + 1)
    end
    local mismatches = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-param-mismatch' then
            mismatches[#mismatches+1] = diag
        end
    end
    assert(#mismatches == 1, 'expected 1 param-type-mismatch, actual {}' % { #mismatches })

    scope.vm:publish(baseUri, nil)
    metaRoot.uriSet[baseUri] = nil
    scope.config:set(scope.uri, 'Lua.runtime.version', nil)
    scope.roots = {}
end)

TEST_FRAME([[
local function search(name)
    local filename, err = package.searchpath(name, package.path)
    if not filename then
        return err
    end
    io.open(filename)
end
]], function (_, uri, scope)
    scope.config:set(scope.uri, 'Lua.runtime.version', 'Lua 5.5')
    scope:buildRoots({})
    local metaRoot
    for _, root in ipairs(scope.roots) do
        if root.kind == 'builtin' then
            metaRoot = root
        end
    end
    assert(metaRoot, 'meta root not built')

    local basicUri = metaRoot.uri / 'basic.lua'
    local ioUri = metaRoot.uri / 'io.lua'
    local tools <close> = test.openBuiltin(scope, metaRoot.uri / 'tools-lua.lua')
    local packageUri = metaRoot.uri / 'package.lua'
    local basicFile <close> = ls.file.setServerText(basicUri, assert(ls.afs.read(basicUri)))
    local ioFile <close> = ls.file.setServerText(ioUri, assert(ls.afs.read(ioUri)))
    local packageFile <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    local metaUris = { basicUri, ioUri, packageUri }
    for _, metaUri in ipairs(metaUris) do
        metaRoot.uriSet[metaUri] = true
        assert(scope:awaitSnapshot(metaUri))
    end
    assert(scope:awaitSnapshot(uri))

    local file = ls.file.get(uri)
    if file then
        ls.file.setClientText(uri, assert(file.serverText), file.clientVersion + 1)
    end
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'type-param-mismatch', 'param-type-mismatch should NOT fire: {}' % { diag.message })
    end

    for _, metaUri in ipairs(metaUris) do
        scope.vm:publish(metaUri, nil)
        metaRoot.uriSet[metaUri] = nil
    end
    scope.config:set(scope.uri, 'Lua.runtime.version', nil)
    scope.roots = {}
end)

TEST_FRAME([[
---@type Lua.DebugInfo
local full = debug.getinfo(1)
---@type Lua.DebugInfo
local partial = debug.getinfo(1, 'S')
local zero = debug.getinfo(0, 'S')
local current = debug.getinfo(1, 'S')
local caller = debug.getinfo(2, 'S')
local a = zero.source
local b = current.<!source!>
local c = <?caller?>.source
if caller then
    local d = caller.source
end
---@type thread
local co
---@type async fun(): integer
local f
local byFunction = debug.getinfo(co, f, 'S')
local file = byFunction.source
local named = debug.getinfo(2, 'nL')
if named then
    local n = <?named.name?>:sub(1)
    local line = <?named.activelines?>[1]
end
local other = debug.getinfo(co, 1, 'S')
return <?other?>.source
]], function (catched, uri, scope)
    scope:buildRoots({})
    local meta = assert(scope.roots[2])
    local debugUri = meta.uri / 'debug.lua'
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local library <close> = test.openBuiltin(scope, debugUri)
    local offset = catched['!'][1][1]
    local labels = {}
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        labels[item.label] = true
    end
    assert(labels.source and labels.short_src and labels.what)
    assert(labels.linedefined and labels.lastlinedefined)
    assert(not labels.func and not labels.currentline)

    local target = assert(ls.feature.definition(uri, offset + 1)[1])
    lt.assertEquals(target.uri, tools.uri)
    local text = assert(scope:getDocument(tools.uri)).text
    lt.assertEquals(text:sub(target.range[1]+1, target.range[2]), 'source')
    assert(text:sub(1, target.range[1]):find('@field%s+$', 1))

    local document = assert(scope:getDocument(uri))
    local warnings, mismatches = {}, {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-need-check-nil' then
            warnings[#warnings+1] = { diag.start, diag.finish }
        elseif diag.code == 'type-assign-mismatch' then
            mismatches[#mismatches+1] = document.text:sub(diag.start+1, diag.finish)
        end
        assert(diag.code ~= 'type-param-mismatch', diag.message)
    end
    lt.assertEquals(warnings, catched['?'])
    lt.assertEquals(mismatches, { "debug.getinfo(1, 'S')" })
    scope.roots = {}
end, {
    ['Lua.runtime.version'] = 'Lua 5.5',
    ['Lua.diagnostics.neededFileStatus'] = {
        ['type-need-check-nil'] = 'Any',
        ['type-assign-mismatch'] = 'Any',
        ['type-param-mismatch'] = 'Any',
    },
})

TEST_FRAME([[
---@deprecated
---@class LegacyRecord
---@field current integer
---@deprecated
---@field obsolete integer
local LegacyRecord = {}
local alias = <?LegacyRecord?>
---@type LegacyRecord
local instance
local x = instance.current
local y = instance.<?obsolete?>
instance.<?obsolete?> = 1

---@deprecated
---@class LegacyOptions
---@field identifier string

local current = {}
---@type LegacyOptions
local options
local name = options.identifier
print(current)

---@deprecated
---@class Detached

local untouched = {}
print(untouched)

---@deprecated
---@class FirstClass
---@class LastClass
local LastClass = {}
print(LastClass)
]], function (marks, uri)
    local actual = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'deprecated' then
            actual[#actual+1] = { diag.start, diag.finish }
        end
    end
    lt.assertEquals(actual, marks['?'])
end)

TEST_FRAME([[
---@type Options
local options
local value = options.first
local other = options.<?second?>
]], function (marks, uri, scope)
    local source = scope.uri / 'deprecated-options.lua'
    local file <close> = ls.file.setServerText(source, '')
    local function check(code, expected)
        file:setServerText(code)
        assert(scope:awaitSnapshot(source))
        local actual = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'deprecated' then
                actual[#actual+1] = { diag.start, diag.finish }
            end
        end
        lt.assertEquals(actual, expected and marks['?'] or {})
    end
    local code = [[
---@meta
---@deprecated
---@class Options
---@field first integer
---@deprecated
---@field second integer
]]
    check(code, true)
    check((code:gsub('%-%-%-@deprecated\n%-%-%-@field', '---@field')), false)
    check(code, true)
    scope.vm:publish(source, nil)
end)

TEST_FRAME([[
local a = <?OldAlias?>
local b = <?OldField?>
local c = <?OldTable?>
local d = <?OldLocal?>
<?oldFunction?>()
local current = Source
local OldAlias = {}
local same = OldAlias
do
    local _ENV = {}
    local own = OldTable
end
local mixed = MixedSources
local updated = Replaced
]], function (marks, uri, scope)
    local source = scope.uri / 'deprecated-globals.lua'
    local other = scope.uri / 'available.lua'
    local code = [[
---@meta
Source = { field = {} }
---@deprecated
OldAlias = Source
---@deprecated
OldField = Source.field
---@deprecated
OldTable = {}
local object = {}
---@deprecated
OldLocal = object
---@deprecated
function oldFunction() end
---@deprecated
MixedSources = {}
---@deprecated
Replaced = {}
Replaced = {}
]]
    local file <close> = ls.file.setServerText(source, code)
    local available <close> = ls.file.setServerText(other, 'MixedSources = {}\nOldTable.extra = 1')
    assert(scope:awaitSnapshot(other))
    ---@async
    local function check(expected)
        assert(scope:awaitSnapshot(source))
        local actual = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'deprecated' then
                actual[#actual+1] = { diag.start, diag.finish }
            end
        end
        lt.assertEquals(actual, expected)
    end
    check(marks['?'])
    file:setServerText((code:gsub('%-%-%-@deprecated', '')))
    check({})
    file:setServerText(code)
    check(marks['?'])
    scope.vm:publish(source, nil)
    scope.vm:publish(other, nil)
end)

TEST_FRAME([[
---@deprecated Use newApi() instead.
local function oldApi() end
---@deprecated # 迁移到新版，完成度 100%。
local legacy = 1
---@deprecated
local unchanged = 2
<?oldApi?>()
print(<?legacy?>, <?unchanged?>)
]], function (marks, uri)
    local actual = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'deprecated' then
            actual[diag.start] = diag.message
            lt.assertEquals(diag.tags, { ls.spec.DiagnosticTag.Deprecated })
        end
    end
    local prefix = ~'Deprecated.'
    lt.assertEquals(actual, {
        [marks['?'][1][1]] = prefix .. ' Use newApi() instead.',
        [marks['?'][2][1]] = prefix .. ' 迁移到新版，完成度 100%。',
        [marks['?'][3][1]] = prefix,
    })
end)

TEST_FRAME([[
<?oldApi?>()
---@type Tool
local tool
tool:<?run?>()
print(tool.<?old?>, tool.current)
print(<?Previous?>, <?Same?>, Mixed)
]], function (marks, uri, scope)
    local source = scope.uri / 'old-api.lua'
    local other = scope.uri / 'more-old-api.lua'
    local code = [[
---@meta
---@deprecated Use newApi().
function oldApi() end
---@deprecated Use NewTool.
---@class Tool
---@field current integer
---@deprecated Use current.
---@field old integer
local Tool = {}
---@deprecated Try start().
function Tool:run() end
---@deprecated Use First.
Previous = 1
---@deprecated Use Current.
Same = 1
---@deprecated Use Second.
Mixed = 1
]]
    local file <close> = ls.file.setServerText(source, code)
    local second <close> = ls.file.setServerText(other, [[
---@meta
---@deprecated Use Second.
Previous = 1
---@deprecated Use Current.
Same = 1
Mixed = 1
]])
    assert(scope:awaitSnapshot(other))
    ---@async
    local function check(suggestion)
        assert(scope:awaitSnapshot(source))
        local actual = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'deprecated' then actual[diag.start] = diag.message end
        end
        local prefix = ~'Deprecated.'
        lt.assertEquals(actual, {
            [marks['?'][1][1]] = prefix .. suggestion,
            [marks['?'][2][1]] = prefix .. ' Try start().',
            [marks['?'][3][1]] = prefix .. ' Use current.',
            [marks['?'][4][1]] = prefix,
            [marks['?'][5][1]] = prefix .. ' Use Current.',
        })
    end
    check(' Use newApi().')
    file:setServerText((code:gsub('Use newApi', 'Use modern')))
    check(' Use modern().')
    file:setServerText((code:gsub(' Use newApi%(%)%.', '')))
    check('')
    scope.vm:publish(source, nil)
    scope.vm:publish(other, nil)
end)
