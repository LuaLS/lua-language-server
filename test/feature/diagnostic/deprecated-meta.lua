---@diagnostic disable: await-in-sync

TEST_FRAME([[
print('hello')
MissingFromStandardLibrary()
]], function (_, uri, scope)
    scope:buildRoots({})
    local metaRoot
    for _, root in ipairs(scope.roots) do
        if root.kind == 'meta' then
            metaRoot = root
        end
    end
    assert(metaRoot, 'meta root not built')
    local baseUri = metaRoot.uri / 'basic.lua'
    local content = assert(ls.afs.read(baseUri))
    local metaFile <close> = ls.file.setServerText(baseUri, content)
    metaRoot.uriSet[baseUri] = true
    assert(scope:awaitSnapshot(baseUri))
    assert(scope:awaitSnapshot(uri))
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'undefined-global' then
            errors[#errors+1] = diag.message
        end
    end
    lt.assertEquals(errors, { 'Undefined global `MissingFromStandardLibrary`.' })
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
        if root.kind == 'meta' then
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
        if root.kind == 'meta' then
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
        ls.file.setClientText(uri, file.serverText, file.clientVersion + 1)
    end
    local mismatches = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'param-type-mismatch' then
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
        if root.kind == 'meta' then
            metaRoot = root
        end
    end
    assert(metaRoot, 'meta root not built')

    local basicUri = metaRoot.uri / 'basic.lua'
    local ioUri = metaRoot.uri / 'io.lua'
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
        ls.file.setClientText(uri, file.serverText, file.clientVersion + 1)
    end
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'param-type-mismatch', 'param-type-mismatch should NOT fire: {}' % { diag.message })
    end

    for _, metaUri in ipairs(metaUris) do
        scope.vm:publish(metaUri, nil)
        metaRoot.uriSet[metaUri] = nil
    end
    scope.config:set(scope.uri, 'Lua.runtime.version', nil)
    scope.roots = {}
end)
