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
    local source = [[
---@class Mode
Mode = Mode or ({})
Mode.READ = 1
Mode[Mode.READ] = 'READ'
Mode.WRITE = 2
Mode[Mode.WRITE] = 'WRITE'
Mode.ready = false
Mode.title = 'open'
Mode.delta = -1
]]
    publishCode(vm, 'base.lua', source)
    publishCode(vm, 'copy.lua', source)
    local blocked = require 'vm.shared-literal'.dynamicKeys(vm, 'Mode')
    lt.assertEquals(blocked, { [1] = true, [2] = true })
    local ast = publishCode(vm, 'use.lua', [[
local alias = Mode
return Mode.WRITE, alias.WRITE, Mode.ready, Mode.title, Mode.delta
]])
    local field = returnRead(ast)
    local function check() ---@async
        local node = field
        for i, expected in ipairs { 2, 2, false, 'open', -1 } do
            local value, complete = vm:evaluate('use.lua', node)
            lt.assertEquals(complete, true, i)
            lt.assertEquals(value, expected, i)
            local definitions = assert(vm:getFieldDefinitions('use.lua', node), i)
            assert(definitions['base.lua'] and definitions['copy.lua'], i)
            node = ast.next[node]
        end
    end
    check()
    publishCode(vm, 'more.lua', "local Mode = {}\nMode[key] = 3")
    check()
    publishCode(vm, 'more.lua', 'Mode.WRITE = 2')
    check()
    for _, conflict in ipairs {
        'Mode.WRITE = 3',
        'Mode.WRITE = 2.0',
        'Mode.WRITE = other()',
        'Mode.WRITE = {}',
        'Mode[key] = 3',
        "Mode.target = 'WRITE'\nMode[Mode.target] = 3",
        'if flag then Mode.WRITE = 2 end',
    } do
        publishCode(vm, 'more.lua', conflict)
        local value, complete = vm:evaluate('use.lua', field)
        assert(not complete or value ~= 2, conflict)
        local alias, resolved = vm:evaluate('use.lua', assert(ast.next[field]))
        assert(not resolved or alias ~= 2, conflict .. ' via alias')
    end
    vm:publish('more.lua', nil)
    check()
    publishCode(vm, 'copy.lua', source .. 'Mode.WRITE = 9')
    local _, complete = vm:evaluate('use.lua', field)
    assert(not complete)
    publishCode(vm, 'copy.lua', source)
    check()
end

do
    local vm = newVM()
    publishCode(vm, 'base.lua', 'Options = {}\nOptions.debug = false\nOptions.mode = 1')
    publishCode(vm, 'extra.lua', 'Options.debug = false\nOptions.mode = 2')
    local ast = publishCode(vm, 'use.lua', 'return Options.debug, Options.mode')
    local field = returnRead(ast)
    local value, complete = vm:evaluate('use.lua', field)
    assert(complete and value == false)
    local _, conflict = vm:evaluate('use.lua', assert(ast.next[field]))
    assert(not conflict)
    publishCode(vm, 'third.lua', 'Options = { debug = true }')
    local _, changed = vm:evaluate('use.lua', field)
    assert(not changed)
end

for _, init in ipairs { '{}', 'Flags or {}', 'Flags or ({})' } do
    local vm = newVM()
    local declaration = 'Flags = ' .. init .. '\nFlags.active = true\n'
    publishCode(vm, 'one.lua', declaration)
    publishCode(vm, 'two.lua', declaration)
    local ast = publishCode(vm, 'read.lua', [[
local flags = Flags
return Flags.active, flags.active
]])
    local field = returnRead(ast)
    for i = 1, 2 do
        local value, complete = vm:evaluate('read.lua', field)
        assert(complete and value == true, init .. i)
        local definitions = assert(vm:getDefinitions('read.lua', field))
        assert(definitions['one.lua'] and definitions['two.lua'], init .. i)
        field = ast.next[field]
    end
end

do
    local vm = newVM()
    local declaration = [[
---@class Flags
---@field value number
Flags = {}
Flags.value = 42
]]
    publishCode(vm, 'one.lua', declaration)
    publishCode(vm, 'two.lua', declaration)
    local ast = publishCode(vm, 'read.lua', 'local alias = Flags\nreturn Flags.value, alias.value')
    local field = returnRead(ast)
    for i = 1, 2 do
        local value, complete = vm:evaluate('read.lua', field)
        assert(complete and ls.vm.viewValue(value) == 'number', i)
        field = ast.next[field]
    end
end

do
    local vm = newVM()
    publishCode(vm, 'base.lua', [[
Clock = {}
---@param date? string
function Clock.set(date) end
---@param date string
---@return integer
---@nodiscard
function Clock.convert(date) end
]])
    local ast = publishCode(vm, 'caller.lua', [[
local alias = Clock
return Clock.set, alias.set, Clock.convert, alias.convert
]])
    publishCode(vm, 'wrapper.lua', [[
function Clock.set(date) end
function Clock.convert(...) return backend(...) end
]])
    local field = returnRead(ast)
    for i = 1, 4 do
        local value, ready = vm:evaluate('caller.lua', field)
        assert(ready and ls.vm.isSignature(value) and value.uri == 'base.lua', i)
        if i <= 2 then
            assert(value.parameters[1].optional)
        else
            assert(value.nodiscard)
        end
        field = ast.next[field]
    end
    publishCode(vm, 'wrapper.lua', [[
function Clock.set(date) return true end
function Clock.convert(date) return date end
]])
    field = returnRead(ast)
    for i = 1, 4 do
        local value, ready = vm:evaluate('caller.lua', field)
        assert(ready and ls.vm.asUnion(value)?.n == 2, i)
        field = ast.next[field]
    end
end

do
    local vm = newVM()
    publishCode(vm, 'base.lua', [[
Clock = {}
function Clock.read() return 1 end
Clock.sub = {}
function Clock.sub.read() return 1 end
]])
    local ast = publishCode(vm, 'use.lua', [[
local alias = Clock
return Clock.read(), alias['read'](), Clock.sub.read(), alias.sub.read()
]])
    ---@async
    local function check(expected)
        local call = returnRead(ast)
        for i = 1, 4 do
            local value, complete = vm:evaluate('use.lua', call)
            lt.assertEquals(complete and ls.vm.viewValue(value) or 'unknown', expected, i)
            call = ast.next[call]
        end
    end
    check('1')
    publishCode(vm, 'override.lua', [[
local function replacement() return 2 end
Clock.read = replacement
Clock.sub.read = replacement
]])
    check('1 | 2')
    publishCode(vm, 'third.lua', [[
function Clock.read() return 3 end
function Clock.sub.read() return 3 end
]])
    check('1 | 2 | 3')
    vm:publish('third.lua', nil)
    check('1 | 2')
    publishCode(vm, 'override.lua', [[
local other = { read = function() return 2 end }
Clock.read = other.read
Clock.sub.read = other.read
]])
    check('1 | 2')
    publishCode(vm, 'override.lua', [[
---@type (fun(): 2) | (fun(): 3)
local callback
Clock.read = callback
Clock.sub.read = callback
]])
    check('1 | 2 | 3')
    publishCode(vm, 'override.lua', [[
---@type (fun(): 2) | false
local callback
Clock.read = callback
Clock.sub.read = callback
]])
    check('unknown')
    publishCode(vm, 'override.lua', 'Clock.read = missing()\nClock.sub.read = missing()')
    check('unknown')
    local own = publishCode(vm, 'override.lua', [[
Clock.read = function() return 4 end
local before = Clock.read()
Clock.read = function() return 5 end
return before, Clock.read()
]])
    local before = returnRead(own)
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('override.lua', before)), '4')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('override.lua', assert(own.next[before]))), '5')
    vm:publish('override.lua', nil)
    check('1')
end

do
    local vm = newVM()
    local source = [[
Core = {}
Legacy = Core
---@return integer
function Legacy.run() end
]]
    publishCode(vm, 'api.lua', source)
    local ast = publishCode(vm, 'use.lua', 'return Core.run(), Core.other')
    local call = returnRead(ast)
    local field = assert(ast.first[call])
    lt.assertEquals(vm:getFieldStatus('use.lua', field), 'found')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('use.lua', call)), 'integer')
    assert(vm:getDefinitions('use.lua', field)?['api.lua'])
    assert(vm:getFieldCompletionNames('use.lua', assert(ast.first[field])).run)
    for _, change in ipairs {
        'Legacy = {}',
        'local Legacy = {}',
        'local _ENV = { Legacy = {} }',
        'Core = {}',
    } do
        publishCode(vm, 'api.lua', source .. change .. '\nLegacy.other = true')
        local other = assert(ast.next[call])
        lt.assertEquals(vm:getFieldStatus('use.lua', other), 'missing', change)
        assert(not vm:getDefinitions('use.lua', other), change)
        assert(not vm:getFieldCompletionNames('use.lua', assert(ast.first[other])).other, change)
    end
    publishCode(vm, 'api.lua', source .. 'Core = {}')
    lt.assertEquals(vm:getFieldStatus('use.lua', field), 'missing')
    assert(not vm:getDefinitions('use.lua', field))
    publishCode(vm, 'api.lua', source .. 'Legacy = {}')
    lt.assertEquals(vm:getFieldStatus('use.lua', field), 'found')
    assert(vm:getDefinitions('use.lua', field)?['api.lua'])
    for _, change in ipairs {
        'if flag then Legacy = Core end',
        'local Core = {}\nLegacy = Core',
        'Legacy = Core\nif flag then Legacy = {} end',
    } do
        publishCode(vm, 'api.lua', 'Core = {}\n' .. change .. '\nLegacy.run = true')
        lt.assertEquals(vm:getFieldStatus('use.lua', field), 'missing', change)
        assert(not vm:getDefinitions('use.lua', field), change)
    end
    publishCode(vm, 'api.lua', 'Core = {}')
    lt.assertEquals(vm:getFieldStatus('use.lua', field), 'missing')
end

do
    local vm = newVM()
    publishCode(vm, 'base.lua', [[
---@class Base
Base = {}
---@return integer
function Base:derive() end
]])
    local child = [[
---@class Child: Base
Child = {}
Child.name = 'Child'
]]
    publishCode(vm, 'child.lua', child)
    local ast = publishCode(vm, 'use.lua', 'return Child:derive(), Child.dervie')
    local call = returnRead(ast)
    local method = assert(ast.first[call])
    lt.assertEquals(vm:getFieldStatus('use.lua', method), 'found')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('use.lua', call)), 'integer')
    assert(vm:getFieldDefinitions('use.lua', method)?['base.lua'])
    local names = vm:getFieldCompletionNames('use.lua', assert(ast.first[method]))
    assert(names.derive and names.name and not names.dervie)
    lt.assertEquals(vm:getFieldStatus('use.lua', assert(ast.next[call])), 'missing')
    local early = publishCode(vm, 'early.lua', [[
local before = Child.Style
---@class Child.Style
Child.Style = {}
return before, Child.Style
]])
    local localName = assert(early.first[early.first[early.root]])
    local before = assert(early.next[localName])
    lt.assertEquals(early.kind[before], 'field')
    lt.assertEquals(vm:getFieldStatus('early.lua', before), 'missing')
    lt.assertEquals(vm:getFieldStatus('early.lua', assert(early.next[returnRead(early)])), 'found')
    publishCode(vm, 'child.lua', child .. [[
---@return boolean
function Child:derive() end
]])
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('use.lua', call)), 'boolean')
    assert(vm:getFieldDefinitions('use.lua', method)?['child.lua'])
end

do
    local vm = newVM()
    local declaration = [[
---@class API
API = {}
---@class API.Service
API.Service = {}
]]
    publishCode(vm, 'api.lua', declaration .. [[
---@return string
function API.Service:run() end
]])
    local ast = publishCode(vm, 'use.lua', [[
---@type API.Service
local service
---@return API.Service
local function create() end
return service:run(), create():run(), service.reset
]])
    local first = returnRead(ast)
    local second = assert(ast.next[first])
    for _, call in ipairs { first, second } do
        local method = assert(ast.first[call])
        lt.assertEquals(vm:getFieldStatus('use.lua', method), 'found')
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('use.lua', call)), 'string')
        assert(vm:getFieldDefinitions('use.lua', method)?['api.lua'])
        assert(vm:getFieldCompletionNames('use.lua', assert(ast.first[method])).run)
    end
    local reset = assert(ast.next[second])
    for _, change in ipairs {
        'API.Service = {}',
        'API = { Service = {} }',
        'if flag then API.Service = {} end',
        'API[key] = {}',
        'local _ENV = { API = { Service = {} } }',
    } do
        publishCode(vm, 'api.lua', declaration .. change .. '\nfunction API.Service:reset() end')
        lt.assertEquals(vm:getFieldStatus('use.lua', reset), 'missing', change)
        assert(not vm:getFieldDefinitions('use.lua', reset), change)
        assert(not vm:getFieldCompletionNames('use.lua', assert(ast.first[reset])).reset, change)
    end
end

do
    local vm = newVM()
    local root = [[
---@class Hub
---@field Tools Hub.Tools
Hub = {}
]]
    local tools = [[
---@class Hub.Tools
Hub.Tools = {}
]]
    local methods = [[
---@param key string
---@return boolean
function Hub.Tools.has(key) end
---@return integer
function Hub.Tools:size() end
]]
    publishCode(vm, 'root.lua', root)
    publishCode(vm, 'tools.lua', tools)
    publishCode(vm, 'methods.lua', methods)
    publishCode(vm, 'other.lua', 'Other.Tools = {}\nfunction Other.Tools.has() end')
    local ast = publishCode(vm, 'view.lua', [[
---@type Hub.Tools
local tools
return tools.has('item'), Hub.Tools:size(), tools.typo
]])
    local first = returnRead(ast)
    local second = assert(ast.next[first])
    local field = assert(ast.first[first])
    local receiver = assert(ast.first[field])
    ---@async
    ---@param expected boolean
    local function check(expected)
        local names = vm:getFieldCompletionNames('view.lua', receiver)
        lt.assertEquals(names.has == true, expected)
        lt.assertEquals(names.size == true, expected)
        lt.assertEquals(vm:getFieldStatus('view.lua', field), expected and 'found' or 'missing')
        local definitions = vm:getFieldDefinitions('view.lua', field)
        lt.assertEquals(definitions and definitions['methods.lua'] ~= nil or false, expected)
        assert(not definitions?['other.lua'])
        if expected then
            lt.assertEquals(ls.vm.viewValue(vm:evaluate('view.lua', first)), 'boolean')
            lt.assertEquals(ls.vm.viewValue(vm:evaluate('view.lua', second)), 'integer')
        end
    end
    check(true)
    lt.assertEquals(vm:getFieldStatus('view.lua', assert(ast.next[second])), 'missing')
    vm:publish('methods.lua', nil)
    check(false)
    publishCode(vm, 'methods.lua', methods)
    check(true)
    publishCode(vm, 'merged.lua', '---@class Hub.Tools\n---@field label string\nlocal tools = {}')
    check(true)
    vm:publish('merged.lua', nil)
    for _, change in ipairs {
        'Hub.Tools = {}',
        'Hub = { Tools = {} }',
        'if flag then Hub.Tools = {} end',
        'Hub[key] = {}',
        'local _ENV = { Hub = { Tools = {} } }',
        'local Hub = { Tools = {} }',
    } do
        publishCode(vm, 'methods.lua', change .. '\n' .. methods)
        check(false)
    end
    publishCode(vm, 'methods.lua', methods)
    check(true)
    publishCode(vm, 'override.lua', 'local Hub = {}\nHub[key] = {}')
    check(true)
    publishCode(vm, 'override.lua', 'Hub.Tools[key] = {}')
    check(true)
    publishCode(vm, 'override.lua', 'Other[key] = {}')
    check(true)
    vm:publish('root.lua', nil)
    publishCode(vm, 'methods.lua', methods .. 'Hub = {}')
    check(false)
    publishCode(vm, 'methods.lua', 'Hub = {}\n' .. methods)
    check(true)
    publishCode(vm, 'methods.lua', methods)
    publishCode(vm, 'root.lua', root)
    check(true)
    publishCode(vm, 'override.lua', '_ENV.Hub = {}')
    check(false)
    publishCode(vm, 'override.lua', 'local _ENV = {}\n_ENV.Hub = {}')
    check(true)
    vm:publish('override.lua', nil)
    publishCode(vm, 'override.lua', 'Hub[key] = {}')
    check(false)
    vm:publish('override.lua', nil)
    check(true)
    publishCode(vm, 'override.lua', 'Hub.Tools = {}')
    check(false)
    vm:publish('override.lua', nil)
    check(true)
    publishCode(vm, 'tools.lua', tools .. 'Hub.Tools = {}')
    check(false)
    publishCode(vm, 'tools.lua', tools)
    check(true)
    publishCode(vm, 'tools.lua', '---@class(exact) Hub.Tools\nHub.Tools = {}')
    local exact = vm:getFieldCompletionNames('view.lua', receiver)
    assert(exact.size and not exact.has)
    local hidden = publishCode(vm, 'tools.lua', [[
---@class(local) Hub.Tools
Hub.Tools = {}
---@type Hub.Tools
local tools
return tools.has
]])
    lt.assertEquals(vm:getFieldStatus('tools.lua', returnRead(hidden)), 'missing')
    publishCode(vm, 'tools.lua', tools)
    publishCode(vm, 'sibling.lua', '---@class Hub.Files\nHub.Files = {}\nHub.Files = {}')
    check(true)
    publishCode(vm, 'sibling.lua', '---@class Hub.Files\nHub.Files = {}\nHub.Files[key] = {}')
    check(true)
    vm:publish('sibling.lua', nil)
    check(true)
end

do
    local vm = newVM()
    publishCode(vm, 'types.lua', [[
Hub = {}
Hub.Library = {}
---@class Library.Tools
Hub.Library.Tools = {}
]])
    local methods = [[
---@return string
Hub.Library.Tools.name = function () end
---@return integer
function Hub.Library.Tools:size() end
function Hub.Other.Tools.wrong() end
]]
    publishCode(vm, 'extension.lua', methods)
    local ast = publishCode(vm, 'caller.lua', [[
---@type Library.Tools
local tools
return tools.name(), tools:size()
]])
    local first = returnRead(ast)
    local second = assert(ast.next[first])
    local receiver = assert(ast.first[ast.first[first]])
    local names = vm:getFieldCompletionNames('caller.lua', receiver)
    assert(names.name and names.size and not names.wrong)
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('caller.lua', first)), 'string')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('caller.lua', second)), 'integer')
    for _, change in ipairs {
        'Hub.Library = {}',
        'Hub.Library[key] = {}',
        'if flag then Hub = {} end',
        'function reset() Hub.Library = {} end',
        'Hub.Library["Tools"] = {}',
    } do
        publishCode(vm, 'replace.lua', change)
        local blocked = vm:getFieldCompletionNames('caller.lua', receiver)
        assert(not blocked.name and not blocked.size, change)
    end
    vm:publish('replace.lua', nil)
    assert(vm:getFieldCompletionNames('caller.lua', receiver).name)
end

do
    local vm = newVM()
    local code = [[
Host = {}
---@class Subsystem
---@field ready boolean
Host.api = { ready = 1 }
local before = Host.api.ready
function Host.api.open() end
local after = Host.api.ready
local early = Host.api.close
function Host.api.close() end
return before, after, early, Host.api.close
]]
    local function check(text, expected) ---@async
        local ast = publishCode(vm, 'module.lua', text)
        local node = returnRead(ast)
        for i, view in ipairs(expected) do
            local value, complete = vm:evaluate('module.lua', node)
            assert(complete)
            lt.assertEquals(ls.vm.viewValue(value), view, i)
            node = ast.next[node]
        end
    end
    check(code, { 'boolean', 'boolean', 'nil', 'function' })
    check(code:gsub('local after', 'Host.api = {}\nlocal after'), { 'boolean', 'nil', 'nil', 'function' })
    check(code:gsub('local after', 'Host = { api = {} }\nlocal after'), { 'boolean', 'nil', 'nil', 'function' })
end

-- 同级的多个类声明保留各自的方法位置，继承和根目录优先级仍然有效。
do
    local vm = newVM()
    local first = [[
---@class NavChild: NavParent
local A = {}
function A:open() end
]]
    local second = [[
---@class NavChild
local B = {}
function B:open() end
]]
    publishCode(vm, 'parent', [[
---@class NavParent
local Parent = {}
function Parent:open() end
function Parent:close() end
]])
    publishCode(vm, 'unrelated', [[
---@class NavOther
local Other = {}
function Other:open() end
]])
    publishCode(vm, 'first', first)
    publishCode(vm, 'second', second)
    local reader = publishCode(vm, 'caller', [[
---@type NavChild
local child
return child:open(), child:close()
]])
    local call = returnRead(reader)
    local open = assert(reader.first[call])
    local close = assert(reader.first[reader.next[call]])
    local function locations(member, expected) ---@async
        local declarations, implementations = vm:getClassFieldNavigation('caller', member)
        assert(not declarations)
        local uris = {}
        for uri, nodes in pairs(assert(implementations)) do
            lt.assertEquals(#nodes, 1)
            uris[#uris+1] = uri
        end
        table.sort(uris)
        lt.assertEquals(uris, expected)
    end
    locations(open, { 'first', 'second' })
    locations(close, { 'parent' })
    vm:setTypeRootResolver(function (uri)
        return { priority = uri == 'first' and -1 or 0 }
    end)
    locations(open, { 'second' })
    vm:setTypeRootResolver(function () return { priority = 0 } end)
    locations(open, { 'first', 'second' })
    vm:publish('first', nil)
    locations(open, { 'second' })
    publishCode(vm, 'first', first)
    locations(open, { 'first', 'second' })
end

-- 类和无注解表共用全局名时，实例只继承类方法，直接全局路径还可定位其他文件里的方法。
do
    local vm = newVM()
    publishCode(vm, 'class.lua', [[
---@meta
---@class PanelBase
PanelBase = {}
---@class SharedPanel: PanelBase
SharedPanel = PanelBase:derive()
function SharedPanel:new() end
]])
    local other = [[
---@meta
---@class SharedPanel
local Panel = {}
function Panel:open() end
SharedPanel = {}
function SharedPanel.new() end
function SharedPanel.create() end
]]
    publishCode(vm, 'raw.lua', other)
    publishCode(vm, 'unrelated.lua', [[
local _ENV = {}
SharedPanel = {}
function SharedPanel.new() end
]])
    local reader = publishCode(vm, 'caller', [[
local alias = SharedPanel
---@type SharedPanel
local typed
local changed = SharedPanel
changed = {}
return SharedPanel.new, alias.new, typed.new, alias.create, typed.create, typed.open, changed.new
]])
    local function check(expected) ---@async
        local node = returnRead(reader)
        for i, want in ipairs(expected) do
            local _, implementations = vm:getClassFieldNavigation('caller', node)
            local actual = {}
            for uri, nodes in pairs(implementations or {}) do
                lt.assertEquals(#nodes, 1, i)
                actual[#actual+1] = uri
            end
            table.sort(actual)
            lt.assertEquals(actual, want, i)
            node = reader.next[node]
        end
    end
    local class, raw, both = { 'class.lua' }, { 'raw.lua' }, { 'class.lua', 'raw.lua' }
    check { both, both, class, raw, {}, raw, {} }
    vm:publish('raw.lua', nil)
    check { class, class, class, {}, {}, {}, {} }
    publishCode(vm, 'raw.lua', other)
    check { both, both, class, raw, {}, raw, {} }
end

do
    local vm = newVM()
    local namespace = require 'vm.namespace-field'
    local api = snapshot.parse([[
---@meta
---@class Lib.API
API = {}
function API.run() end
function API.stop() end
]])
    vm:publish('api.lua', api)
    vm:publish('extra.lua', snapshot.parse([[
---@meta
---@class Lib.API
API = {}
function API.more() end
]]))
    vm:publish('local.lua', snapshot.parse([[
---@generic K, V
---@param key K
---@param value V
---@writes t: { [K]: V }
function put(t, key, value) end
local env = {}
env.API = {}
put(env, 'API', false)
]]))
    local starts, count = {}, 0
    for node, kind in ipairs(api.kind) do
        if kind == 'field' then
            lt.assertEquals(namespace(vm, 'api.lua', node, starts), 'unknown')
            count = count + 1
        end
    end
    lt.assertEquals(count, 2)
    assert(starts.API)
    ---@async
    local function checkStart(text, expected)
        vm:publish('more.lua', snapshot.parse(text))
        local starts = {}
        for node, kind in ipairs(api.kind) do
            if kind == 'field' then namespace(vm, 'api.lua', node, starts) end
        end
        lt.assertEquals(not not starts.API, expected, text)
    end
    checkStart('API.extra = false', true)
    checkStart('API = {}\nAPI.extra = {}\nAPI.extra.value = false', true)
    checkStart('local env = _ENV\nenv.API = { run = false }', true)
    checkStart('local env = _ENV\nenv.API = false', false)
    checkStart('local env = _ENV\n---@type number\nenv.API = {}', false)
    checkStart('if condition then API = {} end', false)
    checkStart('API = {}\nAPI = false', false)
    checkStart('API = {}\n_ENV.API = false', false)
    checkStart('API = {}\n---@cast API boolean', false)
    checkStart('local API = {}\nAPI.extra = {}', false)
    vm:publish('more.lua', nil)
    vm:publish('install.lua', snapshot.parse("put(_ENV, 'API', false)"))
    local replaced = {}
    for node, kind in ipairs(api.kind) do
        if kind == 'field' then namespace(vm, 'api.lua', node, replaced) end
    end
    lt.assertEquals(replaced.API, false)
    vm:publish('install.lua', nil)
    vm:publish('extra.lua', snapshot.parse('---@type number\nAPI = {}'))
    for node, kind in ipairs(api.kind) do
        if kind == 'field' then
            assert(not namespace(vm, 'api.lua', node, {}))
        end
    end
end

-- 两级固定读取不能把只含目标成员的结果留给父表。整表读取和重新发布分别重建完整记录。
do
    local vm = newVM()
    local uri = 'use.lua'
    local code = { 'Catalog = {}', 'Catalog.tools = { seed = false }' }
    for i = 1, 40 do
        code[#code+1] = 'Catalog.tools.k{} = {}' % { i, i }
    end
    local body = table.concat(code, '\n')
    vm:publish('lib.lua', snapshot.parse(body))
    local ast = publishCode(vm, uri, 'return Catalog.tools.k1, Catalog.tools["k40"], Catalog.tools.seed')
    local first = returnRead(ast)
    local last = ast.next[first]
    local parent = assert(ast.first[first])
    lt.assertEquals((vm:evaluate(uri, first)), 1)
    lt.assertEquals(vm.values[uri]?[parent], nil)
    assert(not vm.fieldOrders)
    lt.assertEquals((vm:evaluate(uri, last)), 40)
    lt.assertEquals((vm:evaluate(uri, ast.next[last])), false)
    local full = assert(vm:evaluate(uri, parent))
    lt.assertEquals(#assert(ls.vm.asType(full)?.fields), 41)
    lt.assertEquals((ls.vm.evaluateTypeField(vm, full, 'k40')), 40)
    local definitions = assert(vm:getFieldDefinitions(uri, first))
    lt.assertEquals(#assert(definitions['lib.lua']), 1)
    vm:publish('lib.lua', snapshot.parse(body .. '\nCatalog.tools.k1 = 42'))
    lt.assertEquals((vm:evaluate(uri, first)), 42)
    vm:publish('other.lua', snapshot.parse('Catalog.tools.k40 = 7'))
    lt.assertEquals((vm:evaluate(uri, first)), 42)
    local _, ready = vm:evaluate(uri, last)
    assert(not ready)
    vm:publish('other.lua', nil)
    lt.assertEquals((vm:evaluate(uri, last)), 40)
    vm:publish('lib.lua', snapshot.parse(body .. '\nCatalog.tools.k2.extra = {}'))
    lt.assertEquals(vm:getFieldStatus(uri, first), 'unknown')
    vm:publish('lib.lua', snapshot.parse(body))
    local same = publishCode(vm, uri, 'Catalog.tools.other = 7\nreturn Catalog.tools.k1')
    local read = returnRead(same)
    lt.assertEquals((vm:evaluate(uri, read)), 1)
    local tools = assert(vm.values[uri]?[same.first[read]])
    lt.assertEquals((ls.vm.evaluateTypeField(vm, tools, 'other')), 7)
end

do
    local vm = newVM()
    local ast = publishCode(vm, 'method.lua', [[
GlobalTbl = {}
function GlobalTbl:foo()
    if not self.bar then self.bar = 'baz' end
    return self.bar
end
local x = GlobalTbl:foo()
return x, GlobalTbl.bar, GlobalTbl.other
]])
    local result = returnRead(ast)
    local outside = assert(ast.next[result])
    local after
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' and ast.first[node] ~= result then after = ast.first[node] end
    end
    ---@async
    local function check(expected)
        assert(vm:getFieldStatus('method.lua', assert(after)) ~= 'missing')
        local value, complete = vm:evaluate('method.lua', result)
        lt.assertEquals(complete, true)
        lt.assertEquals(value, 'baz')
        lt.assertEquals((vm:evaluate('method.lua', outside)), nil)
        lt.assertEquals((vm:evaluate('method.lua', assert(ast.next[outside]))), expected)
    end
    check(nil)
    publishCode(vm, 'extra.lua', 'GlobalTbl.other = 1')
    check(1)
    publishCode(vm, 'extra.lua', '---@meta\nGlobalTbl.other = 2')
    check(2)
    publishCode(vm, 'extra.lua', 'Unrelated.other = 3')
    check(nil)
end

do
    local vm = newVM()
    publishCode(vm, 'extra.lua', 'GlobalTbl.other = 1')
    local ast = publishCode(vm, 'method.lua', [[
GlobalTbl = {}
function GlobalTbl:read()
    local before = self.bar
    self['bar'] = 'first'
    do
        local self = {}
        self.bar = 'shadowed'
    end
    self.bar = 'last'
    return before, self.bar
end
function GlobalTbl:replace()
    self.bar = 'original'
    self = { bar = 'new' }
    return self.bar
end
function GlobalTbl:unrelated()
    self.otherKey = 1
    return self.bar
end
local before, after = GlobalTbl:read()
local replaced = GlobalTbl:replace()
local missing = GlobalTbl:unrelated()
return after, replaced, before, missing
]])
    local after = returnRead(ast)
    local replaced = assert(ast.next[after])
    local before = assert(ast.next[replaced])
    local missing = assert(ast.next[before])
    lt.assertEquals((vm:evaluate('method.lua', after)), 'last')
    lt.assertEquals((vm:evaluate('method.lua', replaced)), 'new')
    lt.assertEquals((vm:evaluate('method.lua', before)), nil)
    lt.assertEquals((vm:evaluate('method.lua', missing)), nil)
end

do
    local vm = newVM()
    publishCode(vm, 'extra.lua', 'GlobalTbl.other = 1')
    local ast = publishCode(vm, 'method.lua', [[
GlobalTbl = {}
---@param self { bar: string }
function GlobalTbl:read()
    self.bar = 'changed'
    return self.bar
end
local text = GlobalTbl:read()
return text
]])
    local value, complete = vm:evaluate('method.lua', returnRead(ast))
    assert(complete and ls.vm.viewValue(value) == 'string')
end
