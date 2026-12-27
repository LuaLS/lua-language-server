local snapshot = require 'parser'
local returnRead = require 'test.vm.return-read'

local function publish(vm, uri, code)
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

do
    local vm = ls.vm.create()
    publish(vm, 'parent.lua', [[
---@class Parent
---@field id integer
Parent = {}
---@return Parent
function Parent:derive() end
---@return boolean
function Parent:ready() end
]])
    local code = [[
---@class Child: Parent
---@field label string
Service = Parent:derive()
local early = Service.run
local copy = Service
local fromCopy = copy.run
local fromEnv = _ENV.Service.run
local function delayed()
    return copy.run()
end
---@return integer
function Service.run() end
---@return string
function Service:describe() end
return early, Service.run(), Service:describe(), Service.label, fromCopy, fromEnv, delayed()
]]
    local library = publish(vm, 'lib.lua', code)
    local before = returnRead(library)
    local direct = assert(library.next[before])
    local method = assert(library.next[direct])
    local label = assert(library.next[method])
    lt.assertEquals(vm:evaluate('lib.lua', before), nil)
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('lib.lua', direct)), 'integer')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('lib.lua', method)), 'string')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('lib.lua', label)), 'string')
    local copy = assert(library.next[label])
    local env = assert(library.next[copy])
    lt.assertEquals(vm:evaluate('lib.lua', copy), nil)
    lt.assertEquals(vm:evaluate('lib.lua', env), nil)
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('lib.lua', assert(library.next[env]))), 'integer')
    local usage = publish(vm, 'usage.lua', [[
local copy = Service
return Service.run(), Service:describe(), copy.run(), Service:ready(), Service.id, Service.label, Service, Parent:derive()
]])
    local call = returnRead(usage)
    local field = assert(usage.first[call])
    local receiver = assert(usage.first[field])
    local function check(result) ---@async
        local node = call
        for _, expected in ipairs { result, 'string', result, 'boolean', 'integer', 'string', 'Child', 'Parent' } do
            local value, complete = vm:evaluate('usage.lua', node)
            lt.assertEquals(complete, true, expected)
            lt.assertEquals(ls.vm.viewValue(value), expected)
            node = usage.next[node]
        end
        local names = vm:getFieldCompletionNames('usage.lua', receiver)
        assert(names.run and names.describe and names.id and names.ready and names.label)
        local definitions = assert(vm:getFieldDefinitions('usage.lua', field))
        lt.assertEquals(#assert(definitions['lib.lua']), 1)
    end
    check('integer')
    publish(vm, 'lib.lua', code:gsub('return integer', 'return boolean'))
    check('boolean')
    vm:publish('lib.lua', nil)
    assert(not vm:getFieldCompletionNames('usage.lua', receiver).run)
    publish(vm, 'lib.lua', code)
    check('integer')
    assert(vm:releaseValues())
    check('integer')
end

do
    local vm = ls.vm.create()
    local usage = publish(vm, 'usage.lua', 'return Service, Service.id, Service.run()')
    local root = returnRead(usage)
    local member = assert(usage.next[root])
    local call = assert(usage.next[member])
    local function check(result, expected, field) ---@async
        local code = [[
---@class Parent<T>
---@field id T
local Parent
---@class Specific: Child
local Specific
---@class Other
---@field id boolean
local Other
---@return ]] .. result .. [[

local function create() end
---@class Child: Parent<string>
Service = create()
---@return number
function Service.run() end
return Service.id
]]
        local library = publish(vm, 'lib.lua', code)
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('usage.lua', root)), expected, result)
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('usage.lua', member)), field, result)
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('lib.lua', returnRead(library))), field, result)
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('usage.lua', call)), 'number', result)
    end
    check('Parent<string>', 'Child', 'string')
    check('Parent<integer>', 'Parent<integer>', 'integer')
    check('Specific', 'Specific', 'string')
    check('Other', 'Other', 'boolean')
    check('unknown', 'Child', 'string')
    check('any', 'Child', 'string')
    check('Child', 'Child', 'string')
end

do
    local vm = ls.vm.create()
    publish(vm, 'parent.lua', [[
---@class Parent
---@field id integer
---@return Parent
function create() end
]])
    local code = [[
---@class Child: Parent
Service = create()
---@return string
function Service.run() end
]]
    local ast = publish(vm, 'usage.lua', 'return Service.run()')
    local call = returnRead(ast)
    local function result() ---@async
        local value, complete = vm:evaluate('usage.lua', call)
        return complete and ls.vm.viewValue(value) or nil
    end
    publish(vm, 'child.lua', code)
    lt.assertEquals(result(), 'string')
    publish(vm, 'other.lua', 'Service = {}')
    lt.assertEquals(result(), 'string')
    vm:publish('other.lua', nil)
    lt.assertEquals(result(), 'string')
    publish(vm, 'child.lua', code .. 'Service = {}')
    assert(result() ~= 'string')
    publish(vm, 'child.lua', 'if enable then\n' .. code .. 'end')
    assert(result() ~= 'string')
    publish(vm, 'child.lua', 'local _ENV = {}\n' .. code)
    assert(result() ~= 'string')
    publish(vm, 'child.lua', code:gsub('---@class Child: Parent', ''))
    lt.assertEquals(result(), 'string')
end

-- 静态字段提供的实例保留原类，只有取出后写入的对象获得额外成员。
do
    local vm = ls.vm.create()
    local provider = [[
---@class Namespace
---@field id integer
local Namespace = {}
---@return string
function Namespace.name() end
---@class Provider
---@field current Namespace
---@field optional Namespace?
---@field invalid integer
---@field aliased NamedSpace
Provider = {}
---@alias NamedSpace Namespace
]]
    publish(vm, 'provider.lua', provider)
    local usage = publish(vm, 'usage.lua', [[
local copy = Api
return Api.query(1), copy.query(1), Api.id, copy.name(), Api, Provider.current
]])
    local call = returnRead(usage)
    local field = assert(usage.first[call])
    local receiver = assert(usage.first[field])
    local body = [[
---@param id integer
---@return boolean
function Api.query(id) end
]]
    local function check(expr, prefix) ---@async
        local lib = publish(vm, 'lib.lua', (prefix or '') .. 'Api = ' .. expr .. '\nlocal prior = Api.query\n' .. body .. 'return prior')
        lt.assertEquals(vm:evaluate('lib.lua', returnRead(lib)), nil)
        local node = call
        for _, expected in ipairs { 'boolean', 'boolean', 'integer', 'string', 'Namespace', 'Namespace' } do
            local value, complete = vm:evaluate('usage.lua', node)
            lt.assertEquals(complete, true, expr .. ' ' .. expected)
            lt.assertEquals(ls.vm.viewValue(value), expected, expr)
            node = usage.next[node]
        end
        local definitions = assert(vm:getFieldDefinitions('usage.lua', field))
        lt.assertEquals(#assert(definitions['lib.lua']), 1)
        local names = vm:getFieldCompletionNames('usage.lua', receiver)
        assert(names.query and names.id and names.name)
        local other = publish(vm, 'other.lua', '---@type Namespace\nlocal instance\nreturn instance.query')
        lt.assertEquals(vm:getFieldStatus('other.lua', returnRead(other)), 'missing')
    end
    check('Provider.current')
    check('Provider.aliased')
    check('Provider["current"]', '---@class Api\n')
    check('(Provider.current)', '---@class Api: Namespace\n')
    check('localProvider.current', 'local localProvider = Provider\n')
    local function result() ---@async
        local value, complete = vm:evaluate('usage.lua', call)
        return complete and ls.vm.viewValue(value) or nil
    end
    local code = '---@class Api\nApi = Provider.current\n' .. body
    publish(vm, 'lib.lua', code)
    lt.assertEquals(result(), 'boolean')
    publish(vm, 'conflict.lua', 'Api = {}')
    assert(result() ~= 'boolean')
    vm:publish('conflict.lua', nil)
    lt.assertEquals(result(), 'boolean')
    for _, change in ipairs {
        'Api = Provider.invalid',
        'Api = Provider.optional',
        'Api = Provider[key]',
        'if flag then Api = Provider.current end',
        'local _ENV = {}\nApi = Provider.current',
    } do
        publish(vm, 'lib.lua', '---@class Api\n' .. change .. '\n' .. body)
        assert(result() ~= 'boolean', change)
    end
    publish(vm, 'lib.lua', code .. 'Api = {}')
    assert(result() ~= 'boolean')
    publish(vm, 'lib.lua', 'Api = Provider.current\nApi = {}\n' .. body)
    lt.assertEquals(result(), 'boolean')
    local fresh = publish(vm, 'fresh.lua', 'return Api.id')
    lt.assertEquals(vm:getFieldStatus('fresh.lua', returnRead(fresh)), 'missing')
    publish(vm, 'lib.lua', code)
    lt.assertEquals(result(), 'boolean')
    publish(vm, 'provider.lua', provider:gsub('current Namespace', 'current integer'))
    assert(result() ~= 'boolean')
    publish(vm, 'provider.lua', provider)
    lt.assertEquals(result(), 'boolean')
    assert(vm:releaseValues())
    lt.assertEquals(result(), 'boolean')
end

do
    local vm = ls.vm.create()
    publish(vm, 'source.lua', [[
---@class Provider
---@field current Service
Provider = {}
]])
    local ast = publish(vm, 'lib.lua', [[
---@class Service
Service = Provider.current
local prior = Service.open
local cached = Service
local early = cached.open
function Service.open() return 1 end
return prior, early, Service.open()
]])
    local prior = returnRead(ast)
    local early = assert(ast.next[prior])
    lt.assertEquals(vm:evaluate('lib.lua', prior), nil)
    lt.assertEquals(vm:evaluate('lib.lua', early), nil)
    lt.assertEquals(vm:evaluate('lib.lua', assert(ast.next[early])), 1)
end

for _, initial in ipairs { 'Provider.current', 'create()' } do
    local vm = ls.vm.create()
    local decl = [[
---@class Interface
---@field [string] function
---@field fixed integer
---@field ["exact"] boolean
---@class Provider
---@field current Interface
Provider = {}
---@return Interface
local function create() end
]]
    local changes = [[

Api.fixed = false
Api.exact = 1
Api.data = 3
function Api.get() return 42 end
function Api.fixed() return "bad" end
function Api.exact() return "bad" end
Api.mixed = false
function Api.mixed() return 1 end
if enabled then
    function Api.later() return 1 end
end
]]
    publish(vm, 'lib.lua', decl .. 'Api = ' .. initial .. changes)
    local usage = publish(vm, 'read.lua', [[
local alias = Api
return Api.fixed, alias.exact, Api.data, alias.get(), Api.mixed, Api.later, Provider.current.get
]])
    local node = returnRead(usage)
    for _, expected in ipairs { 'integer', 'boolean', 'function', '42', 'function', 'function', 'function' } do
        local value, complete = vm:evaluate('read.lua', node)
        lt.assertEquals(complete, true, initial .. ' ' .. expected)
        lt.assertEquals(ls.vm.viewValue(value), expected, initial)
        if expected == 'function' then
            assert(not ls.vm.isFunctionSignature(value))
        elseif expected == '42' then
            local member = assert(usage.first[node])
            local declarations, methods = vm:getClassFieldNavigation('read.lua', member)
            assert(not declarations)
            local definitions = assert(vm:getFieldDefinitions('read.lua', member))
            lt.assertEquals(definitions, methods)
            lt.assertEquals(#assert(definitions['lib.lua']), 1)
        end
        node = usage.next[node]
    end
end

-- 不同文件的相容初始化只共享公开类，不选定其中一个对象。
for _, order in ipairs { { 'a.lua', 'b.lua' }, { 'b.lua', 'a.lua' } } do
    local vm = ls.vm.create()
    local a, b = order[1], order[2]
    publish(vm, 'parent.lua', [[
---@class Base
---@field id integer
Base = {}
---@return Base
function Base:derive() end
---@return boolean
function Base:ready() end
---@class Other
local Other
---@return Other
function other() end
---@return integer
function number() end
]])
    local reader = publish(vm, 'reader.lua', [[
local copy = Panel
return Panel, Panel:open(), Panel:close(), copy:open(), copy:close(), Panel:ready(), Panel.id, Panel.title
]])
    local root = returnRead(reader)
    local first = assert(reader.next[root])
    local field = assert(reader.first[first])
    local receiver = assert(reader.first[field])
    local part = [[
---@class Panel: Base
---@field title string
Panel = Base:derive()
---@return string
function Panel:open() end
]]
    local extra = [[
---@class Panel
Panel = {}
---@return boolean
function Panel:close() end
]]
    local function check() ---@async
        local node = root
        for _, expected in ipairs { 'Panel', 'string', 'boolean', 'string', 'boolean', 'boolean', 'integer', 'string' } do
            local value, complete = vm:evaluate('reader.lua', node)
            lt.assertEquals(complete, true, expected)
            lt.assertEquals(ls.vm.viewValue(value), expected)
            node = reader.next[node]
        end
        local names = vm:getFieldCompletionNames('reader.lua', receiver)
        assert(names.open and names.close and names.id and names.ready and names.title)
        local defs = assert(vm:getDefinitions('reader.lua', root))
        assert(defs[a] and defs[b])
        local source, class, binding = vm:getClassTypeDeclaration('reader.lua', root)
        assert(source and class and not binding)
        lt.assertEquals(vm.files[source].data[class], 'Panel')
        local candidates = vm:getGlobalCompletionInfo('reader.lua', 0, 'Panel')
        lt.assertEquals(#candidates, 1)
        lt.assertEquals(ls.vm.viewValue(candidates[1].value), 'Panel')
        assert(candidates[1].class and not candidates[1].class?.binding)
    end
    local function conflict() ---@async
        assert(not vm:getClassTypeDeclaration('reader.lua', root))
        local value, complete = vm:evaluate('reader.lua', root)
        assert(not complete or ls.vm.viewValue(value) ~= 'Panel')
    end
    publish(vm, a, part)
    publish(vm, b, extra)
    check()
    assert(vm:releaseValues())
    check()
    publish(vm, b, extra:gsub('{}', 'Base:derive()'))
    check()
    publish(vm, b, extra:gsub('{}', 'Panel or {}'))
    check()
    publish(vm, a, part:gsub('Base:derive%(%)', 'Panel or {}'))
    check()
    publish(vm, b, extra)
    check()
    publish(vm, a, part)
    publish(vm, 'bare.lua', 'Panel = { extra = 1 }')
    check()
    vm:publish('bare.lua', nil)
    publish(vm, b, extra:gsub('class Panel', 'class Different'))
    conflict()
    publish(vm, b, extra:gsub('class Panel', 'class(local) Panel'))
    conflict()
    publish(vm, b, extra:gsub('class Panel', 'type table'))
    conflict()
    publish(vm, b, extra:gsub('{}', 'other()'))
    conflict()
    publish(vm, b, extra:gsub('{}', 'number()'))
    conflict()
    publish(vm, b, extra:gsub('{}', 'unrelated or {}'))
    conflict()
    publish(vm, b, extra:gsub('{}', 'false'))
    conflict()
    publish(vm, b, 'if condition then\n' .. extra .. 'end')
    conflict()
    publish(vm, b, extra .. 'Panel = {}')
    conflict()
    publish(vm, b, extra)
    check()
    publish(vm, b, extra:gsub(':close', ':open'))
    local value, ready = vm:evaluate('reader.lua', first)
    assert(not ready or ls.vm.viewValue(value) ~= 'string' and ls.vm.viewValue(value) ~= 'boolean')
    publish(vm, b, extra)
    vm:publish(a, nil)
    local names = vm:getFieldCompletionNames('reader.lua', receiver)
    assert(not names.open and names.close)
    publish(vm, a, part)
    check()
end

do
    local vm = ls.vm.create()
    publish(vm, 'base.lua', [[
---@class Base
---@return Base
function make() end
---@class Narrow: Public
---@return Narrow
function narrow() end
---@return integer
function count() end
]])
    local reader = publish(vm, 'user.lua', 'return Api, Api.id, Api.extra')
    local node = returnRead(reader)
    local function check(expected) ---@async
        local value, complete = vm:evaluate('user.lua', node)
        if expected then
            lt.assertEquals(complete, true)
            lt.assertEquals(ls.vm.viewValue(value), 'Public')
            local id = assert(reader.next[node])
            lt.assertEquals(ls.vm.viewValue(vm:evaluate('user.lua', id)), 'integer')
        else
            assert(not complete or ls.vm.viewValue(value) ~= 'Public')
            assert(not vm:getClassTypeDeclaration('user.lua', node))
        end
    end
    local public = '---@class Public: Base\n---@field id integer\nApi = '
    publish(vm, 'a.lua', public .. 'make()')
    publish(vm, 'b.lua', 'Api = Api or { extra = 42 }')
    check(true)
    local extra = assert(reader.next[assert(reader.next[node])])
    lt.assertEquals(vm:evaluate('user.lua', extra), 42)
    publish(vm, 'b.lua', 'Api = count()')
    check(false)
    publish(vm, 'b.lua', 'Api = narrow()')
    check(true)
    publish(vm, 'b.lua', public .. 'narrow()')
    check(true)
    publish(vm, 'b.lua', 'Api = {}')
    publish(vm, 'a.lua', public .. 'count()')
    check(false)
    publish(vm, 'a.lua', public .. 'Api or make()')
    check(true)
    publish(vm, 'a.lua', public .. 'missing()')
    check(true)
    publish(vm, 'a.lua', public .. 'make()')
    publish(vm, 'base.lua', '---@class Base\n---@return integer\nfunction make() end')
    check(false)
    publish(vm, 'base.lua', '---@class Base\n---@return Base\nfunction make() end')
    check(true)
end

do
    local vm = ls.vm.create()
    local function parent(argument)
        publish(vm, 'base.lua', [[
---@class Parent<T>
---@field id T
---@return Parent<]] .. argument .. [[>
function make() end
]])
    end
    publish(vm, 'left.lua', '---@class Child: Parent<integer>\nService = make()')
    publish(vm, 'right.lua', '---@class Child\nService = {}')
    local usage = publish(vm, 'usage.lua', 'return Service, Service.id')
    local root = returnRead(usage)
    local member = assert(usage.next[root])
    parent('integer')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('usage.lua', member)), 'integer')
    parent('string')
    assert(not vm:getClassTypeDeclaration('usage.lua', root))
    parent('integer')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('usage.lua', root)), 'Child')
end
