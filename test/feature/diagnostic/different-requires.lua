---@diagnostic disable: await-in-sync

TEST_FRAME("return require <!'sample'!>", function (marks, uri, scope)
    scope:buildRoots({})
    local workspace, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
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

    ---@async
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

    local function codes(items)
        local result = {}
        for _, item in ipairs(items) do
            assert(not item.moduleTarget)
            result[#result+1] = item.code
        end
        table.sort(result)
        return result
    end

    ---@async
    local function document(text, pending, final)
        otherFile:setServerText(text)
        assert(scope:awaitSnapshot(other))
        scope.vm:resetValues()
        local previews = {}
        local result = require 'feature.diagnostic'.collectDocument(scope, other, function (item)
            assert(not item.moduleTarget and item.code ~= 'different-requires')
        end, function (items)
            previews[#previews+1] = codes(items)
        end)
        lt.assertEquals(previews, pending, text)
        lt.assertEquals(codes(assert(result)), final, text)
        lt.assertEquals(result, ls.feature.diagnostic(other))
    end

    document([[
local lib = require 'sample.init'
---@type integer
local count = 'invalid'
return count, lib
]], { { 'type-assign-mismatch' } }, { 'different-requires', 'type-assign-mismatch' })
    document("return require 'sample'", { {} }, {})
    document("require 'sample'\nreturn require 'sample.init'", {}, { 'different-requires', 'different-requires' })
    document("---@diagnostic disable-next-line: different-requires\nreturn require 'sample.init'", {}, {})
    check(uri, { marks['!'][1] })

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

    local batch = forwarding .. [[
---@param ... Lua.RequireName
local function loadMany(...) end
---@type fun(...: Lua.RequireName)
local inline
]]
    stage(batch .. "loadMany('other', 'sample.init')", true, 1, 1)
    stage(batch .. "inline('other', 'sample.init')", false, 1)
    stage(batch .. "invoke(invoke, loadMany, 'other', 'sample.init')", true, 1, 1)
    stage(batch:gsub('Lua%.RequireName', 'Lua.ModName') .. "loadMany('other', 'sample.init')", true, 0, 0)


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
    local caller, positions = test.catch([[
---@type CatalogLoader
local reader
reader:open(<!'sample.init'!>)
]], '!')
    otherFile:setServerText(caller)
    assert(scope:awaitSnapshot(other))
    local function setMethod(name)
        loaderFile:setServerText([[
---@class CatalogLoader
local Reader = {}
]] .. [[
---@param path {}
function Reader:open(path) end
return Reader
]] % { name })
        assert(scope:awaitSnapshot(loader))
    end
    setMethod('Lua.ModName')
    check(uri, {})
    local previous = scope.vm:diagnosticRevision(module)
    setMethod('Lua.RequireName')
    check(uri, { marks['!'][1] })
    check(other, { positions['!'][1] })
    lt.assertEquals(scope.vm:diagnosticRevision(module), previous)
    setMethod('Lua.ModName')
    check(uri, {})
    check(other, {})
    lt.assertEquals(scope.vm:diagnosticRevision(module), previous)

    scope.vm:publish(other, nil)
    check(uri, {})
    for _, source in ipairs { module, loader, packageUri } do
        scope.vm:publish(source, nil)
    end
end)

-- 只改变另一份文件的模块名时，已过滤的候选可重新决定是否展示。
TEST_FRAME([[
local _ = MissingModuleProbe
---@diagnostic disable-next-line: different-requires
require 'sample'
return require 'sample'
]], function (_, uri, scope)
    scope:buildRoots({})
    local root, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local packageUri = meta.uri / 'package.lua'
    local library <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    assert(scope:awaitSnapshot(packageUri))
    root.uriSet[uri] = true
    local function add(path, text)
        local source = root.uri / path
        root.uriSet[source] = true
        scope:bindGC(ls.file.setServerText(source, text))
        assert(scope:awaitSnapshot(source))
        return source
    end
    add('sample/init.lua', 'return {}')
    add('stable.lua', 'return {}')
    local other = add('other.lua', "require 'sample'")
    local stable = add('unrelated.lua', "return require 'stable'")
    local uris = { uri, stable }
    local docs, files, results = {}, {}, {}
    local task <close> = ls.task.create()
    local batch = require 'feature.diagnostic.batch'.start(scope, uris, task)
    for _, source in ipairs(uris) do
        local doc = assert(scope:getDocument(source))
        local file = New 'Feature.Diagnostic.File' (scope, source)
        doc.diagnostic = file
        docs[source], files[source] = doc, file
        results[source] = assert(batch:collect(file, doc))
    end
    assert(batch:finish(results))
    local original = assert(files[stable].fullResults)
    ---@async
    local function edit(text, count, changed)
        local previous = assert(files[uri].fullResults)
        local doc = assert(scope:getDocument(other))
        doc.file:setServerText(text)
        assert(scope:awaitSnapshot(other))
        assert(not files[uri]:isCurrent(docs[uri]))
        local refresh <close> = ls.task.create()
        require 'feature.diagnostic.batch'.start(scope, uris, refresh)
        assert(files[uri]:isCurrent(docs[uri]) and files[stable]:isCurrent(docs[stable]))
        assert(files[stable].fullResults == original)
        local updated = assert(files[uri].fullResults)
        assert((updated ~= previous) == changed)
        local conflicts = 0
        for _, item in ipairs(updated) do
            assert(not item.moduleTarget)
            if item.code == 'different-requires' then conflicts = conflicts + 1 end
        end
        lt.assertEquals(conflicts, count)
        lt.assertEquals(updated, ls.feature.diagnostic(uri))
    end
    -- 在两次发布之间先收集一份文件，模拟单文件请求来不及完成整份模块清单。
    local function interrupt(text)
        local doc = assert(scope:getDocument(other))
        doc.file:setServerText(text)
        assert(scope:awaitSnapshot(other))
        local partial = {}
        require 'feature.diagnostic'.collect(other, partial)
        assert(partial[other])
    end
    edit("return require 'sample'", 0, false)
    interrupt("require 'sample'")
    edit("return require 'sample.init'", 1, true)
    interrupt("return require 'sample'")
    edit("require 'sample.init'", 1, false)
    interrupt("return require 'sample.init'")
    edit("require 'sample'", 0, true)
end)

-- 整列没有调用或最后一次匹配后还有大量节点时，仍应交还调度机会。
do
    local typed = require 'metaprogram.typed-calls'
    local tail = 'return {' .. ('1,'):rep(600) .. '}'
    for index, prefix in ipairs { '', "f('a')\n" } do
        local ast = require 'parser'.parse(prefix .. tail)
        local scan = ls.task.create():executeSync(function () ---@async
            return typed.collect(ast)
        end)
        assert(not scan.resolved)
        local calls = assert(scan:await())
        assert(#calls == index - 1)
    end
end
