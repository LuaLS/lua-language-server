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
