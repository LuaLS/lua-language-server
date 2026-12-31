---@diagnostic disable: await-in-sync

local template = require 'config.template'
local disabled = { tools = 'disable', ['tools-lua'] = 'disable' }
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
    local globalsFile <close> = test.openBuiltin(scope, meta.uri / 'tools.lua')
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local vm = scope.vm
    local names = vm:getTypeCompletionNames(uri)
    for _, name in ipairs {
        'table', 'Is', 'ParamsOf', 'Slice', 'Partial', 'Required', 'Readonly', 'Pick', 'Omit',
        'Lua.WithFallback', 'Lua.WithMetatable', 'Lua.MetatableOf', 'Lua.RawMember', 'Lua.Constructor', 'Lua.Module', 'Lua.ModName',
    } do
        assert(names[name], name)
        local source = name:find('^Lua%.') and tools.uri or globalsFile.uri
        local declarations = vm:getTypeDeclarations(uri, name)
        lt.assertEquals(#declarations, 1, name)
        lt.assertEquals(declarations[1].uri, source, name)
    end
    for _, name in ipairs { 'string', 'number', 'integer', 'boolean', 'true', 'false', 'nil', 'never', 'table', 'lightuserdata', 'cdata' } do
        assert(names[name], name)
    end
    assert(not names.Exclude and not names['Lua.PackageLib'] and not names['Lua.StringLib'])
    for _, name in ipairs { 'basic', 'builtin', 'package', 'string' } do
        lt.assertEquals(ls.afs.read(meta.uri / (name .. '.lua')), '', name)
    end
    local globals = vm:getGlobalCompletionNames()
    assert(not globals.require and not globals.package and not globals.setmetatable and not globals.table)
    local dictUri = workspace.uri / 'dict.lua'
    local text, positions = test.catch([[
---@type <?table?><string, integer>
local dict
---@type <?table?>
local plain
---@type <?Slice?><[string, integer], 2>
local tail
return dict.key
]], '!?')
    local dict <close> = ls.file.setServerText(dictUri, text)
    assert(scope:awaitSnapshot(dictUri))
    local applied = positions['?'][1][1]
    local bare = positions['?'][2][1]
    local slice = positions['?'][3][1]
    lt.assertEquals(ls.feature.definition(dictUri, slice)[1]?.uri, globalsFile.uri)
    assert(ls.feature.hover(dictUri, slice)?.value:find('Slice', 1, true))
    lt.assertEquals(ls.feature.definition(dictUri, applied)[1]?.uri, globalsFile.uri)
    lt.assertEquals(#ls.feature.definition(dictUri, bare), 0)
    assert(ls.feature.hover(dictUri, applied)?.items[1]?.label:find('table', 1, true))
    assert(not ls.feature.hover(dictUri, bare)?.items[1]?.label:find('alias', 1, true))
    local field, known = vm:getMainReturn(dictUri)
    lt.assertEquals(known, true)
    lt.assertEquals(ls.vm.viewValue(field), 'integer')
    vm:publish(dictUri, nil)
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
    assert(not builder.isTrustedPackageSource(workspace.uri / 'tools-lua.lua', original))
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
---@alias Lua.WithMetatable<T, M> string
---@alias Lua.MetatableOf<T, R> string
local value = debug.setmetatable({}, { __index = { id = 42 } })
return value.id
]], function (_, uri, scope)
    scope:buildRoots({})
    local meta = scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local library <close> = test.openBuiltin(scope, meta.uri / 'debug.lua')
    lt.assertEquals(ls.afs.read(meta.uri / 'basic.lua'), '')
    local vm = scope.vm
    assert(not vm:getGlobalCompletionNames().setmetatable)
    lt.assertEquals(vm:getTypeDeclarations(uri, 'WithFallback')[1]?.uri, uri)
    lt.assertEquals(vm:getTypeDeclarations(uri, 'Lua.WithFallback')[1]?.uri, uri)
    lt.assertEquals(vm:getTypeDeclarations(library.uri, 'Lua.WithFallback')[1]?.uri, tools.uri)
    lt.assertEquals(vm:getTypeDeclarations(library.uri, 'Lua.WithMetatable')[1]?.uri, tools.uri)
    lt.assertEquals(vm:getTypeDeclarations(library.uri, 'Lua.MetatableOf')[1]?.uri, tools.uri)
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
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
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
---@return ...Lua.UnpackResults<'z'>
local function unpackData() end
local _, nextPos = unpackData()
return next<??>Pos
]], function (marks, uri, scope)
    scope:buildRoots({})
    local meta = scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local vm = scope.vm
    for _, name in ipairs { 'Lua.DigitString', 'Lua.PatternMode', 'Lua.PatternCaptures', 'Lua.StringBytes', 'Lua.UnpackResults' } do
        lt.assertEquals(vm:getTypeDeclarations(uri, name)[1]?.uri, tools.uri, name)
    end
    assert(not vm:getGlobalCompletionNames().string)
    assert(vm.trustedCustomSnapshots[assert(vm:getCurrentSnapshot(tools.uri))])
    local builder = require 'scope.meta-builder'
    local text = assert(ls.afs.read(tools.uri))
    assert(not builder.isTrustedPackageSource(uri, text))
    assert(not builder.isTrustedPackageSource(tools.uri, text .. ' '))
    lt.assertEquals(ls.feature.hover(uri, marks['?'][1][1])?.items[1]?.label, 'local nextPos: integer')
    scope.roots = {}
end, { ['Lua.runtime.version'] = 'Lua 5.1', ['Lua.runtime.builtin'] = disabled })

TEST_FRAME([[
---@type Lua.PatternCaptures<'%d+', <??>>
]], function (marks, uri, scope)
    scope:buildRoots({})
    local tools <close> = test.openBuiltin(scope, scope.roots[2].uri / 'tools-lua.lua')
    local labels = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        labels[#labels+1] = item.label
    end
    lt.assertEquals(labels, { "'find'", "'iterate'", "'match'", "'replace'" })
    scope.roots = {}
end, { ['Lua.runtime.builtin'] = disabled })

TEST_FRAME([[
---@type Lua.DebugInfoFor<'S'>
local info
---@type Lua.NumberFromText<'2b', 16>
local parsed
---@return ...Lua.Select<2, [1, false]>
local function selectValue() end
---@return ...Lua.UTF8Results<'A', 1, 1, false, false>
local function codepoint() end
---@return ...Lua.ReadResults<['*n'], true>
local function readNumber() end
local number = readNumber()
local source = info.source
local flag = selectValue()
local point = codepoint()
return sou<??>rce, par<??>sed, fl<??>ag, poi<??>nt, num<??>ber
]], function (marks, uri, scope)
    scope:buildRoots({})
    local meta = scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local vm = scope.vm
    assert(vm.trustedCustomSnapshots[assert(vm:getCurrentSnapshot(tools.uri))])
    for _, name in ipairs {
        'Lua.Select', 'Lua.NumberFromText', 'Lua.DebugInfo', 'Lua.DebugInfoFor', 'Lua.ReadResults', 'Lua.UTF8Results',
    } do
        lt.assertEquals(vm:getTypeDeclarations(uri, name)[1]?.uri, tools.uri, name)
    end
    local globals = vm:getGlobalCompletionNames()
    assert(not globals.select and not globals.tonumber and not globals.debug and not globals.io and not globals.utf8)
    for i, label in ipairs { 'source: string', 'parsed: 43', 'flag: false', 'point: 65', 'number: number' } do
        local hover = assert(ls.feature.hover(uri, marks['?'][i][1]))
        assert(hover.value:find(label, 1, true), hover.value)
    end
    scope.roots = {}
end, { ['Lua.runtime.version'] = 'Lua 5.1', ['Lua.runtime.builtin'] = disabled })

TEST_FRAME([[
local i, value, nextPos = string.unpack('I2z', bytes)
return val<??>ue
]], function (marks, uri, scope)
    scope:buildRoots({})
    local meta = scope.roots[2]
    local strings <close> = test.openBuiltin(scope, meta.uri / 'string.lua')
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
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

TEST_FRAME([[
local mt = { __index = { inherited = 1 }, hidden = true }
local obj = setmetatable({ own = 2 }, mt)
return obj.<??>
]], function (marks, uri, scope)
    scope:buildRoots({})
    local meta = scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local basic <close> = test.openBuiltin(scope, meta.uri / 'basic.lua')
    local names = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        names[item.label] = true
    end
    assert(names.own and names.inherited)
    assert(not names.__index and not names.hidden)
    scope.roots = {}
end)
