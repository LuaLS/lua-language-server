local parser = require 'parser'

local types = [[
---@class Animal
---@field name string
---@class Dog: Animal
---@field bark fun()
---@class Cat: Animal
---@field meow fun()
---@class Box
---@field pet Animal
---@field (narrow) resident Animal
---@field (narrow) guest? Animal
---@field (narrow) data any
---@field (get) view Animal
---@field (set) view Animal
---@field (narrow, get) convert Animal
---@field (set) convert string
]]

local function publish(vm, uri, source)
    if not source then return vm:publish(uri, nil) end
    local ast = parser.parse(source)
    lt.assertEquals(#ast.errors, 0, source)
    vm:publish(uri, ast)
    return ast
end

---@async
local function check(vm, uri, ast, expected)
    local values = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' then
            local child = ast.first[node]
            while child do
                local value, complete = vm:evaluate(uri, child)
                lt.assertEquals(complete, true, uri)
                local union = ls.vm.asUnion(value) or { value, n = 1 }
                local names = {}
                for i = 1, union.n do names[i] = ls.vm.viewValue(union[i]) end
                table.sort(names)
                values[#values+1] = table.concat(names, ' | ')
                child = ast.next[child]
            end
        end
    end
    lt.assertEquals(values, expected, uri)
end

do
    local vm = ls.vm.create()
    publish(vm, 'effects', [[
---@generic K, V
---@param key K
---@param value V
---@writes t[K]: V
function store(t, key, value) end
]])
    local ast = publish(vm, 'guard-loop', [[
---@class Screen
---@field tab Tab~ | false | nil
---@class Tab
local Factory = {}
function Factory.make(owner, key, parent) end
---@param screen Screen
local function build(screen, key)
    if not screen.tab then return end
    for i = 1, 3 do
        local before = screen.tab
        Factory.make(PLAYER, key, screen.tab)
        if i == 2 then return before, screen.tab end
    end
end
---@param screen Screen
local function present(screen, key)
    if screen.tab == nil then return end
    Factory.make(PLAYER, key, screen.tab)
    return screen.tab
end
---@param screen Screen
local function changed(screen, key)
    if not screen.tab then return end
    store(screen, key, false)
    return screen.tab
end
---@param screen Screen
local function joined(screen, key, flag)
    if not screen.tab then return end
    if flag then screen.tab = false end
    Factory.make(PLAYER, key, screen.tab)
    return screen.tab
end
]])
    check(vm, 'guard-loop', ast, { 'Tab~', 'Tab~', 'Tab~ | false', 'Tab~ | false | nil', 'Tab~ | false' })
end

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'local', types .. [[
---@param a Box
---@param b Box
---@param dog Dog
---@param cat Cat
---@param mutate fun()
local function test(a, b, dog, cat, mutate)
    a.pet = dog
    local first = a.pet
    a.pet = cat
    local second = a.pet
    local other = b.pet
    a.view = cat
    local view = a.view
    a.convert = 'id'
    local read = a.convert
    mutate()
    return first, second, other, view, read, a.pet
end
]])
    check(vm, 'local', ast, { 'Dog', 'Cat', 'Animal', 'Animal', 'Animal', 'Animal' })
end

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'bound', types .. [[
---@type Box
local a
---@type Box
local b
---@param dog Dog
local function set(dog)
    a.resident = dog
    a.pet = dog
end
local function get()
    return a.resident, b.resident, a.pet
end
]])
    check(vm, 'bound', ast, { 'Dog', 'Animal', 'Animal' })
end

do
    local vm = ls.vm.create()
    publish(vm, 'types', types .. [[
---@type Box
A = make()
---@type Box
B = make()
]])
    local ast = publish(vm, 'read', 'return A.resident, B.resident, A.pet')
    ---@async
    local function expect(first)
        check(vm, 'read', ast, { first, 'Animal', 'Animal' })
    end
    local function writer(typ)
        return '---@param value ' .. typ .. '\nlocal function set(value) A.resident = value; A.pet = value end'
    end
    expect('Animal')
    publish(vm, 'dog', writer('Dog'))
    expect('Dog')
    publish(vm, 'cat', writer('Cat'))
    expect('Cat | Dog')
    publish(vm, 'cat', writer('string'))
    expect('Animal')
    publish(vm, 'cat', 'A.resident = unknown()')
    expect('Animal')
    publish(vm, 'cat', nil)
    expect('Dog')
    publish(vm, 'shadow', 'local A = {}; A.resident = 5')
    expect('Dog')
    publish(vm, 'shadow', 'local _ENV = { A = {} }; A.resident = 5')
    expect('Dog')
    publish(vm, 'dog', writer('Cat'))
    expect('Cat')
    publish(vm, 'dog', nil)
    expect('Animal')
    publish(vm, 'many', writer('Cat'):rep(65, '\n'))
    expect('Animal')
end

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'flow', types .. [[
---@param a Box
---@param b Box
---@param cat Cat
---@param dog Dog
---@param condition boolean
local function test(a, b, cat, dog, condition)
    a.pet = dog
    local x = 1
    a.resident = cat
    local first = a.pet
    b.pet = cat
    local second = a.pet
    a.pet = dog
    if condition then a.pet = cat end
    local third = a.pet
    a.pet = cat
    a = b
    return first, second, third, a.pet
end
]])
    check(vm, 'flow', ast, { 'Dog', 'Animal', 'Animal', 'Animal' })
end

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'rebind', types .. [[
---@type Box
local a
---@type Box
local b
---@param cat Cat
local function set(cat) a.resident = cat end
a = b
local function get() return a.resident end
]])
    check(vm, 'rebind', ast, { 'Animal' })
end

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'optional', types .. [[
---@type Box
local box
---@param cat Cat
local function set(cat)
    box.guest = cat
    local known = box.guest
    box.data = cat
    return known, box.data
end
local function get()
    return box.guest, box.data
end
]])
    check(vm, 'optional', ast, { 'Cat', 'any', 'Cat | nil', 'any' })
end

do
    local vm = ls.vm.create()
    publish(vm, 'defs', types .. [[
---@type Box
A = make()
]])
    publish(vm, 'set', [[
---@param cat Cat
local function set(cat) A.resident = cat end
]])
    local ast = publish(vm, 'get', 'return A.resident')
    check(vm, 'get', ast, { 'Cat' })
    publish(vm, 'reset', 'A = {}')
    local read = assert(ast.first[ast.first[ast.root]])
    local _, resolved = vm:evaluate('get', read)
    lt.assertEquals(resolved, false)
    publish(vm, 'reset', nil)
    check(vm, 'get', ast, { 'Cat' })
end

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'fallback', types .. [[
---@param a Box
---@param b Box
---@param dog Dog
---@param cat Cat
---@param flag boolean
local function fill(a, b, dog, cat, flag)
    if not a.guest then a.guest = dog end
    local first = a.guest
    local other = b.guest
    if flag then b.guest = dog else b.guest = cat end
    return first, other, b.guest
end
]])
    check(vm, 'fallback', ast, { 'Animal', 'Animal | nil', 'Animal' })
end

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'call', types .. [[
---@param a Box
---@param dog Dog
---@param update fun()
local function fill(a, dog, update)
    a.guest = dog
    local first = a.guest
    update()
    return first, a.guest
end
]])
    check(vm, 'call', ast, { 'Dog', 'Animal' })
end

do
    local vm = ls.vm.create()
    local init = types .. [[
---@class Kennel
local Kennel = {}
---@param dog Dog
function Kennel:prepare(dog)
    self.pet = nil
    local before = self.pet
    self['pet'] = dog
    return before, self.pet
end
function Kennel:read()
    return self.pet
end
]]
    local ast = publish(vm, 'init', init)
    local read = publish(vm, 'read', [[
---@param kennel Kennel
local function read(kennel)
    return kennel.pet
end
]])
    check(vm, 'init', ast, { 'nil', 'Dog', 'Dog' })
    check(vm, 'read', read, { 'Dog' })
    local early = init:gsub('local before', 'if stop then return end local before')
    local changed = publish(vm, 'init', early)
    check(vm, 'read', read, { 'Dog' })
    check(vm, 'init', changed, { 'nil', 'Dog', 'Dog' })
    publish(vm, 'init', init)
    check(vm, 'read', read, { 'Dog' })
end

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'declared', types .. [[
---@class Shelter
---@field pet? Animal
local Shelter = {}
---@class Home: Shelter
local Home = {}
---@param dog Dog
function Home:prepare(dog)
    self.pet = nil
    self.pet = dog
end
function Home:read()
    return self.pet
end
---@param other Home
local function read(other)
    return other.pet
end
]])
    check(vm, 'declared', ast, { 'Animal | nil', 'Animal | nil' })
end

do
    local vm = ls.vm.create()
    local source = types .. [[
---@class Shelter
local Shelter = {}
---@param dog Dog
function Shelter:load(dog)
    self.pet = dog
end
---@param dog Dog
function Shelter:replace(dog)
    local before = self.pet
    self['pet'] = nil
    local empty = self.pet
    self.pet = dog
    return before, empty, self.pet
end
function Shelter:clear()
    self.pet = nil
    return self.pet
end
function Shelter:read()
    return self.pet
end
]]
    local ast = publish(vm, 'shelter', source)
    local read = publish(vm, 'view', [[
---@param shelter Shelter
local function read(shelter)
    return shelter.pet
end
]])
    check(vm, 'view', read, { 'Dog' })
    check(vm, 'shelter', ast, { 'Dog', 'nil', 'Dog', 'nil', 'Dog' })
    local clear = publish(vm, 'clear', [[
---@param shelter Shelter
---@param other Shelter
local function clear(shelter, other)
    local before = shelter.pet
    shelter.pet = nil
    local empty = shelter.pet
    shelter.pet = other.pet
    return before, empty, other.pet, shelter.pet
end
---@param shelter Shelter
local function reset(shelter, flag)
    if flag then shelter.pet = nil end
    return shelter.pet
end
---@param shelter Shelter
---@param dog Dog
local function reload(shelter, dog, flag)
    shelter.pet = nil
    if flag then shelter.pet = dog end
    local partial = shelter.pet
    if flag then shelter.pet = dog else shelter.pet = dog end
    return partial, shelter.pet
end
]])
    check(vm, 'clear', clear, { 'Dog', 'nil', 'Dog', 'Dog', 'Dog | nil', 'Dog | nil', 'Dog' })
    local optional = source:gsub('class Shelter', 'class Shelter\n---@field pet? Animal')
    publish(vm, 'shelter', optional)
    check(vm, 'view', read, { 'Animal | nil' })
    publish(vm, 'shelter', source)
    check(vm, 'view', read, { 'Dog' })
end

do
    local vm = ls.vm.create()
    local source = types .. [[
---@class Shelter
local Shelter = {}
---@param dog Dog
local function find(dog, empty)
    if empty then return nil end
    return dog
end
---@param dog Dog
function Shelter:prepare(dog, empty)
    local result = find(dog, empty)
    self.pet = result
    local current = self.pet
    self.pet = dog
    local ready = self.pet
    if empty then self['pet'] = result end
    return result, current, ready, self.pet
end
function Shelter:read()
    return self.pet
end
]]
    local ast = publish(vm, 'nullable', source)
    local view = publish(vm, 'outside', [[
---@param shelter Shelter
local function read(shelter)
    return shelter.pet
end
]])
    check(vm, 'outside', view, { 'Dog | nil~' })
    check(vm, 'nullable', ast, { 'nil', 'Dog', 'Dog | nil', 'Dog | nil', 'Dog', 'Dog | nil', 'Dog | nil~' })
    publish(vm, 'nullable', source:gsub('class Shelter', 'class Shelter\n---@field pet? Dog'))
    check(vm, 'outside', view, { 'Dog | nil' })
    publish(vm, 'nullable', source)
    check(vm, 'outside', view, { 'Dog | nil~' })
end

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'slots', types .. [[
---@alias MaybeDog Dog?
---@class Shelter
local Shelter = {}
---@param pair fun(): (Dog, Dog?)
---@param maybe MaybeDog
---@param empty fun(): nil
function Shelter:prepare(pair, maybe, empty)
    self.first, self.second = pair()
    self['pet'] = maybe
    self.empty = empty()
    return self.first, self.second, self.empty
end
function Shelter:read()
    return self.first, self.second, self.pet, self.empty
end
]])
    check(vm, 'slots', ast, { 'Dog', 'Dog | nil', 'nil', 'Dog', 'Dog | nil~', 'Dog | nil~', 'nil' })
end

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'field-boundaries', types .. [[
---@class Shelter
local Shelter = {}
---@param dog Dog?
---@param flag false?
function Shelter:load(dog, flag)
    local before = self.pet
    self['pet'] = dog
    self.flag = flag
    Shelter.shared = dog
    local other = {}
    other.pet = dog
    return before, self['pet'], self.pet, self.flag, other.pet, Shelter.shared
end
function Shelter:read()
    return self.pet, self.flag
end
---@param shelter Shelter
local function read(shelter)
    return shelter.shared
end
]])
    check(vm, 'field-boundaries', ast, {
        'nil', 'Dog | nil', 'Dog | nil', 'false | nil', 'Dog | nil', 'Dog | nil',
        'Dog | nil~', 'false | nil~', 'Dog | nil',
    })
end

do
    local vm = ls.vm.create()
    local factory = [[
---@generic T
---@declareclass name
---@param name `T`
---@return T
local function Class(name) end
---@class Settings
local Settings = Class('Settings')
]]
    local source = factory .. [[
Settings.enabled = false
---@param option true?
function Settings:set(option)
    self.enabled = option
    local chosen = self.enabled
    self['enabled'] = nil
    local reset = self.enabled
    self.enabled = true
    return chosen, reset, self.enabled
end
]]
    local ast = publish(vm, 'prototype', source)
    check(vm, 'prototype', ast, { 'false | true', 'false', 'true' })
    local implicit = publish(vm, 'prototype', source:gsub('%-%-%-@class Settings\n', ''))
    check(vm, 'prototype', implicit, { 'false | true', 'false', 'true' })
    publish(vm, 'prototype', source)
    local reader = publish(vm, 'reader', [[
---@param settings Settings
---@param other Settings
---@param pair fun(): (integer, 42?)
local function read(settings, other, pair, flag)
    settings.enabled = nil
    local first = settings.enabled
    if flag then settings.enabled = true end
    local mixed = settings.enabled
    local ignored
    ignored, settings.enabled = pair()
    return first, mixed, other.enabled, settings.enabled
end
]])
    check(vm, 'reader', reader, { 'false', 'false | true', 'false | true', '42 | false' })
    local cleared = publish(vm, 'reader', [[
---@param settings Settings
local function reset(settings)
    settings.enabled = nil
    return settings.enabled
end
]])
    check(vm, 'reader', cleared, { 'false' })
    publish(vm, 'prototype', source:gsub('Settings.enabled = false', ''))
    check(vm, 'reader', cleared, { 'nil' })
    publish(vm, 'prototype', source)
    check(vm, 'reader', cleared, { 'false' })
    for _, replacement in ipairs {
        'if flag then Settings.enabled = false end',
        'Settings.enabled = false\nSettings.enabled = nil',
        '---@type false?\nlocal flag\nSettings.enabled = flag',
    } do
        publish(vm, 'prototype', source:gsub('Settings.enabled = false', replacement))
        check(vm, 'reader', cleared, { 'nil' })
    end
    publish(vm, 'prototype', source:gsub('class Settings', 'class Settings\n---@field enabled? boolean'))
    check(vm, 'reader', cleared, { 'boolean | nil' })
    publish(vm, 'prototype', source:gsub("Class%('Settings'%)", '{}'))
    check(vm, 'reader', cleared, { 'nil' })
end

do
    local vm = ls.vm.create()
    local reader = publish(vm, 'reader', [[
---@class Queue
---@class Worker
---@field queue? Queue
local Worker = factory()
Worker.depth = 0
function Worker:drain()
    if self.depth ~= 0 then return end
    local pending = self.queue
    if not pending then return end
    self.depth = self.depth + 1
    return self, pending
end
]])
    check(vm, 'reader', reader, { 'Worker', 'Queue' })
end

do
    local vm = ls.vm.create()
    local function define(value)
        publish(vm, 'worker', [[
---@class Worker
---@field kind 'worker'
local Worker = factory()
Worker.live = ]] .. value)
    end
    define('unknown()')
    local reader = publish(vm, 'reader', [[
---@class Dormant
---@field live false
---@class Running
---@field live true
---@field kind 'running'
---@type Worker | Dormant | Running
local item
if item.live then
    if item.kind == 'worker' then return item end
    return item
end
return item
]])
    check(vm, 'reader', reader, { 'Worker', 'Running', 'Dormant | Worker' })
    define('true')
    check(vm, 'reader', reader, { 'Worker', 'Running', 'Dormant' })
    define('false')
    check(vm, 'reader', reader, { 'never', 'Running', 'Dormant | Worker' })
end
