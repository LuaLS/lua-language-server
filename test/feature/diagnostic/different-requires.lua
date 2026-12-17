---@diagnostic disable: await-in-sync

TEST_FRAME("return require <!'sample'!>", function (marks, uri, scope)
    scope:buildRoots({})
    local workspace, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools.lua')
    local packageUri = meta.uri / 'package.lua'
    local library <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    assert(scope:awaitSnapshot(packageUri))

    local module = workspace.uri / 'sample' / 'init.lua'
    local other = workspace.uri / 'other.lua'
    local loader = workspace.uri / 'loader.lua'
    local targetFile <close> = ls.file.setServerText(module, 'return {}')
    local otherFile <close> = ls.file.setServerText(other, '')
    local loaderFile <close> = ls.file.setServerText(loader, '')
    for _, source in ipairs { uri, module, other, loader } do
        workspace.uriSet[source] = true
    end
    assert(scope:awaitSnapshot(module))

    local function setType(name)
        loaderFile:setServerText([[
---@param mode string
---@param path {}
function loadByName(mode, path) end
]] % { name })
        assert(scope:awaitSnapshot(loader))
    end

    local function check(source, expected)
        local results = {}
        for _, item in ipairs(ls.feature.diagnostic(source)) do
            if item.code == 'different-requires' then
                results[#results+1] = { item.start, item.finish }
            end
        end
        lt.assertEquals(results, expected)
    end

    local prefix = "local load = loadByName\nreturn load('lua', "
    local argument = "'sample.init'"
    setType('Lua.ModName')
    otherFile:setServerText(prefix .. argument .. ')')
    assert(scope:awaitSnapshot(other))
    check(uri, {})
    check(other, {})
    setType('Lua.RequireName')
    check(uri, { { marks['!'][1][1], marks['!'][1][2] } })
    check(other, { { #prefix, #prefix + #argument } })
    setType('Lua.ModName')
    check(uri, {})
    check(other, {})

    otherFile:setServerText("return require 'sample.init'")
    assert(scope:awaitSnapshot(other))
    check(uri, { { marks['!'][1][1], marks['!'][1][2] } })
    otherFile:setServerText("local function require(name) end\nrequire 'sample.init'")
    assert(scope:awaitSnapshot(other))
    check(uri, {})
    otherFile:setServerText("return require 'sample'")
    assert(scope:awaitSnapshot(other))
    check(uri, {})
    otherFile:setServerText([[
---@alias(local) RequireName string
---@param name RequireName
local function inspect(name) end
inspect 'sample.init'
]])
    assert(scope:awaitSnapshot(other))
    check(uri, {})

    local overloaded = [[
---@overload fun(mode: 'load', name: Lua.RequireName)
---@overload fun(mode: 'find', name: Lua.ModName)
local function access(mode, name) end
]]
    otherFile:setServerText(overloaded .. "access('find', 'sample.init')")
    assert(scope:awaitSnapshot(other))
    check(uri, {})
    otherFile:setServerText(overloaded .. "access('load', 'sample.init')")
    assert(scope:awaitSnapshot(other))
    check(uri, { { marks['!'][1][1], marks['!'][1][2] } })
    scope.vm:publish(other, nil)
    check(uri, {})
    for _, source in ipairs { module, loader, packageUri } do
        scope.vm:publish(source, nil)
    end
end)
