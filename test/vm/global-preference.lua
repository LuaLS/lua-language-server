local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'

local function publish(vm, uri, code)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

---@async
local function read(vm, expression)
    local uri = expression .. '.lua'
    local ast = vm.files[uri] or publish(vm, uri, 'return ' .. expression)
    local result = returnRead(ast)
    local value, complete = vm:evaluate(uri, result)
    if complete then
        return ls.vm.viewValue(value)
    end
    return nil
end

do
    local vm = ls.vm.create()
    publish(vm, 'types.lua', [[
_G = _ENV
---@class Registry
---@field count integer
local Registry = {}
---@return Registry
function createRegistry() end
]])
    local startup = '_G.manager = _G.manager or createRegistry()'
    local reload = [[
local function reload()
    _G.manager = createRegistry()
    manager = _G.manager
end
]]
    publish(vm, 'startup.lua', startup)
    lt.assertEquals(read(vm, 'manager.count'), 'integer')
    publish(vm, 'reload.lua', reload)
    lt.assertEquals(read(vm, 'manager'), 'Registry')
    lt.assertEquals(read(vm, 'manager.count'), 'integer')
    lt.assertEquals(read(vm, '_G.manager.count'), 'integer')
    for _, other in ipairs {
        'manager = unknown()',
        'manager = false',
        '---@class Another\n---@type Another\nlocal other\nmanager = other',
        '---@class(local) Registry\n---@type Registry\nlocal other\nmanager = other',
    } do
        publish(vm, 'conflict.lua', other)
        assert(read(vm, 'manager') ~= 'Registry', other)
        vm:publish('conflict.lua', nil)
        lt.assertEquals(read(vm, 'manager.count'), 'integer')
    end
    vm:publish('startup.lua', nil)
    lt.assertEquals(read(vm, 'manager.count'), 'integer')
    publish(vm, 'startup.lua', startup)
    lt.assertEquals(read(vm, 'manager.count'), 'integer')
end

do
    local vm = ls.vm.create()
    publish(vm, 'box-type.lua', '---@class Box<T>\n---@field value T\nlocal Box = {}')
    publish(vm, 'first.lua', '---@type Box<integer>\nlocal a\na.extra = 1\nbox = a')
    publish(vm, 'second.lua', '---@type Box<integer>\nlocal b\nbox = b')
    lt.assertEquals(read(vm, 'box.value'), 'integer')
    assert(read(vm, 'box.extra') ~= '1')
    publish(vm, 'second.lua', '---@type Box<string>\nlocal b\nbox = b')
    lt.assertEquals(read(vm, 'box'), nil)
end

for _, order in ipairs { { 'a.lua', 'b.lua' }, { 'b.lua', 'a.lua' } } do
    local vm = ls.vm.create()
    publish(vm, order[1], '---@class Logger\nlogger = { error = print }')
    publish(vm, order[2], "logger = new 'Logger' {}")
    publish(vm, 'methods.lua', '---@class Logger\nlocal M = {}\nfunction M.debug() return true end')
    lt.assertEquals(read(vm, 'logger'), 'Logger')
    lt.assertEquals(read(vm, 'logger.debug()'), 'true')
end

for _, order in ipairs { { 'a.lua', 'b.lua' }, { 'b.lua', 'a.lua' } } do
    local vm = ls.vm.create()
    publish(vm, 'main.lua', '---@class Host\nhost = {}')
    publish(vm, order[1], "---@class Service\nlocal M = {}\nhost.rpc = M")
    lt.assertEquals(read(vm, 'host.rpc'), 'Service', 'direct export')
    publish(vm, order[1], "---@class Service\nlocal M = Class 'Service'\nhost.rpc = M")
    publish(vm, 'methods.lua', '---@class Service\nlocal M = {}\nfunction M.register() return true end')
    lt.assertEquals(read(vm, 'host.rpc'), 'Service', 'factory export')
    publish(vm, 'main.lua', '---@class Host\nhost = host or {}')
    lt.assertEquals(read(vm, 'host.rpc'), 'Service', 'single export')
    publish(vm, order[2], "host.rpc = Class('Service')")
    lt.assertEquals(read(vm, 'host.rpc'), 'Service')
    lt.assertEquals(read(vm, 'host.rpc.register()'), 'true')
    local uri = 'host.rpc.lua'
    local definitions = vm:getDefinitions(uri, returnRead(vm.files[uri]))
    assert(definitions and definitions[order[1]] and definitions[order[2]])
    publish(vm, order[2], 'host.rpc = false')
    lt.assertEquals(read(vm, 'host.rpc'), nil)
    publish(vm, order[2], 'if flag then host.rpc = make() end')
    lt.assertEquals(read(vm, 'host.rpc'), nil)
    publish(vm, order[2], 'host.rpc = make()')
    publish(vm, order[1], '---@class OtherService\nlocal M = make()\nM = {}\nhost.rpc = M')
    lt.assertEquals(read(vm, 'host.rpc'), nil)
end

for _, order in ipairs { { 'a.lua', 'b.lua' }, { 'b.lua', 'a.lua' } } do
    local vm = ls.vm.create()
    local main, other = order[1], order[2]
    publish(vm, main, '---@class Engine\n---@field id integer\nengine = {}')
    publish(vm, other, 'engine = {}')
    lt.assertEquals(read(vm, 'engine'), 'Engine')
    lt.assertEquals(read(vm, 'engine.id'), 'integer')
    publish(vm, other, 'engine = { extra = 3 }')
    lt.assertEquals(read(vm, 'engine'), 'Engine')
    lt.assertEquals(read(vm, 'engine.extra'), '3')
    publish(vm, 'ext.lua', 'engine.version = 42')
    lt.assertEquals(read(vm, 'engine'), 'Engine')
    lt.assertEquals(read(vm, 'engine.id'), 'integer')
    lt.assertEquals(read(vm, 'engine.version'), '42')
    publish(vm, main, '---@class Engine\nengine = { mode = 1 }')
    publish(vm, other, 'engine = { mode = false, extra = 3 }')
    lt.assertEquals(read(vm, 'engine.mode'), '1')
    lt.assertEquals(read(vm, 'engine.extra'), '3')
    publish(vm, other, 'engine = { mode = unknown() }')
    lt.assertEquals(read(vm, 'engine.mode'), '1')
    publish(vm, other, '---@class Engine\nengine = { mode = false }')
    lt.assertEquals(read(vm, 'engine.mode'), nil)
    publish(vm, other, '---@class Other\nengine = {}')
    assert(not vm:getClassTypeDeclaration('engine.lua', returnRead(vm.files['engine.lua'])))
    publish(vm, other, 'engine = {}')
    lt.assertEquals(read(vm, 'engine'), 'Engine')
    vm:publish(main, nil)
    assert(read(vm, 'engine') ~= 'Engine')
end

do
    local vm = ls.vm.create()
    publish(vm, 'typed.lua', '---@type string\nanswer = make()')
    for _, source in ipairs { 'answer = make()', '---@type any\nanswer = make()', '---@type unknown\nanswer = make()' } do
        publish(vm, 'plain.lua', source)
        lt.assertEquals(read(vm, 'answer'), 'string')
    end
    publish(vm, 'second.lua', '---@type integer\nanswer = make()')
    lt.assertEquals(read(vm, 'answer'), nil)
    vm:publish('second.lua', nil)
    lt.assertEquals(read(vm, 'answer'), 'string')
    publish(vm, 'alias.lua', 'local env = _ENV\nenv.answer = 7')
    lt.assertEquals(read(vm, 'answer'), nil)
    vm:publish('alias.lua', nil)
    publish(vm, 'plain.lua', 'if flag then answer = 42 end')
    lt.assertEquals(read(vm, 'answer'), nil)
    local ast = publish(vm, 'plain.lua', 'answer = 7\nreturn answer')
    lt.assertEquals(vm:evaluate('plain.lua', returnRead(ast)), 7)
    publish(vm, 'typed.lua', '---@type unknown\nanswer = make()')
    lt.assertEquals(read(vm, 'answer'), '7')
end

do
    local vm = ls.vm.create()
    publish(vm, 'precise.lua', [[
---@generic T
---@param name T
---@return T
function resolve(name) end
]])
    publish(vm, 'broad.lua', [[
---@param name string
---@return unknown
---@return unknown extra
function resolve(name) end
]])
    lt.assertEquals(read(vm, 'resolve("ok")'), '"ok"')
    local caller = 'resolve("ok").lua'
    lt.assertEquals(#vm:getGlobalCompletionSignatures(caller, 0, 'resolve'), 1)
    publish(vm, 'broad.lua', '---@return boolean\nfunction resolve(name) end')
    lt.assertEquals(read(vm, 'resolve("ok")'), nil)
    publish(vm, 'broad.lua', '---@return any\nfunction resolve(name) end')
    lt.assertEquals(read(vm, 'resolve("ok")'), '"ok"')
    publish(vm, 'precise.lua', '---@type fun(name: string): integer\nresolve = function(name) end')
    lt.assertEquals(read(vm, 'resolve("ok")'), 'integer')
    publish(vm, 'broad.lua', 'if flag then function resolve(name) end end')
    lt.assertEquals(read(vm, 'resolve("ok")'), nil)
end

do
    local vm = ls.vm.create()
    local uri = 'entry.lua'
    ---@async
    local function check(code, expected)
        local ast = publish(vm, uri, code)
        local actual = {}
        local graph = assert(vm:getBindings(uri))
        local first
        for node, kind in ipairs(ast.kind) do
            if kind == 'read' and ast.data[node] == 'Object' and not graph.fieldWritesByNode[node] then
                first = first or node
                local value, complete = vm:evaluate(uri, node)
                actual[#actual+1] = complete and ls.vm.viewValue(value) or 'incomplete'
            end
        end
        lt.assertEquals(actual, expected, code)
        return first
    end

    local reader = 'local function read() return Object end\n'
    local init = 'local function init() Object = 42 end\n'
    local readNode = check(reader .. init, { '42' })
    local target = vm:getSoleGlobalWrite(uri, 'Object')
    lt.assertEquals(vm:getDefinitions(uri, readNode), { [uri] = { target } })
    lt.assertEquals(vm:getSharedEnvironmentWrites(uri, readNode, 'Object'), { [uri] = target })
    check(init .. reader, { '42' })
    check('local function reset() local old = Object; Object = 2; return old end', { '2' })
    check('local before = Object\n' .. reader .. 'Object = false', { 'nil', 'false' })
    check(reader .. 'Object = nil', { 'nil' })
    check(reader .. '---@type string?\nObject = make()', { 'string | nil' })
    check(reader .. 'local function init() Object = Object or {} end', { 'table', 'nil' })
    check(reader .. 'local function init() Object = false end', { 'false' })
    check(reader .. 'local function init() _ENV.Object = 23 end', { '23' })
    check('local env = _ENV\nenv.Object = 3\n' .. reader .. init, { '3' })
    check('local function read() local Object = 6 return Object end\n' .. init, { '6' })
    check('local function reset() Object = Object or {} end', { 'nil' })
    check('local function read() local _ENV = { Object = 9 } return Object end\n' .. init, { '9' })
    check(reader .. 'local function init() local _ENV = {} Object = 42 end', { 'any' })
    check('Object = 1\n' .. reader .. init, { '1' })
    check(reader .. 'Object = 1\nObject = 2', { 'nil' })
    local original = check(reader .. init, { '42' })
    publish(vm, 'conflict.lua', 'Object = false')
    lt.assertEquals(vm:evaluate(uri, original), false)
    vm:publish('conflict.lua', nil)
    lt.assertEquals(vm:evaluate(uri, original), 42)
    check(reader .. 'Object = "updated"', { '"updated"' })
    check(reader, { 'any' })
end

do
    local vm = ls.vm.create()
    publish(vm, 'engine.lua', [[
---@class Engine
engine = {}
---@class Directory
---@field name string
local directory = {}
---@class Players
---@field directory Directory
local players = {}
---@return Player
function players.find() end
function players.current() return 1 end
---@class Settings
---@field enabled boolean
players.settings = makeSettings()
---@class Player
---@field id integer
local Player = {}
engine.players = players
engine.original = players
]])
    ---@async
    local function check(current)
        lt.assertEquals(read(vm, 'engine.players'), 'Players')
        lt.assertEquals(read(vm, 'engine.players.find()'), 'Player')
        lt.assertEquals(read(vm, 'engine.players.find().id'), 'integer')
        lt.assertEquals(read(vm, 'engine.players.current()'), current)
        lt.assertEquals(read(vm, 'engine.original.current()'), '1')
    end
    check('1')
    publish(vm, 'test.lua', [[
engine.players.current = function() return 2 end
engine.players.directory.active = true
engine.players.settings.level = 2
engine.players[1] = 42
engine.players[false] = 'guest'
]])
    check('2')
    lt.assertEquals(read(vm, 'engine.players.directory.name'), 'string')
    lt.assertEquals(read(vm, 'engine.players.directory.active'), 'true')
    lt.assertEquals(read(vm, 'engine.players.settings.enabled'), 'boolean')
    lt.assertEquals(read(vm, 'engine.players.settings.level'), '2')
    lt.assertEquals(read(vm, 'engine.players[1]'), '42')
    lt.assertEquals(read(vm, 'engine.players[false]'), '"guest"')
    vm:publish('test.lua', nil)
    check('1')
end

---@async
local function checkUnknown(vm, expression)
    local ast = publish(vm, 'unknown.lua', 'return ' .. expression)
    lt.assertEquals(vm:getFieldStatus('unknown.lua', returnRead(ast)), 'unknown', expression)
end

-- 同一路径补表默认值保留已有成员，实际换表后从新表开始。
for _, prefix in ipairs { '', '---@meta\n' } do
    local vm = ls.vm.create()
    local lib = prefix .. [[
---@alias Options table
---@type Options
api = api or { initial = 1 }
---@param id integer
---@return string
function api.find(id) end
]]
    local defaults = [[
---@type table
api = api or { unused = 2 }
]]
    local tail = [[
api.active = true
]]
    publish(vm, 'lib.lua', lib .. defaults .. defaults .. tail)
    lt.assertEquals(read(vm, 'api'), 'table')
    lt.assertEquals(read(vm, 'api.find(1)'), 'string')
    lt.assertEquals(read(vm, 'api.initial'), '1')
    lt.assertEquals(read(vm, 'api.active'), 'true')
    checkUnknown(vm, 'api.unused')
    local ast = publish(vm, 'use.lua', 'local copy = api\nreturn copy.find(1)')
    local field = assert(ast.first[returnRead(ast)])
    local names = vm:getFieldCompletionNames('use.lua', assert(ast.first[field]))
    assert(names.find and names.initial and names.active and not names.unused)
    local definitions = assert(vm:getFieldDefinitions('use.lua', field))
    lt.assertEquals(#definitions['lib.lua'], 1)
    publish(vm, 'lib.lua', lib .. defaults)
    lt.assertEquals(read(vm, 'api.find(1)'), 'string')
    publish(vm, 'lib.lua', lib .. 'api = api or {}\n' .. tail)
    lt.assertEquals(read(vm, 'api.find(1)'), 'string')
    lt.assertEquals(read(vm, 'api.initial'), '1')
    publish(vm, 'lib.lua', 'api = { initial = 3 }\n' .. defaults .. tail)
    lt.assertEquals(read(vm, 'api.initial'), '3')
    publish(vm, 'lib.lua', lib .. defaults .. 'function api.find() return false end')
    lt.assertEquals(read(vm, 'api.find()'), 'false')
    publish(vm, 'lib.lua', lib .. 'api = {}\n' .. defaults .. tail)
    checkUnknown(vm, 'api.initial')
    checkUnknown(vm, 'api.find')
    publish(vm, 'lib.lua', lib .. 'api = nil\n' .. defaults .. tail)
    lt.assertEquals(read(vm, 'api.unused'), '2')
    checkUnknown(vm, 'api.find')
    publish(vm, 'lib.lua', lib .. '---@type table\napi = other or {}\n' .. tail)
    checkUnknown(vm, 'api.initial')
    publish(vm, 'lib.lua', lib .. '---@type { flag: boolean }\napi = api or {}\n')
    lt.assertEquals(read(vm, 'api.flag'), 'boolean')
end

do
    local vm = ls.vm.create()
    publish(vm, 'lib.lua', [[
api = {}
---@type table
api.users = { initial = 1 }
function api.users.get() return true end
---@type table
api['users'] = api.users or { unused = 2 }
function api.users.put() return 3 end
]])
    lt.assertEquals(read(vm, 'api.users.get()'), 'true')
    lt.assertEquals(read(vm, 'api.users.put()'), '3')
    lt.assertEquals(read(vm, 'api.users.initial'), '1')
    checkUnknown(vm, 'api.users.unused')
end
