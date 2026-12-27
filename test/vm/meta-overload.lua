local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'
local vm = ls.vm.create()

local function publish(uri, code)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

---@async
local function valueOf(expression)
    local ast = publish('main.lua', 'return ' .. expression)
    local value, complete = vm:evaluate('main.lua', returnRead(ast))
    lt.assertEquals(complete, true, expression)
    return value
end

---@async
local function expect(expression, expected)
    lt.assertEquals(ls.vm.viewValue(valueOf(expression)), expected, expression)
end

---@async
local function overloads(expression, count)
    local value = valueOf(expression)
    assert(ls.vm.isOverloadSet(value), expression)
    lt.assertEquals(#value.signatures, count, expression)
end

local events = [[
---@type fun(event: 'join', callback: fun(ids: userdata)): integer
function register(event, callback) end
---@type fun(event: string, callback: fun(data: string)): string
function register(event, callback) end
]]

publish('events.lua', '---@meta\n' .. events)
overloads('register', 2)
expect("register('join', function() end)", 'integer')
expect("register('other', function() end)", 'string')
local caller = publish('main.lua', "register('join', function(ids) print(ids) end)")
for node, kind in ipairs(caller.kind) do
    if kind == 'param' then
        local value, complete = vm:evaluateDeclaration('main.lua', node)
        lt.assertEquals(complete, true)
        lt.assertEquals(ls.vm.viewValue(value), 'userdata')
    end
end
publish('events.lua', events)
expect("register('join', function() end)", 'string')

publish('fields.lua', [[
---@meta
API = {}
---@overload fun(name: 'first'): integer
---@param name 'second'
---@return boolean
function API.get(name) end
---@param name string
---@return string
function API.get(name) end
---@type fun(name: 'size'): integer
API.lookup = function(name) end
---@type fun(name: string): boolean
API.lookup = function(name) end
]])
overloads('API.get', 3)
expect("API.get('first')", 'integer')
expect("API.get('second')", 'boolean')
expect("API.get('other')", 'string')
overloads('API.lookup', 2)
expect("API.lookup('size')", 'integer')

publish('methods.lua', [[
---@meta
---@class Registry
local M = {}
---@param name 'count'
---@return integer
function M:get(name) end
---@param name string
---@return string
function M:get(name) end
---@type Registry
registry = M
]])
overloads('registry.get', 2)
expect("registry:get('count')", 'integer')
expect("registry:get('other')", 'string')

local methods = [[
local api = {}
---@return integer
function api.read() end
local other = api
local api = {}
---@param key 'id'
---@return integer
function api.read(key) end
---@param key string
---@return string
function api.read(key) end
return api.read('id')
]]
for _, meta in ipairs { true, false } do
    publish('module.lua', (meta and '---@meta\n' or '') .. methods)
    local value, complete = vm:getMainReturn('module.lua')
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), meta and 'integer' or 'string')
end

publish('reset.lua', [[
---@meta
---@return integer
function reset() end
reset = 42
---@return string
function reset() end
Service = {}
---@return integer
function Service.call() end
Service = {}
---@return boolean
function Service.call() end
]])
expect('reset()', 'string')
expect('Service.call()', 'boolean')

publish('assign.lua', [[
---@meta
---@type fun(key: 'id'): integer
fetch = function(key) end
---@type fun(key: string): string
fetch = function(key) end
]])
overloads('fetch', 2)
expect("fetch('id')", 'integer')

publish('generics.lua', [[
---@meta
---@generic T
---@param mode 'pass'
---@param value T
---@return T
function selectValue(mode, value) end
---@param mode string
---@param value any
---@return nil
function selectValue(mode, value) end
]])
expect("selectValue('pass', 42)", '42')

publish('local.lua', [[
---@meta
local api = {}
---@type fun(key: 'id'): integer
api.read = function(key) end
---@type fun(key: string): string
api.read = function(key) end
return api.read('id')
]])
local value, complete = vm:getMainReturn('local.lua')
lt.assertEquals(complete, true)
lt.assertEquals(ls.vm.viewValue(value), 'integer')

publish('box.lua', [[
---@meta
---@class Box<T>
local Box = {}
---@param key 'value'
---@return T
function Box:get(key) end
---@param key string
---@return boolean
function Box:get(key) end
---@type Box<integer>
box = {}
]])
overloads('box.get', 2)
expect("box:get('value')", 'integer')
expect("box:get('unknown')", 'boolean')

publish('env.lua', [[
---@meta
---@return integer
function outside() end
local _ENV = {}
---@return string
function outside() end
]])
expect('outside()', 'integer')

publish('nested.lua', [[
---@meta
Lib = {}
Lib.io = {}
---@param key 'size'
---@return integer
function Lib.io.find(key) end
---@param key string
---@return string
function Lib.io.find(key) end
Lib.other = {}
---@return boolean
function Lib.other.find() end
]])
overloads('Lib.io.find', 2)
expect("Lib.io.find('size')", 'integer')
expect('Lib.other.find()', 'boolean')

publish('partial.lua', [[
---@meta
Partial = {}
---@param value integer
---@return string
function Partial.read(value) end
---@param value Absent.Collection<number>
---@return Absent.Collection<number>
function Partial.read(value) end
---@type Absent.Collection<number>
collection = nil
]])
overloads('Partial.read', 2)
expect('Partial.read(1)', 'string')
expect('Partial.read(collection)', 'Absent.Collection<number>')

do
    ---@async
    local function record(field)
        publish('record.lua', [[
---@meta
---@return integer
function fetchRecord() end
---@param options { id: integer, extra }
---@return { id: integer, ]] .. field .. [[ }
function fetchRecord(options) end
]])
        overloads('fetchRecord', 2)
        expect('fetchRecord()', 'integer')
        expect('fetchRecord({ id = 1, extra = true }).id', 'integer')
    end
    record('extra')
    expect('fetchRecord({ id = 1, extra = true }).extra', 'unknown')
    record('extra: string')
    expect('fetchRecord({ id = 1, extra = true }).extra', 'string')
    record('extra?')
    expect('fetchRecord({ id = 1, extra = true }).extra', 'unknown | nil')
end
