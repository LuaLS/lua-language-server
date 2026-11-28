local snapshot = require 'parser.snapshot'
local guide = require 'parser.guide'
local newVM = require 'vm.snapshot'.new
local returnRead = require 'test.vm.snapshot.return-read'

local vm = newVM()
local threadWorker = ls.async.create('snapshot-test', 1, 'parser.snapshot-worker')
vm:setParseState('a.lua', 1, 1)
local workerCode = ([[
local x = 1;
return x]]):gsub('\n', '\r\n')
assert(vm:parseSnapshot(threadWorker, 'a.lua', { text = workerCode, version = 1, configRevision = 1 }))
local received = vm.files['a.lua']
assert(vm:getCurrentSnapshot('a.lua') == received)
local declaration = vm:getDeclarations('x')['a.lua'][1]
local read = returnRead(received)
assert(received.kind[declaration] == 'name' and received.kind[read] == 'read')
local declarationStart, declarationFinish = guide.getRange(received, declaration)
local readStart, readFinish = guide.getRange(received, read)
assert(declarationStart == 6 and declarationFinish == 7)
assert(readStart == 21 and readFinish == 22)
assert(vm:evaluate('a.lua', read) == 1)
vm:setParseState('a.lua', 1, 2)
assert(vm:parseSnapshot(threadWorker, 'a.lua', {
    text = 'global item = 1', version = 1, configRevision = 2, options = { version = 'Lua 5.5' },
}))
local configured = vm:getCurrentSnapshot('a.lua')
assert(configured and configured.kind[configured.first[configured.root]] == 'global' and #configured.errors == 0)
assert(snapshot.parse('global item = 1').errors[1].code == 'unsupported-version-symbol')

---@async
local function awaitControlledRequest()
    return coroutine.yield()
end

local controlledWorker = { awaitRequest = awaitControlledRequest }
local function startParse(version, configRevision)
    vm:setParseState('a.lua', version, configRevision)
    local request = coroutine.create(function ()
        return vm:parseSnapshot(controlledWorker, 'a.lua', { text = '', version = version, configRevision = configRevision })
    end)
    assert(coroutine.resume(request))
    return request
end

local first = snapshot.parse('local x = 1; return x')
local updated = snapshot.parse('local y = 3; return y')
local older = startParse(2, 1)
assert(vm:getCurrentSnapshot('a.lua') == nil)
local newer = startParse(3, 1)
local resumed, accepted = coroutine.resume(newer, updated)
assert(resumed and accepted)
assert(vm:getCurrentSnapshot('a.lua') == updated)
assert(vm:evaluate('a.lua', returnRead(updated)) == 3)
local graphs, values = vm.graphs, vm.values
resumed, accepted = coroutine.resume(older, first)
assert(resumed and not accepted)
assert(vm.files['a.lua'] == updated and vm:getDeclarations('x') == nil)
assert(vm.graphs == graphs and vm.values == values)

local queued = startParse(4, 1)
vm:withEvaluation(function ()
    local finished, waiting = coroutine.resume(queued, first)
    assert(finished and waiting and vm.files['a.lua'] == updated)
    vm:setParseState('a.lua', 4, 2)
end)
assert(vm.files['a.lua'] == updated and vm.graphs == graphs and vm.values == values)
assert(not vm:parseSnapshot(controlledWorker, 'a.lua', { text = '', version = 4, configRevision = 1 }))
newer = startParse(4, 2)
vm:publish('a.lua', nil)
resumed, accepted = coroutine.resume(newer, first)
assert(resumed and not accepted and vm.files['a.lua'] == nil)
