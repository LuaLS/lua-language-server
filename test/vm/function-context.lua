local parse = require 'parser'.parse
local vm = ls.vm.create()
local uri = 'context.lua'

local function publish(code)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

local function expect(code, expected)
    publish(code)
    local value, complete = vm:getMainReturn(uri)
    lt.assertEquals(complete, true, code)
    lt.assertEquals(ls.vm.viewValue(value), expected, code)
end

expect([[
local function identity(x) return x end
local a = identity(42)
local b = identity('s')
return a
]], '42')

expect([[
local function identity(x) return x end
local a = identity(42)
return identity('s')
]], '"s"')

expect([[
local function pair(x, y) return y, x end
local a, b = pair('text', 42)
return b
]], '"text"')

expect([[
local function overwrite(x) x = 2 return x end
return overwrite('s')
]], '2')

local source = [[
local function identity(x)
    print(x.id)
    return x
end
identity { id = 1 }
]]
for _, second in ipairs { false, true, false } do
    local ast = publish(source .. (second and 'identity(2)' or ''))
    for node, kind in ipairs(ast.kind) do
        if kind == 'param' then
            local value = vm:evaluateDeclaration(uri, node)
            if second then
                lt.assertEquals(ls.vm.viewValue(value), 'any')
            else
                lt.assertEquals(value.id, 1)
            end
        elseif kind == 'function' then
            local fn = vm:evaluate(uri, node)
            lt.assertEquals(fn.parameters[1].generic, true)
            local view = ls.vm.signatureForDisplay(vm, fn)
            lt.assertEquals(view.parameters[1].generic == true, second)
            lt.assertEquals(fn.parameters[1].generic, true)
        end
    end
end
local ast = publish [[
---@param callback fun(data: { id: integer })
local function observe(callback) end
local function handle(data)
    return data.id
end
observe(handle)
]]
for node, kind in ipairs(ast.kind) do
    if kind == 'field' then
        lt.assertEquals(ls.vm.viewValue(vm:evaluate(uri, node)), 'integer')
    end
end

local captured = publish [[
local registry = {}
function add(name, item)
    registry[name] = item
end
local function visit(entries)
    return entries
end
function run()
    visit(registry)
end
]]
for id, kind in ipairs(captured.kind) do
    if kind == 'read' and captured.data[id] == 'entries' then
        local value = vm:evaluate(uri, id)
        lt.assertEquals(ls.vm.asType(value)?.type, 'table')
    end
end

expect([[
local function copy(x)
    local y = (x)
    local z = y
    if flag then return x, z end
    return y, x
end
local a, b = copy(42)
local c, d = copy('s')
return d
]], '"s"')

publish [[
local function twice(x) return x, x end
local a, b = twice(1)
local c, d = twice(false)
return twice
]]
local twice = vm:getMainReturn(uri)
lt.assertEquals(twice.returns[1].type, twice.parameters[1].type)
lt.assertEquals(twice.returns[2].type, twice.parameters[1].type)
lt.assertEquals(ls.util.countTable(twice.generics), 1)

for _, body in ipairs {
    'local y = x if flag then y = 1 end return y',
    'if flag then return x end',
    'if flag then return x end return y',
    'local z = x\n---@cast z string\nreturn z',
    '---@type any\nlocal z = x\nreturn z',
} do
    publish('local function guarded(x, y)\n' .. body .. '\nend\nreturn guarded')
    local guarded = vm:getMainReturn(uri)
    lt.assertEquals(guarded.passthrough, nil, body)
end

local function expectInput(code, expected)
    local tree = publish(code)
    local checks = 0
    for node, kind in ipairs(tree.kind) do
        if tree.data[node] == 'input' and (kind == 'param' or kind == 'read') then
            local value, complete
            if kind == 'param' then
                value, complete = vm:evaluateDeclaration(uri, node)
            else
                value, complete = vm:evaluate(uri, node)
            end
            lt.assertEquals(complete, true, code)
            lt.assertEquals(ls.vm.viewValue(value), expected, code)
            checks = checks + 1
        end
    end
    lt.assertEquals(checks, 2, code)
end

local receiverMethod = [[
---@class Parent
local Parent
---@generic T
---@param self T
---@param callback fun(value: T)
---@return T
function Parent:work(callback) end
---@class Child: Parent
local Child
]]
for _, receiver in ipairs { 'Parent', 'Child' } do
    local call = receiver .. ':work'
    expectInput(receiverMethod .. 'local function cb(input) return input end\n' .. call .. '(cb)', receiver)
    expectInput(receiverMethod .. call .. '(function(input) return input end)', receiver)
    expectInput(receiverMethod .. 'Parent.work(' .. receiver .. ', function(input) return input end)', receiver)
    expect(receiverMethod .. 'return ' .. call .. '(function() end)', receiver)
end
expectInput(receiverMethod:gsub('local Parent\n', 'local Parent = {}\n')
    .. 'Parent:work(function(input) return input end)', 'Parent')
expectInput(receiverMethod:gsub('local Child\n', 'local Child = {}\n')
    .. 'Child:work(function(input) return input end)', 'Child')
expectInput(receiverMethod:gsub('@generic T', '@generic T: Parent')
    .. 'Child:work(function(input) return input end)', 'Child')
expectInput(receiverMethod:gsub('%-%-%-@param self T\n', '')
    .. 'Child:work(function(input) return input end)', 'any')
expectInput(receiverMethod .. [[
---@param input integer
local function callback(input) return input end
Child:work(callback)
]], 'integer')
expectInput(receiverMethod .. [[
local function cb(input) return input end
Parent:work(cb)
Child:work(cb)
]], 'any')
local calls = publish(receiverMethod .. [[
local a = Parent:work(function() end)
local b = Child:work(function() end)
local c = Parent:work(function() end)
return a, b, c
]])
local actual = {}
for node, kind in ipairs(calls.kind) do
    if kind == 'read' and calls.data[node]:match('^[abc]$') then
        actual[calls.data[node]] = ls.vm.viewValue(vm:evaluate(uri, node))
    end
end
lt.assertEquals(actual, { a = 'Parent', b = 'Child', c = 'Parent' })

local initialized = receiverMethod:gsub('local (%u%w*)\n', 'local %1 = {}\n')
expect(initialized .. 'return Child:work(function() end)', 'Child')
expect(initialized .. 'Child.work = false\nreturn Child.work', 'false')
expect(initialized .. [[
local first = Child:work(function() end)
function Child:work() return 1 end
return first
]], 'Child')
expect(initialized .. 'function Child:work() return 1 end\nreturn Child:work()', '1')
expectInput(initialized .. [[
local other = unknown()
other.work = false
Child:work(function(input) return input end)
]], 'any')

local explicit = initialized:gsub('Parent:work%(callback%)', 'Parent.work(self, callback)') .. [[
---@class Leaf: Child
local Leaf = { x = 1 }
]]
expect(explicit .. 'return Leaf.work(Leaf, function() end)', 'Leaf')
expectInput(explicit .. 'Leaf:work(function(input) return input end)', 'Leaf')
expect(initialized:gsub('Parent:work%(callback%)', 'Parent:work(self, callback)')
    .. 'return Child:work(42, function() end)', '42')

local child = publish [[
---@class Listener: BaseListener
local listener = {}
function listener:accept(event) return event end
]]
local eventRead
for node, kind in ipairs(child.kind) do
    if kind == 'read' and child.data[node] == 'event' then
        eventRead = node
    end
end
assert(eventRead)
for _, expected in ipairs { 'integer', 'string', 'any', 'integer' } do
    local field = expected ~= 'any' and '---@field accept fun(self: BaseListener, event: {})' % { expected } or ''
    vm:publish('base.lua', parse('---@class BaseListener\n' .. field .. '\nlocal base = {}'))
    lt.assertEquals(ls.vm.viewValue(vm:evaluate(uri, eventRead)), expected)
    local declaration = vm:getGraph(uri).definitions[eventRead]
    lt.assertEquals(ls.vm.viewValue(vm:evaluateDeclaration(uri, declaration)), expected)
end

do
    local events = [[
---@class BaseBus
---@field listen fun(self: BaseBus, name: string, callback: fun(payload: string))
---@class Bus: BaseBus
---@field listen fun(self: Bus, name: 'ready', callback: fun(payload: integer))
---@type Bus
local bus
]]
    expectInput(events .. "bus:listen('ready', function(input) return input end)", 'integer')
    expectInput(events .. "bus:listen('other', function(input) return input end)", 'string')
    vm:publish('events.lua', parse([[
---@class Bus
---@field listen fun(self: Bus, name: 'pause', callback: fun(payload: boolean))
]]))
    expectInput(events .. "bus:listen('pause', function(input) return input end)", 'boolean')
    expectInput(events .. "bus:listen('ready', function(input) return input end)", 'integer')
    vm:publish('events.lua', nil)
    expectInput(events .. "bus:listen('pause', function(input) return input end)", 'string')
end

do
    local events = [[
---@alias Listener fun(input: integer, ...)
---@alias OtherListener fun(input: string, ...)
---@class BaseBus
---@field listen fun(self: self, name: string, callback: Listener)
---@class Bus: BaseBus
---@field listen fun(self: self, name: string, callback: Listener)
---@type Bus
local bus
bus:listen('other', function(input) return input end)
]]
    expectInput(events, 'integer')
    expectInput(events:gsub('callback: Listener', 'callback: OtherListener', 1), 'any')
end

do
    local events = [[
---@declareclass name
---@param name string
local function define(name) end
---@class BaseBus
---@field on fun(self: self, event: string, callback: fun(data: string))
---@class Bus: BaseBus
---@field on fun(self: Bus, event: 'ready', callback: fun(data: integer))
local bus = define('Bus')
]]
    expectInput(events .. "bus:on('ready', function(input) return input end)", 'integer')
    expectInput(events .. "bus.on(bus, 'ready', function(input) return input end)", 'any')
    local direct = events:gsub('Bus: BaseBus', 'Bus\n---@field on fun(self: self, event: "reset", callback: fun(data: boolean))')
    expectInput(direct .. "bus:on('reset', function(input) return input end)", 'boolean')
end

expectInput([[
---@param callback fun(event: integer)
local function on(callback) end
on(function(input) return input end)
]], 'integer')

expectInput([[
---@generic T
---@param list T[]
---@param callback fun(value: T)
local function each(list, callback) end
---@type string[]
local names
each(names, (function(input) return input end))
]], 'string')

expectInput([[
---@param cb fun(value: integer)
local function work(cb) end
---@type fun<...P, ...R>(f: fun(...P): (...R), ...P): (...R)
local wrap
wrap(work, function(input) return input end)
]], 'integer')

expectInput([[
---@param cb fun(value: integer)
local function work(cb) end
---@overload fun<...P, ...R>(f: fun(...P): (...R), ...P): (true, ...R)
---@overload fun<...P>(f: fun(...P), ...P): (false, any)
---@param f fun(...): ...
---@param arg? any
local function wrap(f, arg, ...) end
wrap(work, function(input) return input end)
]], 'integer')

expectInput([[
local bus = {}
---@param callback fun(event: string)
function bus:on(callback) end
bus:on(function(input) return input end)
]], 'string')

expectInput([[
---@class Animal
---@field can_eat (fun(self: Animal, other: Animal): boolean)?
local base = {}
---@class Dog: Animal
local dog = {}
function dog:can_eat(input) return input end
]], 'Animal')

expectInput([[
---@class Base
local base = {}
---@type (fun(self: Base, a: number, b: string): boolean)?
base.handle = nil
---@class Child: Base
local child = {}
function child:handle(first, input) return input end
]], 'string')

expectInput([[
---@class Base
---@field f fun(self: Base, x: string)
local base = {}
---@class Child: Base
local child = {}
---@param input any
function child:f(input) return input end
]], 'any')

local events = [[
---@overload fun(event: 'login', cb: fun(data: integer))
---@overload fun(event: 'chat', cb: fun(data: string))
local function on(...) end
]]
for _, event in ipairs { 'login', 'chat', 'login' } do
    local expected = event == 'login' and 'integer' or 'string'
    expectInput(events .. "on('{}', function(input) return input end)" % { event }, expected)
    expectInput(events .. "local function handle(input) return input end\non('{}', handle)" % { event }, expected)
end
expectInput(events .. "on('missing', function(input) return input end)", 'any')
expectInput(events .. "---@type string\nlocal event\non(event, function(input) return input end)", 'any')
expectInput([[
---@overload fun(cb: fun(data: integer), tag: number)
---@overload fun(cb: fun(data: string), tag: string)
local function on(...) end
on(function(input) return input end, 1)
]], 'integer')
expectInput([[
---@overload fun(cb: fun(data: integer))
---@overload fun(cb: fun(data: string))
local function on(...) end
on(function(input) return input end)
]], 'any')

expectInput([[
---@overload fun(event: 'go', handler: fun(x: integer))
---@overload fun(event: 'stop', handler: fun(x: boolean))
local function run(...) end
---@param input any
local function handler(input) return input end
run('go', handler)
]], 'any')

expectInput([[
---@overload fun(a: 1)
---@overload fun(a: 2)
local function f(input) return input end
]], '1 | 2')

expectInput([[
---@overload fun(a: string, b: false)
---@overload fun(a: number, b: true)
local function f(x, input) return input end
]], 'false | true')

expectInput([[
---@overload fun(a: integer)
---@overload fun(a: nil)
local function f(input) return input end
]], 'integer | nil')

expectInput([[
local t = {}
---@overload fun(self: table, a: number)
---@overload fun(a: string)
function t:f(input) return input end
]], 'number | string')

expectInput([[
---@overload fun(a: integer)
---@overload fun(a: string)
---@param input any
local function f(input) return input end
]], 'any')

local pair = [[
---@overload fun(a: number, b: string): boolean
---@overload fun(a: string, b: number): integer
local function f(input, other) return input end
]]
expectInput(pair, 'number | string')
expect(pair .. "return f(1, 'text')", 'boolean')
expect(pair .. "return f('text', 1)", 'integer')
