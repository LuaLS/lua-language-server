local parse = require 'parser'.parse
local vm = test.newIndexVM()
local uri = 'context.lua'

local function publish(code)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

---@async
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

local argument = publish [[
local t = { old = 1 }
local function consume(input)
    return input
end
t.added = 2
t.old = 3
consume(t)
t.later = 4
]]
for node, kind in ipairs(argument.kind) do
    if kind == 'param' then
        local value = vm:evaluateDeclaration(uri, node)
        lt.assertEquals(value.added, 2)
        lt.assertEquals(value.old, 3)
        lt.assertEquals(value.later, nil)
    end
end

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

---@async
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
            checks = checks + 1
            local view = type(expected) == 'table' and expected[checks] or expected
            lt.assertEquals(ls.vm.viewValue(value), view, code .. ' #' .. checks)
        end
    end
    lt.assertEquals(checks, type(expected) == 'table' and #expected or 2, code)
end

local identityMethod = [[
---@class Parent
local Parent = {}
---@generic T: Parent
---@param self T
---@return T
function Parent:identity()
    return self
end
]]
do
    local tree = publish(identityMethod)
    local graph = assert(vm:getBindings(uri))
    local checked = false
    for node, kind in ipairs(tree.kind) do
        if kind == 'read' and tree.data[node] == 'self' then
            local value, complete = vm:evaluate(uri, node)
            assert(complete)
            lt.assertEquals(ls.vm.viewValue(value), 'Parent')
            local declared, ready = vm:evaluateDeclaration(uri, graph.definitions[node])
            assert(ready)
            lt.assertEquals(ls.vm.viewValue(declared), 'Parent')
            checked = true
        end
    end
    assert(checked)
end
expect(identityMethod .. [[
---@class Child: Parent
local Child
return Child:identity()
]], 'Child')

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
]], 'Child')
expectInput(initialized .. [[
local alias = Child
alias.work = false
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
    expectInput(events .. "bus.on(bus, 'ready', function(input) return input end)", 'integer')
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

do
    local map = [[
---@generic T, R
---@param fn fun(x: T): R
---@param data T[]
---@return R[]
local function map(fn, data) end
---@type integer[]
local values
]]
    local identity = map .. 'return map(function(input) return input end, values)[1]'
    expectInput(identity, 'integer')
    expect(identity, 'integer')
    local second = map:gsub('x: T', 'x: T, label: string')
        .. 'return map(function(x, input) return input end, values)[1]'
    expectInput(second, 'string')
    expect(second, 'string')
end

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

do
    local registry = [[
---@class Item
---@field title string
---@field handlers { [any]: fun(self: Item, value: integer): string }
local item = {}
]]
    ---@async
    local function expectSelf(code, expected)
        local tree = publish(code)
        local seen = 0
        for node, kind in ipairs(tree.kind) do
            if kind == 'read' and tree.data[node] == 'self' then
                local value, complete = vm:evaluate(uri, node)
                lt.assertEquals(complete, true, code)
                lt.assertEquals(ls.vm.viewValue(value), expected, code)
                seen = seen + 1
            end
        end
        assert(seen > 0, code)
    end
    expectSelf(registry .. [[
function item.handlers:name()
    self.title = 'sentinel'
    return function () return self.title end
end
]], 'Item')
    expectSelf(registry .. 'function item.handlers.name(self) return self.title end', 'Item')
    expectSelf(registry .. 'local map = item.handlers\nfunction map:name() return self.title end', 'Item')
    expectInput(registry .. 'function item.handlers:name(input) print(input) end', 'integer')
    expectInput(registry .. 'function item.handlers.name(self, input) print(input) end', 'integer')
    expectSelf(registry .. '---@param self any\nfunction item.handlers:name() return self end', 'any')
    expectSelf(registry .. 'function item.handlers:name() local self = 1 return self end', '1')
    expectSelf([[
---@class Owner
---@field hooks { run: (fun(self: string)) | (fun(self: integer)) }
local owner = {}
function owner.hooks:run() return self end
]], '{ run: function }')
    local event = [[
---@class Zone
---@class Event
---@field enter fun(self: Zone, creature: integer)
---@overload fun(): Event
local Event = {}
local listener = Event()
]]
    expectSelf(event .. 'function listener:enter() return self end', 'Zone')
    expectSelf(event .. 'function listener.enter(self) return self end', 'Zone')
    expectInput(event .. 'function listener:enter(input) print(input) end', 'integer')
    expectInput(event .. 'function listener.enter(sender, input) print(input) end', 'integer')
    expectInput(event .. '---@param input any\nfunction listener:enter(input) print(input) end', 'any')
    expectSelf(event .. '---@param self Event\nfunction listener:enter() return self end', 'Event')
    expectSelf(event .. 'function listener:other() return self end', 'Event')
    expectSelf([[
---@class Sink
---@field enter fun(self: string, id: integer)
---@return Sink
local function make() end
local listener = make()
function listener:enter() return self end
]], 'string')
    local child = [[
---@class Listener<T>
---@field enter fun(self: Listener<T>, value: T)
local Listener = {}
---@class Child: Listener<integer>
---@field title string
local Child = {}
---@return Child
local function make() end
]]
    for _, init in ipairs { 'local target = make()', '---@type Child\nlocal target' } do
        local receiver = child .. init .. '\n'
        expectSelf(receiver .. 'function target:enter() return self.title end', 'Child')
        expectInput(receiver .. 'function target:enter(input) print(input) end', 'integer')
    end
    expectSelf(event .. 'function listener:enter() return function () return self end end', 'Zone')
    expectSelf([[
---@class Zone
---@class Registry
---@field enter (fun(self: string)) | (fun(self: Zone))
---@return Registry
local function make() end
local target = make()
function target:enter() return self end
]], 'Registry')
    local inherited = publish [[
---@class Parent
---@field run fun(self: Parent)
local parent = {}
---@class Child: Parent
---@field title string
local child = {}
function child:run() return self.title end
]]
    local title
    for node, kind in ipairs(inherited.kind) do
        if kind == 'field' then title = node end
    end
    lt.assertEquals(ls.vm.viewValue(vm:evaluate(uri, assert(title))), 'string')
    expectSelf([[
---@class EventSource
---@field handlers { invoke: fun(value: integer) }
local source = {}
function source.handlers:invoke() return self end
]], '{ invoke: function }')
    expectInput([[
---@class EventSource
---@field handlers { invoke: fun(value: integer) }
local source = {}
function source.handlers:invoke(input) print(input) end
]], 'integer')
end

do
    local tree = publish [[
---@type RemoteRegistry
local remote
function remote.handlers:run() return self end
]]
    local read
    for node, kind in ipairs(tree.kind) do
        if kind == 'read' and tree.data[node] == 'self' then read = node end
    end
    assert(read)
    for _, name in ipairs { 'First', 'Second', false, 'First' } do
        local receiver = name and 'self: ' .. name or 'input: string'
        vm:publish('handlers.lua', parse([[
---@class First
---@class Second
---@class RemoteRegistry
---@field handlers { [any]: fun({}) }
]] % { receiver }))
        lt.assertEquals(ls.vm.viewValue(vm:evaluate(uri, read)), name or '{ [any]: function }')
    end
    vm:publish('handlers.lua', nil)
end

do
    local factory = [[
---@class EventSink: userdata
---@field on_event fun(sender: table, event: string, data)
---@return EventSink
local function create() end
local sink = create()
]]
    expectInput(factory .. 'sink.on_event = function(sender, input) print(input) end', 'string')
    expectInput(factory .. 'sink.on_event = function(input, event) print(input) end', 'table')
    expectInput(factory .. 'sink.on_event = function(sender, event, input) print(input) end', 'any')
    expectInput(factory .. '---@param input any\nsink.on_event = function(sender, input) print(input) end', 'any')
    expectInput(factory .. '---@param input boolean\nsink.on_event = function(sender, input) print(input) end', 'boolean')
    expectInput(factory .. 'sink.on_event = function(sender, input) return input end', 'string')
    expectInput(factory .. "sink['on_event'] = function(sender, input) print(input) end", 'string')
    expectInput([[
---@class Channel<T>
---@field notify? fun(message: T)
---@type Channel<integer>
local channel
channel.notify = function(input) print(input) end
]], 'integer')
    expectInput([[
---@type { receive: fun(data: string) }
local channel
channel.receive = function(input) print(input) end
]], 'string')
    expectInput([[
local sink = {}
---@param msg integer
sink.receive = function(msg) end
sink.receive = function(input) print(input) end
]], 'any')
    expectInput([[
---@class Bus
---@field receive (fun(data: integer)) | (fun(data: string))
---@type Bus
local sink
sink.receive = function(input) print(input) end
]], 'any')
end

do
    local tree = publish [[
---@type RemoteBus
local bus
bus.emit = function(input) print(input) end
]]
    for _, field in ipairs { 'string', 'integer', false, 'string' } do
        local member = field and ('---@field emit fun(value: {})\n' % { field }) or ''
        vm:publish('remote.lua', parse('---@class RemoteBus\n' .. member .. 'local bus = {}'))
        local expected = field or 'any'
        for node, kind in ipairs(tree.kind) do
            if kind == 'function' then
                local fn = vm:evaluate(uri, node)
                local view = ls.vm.signatureForDisplay(vm, fn)
                lt.assertEquals(view.parameters[1].type, expected)
            elseif kind == 'read' and tree.data[node] == 'input' then
                lt.assertEquals(ls.vm.viewValue(vm:evaluate(uri, node)), expected)
            end
        end
    end
end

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
---@overload fun(fn: '+' | '-', data: integer[]): string
---@param fn fun(x: integer): integer
---@param data integer[]
local function apply(fn, data) end
---@type integer[]
local values
apply(function(input) return input end, values)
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

expectInput([[
---@overload fun(a: string)
---@param input integer
local function size(input) return input end
]], 'integer | string')

expectInput([[
---@overload fun(a?: string)
---@param input integer
local function size(input) return input end
]], 'integer | string | nil')

expectInput([[
---@param input integer
---@overload fun<T: table>(arg: T)
local function pass(input) return input end
]], 'integer | table')

expectInput([[
---@param input integer
---@overload fun()
local function maybe(input) return input end
]], 'integer | nil')

local size = [[
---@overload fun(x: integer): 'integer'
---@overload fun(x: string): 'string'
local function tag(x) end
---@param input integer
---@return integer
---@overload fun(x: string): string
local function size(input)
    if tag(input) == 'string' then return input end
    return input
end
]]
expectInput(size, { 'integer | string', 'integer | string', 'string', 'integer' })
expect(size .. 'return size(1)', 'integer')
expect(size .. "return size('s')", 'string')

local bind = [[
---@overload fun(x: table): 'table'
---@overload fun(x: function): 'function'
local function tag(x) end
---@class Host
local host = {}
---@class Wrapped
local wrapped = {}
---@generic T: table
---@param input T
---@return T
---@overload fun(self: Host, obj: function): Wrapped
function host:bind(input)
    if tag(input) == 'function' then
        local callback = input
        input = wrapped
    end
    return input
end
]]
expectInput(bind, { 'table | function', 'table | function', 'function', 'function', 'table' })
expect(bind .. 'return host:bind(function() end)', 'Wrapped')
expect(bind .. '---@type Host\nlocal object\nreturn host:bind(object)', 'Host')

local pair = [[
---@overload fun(a: number, b: string): boolean
---@overload fun(a: string, b: number): integer
local function f(input, other) return input end
]]
expectInput(pair, 'number | string')
expect(pair .. "return f(1, 'text')", 'boolean')
expect(pair .. "return f('text', 1)", 'integer')

for _, case in ipairs {
    { 'string|number|table|fun(data: integer)', 'integer' },
    { '(fun(data: integer))|string|nil', 'integer' },
    { '(fun(data: integer))|fun(data: string)', 'any' },
    { 'function|fun(data: integer)', 'any' },
    { 'any|fun(data: integer)', 'any' },
    { 'Unresolved|fun(data: integer)', 'any' },
    { 'Other|fun(data: integer)', 'integer' },
} do
    local declaration = [=[
---@class Other
local Other

---@param replacement {}
local function replace(replacement) end
]=] % { case[1] }
    expectInput(declaration .. 'replace(function(input) return input end)', case[2])
    expectInput(declaration .. [[
local function handle(input) return input end
replace(handle)
]], case[2])
end

for _, case in ipairs {
    { 'T | (fun(i: integer): T)', 'integer' },
    { '(fun(i: integer): T) | T?', 'integer' },
    { 'Creator<T>', 'integer' },
    { 'any | (fun(i: integer): T)', 'any' },
    { 'Fallback | T | (fun(i: integer): T)', 'any' },
    { 'T | (fun(i: integer): T) | (fun(i: string): T)', 'any' },
} do
    local declaration = [=[
---@alias Creator<A> A | (fun(i: integer): A)
---@alias Fallback any
---@generic T
---@param value {}
---@return T
local function make(value) end
]=] % { case[1] }
    expectInput(declaration .. 'make(function(input) return input end)', case[2])
    expectInput(declaration .. [[
local function build(input) return input end
make(build)
]], case[2])
end

local indexed = [=[
---@generic K, V
---@param options { load: fun(input: K): V }
---@return { [K]: V }
local function build(options) end
local cache = build({
    load = function(input)
        return tostring(input)
    end,
})
]=]
local read = [[
---@param key number|string
local function fetch(key)
    return cache[key]
end
]]
expectInput(indexed .. read, 'number | string')
expectInput(indexed .. read .. 'print(cache[2])', 'any')
expectInput(indexed .. read, 'number | string')
expectInput(indexed .. read .. 'print(cache)', 'any')
expectInput(indexed .. 'cache = {}\n' .. read, 'any')
expectInput(indexed .. 'cache[2] = 3', 'any')
expectInput(indexed .. "return cache['abc']", '"abc"')
expectInput(indexed:gsub('%[K%]', '[any]') .. read, 'any')
expectInput(indexed:gsub('load = function', '---@param input boolean\n    load = function') .. read, 'boolean')
expectInput(indexed:gsub('load = function', '---@param input any\n    load = function') .. read, 'any')

expectInput(indexed:gsub('load = function', 'load = false, load = function') .. read, 'any')
expectInput(indexed:gsub('end,', 'end, [key] = false,') .. read, 'any')
expectInput(indexed:gsub('fun%(input: K%)', 'fun(input: V)') .. read, 'any')
expectInput(indexed:gsub('load = function', '---@type fun(input: any): any\n    load = function') .. read, 'any')
expectInput(indexed .. [[
local function fetch()
    ---@type integer
    local key
    return cache[key]
end
]], 'integer')

expectInput(indexed:gsub('local cache', 'local first, cache') .. read, 'any')
expectInput(indexed:gsub('local function build', [[---@overload fun<K>(options: { load: fun(input: K): string }): table<K, string>
---@overload fun<K>(options: { load: fun(input: K): integer }): table<K, integer>
local function build]]) .. read, 'any')
expectInput(indexed .. 'return cache[unknown()]', 'any')
expectInput(indexed .. 'local k = 3\nk = 4\nreturn cache[k]', 'any')
expectInput(indexed .. 'local k = 3\nreturn cache[k]', '3')
expectInput(indexed .. 'return cache.label', '"label"')
expectInput(indexed:gsub('local cache', 'local _ENV') .. 'return _ENV.a, b', 'any')
expectInput(indexed:gsub('load: fun', 'seed: K, load: fun')
    : gsub('load = function', 'seed = true, load = function') .. 'return cache.x', 'any')
expectInput(indexed:gsub('fun%(input: K%)', 'fun(input?: K)') .. read, 'any')
expectInput(indexed:gsub('load: fun', 'seed: boolean, load: fun')
    : gsub('load = function', 'seed = true, load = function') .. 'return cache.x', '"x"')
expectInput(indexed:gsub('%[K%]: V', 'label: number, [K]: V') .. 'return cache.label', 'any')
expectInput(indexed:gsub('fun%(input: K%)', 'fun<K>(input: K)') .. read, 'any')

expectInput(indexed:gsub('{ %[K%]: V }', 'table<K, V>') .. read, 'number | string')
local seeded = indexed:gsub('options {', 'seed K\n---@param options {')
    : gsub('build%(options%)', 'build(seed, options)')
    : gsub('build%({', 'build(true, {')
expectInput(seeded .. read, 'true')
expectInput(seeded, 'true')
expectInput(seeded .. 'return cache.label', 'true')
expectInput(seeded .. read .. 'print(cache[2])', 'true')

do
    local library = 'lookup-factory.lua'
    local declaration = [[
---@generic K
---@param options { load: fun(id: K): integer }
---@return table<K, integer>
function factory(options) end
]]
    local tree = publish([[
local cache = factory({ load = function(input) return 1 end })
return cache[42]
]])
    local parameter
    for node, kind in ipairs(tree.kind) do
        if kind == 'param' then parameter = node end
    end
    ---@async
    local function check(source, expected)
        vm:publish(library, source and parse(source))
        local value, ready = vm:evaluateDeclaration(uri, assert(parameter))
        assert(ready)
        lt.assertEquals(ls.vm.viewValue(value), expected)
    end
    check(declaration, '42')
    check(declaration:gsub('table<K', 'table<any'), 'any')
    check(declaration, '42')
    check(nil, 'any')
    check(declaration, '42')
    local value, ready = vm:getMainReturn(uri)
    assert(ready)
    lt.assertEquals(ls.vm.viewValue(value), 'integer')
end

do
    local combine = [[
---@generic T
---@param first fun(a: T, b: T): T
---@param second fun(a: T, b: T): T
---@param rows T[][]
---@return T
local function combine(first, second, rows) end
---@type integer[][]
local rows
]]
    local first = 'function(input, b) return input end'
    local second = 'function(a, input) return input end'
    local call = combine .. 'return combine(' .. first .. ', ' .. second .. ', rows)'
    expectInput(call, { 'integer', 'integer', 'integer', 'integer' })
    expect(call, 'integer')
    local named = combine .. [[
local function keep(input, b) return input end
local function last(a, input) return input end
return combine(keep, last, rows)
]]
    expectInput(named, { 'integer', 'integer', 'integer', 'integer' })
    expect(named, 'integer')
    local sum = 'function(input, b) return input + b end'
    expectInput(combine .. 'return combine(' .. sum .. ', ' .. sum .. ', rows)',
        { 'integer', 'integer', 'integer', 'integer' })
    expect(combine .. 'return combine(' .. second .. ', ' .. first .. ', {{1, 2}})', '1 | 2')
end

do
    local chain = [[
---@generic T, U, R
---@param f fun(x: T): U
---@param g fun(y: U): R
---@param x T
---@return R
local function chain(f, g, x) end
---@type string
local text
return chain(function(x) return x end, function(input) return input end, text)
]]
    expectInput(chain, 'string')
    expect(chain, 'string')
    local numeric = chain:gsub('string', 'integer'):gsub('return input end', 'return input + 1 end')
    expect(numeric, 'integer')
    expect(numeric:gsub('return x end', 'return x + 1 end'), 'integer')
end

expectInput([[
---@overload fun<T, U>(fn: fun(a: U, b: T): U, values: T[], init: U): U
---@generic T
---@param fn fun(a: T, b: T): T
---@param values T[]
---@return T
local function fold(fn, values) end
---@type integer[]
local numbers
fold(function(input, b) return input end, numbers)
]], 'integer')

expectInput([[
---@overload fun<U>(fn: fun(a: string), key: string, other: U)
---@param fn fun(a: integer)
---@param key integer
local function run(fn, key) end
run(function(input) return input end, 'name')
]], 'string')

do
    local reduce = [[
---@generic T, U
---@param fn fun(a: U, b: T): U
---@param values T[]
---@param init U
---@return U
local function reduce(fn, values, init) end
---@type integer[]
local numbers
]]
    expectInput(reduce .. 'reduce(function(input, b) return input + b end, numbers, 0)', 'integer')
    expect(reduce .. 'return reduce(function(a, b) return a + b end, numbers, 0)', 'integer')
    expect(reduce .. 'return reduce(function(a, b) return a end, numbers, 0)', '0')
    expect(reduce .. 'return reduce(function(a, b) return 0 end, numbers, 0)', '0')
    expect(reduce .. 'return reduce(function(a, b) return a .. b end, numbers, "")', 'string')
    expect(reduce .. 'return reduce(function(a, b) return not a end, numbers, false)', 'boolean')
    local fixed = reduce:gsub('T, U', 'T, U: 0')
    expectInput(fixed .. 'reduce(function(input, b) return input end, numbers, 0)', '0')
    expect(fixed .. 'return reduce(function(a, b) return a + b end, numbers, 0)', '0')
    expect([[
---@generic T
---@param fn fun(a: T, b: T): T
---@param values T[]
---@return T
local function reduce(fn, values) end
return reduce(function(a, b) return a + b end, { 1, 2 })
]], 'integer')
end

expectInput([[
---@alias Ready "ready"
---@type Ready
local event
---@overload fun(event: "ready", cb: fun(x: integer))
---@overload fun(event: string, cb: fun(x: string))
local function on(...) end
on(event, function(input) return input end)
]], 'integer')

do
    local reduce = [[
---@generic T, U
---@param fn fun(a: U, b: T): U
---@param values T[]
---@param init U
---@return U
local function reduce(fn, values, init) end
---@type number[]
local numbers
]]
    expect(reduce .. 'return reduce(function(a, b) return a + b end, numbers, 0)', 'number')
    expect(reduce:gsub('number%[%]', 'float[]') .. 'return reduce(function(a, b) return a + b end, numbers, 0)', 'number')
    expect(reduce:gsub('number%[%]', 'integer[]') .. 'return reduce(function(a, b) return b end, numbers, 0)', 'integer')
end

do
    local aliases = [[
---@alias Handler fun(text: string): integer
---@alias Counter fun(count: integer)
---@generic T
---@param name `T`
---@param fn T
local function on(name, fn) end
]]
    expectInput(aliases .. [[
on('Handler', function(input) return #input end)
on('Counter', function(input) print(input) end)
]], { 'string', 'string', 'integer', 'integer' })
    expectInput(aliases .. [[
---@type fun<T>(fn: T, name: `T`)
local register
register(function(input) return input end, 'Handler')
]], 'string')
    expectInput(aliases .. [[
---@type string
local name
on(name, function(input) return input end)
]], 'any')
    expectInput(aliases .. [[
---@type 'Handler' | 'Counter'
local name
on(name, function(input) return input end)
]], 'any')
    expectInput(aliases .. [[
---@generic T
---@param name `T`
---@param other T
---@param fn T
local function register(name, other, fn) end
---@type string
local dynamic
---@type Counter
local other
register(dynamic, other, function(input) return input end)
]], 'any')
    expectInput(aliases .. [[
local function handler(input) return #input end
on('Handler', handler)
]], 'string')
    expectInput(aliases .. [[
on('Handler',
    ---@param input boolean
    function(input) return input end
)
]], 'boolean')
end
