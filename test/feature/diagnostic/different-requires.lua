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

    local function stage(text, includeOther, expected, expectedOther)
        otherFile:setServerText(text)
        assert(scope:awaitSnapshot(other))
        local diagnostic = require 'feature.diagnostic'
        local loads, results = {}, {}
        results[uri] = diagnostic.collect(uri, loads)
        assert(loads[uri] and #loads[uri] == 1)
        if includeOther then
            results[other] = diagnostic.collect(other, loads)
        end
        assert(diagnostic.finish(scope, loads, results))
        for source, items in pairs(results) do
            local count = 0
            for _, item in ipairs(items) do
                assert(not item.moduleTarget)
                if item.code == 'different-requires' then count = count + 1 end
            end
            lt.assertEquals(count, source == uri and expected or expectedOther)
            lt.assertEquals(items, ls.feature.diagnostic(source))
        end
    end

    stage("return require 'sample.init'", true, 1, 1)
    stage("return require 'sample'", true, 0, 0)
    stage("---@diagnostic disable-next-line: different-requires\nreturn require 'sample.init'", true, 1, 0)
    stage("return require 'missing'", true, 0, 0)
    stage("return require 'sample.init'", false, 1)
    stage("local function require(name) end\nrequire 'sample.init'", false, 0)

    local forwarding = [[
---@overload fun<...P, ...R>(f: fun(...P): (...R), ...P): (true, ...R)
---@overload fun<...P>(f: fun(...P), ...P): (false, any)
local function invoke(...) end
]]
    local wrapped = forwarding .. [[
---@param name Lua.RequireName
local function openModule(name) end
invoke(openModule, 'sample.init')
]]
    stage(wrapped, true, 1, 1)
    stage(wrapped .. '\n', false, 1)
    stage(forwarding .. "invoke(require, 'sample.init')", true, 1, 1)
    stage(forwarding .. "invoke(require, 'sample.init')\n", false, 1)
    stage(wrapped:gsub('Lua%.RequireName', 'Lua.ModName'), true, 0, 0)

    local method = forwarding .. [[
local modules = {}
---@param name Lua.RequireName
function modules:open(name) end
invoke(modules.open, modules, 'sample.init')
]]
    stage(method, true, 1, 1)
    stage(method .. '\n', false, 1)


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
    stage(forwarding .. overloaded .. "invoke(access, 'find', 'sample.init')", true, 0, 0)
    stage(forwarding .. overloaded .. "invoke(access, 'load', 'sample.init')", true, 1, 1)
    stage(forwarding .. overloaded .. "invoke(access, 'load', 'sample.init')\n", false, 1)
    scope.vm:publish(other, nil)
    check(uri, {})
    for _, source in ipairs { module, loader, packageUri } do
        scope.vm:publish(source, nil)
    end
end)
