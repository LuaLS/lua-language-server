local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'
local vm = ls.vm.create()

local function publish(uri, code)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

local function reader(code)
    local ast = publish('use.lua', code)
    local node = returnRead(ast)
    ---@async
    return function (expected, label)
        local value, complete = vm:evaluate('use.lua', node)
        lt.assertEquals(complete, true, label or code)
        if type(expected) == 'number' then
            assert(ls.vm.isOverloadSet(value), label or code)
            lt.assertEquals(#value.signatures, expected, label or code)
        else
            lt.assertEquals(ls.vm.viewValue(value), expected, label or code)
        end
    end, node
end

local first = [[
---@meta
Hub = {}
---@param name string First description
---@return boolean
---@overload fun(name: 'alpha'): integer
function Hub.add(name) end
]]
local second = [[
---@meta
Hub = {}
---@overload fun(name: 'beta'): string
---@param name string Another description
---@return boolean
function Hub.add(name) end
]]

publish('b.lua', second)
local check, field = reader('return Hub.add')
check(2)
publish('a.lua', first)
check(3)
local definitions = vm:getDefinitions('use.lua', field)
assert(definitions?['a.lua'] and definitions?['b.lua'])
vm:publish('b.lua', nil)
check(2)
publish('b.lua', second)
check(3)
local alpha = reader("return Hub.add('alpha')")
alpha('integer')
local beta = reader("return Hub.add('beta')")
beta('string')
local fallback = reader("return Hub.add('other')")
fallback('boolean')
local alias = reader("local h = Hub\nlocal add = h.add\nreturn add('beta')")
alias('string')

local function replace(text, from, to)
    local changed, count = text:gsub(from, to)
    assert(count == 1, from)
    return changed
end

local restored, node = reader('return Hub.add')
publish('b.lua', replace(second, 'meta', 'ordinary'))
local alternatives, known = vm:evaluate('use.lua', node)
local functions = known and ls.vm.asUnion(alternatives)
assert(functions and functions.n == 2)
for _, member in functions:each() do
    assert(ls.vm.isOverloadSet(member) and #member.signatures == 2)
end
publish('b.lua', second)
restored(3)
for _, change in ipairs {
    { 'overload', 'example' },
    { 'param name string', 'param name number' },
    { 'param name string', 'param name? string' },
    { 'return boolean', 'return number' },
    { 'Hub%.add', 'Hub:add' },
    { 'add%(name%)', 'add(name, ...)' },
    { 'add%(name%)', 'add(other)' },
    { 'function Hub%.add%(name%) end', 'Hub.add = 42' },
} do
    local modified = replace(second, change[1], change[2])
    publish('b.lua', modified)
    local _, complete = vm:evaluate('use.lua', node)
    lt.assertEquals(complete, false, modified)
    publish('b.lua', second)
    restored(3)
end
publish('c.lua', replace(second, 'beta', 'gamma'))
restored(4)
publish('c.lua', replace(second, 'return boolean', 'return string'))
local _, complete = vm:evaluate('use.lua', node)
lt.assertEquals(complete, false)
vm:publish('c.lua', nil)
restored(3)
for _, prefix in ipairs { 'local Hub = {}', 'local _ENV = {}\nHub = {}', 'Other = {}' } do
    local source = replace(second, 'Hub = {}', prefix)
    if prefix == 'Other = {}' then source = replace(source, 'Hub%.add', 'Other.add') end
    publish('b.lua', source)
    restored(2, prefix)
end

for _, path in ipairs {
    'listen', 'Events.add', 'Events:add', 'Events.api.add',
} do
    local function declare(event)
        return '---@meta\nEvents = {}\nEvents.api = {}\n'
            .. "---@overload fun(event: '{}')\nfunction {}(event) end" % { event, path }
    end
    publish('a.lua', declare('join'))
    publish('b.lua', declare('leave'))
    local untyped = reader('return ' .. path:gsub(':', '.'))
    untyped(2)
    if path == 'Events.api.add' then
        publish('b.lua', replace(declare('leave'), 'api = {}', 'api = { value = true }'))
        local ast = publish('use.lua', 'return Events.api.add')
        local value = vm:evaluate('use.lua', returnRead(ast))
        assert(not ls.vm.isOverloadSet(value))
    end
end

---@async
local function conflict(a, b, expr)
    publish('a.lua', a)
    publish('b.lua', b)
    local ast = publish('use.lua', 'return ' .. expr)
    local _, known = vm:evaluate('use.lua', returnRead(ast))
    lt.assertEquals(known, false, b)
end

local function private(source, kind)
    return replace(replace(source, 'Hub = {}', '---@alias(local) Event ' .. kind .. '\nHub = {}'), 'name string', 'name Event')
end
conflict(private(first, 'string'), private(second, 'integer'), 'Hub.add')
conflict(replace(first, 'name string', 'name fun(...: integer[])'),
    replace(second, 'name string', 'name fun(...integer[])'), 'Hub.add')
conflict(first, replace(second, 'Hub = {}', 'Hub = {}\n---@narrow name'), 'Hub.add')
conflict(first, replace(second, 'Hub = {}', 'Hub = {}\n---@async'), 'Hub.add')
conflict(first, replace(second, 'Hub = {}', 'Hub = {}\nif enabled then') .. 'end\n', 'Hub.add')
conflict(first, replace(replace(second, 'Hub = {}', 'Hub = {}\nOther = Hub'), 'Hub%.add', 'Other.add'), 'Hub.add')
conflict(first, second .. 'Hub.add = false', 'Hub.add')

local narrowed = replace(first, 'Hub = {}', 'Hub = {}\n---@narrow name string')
local equivalent = replace(second, 'return boolean', 'return boolean\n---@narrow name string')
publish('a.lua', narrowed)
publish('b.lua', equivalent)
local withNarrowing = reader('return Hub.add')
withNarrowing(3)
conflict(narrowed, replace(equivalent, 'narrow name string', 'narrow name number'), 'Hub.add')

publish('a.lua', first)
publish('b.lua', replace(second, 'function Hub%.add', "Hub['add'] = function"))
local indexed = reader("return Hub['add']('beta')")
indexed('string')
publish('b.lua', second .. 'Hub = {}')
local rebound = reader('return Hub.add')
rebound(2)

local generic = [[
---@meta
---@generic T
---@param key string
---@param value T
---@return T
---@overload fun(key: 'id', value: any): integer
function fetch(key, value) end
]]
local other = replace(generic, "'id', value: any%): integer", "'name', value: any): string")
publish('a.lua', generic)
publish('b.lua', other)
local pass = reader("return fetch('pass', 42)")
pass('42')
local concrete = reader("return fetch('name', 42)")
concrete('string')
conflict(generic, replace(other, 'generic T', 'generic T: number'), 'fetch')
