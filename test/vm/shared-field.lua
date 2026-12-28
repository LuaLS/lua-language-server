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
