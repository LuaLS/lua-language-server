local parse = require 'parser'.parse
local vm = ls.vm.create()
local declarations = [[
_G = _ENV
---@writes target key value
function put(target, key, value) end
]]
local function publish(uri, code)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
end
local function expect(code, expected, checkEffects)
    publish('main', code)
    if checkEffects then
        local ast = vm.files.main
        local graph = vm:getGraph('main')
        for node, kind in ipairs(ast.kind) do
            if kind == 'function' then
                local signature = vm:evaluate('main', node)
                lt.assertEquals(#(signature.effects or {}), 2)
                lt.assertEquals(signature.effects[2].fixed, 'name')
            elseif kind == 'call' then
                lt.assertEquals(#(graph.callWrites?[node] or {}), 2)
                for _, effect in ipairs(graph.callWrites[node]) do
                    assert(ls.vm.confirmSignatureWrite(vm, 'main', ast, effect))
                end
            elseif kind == 'field' then
                lt.assertEquals(#(graph.fieldReadWrites[node] or {}), 2)
            end
        end
    end
    local value, ready = vm:getMainReturn('main')
    lt.assertEquals(ready, true, code)
    lt.assertEquals(ls.vm.viewValue(value), expected, code)
end
publish('lib', declarations)
expect([[
local t = {}
local a = t
put(a, 'id', 42)
return t.id
]], '42')
expect([[
---@writes t id integer
---@writes t name string
local function init(t) end
local t = {}
init(t)
return t.name
]], 'string', true)
expect([[
local t = { id = 0 }
local a = t
local before = a.id
put(t, 'id', 1)
return before
]], '0')
expect([[
local t = {}
local a = t
put(t, 'id', 1)
a.id = 2
return t.id
]], '2')
expect([[
local t = { id = false }
local function put(target, key, value) end
put(t, 'id', 1)
return t.id
]], 'false')
expect([[
local t, other = { id = 0 }, {}
local a = t
put(t, 'id', 1)
t = other
return a.id
]], '1')
expect([[
local t = { id = 0 }
local a = t
if condition then put(a, 'id', 1) end
return t.id
]], '1 | 0')
expect([[
local t = { id = 0 }
local a = { id = 2 }
put(a, 'id', 1)
return t.id
]], '0')
expect([[
local t = {}
local assign = put
assign(t, 'id', false)
return t.id
]], 'false')
do
    publish('arguments', [[
put(_G, 'other', 'Candidate')
put(_G, 'Candidate')
put({}, 'Candidate', 1)
]])
    publish('unrelated', "check(_G, 'Candidate', true)")
    publish('nested', [[
local function later()
    put(_G, 'Candidate', 1)
end
]])
    lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Candidate'), false)
    lt.assertEquals(vm.graphs.arguments, nil)
    lt.assertEquals(vm.graphs.unrelated?.flowReady == true, false)
    lt.assertEquals(vm.graphs.nested?.flowReady == true, false)

    publish('aliases', 'check = put')
    expect('return Candidate', 'true')
    vm:publish('aliases', nil)
    lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Candidate'), false)

    publish('caller', "local alias = install\nalias('Installed', _G, { id = 41 })")
    lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Installed'), false)
    publish('installer', [[
---@writes target key value
function install(key, target, value) end
]])
    expect('return Installed.id', '41')
    vm:publish('installer', nil)
    lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Installed'), false)
end
publish('init', "put(_G, 'Game', { id = 33 })")
expect('return Game.id', '33')
do
    local ast = vm.files.main
    for node, kind in ipairs(ast.kind) do
        if kind == 'read' and ast.data[node] == 'Game' then
            local definitions = vm:getDefinitions('main', node)
            local key = definitions?.init?[1]
            lt.assertEquals(vm.files.init.data[key], 'Game')
        end
    end
    local names = vm:getSharedEnvironmentFieldCompletionNames('main', 0, 'Ga', function () return true end)
    lt.assertEquals(names.Game, true)
end
vm:publish('lib', nil)
lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Game'), false)
publish('lib', declarations)
expect('return Game.id', '33')

publish('init', "local _G = {}\nput(_G, 'Game', { id = 1 })")
lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Game'), false)
publish('init', "put(_G, 'Else', 'Game')")
lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Game'), false)
publish('init', "local name = 'Game'\nput(_G, name, {})")
lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Game'), false)

publish('init', "if flag then put(_G, 'Game', {}) end")
lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Game'), false)
publish('init', "local assign = put\nassign(_G, 'Game', { id = 31 })")
expect('return Game.id', '31')

do
    require 'scope.meta-builder'
    vm = ls.vm.create(true)
    publish('tools', assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/tools.lua')))
    local basic = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/basic.lua'))
    publish('main', [[
local t = {}
local a = t
local before = a.id
rawset(t, 'id', false)
return a.id
]])
    publish('basic', New 'MetaBuilder' ('Lua 5.5', 'auto', 'utf-8'):compileFile(basic))
    vm:prepareGraph('main', function () end)
    local ast = vm.files.main
    local seen = 0
    for node, kind in ipairs(ast.kind) do
        if kind == 'field' then
            seen = seen + 1
            local names = vm:getFieldCompletionNames('main', ast.first[node])
            lt.assertEquals(names.id == true, seen == 2)
        end
    end
    lt.assertEquals(seen, 2)
    local value, ready = vm:getMainReturn('main')
    lt.assertEquals(ready, true)
    lt.assertEquals(value, false)
    publish('call', "local t = { id = 1 }\nsave(t, 'id', 7)\nreturn t.id")
    lt.assertEquals((vm:getMainReturn('call')), 1)
    publish('aliases', 'save = rawset')
    lt.assertEquals((vm:getMainReturn('call')), 7)
    vm:publish('aliases', nil)
    lt.assertEquals((vm:getMainReturn('call')), 1)
    publish('main', 'return Added.id')
    publish('init', "local env = _G\nrawset(env, 'Added', { id = 88 })")
    local names = vm:getSharedEnvironmentFieldCompletionNames('main', 0, 'Ad', function () return true end)
    lt.assertEquals(names.Added, true)
    expect('return Added.id', '88')
    publish('init', "local _ENV = { rawset = rawset }\nrawset(_ENV, 'Added', {})")
    lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Added'), false)
end
