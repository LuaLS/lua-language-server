---@diagnostic disable: await-in-sync

local template = require 'config.template'
local disabled = { tools = 'disable' }
for name in pairs(template['Lua.runtime.builtin'].default) do
    disabled[name] = 'disable'
end

TEST_FRAME([[
---@generic T: Lua.ModName
---@param name T
---@return Lua.Module<T>
local function import(name) end
local value = import 'sam<??>ple'
return value.x
]], function (marks, uri, scope)
    scope:buildRoots({})
    local workspace, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools.lua')
    local vm = scope.vm
    local names = vm:getTypeCompletionNames(uri)
    for _, name in ipairs {
        'Partial', 'Required', 'Readonly', 'Pick', 'Omit',
        'Lua.WithFallback', 'Lua.RawMember', 'Lua.Constructor', 'Lua.Module', 'Lua.ModName',
    } do
        assert(names[name], name)
        lt.assertEquals(vm:getTypeDeclarations(uri, name)[1]?.uri, tools.uri, name)
    end
    for _, name in ipairs { 'string', 'number', 'integer', 'boolean', 'true', 'false', 'nil', 'never', 'table', 'lightuserdata', 'cdata' } do
        assert(names[name], name)
    end
    assert(not names.Exclude and not names['Lua.PackageLib'] and not names['Lua.StringLib'])
    for _, name in ipairs { 'basic', 'builtin', 'package', 'string' } do
        lt.assertEquals(ls.afs.read(meta.uri / (name .. '.lua')), '', name)
    end
    local globals = vm:getGlobalCompletionNames()
    assert(not globals.require and not globals.package and not globals.setmetatable)
    local target = workspace.uri / 'sample.lua'
    local module <close> = ls.file.setServerText(target, 'return { x = 42 }')
    workspace.uriSet[uri] = true
    workspace.uriSet[target] = true
    assert(scope:awaitSnapshot(target))
    local offset = marks['?'][1][1]
    lt.assertEquals(ls.feature.definition(uri, offset)[1]?.uri, target)
    lt.assertEquals(ls.feature.hover(uri, offset)?.items[2]?.label, '模块')
    local item = assert(ls.feature.completion(uri, offset)[1])
    lt.assertEquals(item.kind, ls.spec.CompletionItemKind.Module)
    lt.assertEquals(item.label, 'sample')
    local value, complete = vm:getMainReturn(uri)
    lt.assertEquals(complete, true)
    lt.assertEquals(value, 42)

    local original = assert(ls.afs.read(tools.uri))
    local builder = require 'scope.meta-builder'
    assert(builder.isTrustedPackageSource(tools.uri, original))
    assert(not builder.isTrustedPackageSource(workspace.uri / 'tools.lua', original))
    assert(vm.trustedCustomSnapshots[assert(vm:getCurrentSnapshot(tools.uri))])
    tools.file:setServerText(original .. '\n---@alias Replaced string')
    local changed = assert(scope:awaitSnapshot(tools.uri))
    assert(not vm.trustedCustomSnapshots[changed])
    tools.file:setServerText(original)
    local restored = assert(scope:awaitSnapshot(tools.uri))
    assert(vm.trustedCustomSnapshots[restored])
    vm:publish(target, nil)
    scope.roots = {}
end, { ['Lua.runtime.builtin'] = disabled })

TEST_FRAME([[
---@alias WithFallback<T, F> boolean
---@alias Lua.WithFallback<T, F> string
local value = debug.setmetatable({}, { __index = { id = 42 } })
return value.id
]], function (_, uri, scope)
    scope:buildRoots({})
    local meta = scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools.lua')
    local library <close> = test.openBuiltin(scope, meta.uri / 'debug.lua')
    lt.assertEquals(ls.afs.read(meta.uri / 'basic.lua'), '')
    local vm = scope.vm
    assert(not vm:getGlobalCompletionNames().setmetatable)
    lt.assertEquals(vm:getTypeDeclarations(uri, 'WithFallback')[1]?.uri, uri)
    lt.assertEquals(vm:getTypeDeclarations(uri, 'Lua.WithFallback')[1]?.uri, uri)
    lt.assertEquals(vm:getTypeDeclarations(library.uri, 'Lua.WithFallback')[1]?.uri, tools.uri)
    local value, complete = vm:getMainReturn(uri)
    lt.assertEquals(complete, true)
    lt.assertEquals(value, 42)
    scope.roots = {}
end, { ['Lua.runtime.builtin'] = { basic = 'disable' } })

TEST_FRAME([[
local ok, mod = pcall(require, 'sam<??>ple')
if ok then
    local result = mod.x
    return res<??>ult
end
]], function (marks, uri, scope)
    scope:buildRoots({})
    local workspace, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools.lua')
    local basic <close> = test.openBuiltin(scope, meta.uri / 'basic.lua')
    local packageLib <close> = test.openBuiltin(scope, meta.uri / 'package.lua')
    local target = workspace.uri / 'sample.lua'
    local module <close> = ls.file.setServerText(target, 'return { x = 42 }')
    workspace.uriSet[uri] = true
    workspace.uriSet[target] = true
    assert(scope:awaitSnapshot(target))
    local offset = marks['?'][1][1]
    lt.assertEquals(ls.feature.definition(uri, offset)[1]?.uri, target)
    lt.assertEquals(ls.feature.completion(uri, offset)[1]?.label, 'sample')
    lt.assertEquals(ls.feature.hover(uri, marks['?'][2][1])?.items[1]?.label, 'local result: 42')
    scope.vm:publish(target, nil)
    scope.roots = {}
end)

TEST_FRAME([[
local i, value, nextPos = string.unpack('I2z', bytes)
return val<??>ue
]], function (marks, uri, scope)
    scope:buildRoots({})
    local meta = scope.roots[2]
    local strings <close> = test.openBuiltin(scope, meta.uri / 'string.lua')
    lt.assertEquals(ls.feature.hover(uri, marks['?'][1][1])?.items[1]?.label, 'local value: string')
    scope.roots = {}
end)

TEST_FRAME([[
---@type light<??>
local key
]], function (marks, uri)
    local items = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(items[1]?.label, 'lightuserdata')
end, { ['Lua.runtime.builtin'] = disabled })
