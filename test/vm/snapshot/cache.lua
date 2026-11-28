local snapshot = require 'parser.snapshot'
local newVM = require 'vm.snapshot'.new
local returnRead = require 'test.vm.snapshot.return-read'

local vm = newVM()
local first = snapshot.parse('local x = 1; return x')
local second = snapshot.parse('local x = 2; return x')
local firstRead, secondRead = returnRead(first), returnRead(second)
vm:publish('a.lua', first)
vm:publish('b.lua', second)
assert(vm:evaluate('a.lua', firstRead) == 1)
assert(vm:evaluate('b.lua', secondRead) == 2)

local firstGraph, secondGraph = vm.graphs['a.lua'], vm.graphs['b.lua']
local firstValues, secondValues = vm.values['a.lua'], vm.values['b.lua']
assert(vm:getGraph('a.lua') == firstGraph)
assert(firstValues[firstRead] == 1 and secondValues[secondRead] == 2)
vm:publish('b.lua', second)
assert(vm.graphs['b.lua'] == secondGraph and vm.values['b.lua'] == secondValues)

local originalLocations = vm:getDeclarations('x')
assert(originalLocations['a.lua'][1] == first.first[first.first[first.root]])
assert(originalLocations['b.lua'][1] == second.first[second.first[second.root]])

local updated = snapshot.parse('local y = 3; return y')
vm:publish('b.lua', updated)
assert(vm.files['a.lua'] == first)
assert(vm:getDeclarations('x')['a.lua'] and not vm:getDeclarations('x')['b.lua'])
assert(vm:getDeclarations('y')['b.lua'][1] == updated.first[updated.first[updated.root]])
assert(next(vm.graphs) == nil and next(vm.values) == nil)
assert(vm:evaluate('a.lua', firstRead) == 1)
assert(vm:evaluate('b.lua', returnRead(updated)) == 3)
assert(vm.graphs['a.lua'] ~= firstGraph and vm.graphs['b.lua'] ~= secondGraph)
assert(vm.values['a.lua'] ~= firstValues and vm.values['b.lua'] ~= secondValues)

local expectedFailure = {}
local ok, failure = pcall(function ()
    vm:withEvaluation(function (context)
        vm:publish('b.lua', nil)
        assert(vm.files['b.lua'] == updated)
        vm:withEvaluation(function (nested)
            assert(nested == context)
            assert(vm:getDeclarations('y')['b.lua'])
            assert(vm:evaluate('b.lua', returnRead(updated)) == 3)
        end)
        error(expectedFailure)
    end)
end)
    assert(not ok and failure == expectedFailure)
assert(vm.files['b.lua'] == nil)
assert(vm:getDeclarations('y') == nil)
assert(next(vm.graphs) == nil and next(vm.values) == nil)

local graph = vm:getGraph('a.lua').initializers
local initializer = graph[firstRead]
graph[firstRead] = firstRead
local incomplete, complete = vm:evaluate('a.lua', firstRead)
assert(incomplete == nil and complete == false)
assert(vm.values['a.lua'] == nil)
graph[firstRead] = initializer
assert(vm:evaluate('a.lua', firstRead) == 1)

---@async
local cancelled = coroutine.create(function ()
    vm:withEvaluation(coroutine.yield)
end)
assert(coroutine.resume(cancelled))
vm:publish('a.lua', nil)
assert(vm:getDeclarations('x')['a.lua'])
assert(coroutine.close(cancelled))
assert(vm.files['a.lua'] == nil and vm:getDeclarations('x') == nil)
