local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'

local function publish(vm, uri, code)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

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
