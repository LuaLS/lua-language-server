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
