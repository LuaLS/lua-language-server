local parser = require 'parser'
local valueCache = require 'vm.value-cache'
local vm = ls.vm.create()
local uri = 'registry.lua'

local source = [[
---@class Registry
local Registry = {}
function Registry:init()
    self.values = {}
end
---@param key string
---@param value string
function Registry:put(key, value)
    self.values[key] = value
end
---@param key string
function Registry:get(key)
    return self.values[key]
end
---@type Registry
local registry
local result = { item = registry:get('key') }
return result
]]

local version = 0
---@async
---@param text string
local function publish(text)
    version = version + 1
    vm:setParseState(uri, version, 1)
    assert(vm:parseSnapshot({
        awaitRequest = function () return parser.parse(text) end,
    }, uri, { text = text, version = version, configRevision = 1 }))
end
publish(source)

---@async
---@param expected string
local function check(expected)
    local result, complete = vm:getModuleReturn(uri)
    assert(complete)
    local field, known = ls.vm.evaluateTypeField(vm, result, 'item', 'consumer.lua')
    assert(known)
    lt.assertEquals(ls.vm.viewValue(field), expected)
end

---@async
local function inspect()
    local guard <close> = valueCache.beginDiagnostic(vm)
    check('any')
    do
        local nested <close> = valueCache.beginDiagnostic(vm)
        check('any')
    end
    check('any')
end

check('(string?)~')
inspect()
check('(string?)~')
assert(vm:releaseValues())
inspect()
check('(string?)~')
vm:resetValues()
assert(not vm.diagnosticCache and not next(vm.observedModules))
inspect()
assert(vm.observedModules[uri] == true and not vm.values[uri])
assert(vm:releaseValues() and vm.observedModules[uri] == true)
check('(string?)~')

---@async
local suspended = coroutine.create(function ()
    local guard <close> = valueCache.beginDiagnostic(vm)
    check('any')
    coroutine.yield()
    check('any')
end)
assert(coroutine.resume(suspended))
check('(string?)~')
publish((source:gsub('value string', 'value integer')))
check('(integer?)~')
assert(coroutine.resume(suspended))
check('(integer?)~')

---@async
local cancelled = coroutine.create(function ()
    local guard <close> = valueCache.beginDiagnostic(vm)
    coroutine.yield()
end)
assert(coroutine.resume(cancelled))
assert(coroutine.close(cancelled))
lt.assertEquals(vm.diagnosticThreads, nil)
vm:publish(uri, nil)
lt.assertEquals(select(2, vm:getModuleReturn(uri)), false)
publish(source)
inspect()
check('(string?)~')

do
    local store = ls.vm.create()
    store:publish('base', parser.parse('Options = {}'))
    store:publish('init', parser.parse([[
---@class Installer
local Installer = {}
---@generic K, V
---@param key K
---@param value V
---@writes target[K]: V
function Installer:save(target, key, value) end
local obj = ...
obj:save(_ENV, 'Options', {})
]]))
    local reader = parser.parse('return Options')
    store:publish('use', reader)
    local node = require 'test.vm.return-read'(reader)
    ---@async
    local function verify(guesses)
        local writes = assert(store:getSharedEnvironmentWrites('use', node, 'Options'))
        assert(writes.base)
        lt.assertEquals(writes.init ~= nil, guesses)
    end
    ---@async
    local function diagnose()
        local guard <close> = valueCache.beginDiagnostic(store)
        verify(false)
    end
    diagnose()
    verify(true)
    diagnose()
    store:resetValues()
    verify(true)
    diagnose()
end

do
    local store = ls.vm.create()
    local ast = parser.parse('local t = { n = 1 }\nreturn t.n')
    store:publish(uri, ast)
    local read = require 'test.vm.return-read'(ast)
    local previous = store.latestGlobalWrites
    local resumed = false
    ---@async
    local function resume()
        resumed = true
        assert(previous ~= store.latestGlobalWrites)
        local value, complete = store:evaluate(uri, read)
        assert(complete and value == 1 and store.values[uri]?[read] == 1)
    end
    store.resources = { data = { waiters = { [resume] = true } } }
    store:publish('other.lua', parser.parse('return 2'))
    assert(resumed and not store.values[uri])
end

do
    ---@async
    local nested = coroutine.create(function ()
        local guard <close> = valueCache.beginDiagnostic(vm)
        vm:withEvaluation(function (context) ---@async
            local cache = context.cache
            assert(cache ~= vm and cache == context.diagnostic)
            coroutine.yield()
            vm:withEvaluation(function (child)
                assert(child.cache == cache and valueCache.current(vm) == cache)
            end)
            check('any')
        end)
    end)
    assert(coroutine.resume(nested))
    assert(coroutine.status(nested) == 'suspended' and not vm:releaseValues())
    vm:withEvaluation(function (context) ---@async
        assert(context.cache == vm and valueCache.current(vm) == vm)
        assert(not context.diagnostic)
        check('(string?)~')
    end)
    assert(coroutine.resume(nested))
    assert(coroutine.status(nested) == 'dead' and vm:releaseValues())
end

do
    local store = ls.vm.create()
    local prefix = [[
local obj = false
local a = obj?.n
local b = 2
]]
    ---@async
    ---@param revision integer
    ---@param tail string
    ---@return LuaParser.Ast
    local function edit(revision, tail)
        local text = prefix .. tail
        local ast = parser.parse(text, { nonstandardSymbols = { '?.' }, optionalChainFalsy = true })
        assert(not ast.errors[1])
        store:setParseState(uri, revision, 1, #prefix)
        assert(store:parseSnapshot({
            awaitRequest = function () return ast end,
        }, uri, { text = text, version = revision, configRevision = 1 }))
        return ast
    end
    local first = edit(1, 'local item = a')
    local step = assert(require 'parser.guide'.eachKind(first, 'safe-field')())
    local read = #first.kind - 1
    ---@async
    ---@param diagnosis boolean
    ---@param expected string
    ---@return table<integer, VM.Value?>
    ---@return VM.OptionalStep
    local function readBoth(diagnosis, expected)
        local guard <close> = diagnosis and valueCache.beginDiagnostic(store)
        local cache = valueCache.current(store)
        local value, complete = store:evaluate(uri, read)
        assert(complete)
        lt.assertEquals(ls.vm.viewValue(value), expected)
        local values = assert(cache.values[uri])
        assert(values[read] ~= nil and values[step] ~= nil)
        return values, assert(cache.optionalSteps?[uri]?[step])
    end
    local editor, left = readBoth(false, 'false')
    local diagnostic, right = readBoth(true, 'false')
    assert(editor ~= diagnostic and left ~= right)
    local generation = store.valueGeneration
    edit(2, 'local item = b')
    assert(store.valueGeneration == generation)
    assert(editor[read] == nil and diagnostic[read] == nil)
    local current, nextLeft = readBoth(false, '2')
    local checked, nextRight = readBoth(true, '2')
    assert(current == editor and checked == diagnostic and nextLeft == left and nextRight == right)
    assert(store:releaseValues())
    assert(not store.values[uri] and not store.optionalSteps)
    assert(not store.diagnosticCache?.values[uri] and not store.diagnosticCache?.optionalSteps)
end
