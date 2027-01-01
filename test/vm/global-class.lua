local snapshot = require 'parser'
local newVM = ls.vm.create
local returnRead = require 'test.vm.return-read'

local function publishCode(vm, uri, code)
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

do
    local vm = newVM()
    local decl = [[
---@class Module
---@field sub Service
local M = {}
---@class Service
M.sub = {}
---@return integer
function M.sub.count() end
---@return string
function M.sub:name() end
]]
    publishCode(vm, 'lib.lua', decl)
    local ast = publishCode(vm, 'usage.lua', [[
---@type Service
local service
return service.count(), service:name()
]])
    local count = returnRead(ast)
    local name = assert(ast.next[count])
    local field = assert(ast.first[count])
    local receiver = assert(ast.first[field])
    lt.assertEquals(vm:getFieldStatus('usage.lua', field), 'found')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('usage.lua', count)), 'integer')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('usage.lua', name)), 'string')
    local definitions = assert(vm:getFieldDefinitions('usage.lua', field))
    assert(definitions['lib.lua'] and #definitions['lib.lua'] == 1)
    local names = vm:getFieldCompletionNames('usage.lua', receiver)
    assert(names.count and names.name)
    publishCode(vm, 'extra.lua', [[
local M = {}
---@class Service
M.sub = {}
function M.sub.reset() end
]])
    local merged = vm:getFieldCompletionNames('usage.lua', receiver)
    assert(merged.count and merged.name and merged.reset)
    vm:publish('extra.lua', nil)
    local remaining = vm:getFieldCompletionNames('usage.lua', receiver)
    assert(remaining.count and remaining.name and not remaining.reset)
    publishCode(vm, 'lib.lua', decl:gsub('M.sub = {}', 'M.sub = {}\nM.sub = {}'))
    lt.assertEquals(vm:getFieldStatus('usage.lua', field), 'missing')
    publishCode(vm, 'lib.lua', decl)
    lt.assertEquals(vm:getFieldStatus('usage.lua', field), 'found')
    ---@async
    local function nested(target, change, expected)
        publishCode(vm, 'lib.lua', [[
local M = { api = {} }
---@class Service
]] .. target .. ' = {}\n' .. change .. [[

function M.api.sub.count() end
]])
        lt.assertEquals(vm:getFieldStatus('usage.lua', field), expected, target .. ' ' .. change)
    end
    nested('M.api.sub', 'M.api.other = {}', 'found')
    nested('M.api.sub', 'M.api = {}', 'missing')
    nested('M.api.sub', 'M.api[k] = {}', 'missing')
    nested('M.api.sub', 'M[k] = {}', 'missing')
    nested('M.api.sub', 'if replace then M.api.sub = {} end', 'missing')
    nested('M.api.sub', 'local M = { api = { sub = {} } }', 'missing')
    nested('M.api["sub"]', '', 'found')
    ---@async
    local function install(change, expected)
        publishCode(vm, 'lib.lua', [[
local M = {}
---@class Service
M.sub = {}
local function install()
    function M.sub.count() end
end
]] .. change .. '\ninstall()')
        lt.assertEquals(vm:getFieldStatus('usage.lua', field), expected, change)
    end
    install('M.other = {}', 'found')
    install('M.sub = {}', 'missing')
    install('M[key] = {}', 'missing')
end

do
    local vm = newVM()
    local ast = publishCode(vm, 'factory.lua', [[
---@class Parent
local Parent = {}
---@return Parent
local function create() end
---@class Child: Parent
local Child = create()
---@return integer
function Child:iter() end
Child.__pairs = Child.iter
return Child:iter(), Child.iter
]])
    local call = returnRead(ast)
    local read = assert(ast.next[call])
    lt.assertEquals(vm:getFieldStatus('factory.lua', read), 'found')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('factory.lua', call)), 'integer')
    assert(vm:getFieldDefinitions('factory.lua', read))
    local names = vm:getFieldCompletionNames('factory.lua', assert(ast.first[read]))
    assert(names.iter)
    ---@async
    local function checkFactory(resultType, expected, replacement)
        local code = [[
---@class Parent
local P
---@class Specific: Child
local S
---@class Unrelated
local U
---@return {}
local function create() end
---@class Child: Parent
local C = create()
{}
return C, create()
]] % { resultType, replacement or '' }
        local root = publishCode(vm, 'factory.lua', code)
        local result = returnRead(root)
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('factory.lua', result)), expected, code)
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('factory.lua', assert(root.next[result]))), resultType, code)
    end
    checkFactory('Parent', 'Child')
    checkFactory('Unrelated', 'Unrelated')
    checkFactory('Specific', 'Specific')
    checkFactory('Parent', 'Parent', 'C = create()')

    local generic = publishCode(vm, 'factory.lua', [[
---@class Box<T>
---@field value T
local Box
---@return Box<string>
local function create() end
---@class Child: Box<integer>
local Child = create()
return Child.value
]])
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('factory.lua', returnRead(generic))), 'string')
end

do
    local vm = newVM()
    publishCode(vm, 'root.lua', 'app = {}')
    publishCode(vm, 'extra.lua', 'app.service.count = 3')
    local reader = publishCode(vm, 'reader.lua', 'return app.service.clock, app.service.count')
    local clock = returnRead(reader)
    local count = assert(reader.next[clock])
    local function export(expression, before)
        publishCode(vm, 'service.lua', (before or '') .. [[
---@class Service
local Service = create()
app.service = ]] .. expression .. [[

---@type integer
Service.clock = getClock()
]])
    end
    export("app['service'] or Service")
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('reader.lua', clock)), 'integer')
    lt.assertEquals(vm:getFieldStatus('reader.lua', clock), 'found')
    lt.assertEquals(vm:evaluate('reader.lua', count), 3)
    publishCode(vm, 'root.lua', 'app = { service = { clock = 42 } }')
    lt.assertEquals(vm:evaluate('reader.lua', clock), 42)
    publishCode(vm, 'root.lua', 'app = { other = { clock = 7 } }')
    export('app.other or Service')
    lt.assertEquals(vm:evaluate('reader.lua', clock), 7)
    export('app.service or Service', 'app.service = { clock = 18 }\n')
    lt.assertEquals(vm:evaluate('reader.lua', clock), 18)
    export('app.service or Service')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('reader.lua', clock)), 'integer')
    vm:publish('extra.lua', nil)
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('reader.lua', clock)), 'integer')
    lt.assertEquals(vm:getFieldStatus('reader.lua', count), 'missing')
    publishCode(vm, 'extra.lua', 'app.service.count = 5')
    lt.assertEquals(vm:evaluate('reader.lua', count), 5)
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('reader.lua', clock)), 'integer')
    publishCode(vm, 'service.lua', [[
---@class Service
---@field clock integer
local Service = {}
Service = {}
app.service = app.service or Service
]])
    lt.assertEquals(vm:getFieldStatus('reader.lua', clock), 'missing')
end

-- 读取保留已写入的值及补充成员，再次写入仍以别名中的声明为准。
do
    local vm = newVM()
    publishCode(vm, 'root.lua', [[
app = {}
---@alias Options { threads?: integer, label?: string }
---@type Options
app.options = {}
]])
    publishCode(vm, 'init.lua', [[
app.options.threads = 4
app.options.debug = true
]])
    local ast = publishCode(vm, 'read.lua', 'return app.options.threads, app.options.label, app.options.debug')
    local threads = returnRead(ast)
    local label = assert(ast.next[threads])
    local debugFlag = assert(ast.next[label])
    lt.assertEquals(vm:evaluate('read.lua', threads), 4)
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('read.lua', label)), 'string | nil')
    lt.assertEquals(vm:evaluate('read.lua', debugFlag), true)
    publishCode(vm, 'edit.lua', 'app.options.threads = 8')
    local target = assert(vm:getGraph('edit.lua')).fieldWrites[1].target
    local value, ready, direction = ls.vm.getFieldExpectedValue(vm, 'edit.lua', target)
    lt.assertEquals(ready, true)
    lt.assertEquals(direction, 'field')
    lt.assertEquals(ls.vm.viewValue(value), 'integer | nil')
end

-- 全局根表的读值来自后续写入，写入约束仍来自原声明。
do
    local vm = newVM()
    publishCode(vm, 'config.lua', [[
---@alias Settings { size?: integer, name?: string }
---@type Settings
Config = {}
Config.size = 4
Config.enabled = true
]])
    local ast = publishCode(vm, 'read.lua', 'return Config.size, Config.name, Config.enabled')
    local size = returnRead(ast)
    local name = assert(ast.next[size])
    local enabled = assert(ast.next[name])
    lt.assertEquals(vm:evaluate('read.lua', size), 4)
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('read.lua', name)), 'string | nil')
    lt.assertEquals(vm:evaluate('read.lua', enabled), true)
    local config = vm:evaluate('read.lua', ast.first[size])
    local names = ls.vm.getTypeFieldCompletionNames(vm, config, 'read.lua')
    assert(names.size and names.name and names.enabled)
    publishCode(vm, 'edit.lua', 'Config.size = 8')
    local target = assert(vm:getGraph('edit.lua')).fieldWrites[1].target
    local value, ready, direction = ls.vm.getFieldExpectedValue(vm, 'edit.lua', target)
    lt.assertEquals(ready, true)
    lt.assertEquals(direction, 'field')
    lt.assertEquals(ls.vm.viewValue(value), 'integer | nil')
end

-- 其他文件向同名全局表提供成员，不能把普通 table 声明变成封闭记录。
do
    local vm = newVM()
    publishCode(vm, 'library.lua', [[
---@class Library
Lib = {}
function Lib.read() end
]])
    publishCode(vm, 'extension.lua', [[
---@type table
Lib = Lib or {}
function Lib.write() end
]])
    local graph = assert(vm:getGraph('extension.lua'))
    local target = graph.globalFieldWrites[1].target
    lt.assertEquals(vm:getFieldWriteStatus('extension.lua', target, 'write'), 'unknown')
end

-- 外部子表的类型约束跟随声明文件更新，普通空表不提供写入约束。
do
    local vm = newVM()
    publishCode(vm, 'root.lua', 'app = {}')
    publishCode(vm, 'options.lua', '---@type { threads?: integer }\napp.options = {}')
    publishCode(vm, 'edit.lua', 'app.options.threads = false')
    local target = assert(vm:getGraph('edit.lua')).fieldWrites[1].target
    ---@async
    local function check(expected)
        local value, ready, direction = ls.vm.getFieldExpectedValue(vm, 'edit.lua', target)
        lt.assertEquals(direction, expected and 'field' or nil)
        if expected then
            lt.assertEquals(ready, true)
            lt.assertEquals(ls.vm.viewValue(value), expected)
        end
    end
    check('integer | nil')
    publishCode(vm, 'options.lua', '---@type { threads?: string }\napp.options = {}')
    check('string | nil')
    publishCode(vm, 'options.lua', 'app.options = {}')
    check(nil)
end

for _, initializer in ipairs {
    "{ name = '' }",
    'makeOptions()',
    'app.options or {}',
    "app['options'] or makeOptions()",
} do
    local vm = newVM()
    publishCode(vm, 'root.lua', '---@class App\napp = {}')
    publishCode(vm, 'options.lua', [[
---@class Options
---@field threads? integer
app.options = ]] .. initializer)
    local ast = publishCode(vm, 'usage.lua', 'return app.options.threads')
    local node = returnRead(ast)
    for _, code in ipairs { '', "app.options.name = 'changed'", '' } do
        publishCode(vm, 'other.lua', code)
        local value, complete = vm:evaluate('usage.lua', node)
        lt.assertEquals(complete, true)
        lt.assertEquals(ls.vm.viewValue(value), 'integer | nil')
        lt.assertEquals(vm:getFieldStatus('usage.lua', node), 'found')
    end
    publishCode(vm, 'options.lua', 'app.options = {}')
    local value, complete = vm:evaluate('usage.lua', node)
    lt.assertEquals(complete, true)
    lt.assertEquals(value, nil)
end

do
    local vm = newVM()
    publishCode(vm, 'root.lua', '---@class App\napp = {}')
    publishCode(vm, 'extra.lua', 'app.service.cache = {}')
    local declaration = [[
---@class Service
app.service = app.service or {}
---@param id integer
---@return string
function app.service.lookup(id) end
]]
    ---@async
    local function firstReturn(source)
        local ast = publishCode(vm, 'api.lua', source)
        for node, kind in ipairs(ast.kind) do
            if kind == 'return' then
                return assert(ast.first[node])
            end
        end
        error('expected a return statement')
    end
    local read = [[
local M = {}
function M:run()
    return app.service.lookup
end
]]
    local call = firstReturn([[
local M = {}
function M:run()
    return app.service.lookup(1)
end
]] .. declaration)
    local method = assert(vm.files['api.lua'].first[call])
    ---@async
    local function checkMethod()
        lt.assertEquals(vm:getFieldStatus('api.lua', method), 'found')
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('api.lua', call)), 'string')
    end
    checkMethod()
    publishCode(vm, 'other.lua', '---@return integer\nfunction app.service.lookup() end')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('api.lua', call)), 'integer')
    vm:publish('other.lua', nil)
    checkMethod()
    for _, source in ipairs {
        'local early = app.service.lookup\n' .. declaration .. 'return early',
        read .. 'if enabled then function app.service.lookup() end end',
        read .. 'function app.service.lookup() end\nfunction app.service.lookup() end',
        read .. 'function app.service.lookup() end\napp.service = {}',
        read .. 'function app.other.lookup() end',
        read .. 'repeat function app.service.lookup() end until true',
        read .. 'app.service = app.other or {}\nfunction app.service.lookup() end',
        'local app = { service = {} }\n' .. read .. declaration,
        'local _ENV = { app = { service = {} } }\n' .. read .. declaration,
    } do
        local target = firstReturn(source)
        assert(not ls.vm.isFunctionSignature(vm:evaluate('api.lua', target)), source)
    end
end

do
    local vm = newVM()
    publishCode(vm, 'root.lua', '---@class App\napp = {}')
    local api = publishCode(vm, 'api.lua', [[
---@class Service
---@field version integer
app.service = app.service or {}
---@param id integer
---@return string
function app.service.lookup(id) end
return app.service.lookup(1)
]])
    local reader = publishCode(vm, 'reader.lua', [[
return app.service.lookup(1), app.service.version, app.service.extra.id, app.service.extra.count
]])
    local call = returnRead(reader)
    local version = reader.next[call]
    local id = assert(reader.next[version])
    local count = reader.next[id]
    ---@async
    local function check()
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('api.lua', returnRead(api))), 'string')
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('reader.lua', call)), 'string')
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('reader.lua', reader.first[version])), 'Service')
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('reader.lua', version)), 'integer')
    end
    check()
    publishCode(vm, 'extra.lua', 'app.service.extra.id = 42\napp.service.extra.count = 3')
    check()
    lt.assertEquals(vm:evaluate('reader.lua', id), 42)
    publishCode(vm, 'other.lua', 'app.service.extra.id = 7')
    check()
    local _, known = vm:evaluate('reader.lua', id)
    assert(not known)
    lt.assertEquals(vm:getFieldStatus('reader.lua', id), 'found')
    lt.assertEquals(vm:evaluate('reader.lua', count), 3)
    vm:publish('other.lua', nil)
    check()
    lt.assertEquals(vm:evaluate('reader.lua', id), 42)
    vm:publish('extra.lua', nil)
    check()
end

do
    local vm = newVM()
    publishCode(vm, 'root.lua', 'app = { source = { id = 42 } }')
    publishCode(vm, 'options.lua', [[
---@class Options
---@field marker integer
app.options = app.source or {}
]])
    local reader = publishCode(vm, 'reader.lua', 'return app.options.id')
    lt.assertEquals(vm:evaluate('reader.lua', returnRead(reader)), 42)
end

do
    local vm = newVM()
    publishCode(vm, 'root.lua', '---@class App\napp = {}')
    publishCode(vm, 'extra.lua', 'app.service.count = 3')
    local api = publishCode(vm, 'api.lua', [[
app.service = app.service or {}
---@return string
function app.service.lookup() end
return app.service.lookup()
]])
    local reader = publishCode(vm, 'reader.lua', 'return app.service.lookup(), app.service.count')
    local call = returnRead(reader)
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('api.lua', returnRead(api))), 'string')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('reader.lua', call)), 'string')
    lt.assertEquals(vm:evaluate('reader.lua', reader.next[call]), 3)
end

do
    local vm = newVM()
    publishCode(vm, 'root.lua', '---@class App\napp = {}')
    publishCode(vm, 'service.lua', [[
---@return { id: integer, child: { count: integer, label?: string } }
local function create() end
local data = create()
app.service = data
app.mirror = data
]])
    local reader = publishCode(vm, 'reader.lua', [[
return app.service.id, app.service.child.count, app.service.child.label, app.service.child.extra, app.mirror.child.extra
]])
    local id = returnRead(reader)
    local count = reader.next[id]
    local label = reader.next[count]
    local extra = reader.next[label]
    local mirror = assert(reader.next[extra])
    for _, code in ipairs { '', 'app.service.child.extra = 12', '' } do
        publishCode(vm, 'extra.lua', code)
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('reader.lua', id)), 'integer')
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('reader.lua', count)), 'integer')
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('reader.lua', label)), 'string | nil')
        lt.assertEquals(vm:evaluate('reader.lua', extra), code ~= '' and 12 or nil)
        lt.assertEquals(vm:getFieldStatus('reader.lua', mirror), 'missing')
    end
end

do
    local vm = newVM()
    publishCode(vm, 'globals.lua', [[
---@class World
---@type World
env = _ENV
]])
    publishCode(vm, 'service.lua', 'Available = 42')
    local ast = publishCode(vm, 'usage.lua', 'return env.Available, env.typo')
    local read = returnRead(ast)
    lt.assertEquals(vm:getFieldStatus('usage.lua', read), 'found')
    lt.assertEquals(vm:evaluate('usage.lua', read), 42)
    lt.assertEquals(vm:getFieldStatus('usage.lua', assert(ast.next[read])), 'missing')
    publishCode(vm, 'service.lua', '')
    lt.assertEquals(vm:getFieldStatus('usage.lua', read), 'missing')
    publishCode(vm, 'other.lua', 'Available.nested = 42')
    lt.assertEquals(vm:getFieldStatus('usage.lua', read), 'missing')
    publishCode(vm, 'other.lua', '')
    publishCode(vm, 'service.lua', 'Available = 42')
    lt.assertEquals(vm:getFieldStatus('usage.lua', read), 'found')
    local hidden = publishCode(vm, 'usage.lua', 'local env = {}\nreturn env.Available')
    lt.assertEquals(vm:getFieldStatus('usage.lua', returnRead(hidden)), 'missing')
    local guarded = publishCode(vm, 'usage.lua', [[
local initial = env.flag
if not env.flag then env.flag = true end
return initial
]])
    local graph = assert(vm:getGraph('usage.lua'))
    for node, kind in ipairs(guarded.kind) do
        if kind == 'field' and not graph.fieldWritesByNode[node] then
            lt.assertEquals(vm:getFieldStatus('usage.lua', node), 'found')
        end
    end
    local before = vm:evaluate('usage.lua', returnRead(guarded))
    lt.assertEquals(before, nil)
end

do
    local vm = newVM()
    publishCode(vm, 'debug.lua', 'Service.debug = false')
    local ast = publishCode(vm, 'service.lua', [[
---@class Service
local M = {}
local early = Service.run
function M:test()
    return Service.run, Service.typo
end
function M:run() end
Service = M
]])
    local statuses = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'field' then
            statuses[#statuses+1] = vm:getFieldStatus('service.lua', node)
        end
    end
    lt.assertEquals(statuses, { 'missing', 'found', 'missing' })
end

do
    local vm = newVM()
    local code = [[
---@class Store
local M = {}
---@return integer
function M.get() return 42 end
]]
    local ast = publishCode(vm, 'usage.lua', 'return Public, Public.get, Public.get(), Public.typo, Public.debug, _ENV.Public.get()')
    local root = returnRead(ast)
    local method = assert(ast.next[root])
    local call = assert(ast.next[method])
    local typo = assert(ast.next[call])
    publishCode(vm, 'store.lua', code .. 'Public = M')
    for _, extra in ipairs { '', 'Public.debug = true', '' } do
        publishCode(vm, 'extra.lua', extra)
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('usage.lua', root)), 'Store')
        lt.assertEquals(vm:getFieldStatus('usage.lua', method), 'found', 'extra = ' .. extra)
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('usage.lua', call)), 'integer')
        lt.assertEquals(vm:getFieldStatus('usage.lua', typo), 'missing')
        local debugField = assert(ast.next[typo])
        if extra ~= '' then
            lt.assertEquals(vm:evaluate('usage.lua', debugField), true)
        end
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('usage.lua', assert(ast.next[debugField]))), 'integer')
    end
    for _, assignment in ipairs {
        'M = {}; Public = M',
        'Public = M; Public = {}',
        'if enabled then Public = M end',
        '---@type { id: integer }\nPublic = M',
    } do
        publishCode(vm, 'store.lua', code .. assignment)
        assert(ls.vm.viewValue(vm:evaluate('usage.lua', root)) ~= 'Store', assignment)
    end
    publishCode(vm, 'store.lua', '---@class(local) Store\nlocal M = {}\nPublic = M')
    lt.assertEquals(vm:getClassTypeDeclaration('usage.lua', root), nil)
end

for _, assignment in ipairs {
    'env.manager = env.manager or make() ---@type Manager',
    '---@type Manager\nenv.manager = make()',
    '---@type Manager\nmanager = make()',
} do
    local vm = newVM()
    publishCode(vm, 'manager.lua', [[
env = _ENV
---@class Manager
---@field id integer
local M = {}
function M:init()
    self.items = {}
end
local function initialize()
]] .. assignment .. '\nend')
    local ast = publishCode(vm, 'reader.lua', 'return manager, manager.id, manager.items, manager.typo')
    for _, extra in ipairs { '', 'manager.items.last = 1', '' } do
        publishCode(vm, 'extension.lua', extra)
        local root = returnRead(ast)
        local id = ast.next[root]
        local items = assert(ast.next[id])
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('reader.lua', root)), 'Manager')
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('reader.lua', id)), 'integer')
        lt.assertEquals(vm:getFieldStatus('reader.lua', items), 'found')
        lt.assertEquals(vm:getFieldStatus('reader.lua', assert(ast.next[items])), 'missing')
    end
end

do
    local vm = newVM()
    local read = returnRead(publishCode(vm, 'reader.lua', 'return engine'))
    local source = '---@class Engine\nengine = {}'
    publishCode(vm, 'engine.lua', source)
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('reader.lua', read)), 'Engine')
    publishCode(vm, 'test.lua', source)
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('reader.lua', read)), 'Engine')
    local definitions = assert(vm:getDefinitions('reader.lua', read))
    assert(definitions['engine.lua'] and definitions['test.lua'])
    publishCode(vm, 'test.lua', '---@class Other\nengine = {}')
    local _, complete = vm:evaluate('reader.lua', read)
    assert(not complete)
end

do
    local vm = newVM()
    local reads = {}
    for _, key in ipairs { 'engine', 'engine.id', 'engine.version', 'engine.extra', 'engine.run()' } do
        reads[key] = returnRead(publishCode(vm, key .. '.lua', 'return ' .. key))
    end
    ---@async
    local function expect(key, expected)
        local value, complete = vm:evaluate(key .. '.lua', reads[key])
        if expected then
            lt.assertEquals(complete, true, key)
            lt.assertEquals(ls.vm.viewValue(value), expected, key)
        else
            lt.assertEquals(complete, false, key)
        end
    end
    publishCode(vm, 'main.lua', [[
---@class Engine
---@field id integer
engine = {}
engine.version = 42
function engine.run() return true end
]])
    expect('engine', 'Engine')
    expect('engine.id', 'integer')
    expect('engine.version', '42')
    publishCode(vm, 'second.lua', '---@class Engine\nengine = {}')
    publishCode(vm, 'extra.lua', 'engine.extra = "ok"')
    expect('engine', 'Engine')
    expect('engine.id', 'integer')
    expect('engine.version', '42')
    expect('engine.extra', '"ok"')
    expect('engine.run()', 'true')
    publishCode(vm, 'nested.lua', [[
engine.tools = {}
engine.tools.id = 6
engine.tools.helper = unknown()
]])
    local nested = publishCode(vm, 'nested-reader.lua', 'return engine.tools.id, engine.tools.helper, engine.tools.typo')
    local id = returnRead(nested)
    local helper = assert(nested.next[id])
    assert(vm:getGraph('nested-reader.lua'))
    local root = nested.first[nested.first[id]]
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('nested-reader.lua', root)), 'Engine')
    lt.assertEquals(vm:evaluate('nested-reader.lua', id), 6)
    lt.assertEquals(vm:getFieldStatus('nested-reader.lua', helper), 'found')
    lt.assertEquals(vm:getFieldStatus('nested-reader.lua', assert(nested.next[helper])), 'missing')
    vm:publish('nested.lua', nil)
    publishCode(vm, 'conflict.lua', 'engine.version = false')
    local reader = assert(vm.files['engine.version.lua'])
    local receiver = reader.first[reads['engine.version']]
    local base, known = vm:evaluate('engine.version.lua', receiver)
    assert(known and ls.vm.viewValue(base) == 'Engine')
    expect('engine.version')
    local _, resolved = vm:evaluateForNavigation('engine.version.lua', reads['engine.version'])
    assert(not resolved)
    expect('engine.id', 'integer')
    vm:publish('conflict.lua', nil)
    expect('engine.version', '42')
    publishCode(vm, 'second.lua', '---@class Other\nengine = {}')
    assert(not vm:getClassTypeDeclaration('engine.lua', reads.engine))
    publishCode(vm, 'second.lua', '---@class(local) Engine\nengine = {}')
    assert(not vm:getClassTypeDeclaration('engine.lua', reads.engine))
    publishCode(vm, 'second.lua', '---@class Engine\nengine = {}\nengine = {}')
    assert(not vm:getClassTypeDeclaration('engine.lua', reads.engine))
    vm:publish('second.lua', nil)
    expect('engine', 'Engine')
    publishCode(vm, 'main.lua', '---@class Engine\nengine = {}\nengine = 7')
    vm:publish('extra.lua', nil)
    expect('engine', '7')
end

do
    local vm = newVM()
    publishCode(vm, 'main.lua', [[
---@class Engine
engine = {}
engine.util = unknown()
engine.tools = {}
engine.tools.command = unknown()
engine.tools.helper = unknown()
]])
    publishCode(vm, 'test.lua', '---@class Engine\nengine = {}\nengine.util = unknown()')
    local ast = publishCode(vm, 'reader.lua', 'engine.tools.helper.run()\nlocal function f() engine.tools.helper.run() end')
    assert(vm:getGraph('reader.lua'))
    local checked = 0
    for node, kind in ipairs(ast.kind) do
        if kind == 'field' then
            local receiver = ast.first[node]
            vm:evaluate('reader.lua', receiver)
            if ast.data[ast.next[receiver]] == 'helper' then
                lt.assertEquals(vm:getFieldStatus('reader.lua', node), 'found')
                checked = checked + 1
            end
        end
    end
    lt.assertEquals(checked, 2)
end

do
    local vm = newVM()
    publishCode(vm, 'owner.lua', [[
---@class Engine
engine = {}
engine.tools = {}
engine.tools.id = 1
]])
    local ast = publishCode(vm, 'reader.lua', [[
local first = engine.tools.start
local function run()
    engine.tools.start()
    engine.tools.stop()
    local engine = { tools = {} }
    engine.tools.start()
end
function engine.tools.start() end
]])
    local status = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'field' then
            local key = ast.data[ast.next[ast.first[node]]]
            if key == 'start' or key == 'stop' then
                status[#status+1] = vm:getFieldStatus('reader.lua', node)
                if #status == 4 then break end
            end
        end
    end
    lt.assertEquals(status, { 'missing', 'found', 'missing', 'missing' })
end

do
    local vm = newVM()
    local function define(annotation, initial)
        publishCode(vm, 'manager.lua', [[
---@class Manager
{}local M = make()
function M:init()
    self.hero = {}
end
]] % { annotation, initial })
    end
    define('', 'nil')
    publishCode(vm, 'globals.lua', [[
_G = _ENV
_G.UI = _G.UI or make() ---@type Manager
_G.Other = make() ---@type Manager
]])
    local ast = publishCode(vm, 'read.lua', 'return UI.hero, Other.hero')
    local first = returnRead(ast)
    ---@async
    local function expect(expected, other)
        ---@async
        local function view(node)
            local value, complete = vm:evaluate('read.lua', node)
            lt.assertEquals(complete, true)
            return ls.vm.viewValue(value)
        end
        lt.assertEquals(view(first), expected)
        lt.assertEquals(view(ast.next[first]), other or 'any')
    end
    lt.assertEquals(vm:getFieldStatus('read.lua', first), 'found')
    expect('any')
    publishCode(vm, 'writer.lua', 'local function set() UI.hero = 42 end')
    expect('42')
    publishCode(vm, 'unrelated.lua', 'local UI = {}\nUI.hero = "private"')
    expect('42')
    publishCode(vm, 'unrelated.lua', 'local _ENV = { UI = {} }\nUI.hero = "private"')
    expect('42')
    publishCode(vm, 'other.lua', 'UI.hero = false')
    expect('any')
    vm:publish('other.lua', nil)
    expect('42')
    publishCode(vm, 'writer.lua', 'UI.hero = false')
    expect('false')
    publishCode(vm, 'writer.lua', '---@type string?\nUI.hero = make()')
    expect('string | nil')
    publishCode(vm, 'writer.lua', 'UI.hero = nil')
    expect('nil')
    publishCode(vm, 'writer.lua', 'UI.hero = 42')
    define('---@field hero string?\n', 'nil')
    expect('string | nil', 'string | nil')
    define('---@field hero nil\n', 'nil')
    expect('nil', 'nil')
    define('', 'false')
    expect('false', 'false')
    define('', 'nil')
    vm:publish('writer.lua', nil)
    expect('any')
end

do
    local vm = newVM()
    publishCode(vm, 'class.lua', [[
---@class Slot
local M = {}
function M:clear()
    self.data = nil
end
]])
    ---@async
    local function expect(code, expected)
        local ast = publishCode(vm, 'read.lua', code)
        local value, complete = vm:evaluate('read.lua', returnRead(ast))
        lt.assertEquals(complete, true, code)
        lt.assertEquals(ls.vm.viewValue(value), expected, code)
    end
    local root = '---@type Slot\nGlobalSlot = make()\n'
    local set = 'GlobalSlot.data = 42\n'
    local read = 'return GlobalSlot.data'
    expect(root .. set .. read, '42')
    expect(root .. set .. 'GlobalSlot.data = nil\n' .. read, 'nil')
    expect(root .. set .. root .. read, 'any')
    expect(root .. set .. 'if flag then GlobalSlot.data = 3 end\n' .. read, 'any')
    expect('---@type Slot\nlocal s = make()\ns.data = 42\nreturn s.data', '42')
    expect('---@type Slot\nlocal s = make()\ns.data = nil\nreturn s.data', 'nil')
    expect(root .. read, 'any')
    publishCode(vm, 'init.lua', set)
    expect(root .. read, '42')
    publishCode(vm, 'init.lua', root .. set .. root)
    expect(read, 'any')
    publishCode(vm, 'init.lua', root .. set)
    expect(read, '42')
end

do
    local vm = newVM()
    publishCode(vm, 'class.lua', [[
---@class Host
host = {}
]])
    publishCode(vm, 'methods.lua', [[
function host:install()
    self.active = true
end
]])
    publishCode(vm, 'value.lua', 'host.port = 80')
    publishCode(vm, 'other.lua', [[
local other = {}
function other:installOther()
    self.unrelated = 1
end
]])
    local use = publishCode(vm, 'use.lua', '---@type Host\nlocal instance\nreturn instance')
    ---@async
    local function names()
        local value = vm:evaluate('use.lua', returnRead(use))
        return ls.vm.getTypeFieldCompletionNames(vm, value, 'use.lua')
    end
    local cold = names()
    assert(cold.install and cold.active and cold.port and not cold.unrelated)
    lt.assertEquals(vm.graphs['other.lua'], nil)
    assert(vm:getGraph('other.lua'))
    publishCode(vm, 'value.lua', 'host.port = 81')
    lt.assertEquals(names(), cold)
    vm:publish('methods.lua', nil)
    local current = names()
    assert(current.port and not current.active and not current.install)
end

do
    local vm = newVM()
    publishCode(vm, 'host.lua', [[
---@class SharedHost
_ENV.host = {}
]])
    publishCode(vm, 'noise.lua', [[
local other = {}
function other:install()
    self.active = false
end
]])
    publishCode(vm, 'method.lua', [[
function host:install()
    self.active = true
end
]])
    local use = publishCode(vm, 'view.lua', '---@type SharedHost\nlocal instance\nreturn instance')
    ---@async
    local function writes()
        local value = assert(ls.vm.asType(vm:evaluate('view.lua', returnRead(use))))
        local class = assert(value.classes)[1]
        return vm:getClassFieldWrites(class, 'active')
    end
    local first = assert(writes())
    assert(first['method.lua'] and not first['noise.lua'])
    assert(not vm.graphs['noise.lua'])
    publishCode(vm, 'method.lua', 'local host = {}\nhost.active = false')
    lt.assertEquals(writes(), nil)
    publishCode(vm, 'member.lua', 'host.active = true')
    assert(assert(writes())['member.lua'])
end

do
    local vm = newVM()
    publishCode(vm, 'root.lua', [[
App = {}
---@class Pane
App.Pane = {}
]])
    publishCode(vm, 'method.lua', 'function App.Pane:open() end')
    publishCode(vm, 'member.lua', 'App.Pane.ready = true')
    publishCode(vm, 'other.lua', 'Elsewhere.Pane.ready = true')
    publishCode(vm, 'shadow.lua', 'local App = { Pane = {} }\nApp.Pane.ready = false')
    local declaration = assert(vm:getTypeDeclarations('root.lua', 'Pane')[1])
    local writes = vm:getClassCompletionWrites(declaration, {}, true)
    local ready = assert(writes['field-write:ready'])
    assert(ready['member.lua'] and not ready['other.lua'] and not ready['shadow.lua'])
    assert(writes['field-write:open']['method.lua'])
    vm:publish('member.lua', nil)
    assert(not vm:getClassFieldWrites(declaration, 'ready', true))
end

do
    local vm = newVM()
    local root = '---@class Context\nctx = {}\n'
    local config = '---@class Config\nctx.config = {}\n'
    local clock = '---@class Clock\nctx.clock = {}\n'
    local usage = publishCode(vm, 'read.lua', 'return ctx, ctx.config')
    for _, fields in ipairs { config .. clock, clock .. config, config .. clock .. 'ctx.flag = true\n' } do
        local source = publishCode(vm, 'meta.lua', root .. fields .. 'return ctx')
        local context = ls.vm.evaluateNamedType(vm, 'read.lua', 'Context')
        local configType = ls.vm.evaluateNamedType(vm, 'read.lua', 'Config')
        local clockType = ls.vm.evaluateNamedType(vm, 'read.lua', 'Clock')
        for uri, ast in pairs { ['read.lua'] = usage, ['meta.lua'] = source } do
            local node = returnRead(ast)
            local value, ready = vm:evaluate(uri, node)
            lt.assertEquals(ready, true)
            lt.assertEquals(ls.vm.canAssign(vm, uri, node, value, context, {}), true, uri)
            lt.assertEquals(ls.vm.canAssign(vm, uri, node, value, configType, {}), false, uri)
            lt.assertEquals(ls.vm.canAssign(vm, uri, node, value, clockType, {}), false, uri)
        end
        local field = assert(usage.next[returnRead(usage)])
        local value = vm:evaluate('read.lua', field)
        lt.assertEquals(ls.vm.canAssign(vm, 'read.lua', field, value, configType, {}), true)
        lt.assertEquals(ls.vm.canAssign(vm, 'read.lua', field, value, context, {}), false)
    end
end

do
    local vm = newVM()
    local base = [[
---@class Panel
Panel = { options = { title = "panel" } }
]]
    publishCode(vm, 'base.lua', base)
    local usage = publishCode(vm, 'usage.lua', 'return Panel.options.size')
    local read = returnRead(usage)
    ---@async
    local function check(text, expected)
        publishCode(vm, 'patch.lua', text)
        local actual, complete = vm:evaluate('usage.lua', read)
        if expected then
            assert(complete)
            lt.assertEquals(actual, expected, text)
            lt.assertEquals(vm:getFieldStatus('usage.lua', read), 'found')
            local names = vm:getFieldCompletionNames('usage.lua', assert(usage.first[read]))
            assert(names.title and names.size)
        else
            assert(actual ~= 10, text)
        end
    end
    local patch = [[
---@class Panel
local Panel = Panel
Panel.options.size = 10
]]
    check(patch, 10)
    vm:publish('patch.lua', nil)
    lt.assertEquals(vm:getFieldStatus('usage.lua', read), 'missing')
    check('local other = Panel; other.options["size"] = 10', 10)
    check('local other = Panel; other = {}; other.options.size = 10')
    check('local Panel = {}; local other = Panel; other.options.size = 10')
    check('local Panel = Panel; if enabled then Panel.options.size = 10 end')
    check('local Panel = Panel; local function set() Panel.options.size = 10 end')
    check('local other = Panel; local function reset() other = {} end; other.options.size = 10')
    check('local other = Panel; other.options[key] = 10')
    check('local other = Panel; other.options.size = 10; other.options = {}')
    check('local other = Panel; other.options.size = 10; other[key] = {}')
    check('local other = Panel; other.options.size = 10; other.different = {}', 10)
    publishCode(vm, 'conflict.lua', 'Panel = { options = {} }')
    check(patch)
    vm:publish('conflict.lua', nil)
    check(patch, 10)
end
