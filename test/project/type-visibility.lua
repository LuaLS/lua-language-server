local snapshot = require 'parser'
local root = 'file:///type-visibility'
---@type FileSystem
local fs = {}
function fs.getType()
    return 'directory'
end
local scope <close> = ls.scope.create('type-visibility', root, fs)
local vm = scope.vm

---@async
local function configure(paths)
    scope.config:set(root, 'Lua.workspace.library', paths)
    scope:buildRoots({})
end

configure { 'lib', 'lib/nested' }
local builtin = scope.roots[2].uri
local standard = builtin / 'types.lua'
local project = root / 'types.lua'
local library = root / 'lib' / 'types.lua'
local nested = root / 'lib' / 'nested' / 'types.lua'
local caller = root / 'main.lua'

local function publish(uri, code)
    vm:publish(uri, snapshot.parse(code))
end

---@async
local function expect(uri, expected)
    local value, complete = vm:getMainReturn(uri)
    lt.assertEquals(complete, true, uri)
    value, complete = ls.vm.expandAliases(value)
    lt.assertEquals(complete, true, uri)
    lt.assertEquals(ls.vm.viewValue(value), expected, uri)
end

local read = [[
---@type Choice
local x
return x
]]
publish(standard, '---@alias Choice boolean\n' .. read)
publish(project, '---@meta\n---@alias Choice integer\n---@class ProjectOnly\n' .. read)
publish(library, '---@alias Choice string\n' .. read)
publish(nested, '---@alias Choice number\n' .. read)
publish(caller, read)
expect(standard, 'boolean')
expect(caller, 'integer')
expect(library, 'string')
expect(nested, 'number')
assert(vm:getTypeCompletionNames(caller).ProjectOnly)
assert(not vm:getTypeCompletionNames(standard).ProjectOnly)
lt.assertEquals(#vm:getTypeDeclarations(standard, 'ProjectOnly'), 0)
publish(caller, '---@alias(local) Choice false\n' .. read)
expect(caller, 'false')
expect(project, 'integer')
publish(caller, '---@alias (local) Choice true\n' .. read)
expect(caller, 'true')
expect(project, 'integer')
publish(caller, read)
configure { 'lib' }
expect(nested, 'number | string')
configure { 'lib', 'lib/nested' }
expect(nested, 'number')
vm:publish(project, nil)
expect(caller, 'number | string')
vm:publish(nested, nil)
expect(caller, 'string')
vm:publish(library, nil)
expect(caller, 'boolean')

publish(standard, [[
---@alias Choice boolean
---@generic T
---@param x T
---@return T
function passthrough(x) end
---@return Choice
function defaultChoice() end
]])
publish(project, '---@alias Choice integer')
publish(caller, [[
---@type Choice
local input
return passthrough(input)
]])
expect(caller, 'integer')
publish(caller, 'return defaultChoice()')
expect(caller, 'boolean')

publish(standard, [[
---@class Model
---@field name boolean
---@field fallback integer
]])
publish(project, [[
---@class Model
---@field name string
---@type Model
local m
return m.content
]])
publish(library, [[
---@class Base
---@field content integer
---@class Model: Base
---@type Model
local m
return m.name
]])
expect(project, 'integer')
expect(library, 'string')
publish(caller, [[
---@class Model
local object = {}
return object.content
]])
expect(caller, 'integer')
---@async
local function field(uri, name)
    local value = ls.vm.evaluateNamedType(vm, uri, 'Model')
    local result, complete, status = ls.vm.evaluateTypeField(vm, value, name, uri)
    assert(complete and status == 'found', name)
    return ls.vm.viewValue(result)
end
lt.assertEquals(field(caller, 'fallback'), 'integer')
lt.assertEquals(field(standard, 'name'), 'boolean')
publish(caller, '---@class(local) Model\n---@field name number')
lt.assertEquals(field(caller, 'name'), 'number')
lt.assertEquals(#vm:getTypeDeclarations(caller, 'Model'), 1)
vm:publish(project, nil)
expect(library, 'boolean')
vm:publish(library, nil)
publish(caller, '---@alias Model string\n---@type Model\nlocal m\nreturn m')
expect(caller, 'string')

for _, name in ipairs { 'builtin.lua', 'string.lua' } do
    local uri = builtin / name
    publish(uri, assert(ls.afs.read(uri)))
end
publish(caller, 'return string')
local libraryType = ls.vm.evaluateNamedType(vm, caller, 'Lua.StringLib')
lt.assertEquals(ls.vm.canCast('text', libraryType), false)
lt.assertEquals(ls.vm.canCast(ls.vm.typeValue('string'), libraryType), false)
local libraryRead = assert(vm.files[caller]).first[vm.files[caller].first[vm.files[caller].root]]
local libraryValue = vm:evaluate(caller, libraryRead)
lt.assertEquals(ls.vm.canAssign(vm, caller, libraryRead, libraryValue, libraryType), true, ls.vm.viewValue(libraryValue))
publish(project, [[
---@class string
---@field trim fun(self: string): boolean
---@class Lua.StringLib
---@field extra fun(self: string): integer
]])
publish(caller, "return ('text'):sub(1)")
expect(caller, 'string')
publish(caller, "return ('text'):trim()")
expect(caller, 'boolean')
publish(caller, "return ('text'):extra()")
expect(caller, 'integer')

---@async
local function checkCompletion(kind, direct)
    local ast = assert(vm.files[caller])
    for node, current in ipairs(ast.kind) do
        if current == kind then
            local names = vm:getFieldCompletionNames(caller, node)
            assert(names.extra and names.sub)
            lt.assertEquals(names.trim == true, not direct)
            return
        end
    end
    error(kind)
end
checkCompletion('string', false)
publish(caller, "return string.extra('text')")
expect(caller, 'integer')
checkCompletion('read', true)
local definitions = assert(vm:getClassFieldDefinitions(caller, 'string', 'extra'))
assert(definitions[project])
assert(not vm:getClassFieldDefinitions(standard, 'string', 'extra'))
publish(project, [[
---@class Lua.StringLib
---@field sub fun(self: string, index: integer): boolean
]])
publish(caller, "return ('text'):sub(1)")
expect(caller, 'boolean')
vm:publish(project, nil)
expect(caller, 'string')

do
    scope.config:set(root, 'Lua.workspace.shared', { 'shared' })
    configure { 'lib', 'lib/nested' }
    local shared = root / 'shared' / 'id.lua'
    local use = '---@type PlayerId\nlocal id\nreturn id'
    publish(standard, '---@alias PlayerId boolean')
    publish(nested, use)
    publish(caller, use)
    local function declare(uri)
        local kind = uri == shared and 'integer' or 'string'
        publish(uri, '---@alias PlayerId ' .. kind .. '\n' .. use)
    end
    for _, first in ipairs { shared, library } do
        local second = first == shared and library or shared
        declare(first)
        declare(second)
        expect(shared, 'integer')
        expect(library, 'string')
        expect(caller, 'integer | string')
        expect(nested, 'integer | string')
        local declarations = vm:getTypeDeclarations(caller, 'PlayerId')
        lt.assertEquals(#declarations, 2)
        lt.assertEquals({ [declarations[1].uri] = true, [declarations[2].uri] = true }, { [shared] = true, [library] = true })
        vm:publish(first, nil)
        expect(caller, second == shared and 'integer' or 'string')
        vm:publish(second, nil)
        expect(caller, 'boolean')
    end
end
