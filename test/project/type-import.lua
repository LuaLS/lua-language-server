local snapshot = require 'parser'
local root = 'file:///type-import'
---@type FileSystem
local fs = {}
function fs.getType() return 'directory' end
local scope <close> = ls.scope.create('type-import', root, fs)
local vm = scope.vm
local base = root / 'base' / 'types.lua'
local game = root / 'game' / 'types.lua'
local caller = root / 'main.lua'
---@async
local function configure(imports)
    scope.config:applyRC(root / '.luarc.json', {
        ['workspace.library'] = {
            Base = './base',
            Game = { path = './game', imports = { 'Base' } },
        },
        ['workspace.imports'] = imports,
    })
    scope:buildRoots({})
end
local function publish(uri, source)
    vm:publish(uri, snapshot.parse(source))
end

---@async
local function expect(source, expected)
    publish(caller, source)
    local value, ready = vm:getMainReturn(caller)
    assert(ready, source)
    value, ready = ls.vm.expandAliases(value)
    assert(ready, source)
    lt.assertEquals(ls.vm.viewValue(value), expected, source)
end

configure({ 'Game' })
lt.assertEquals(scope.includeUris, { root / 'base', root / 'game' })
publish(base, [[
---@class Point
---@field x integer
---@alias Id string
---@class(local) Hidden
---@field x boolean
---@alias(local) Secret integer
]])
publish(game, [[
---@class Player
---@field pos Point
---@alias Mode boolean
---@return Point
function position() end
]])
local standard = scope.roots[2].uri / 'test.lua'
publish(standard, '---@alias Builtin integer')
publish(caller, '---@class ProjectOnly')
local names = vm:getTypeCompletionNames(caller)
assert(names.Player and names.Mode and names.Builtin and not names.Point and not names.Id)
local inside = vm:getTypeCompletionNames(game)
assert(inside.Point and inside.Id and not inside.Hidden and not inside.ProjectOnly)
assert(#vm:getTypeDeclarations(caller, 'Point') == 0)
assert(#vm:getTypeDeclarations(game, 'ProjectOnly') == 0)
do
    local second = 'file:///type-import-other'
    local isolated <close> = ls.scope.create('type-import-other', second, fs)
    isolated.config:applyRC(second / '.luarc.json', {
        ['workspace.library'] = {
            Base = '../type-import/base',
            Game = { path = '../type-import/game', imports = {} },
        },
        ['workspace.imports'] = { 'Base' },
    })
    isolated:buildRoots({})
    isolated.vm:publish(base, assert(vm.files[base]))
    isolated.vm:publish(game, assert(vm.files[game]))
    assert(not isolated.vm:getTypeCompletionNames(game).Point)
    assert(#isolated.vm:getTypeDeclarations(game, 'Point') == 0)
    assert(isolated.vm:getTypeCompletionNames(second / 'main.lua').Point)
    assert(vm:getTypeCompletionNames(game).Point)
    lt.assertEquals(vm:getTypeDeclarations(game, 'Point')[1].uri, base)
end
expect('return position().x', 'integer')
expect('---@type Player\nlocal p\nreturn p.pos.x', 'integer')
configure({})
assert(not vm:getTypeCompletionNames(caller).Player)
assert(vm:getTypeCompletionNames(caller).Builtin)
configure(nil)
assert(vm:getTypeCompletionNames(caller).Point)
configure({ '*' })
assert(vm:getTypeCompletionNames(caller).Player)
configure({})
expect([[
---@import Base { Point as P, Id }
---@type P
local value
return value.x
]], 'integer')
expect([[
---@import Base as b
---@type b.Point
local value
return value.x
]], 'integer')
expect([[
---@import Base as *
---@type Id
local value
return value
]], 'string')
assert(not vm:getTypeCompletionNames(caller).Hidden)
expect([[
---@import Base 'types.lua' { Hidden as H, Secret }
---@type H
local value
return value.x
]], 'boolean')
assert(vm:getTypeCompletionNames(caller).Secret)
assert(not vm:getTypeCompletionNames(game).Secret)
expect([[
---@import Base 'types.lua' as api
---@type api.Id
local id
return id
]], 'string')
assert(not vm:getTypeCompletionNames(caller)['api.Hidden'])
assert(#vm:getTypeDeclarations(caller, 'api.Secret') == 0)
publish(caller, "---@import Base '../game/types.lua' { Player }")
assert(#vm:getTypeDeclarations(caller, 'Player') == 0)

scope.config:applyRC(root / '.luarc.json', {
    ['workspace.library'] = {
        Base = { path = './base', imports = { 'Game' } },
        Game = { path = './game', imports = { 'Base' } },
    },
    ['workspace.imports'] = { 'Game' },
})
scope.config:applyRC(root / 'base' / '.luarc.json', { ['workspace.imports'] = {} })
scope:buildRoots({})
assert(vm:getTypeCompletionNames(base).Player)
assert(vm:getTypeCompletionNames(game).Point)
assert(not vm:getTypeCompletionNames(caller).Point)
publish(caller, [[
---@import Base { Point as Position }
---@type Position
local point
]])
assert(vm:getTypeCompletionNames(caller).Position)
assert(not vm:getTypeCompletionNames(game).Position)
local original = vm:getTypeDeclarations(game, 'Point')
local imported = vm:getTypeDeclarations(caller, 'Position')
lt.assertEquals(imported[1].uri, original[1].uri)
lt.assertEquals(imported[1].node, original[1].node)
publish(base, [[
---@class Point
---@field x string
]])
expect('return position().x', 'string')
expect([[
---@import Base { Point as Position }
---@type Position
local value
return value.x
]], 'string')
scope.config:applyRC(root / '.luarc.json', {
    ['workspace.library'] = { Base = { path = './base', imports = {} }, Game = './game' },
    ['workspace.imports'] = {},
})
scope:buildRoots({})
assert(not vm:getTypeCompletionNames(base).Player)
assert(vm:getTypeCompletionNames(game).Point)
assert(not vm:getTypeCompletionNames(caller).Point)
local extensions = root / 'game' / 'extra.lua'
publish(extensions, [[
---@class Point
---@field y boolean
---@alias Id number
]])
publish(base, [[
---@class Point
---@field x string
---@alias Id string
]])
configure({ 'Game' })
lt.assertEquals(#vm:getTypeDeclarations(caller, 'Point'), 1)
lt.assertEquals(#vm:getTypeDeclarations(game, 'Point'), 2)
expect('---@type Id\nlocal i\nreturn i', 'number')
expect('---@import Base { Id }\n---@type Id\nlocal i\nreturn i', 'string')
expect('---@import Base { Id }\n---@alias(local) Id boolean\n---@type Id\nlocal i\nreturn i', 'boolean')
configure({})
expect([[
---@import Base as b
---@type b.Point
local value
return value.x
]], 'string')
