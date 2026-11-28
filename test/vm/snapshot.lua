local snapshot = require 'parser.snapshot'
local guide = require 'parser.guide'
local newVM = require 'vm.snapshot'.new

local function returnRead(ast)
    local statement = ast.first[ast.root]
    while ast.kind[statement] ~= 'return' do
        statement = assert(ast.next[statement])
    end
    return ast.first[statement]
end

local function evaluateReturn(text)
    local ast = snapshot.parse(text)
    local vm = newVM()
    vm:publish('test.lua', ast)
    return vm:evaluate('test.lua', returnRead(ast))
end

local function expectReturn(code, expected)
    local value, complete = evaluateReturn(code)
    assert(complete and value == expected, code)
end

expectReturn([[return true]], true)
expectReturn([[return nil]], nil)
expectReturn([[return 0xA23p-4]], 162.1875)
expectReturn([[local label = 'a\x62'; return label]], 'ab')
expectReturn([[local x = 1; local x; return x]], nil)
expectReturn([[local x = 1; local x, y = 2, x; return y]], 1)
expectReturn([[local x, y = 1; return y]], nil)
expectReturn([[local x, y = (f()); return y]], nil)
do
    local code = [[local x, y = f(); return y]]
    local ast = snapshot.parse(code)
    local vm = newVM()
    vm:publish('test.lua', ast)
    local value, complete = vm:evaluate('test.lua', returnRead(ast))
    assert(value == nil and not complete)
    local declaration = vm:getVisibleLocals('test.lua', #code).y
    assert(declaration and vm:getDeclarations('y')['test.lua'][1] == declaration)
end
expectReturn([[local x = 1; local y = ((x)); return (y)]], 1)
expectReturn([[local x = 2; return -x^2 + 3 * x]], 2)
expectReturn([[return 2^3^2]], 512)
expectReturn([[return 10 - 3 - 2]], 5)
expectReturn([[return 1 << 2 + 1]], 8)
expectReturn([[return false and require 'missing']], false)
expectReturn([[return 'ok' or require 'missing']], 'ok')
expectReturn([=[
local key = 'size'
local t = { 2, [key] = 4, extra = { 8 }, 16 }
return t.size + t.extra[1] + t[2]]=], 28)
expectReturn([[local t = {}; local alias = t; return alias == t]], true)
expectReturn([[local t = {}; return t == {}]], false)
expectReturn([[return ({ 1 }).missing]], nil)
expectReturn([[local x, y = 1, 2; x, y = y, x; return x * 10 + y]], 21)
expectReturn([[local x = 1; local before = x; do x = 2 end; return before * 10 + x]], 12)
expectReturn([[local x, y = 1, 2; x, y = 3; return y]], nil)
expectReturn([[local <const> x, y = 1, 2; return y]], 2)
do
    local value, complete = evaluateReturn([[return { [nil] = 1 }]])
    assert(value == nil and not complete)
end
do
    local ast = snapshot.parse([[local value = 2; return 1, value]])
    local vm = newVM()
    vm:publish('test.lua', ast)
    assert(vm:evaluate('test.lua', ast.next[returnRead(ast)]) == 2)
end
do
    local ast = snapshot.parse([[local value = 2; emit(value)]])
    local vm = newVM()
    vm:publish('test.lua', ast)
    local declaration = ast.first[ast.root]
    local argument = ast.next[ast.first[ast.next[declaration]]]
    assert(vm:getGraph('test.lua').definitions[argument] == ast.first[declaration])
end
local invalidValue, invalidComplete = evaluateReturn([[return 1 // 0]])
assert(invalidValue == nil and not invalidComplete)
expectReturn([[
local enabled = false
return enabled]], false)

assert(evaluateReturn('local x = 1; return x') == 1)
assert(evaluateReturn('local x = 1; local x = 2; return x') == 2)
assert(evaluateReturn('local x = 1; return y') == nil)
assert(evaluateReturn('local x = 1; local x = x; return x') == 1)
assert(evaluateReturn('local x = x; return x') == nil)
assert(evaluateReturn('local x = 1; local saved = x; local x = 2; return saved') == 1)
assert(evaluateReturn('local x = 1; do local x = 2 end; return x') == 1)

local scoped = snapshot.parse('local x = 1; do local y = x; local x = 2; return y end; return y')
local scopedVM = newVM()
scopedVM:publish('scope.lua', scoped)
local block = scoped.next[scoped.first[scoped.root]]
local innerReturn = scoped.next[scoped.next[scoped.first[block]]]
assert(scopedVM:evaluate('scope.lua', scoped.first[innerReturn]) == 1)
assert(scopedVM:evaluate('scope.lua', returnRead(scoped)) == nil)

local declarations = snapshot.parse([=[
--[[---@class Ignored]]
---@class Project.Model
local model = 1]=])
assert(#declarations.errors == 0)
scopedVM:publish('model.lua', declarations)
local model = scopedVM:getClassDeclarations('Project.Model')['model.lua'][1]
assert(declarations.kind[model] == 'class' and declarations.data[model] == 'Project.Model')
local modelStart, modelFinish = guide.getRange(declarations, model)
assert(modelFinish - modelStart == #'Project.Model')
assert(scopedVM:getClassDeclarations('Ignored') == nil)
assert(scopedVM:getDeclarations('model')['model.lua'])

local modules = newVM(function (uri, name)
    assert(uri == 'entry.lua')
    return name == 'runner' and 'model.lua' or nil
end)
local entry = snapshot.parse([[local value = require('runner'); return value]])
local entryRead = returnRead(entry)
assert(#entry.errors == 0)
modules:publish('entry.lua', entry)
local unseen, ready = modules:evaluate('entry.lua', entryRead)
assert(unseen == nil and not ready and modules.values['entry.lua'] == nil)
modules:publish('model.lua', snapshot.parse('return 21'))
assert(modules:evaluate('entry.lua', entryRead) == 21)
modules:publish('model.lua', snapshot.parse('return 22'))
assert(modules:evaluate('entry.lua', entryRead) == 22)
modules:publish('model.lua', snapshot.parse([[return 'loaded']]))
assert(modules:evaluate('entry.lua', entryRead) == 'loaded')
local computedModule = snapshot.parse([[local name = 'run'; return require(name .. 'ner')]])
modules:publish('entry.lua', computedModule)
assert(modules:evaluate('entry.lua', returnRead(computedModule)) == 'loaded')
local missingArgument = snapshot.parse([[return require()]])
modules:publish('entry.lua', missingArgument)
local missingValue, missingComplete = modules:evaluate('entry.lua', returnRead(missingArgument))
assert(missingValue == nil and not missingComplete)
local shadowed = snapshot.parse([[local require = 1; return require 'runner']])
assert(#shadowed.errors == 0)
modules:publish('entry.lua', shadowed)
assert(modules:evaluate('entry.lua', returnRead(shadowed)) == nil)

-- 两份 AST 同代复用语义图和值；只改 B，也要淘汰 A 的缓存。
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

---@async
local worker = coroutine.create(function ()
    ---@async
    vm:withEvaluation(function (context)
        coroutine.yield()
        vm:withEvaluation(function (nested)
            assert(nested == context)
            assert(vm:getDeclarations('y')['b.lua'])
            assert(vm:evaluate('b.lua', returnRead(updated)) == 3)
        end)
        error('test evaluation failure')
    end)
end)
assert(coroutine.resume(worker))
vm:publish('b.lua', nil)
assert(vm.files['b.lua'] == updated)
local ok, failure = coroutine.resume(worker)
assert(not ok and failure:find('test evaluation failure', 1, true))
assert(vm.files['b.lua'] == nil)
assert(vm:getDeclarations('y') == nil)
assert(next(vm.graphs) == nil and next(vm.values) == nil)

-- 人工制造循环边：读取节点指回自己，恢复后必须重新求值。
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

-- 手动恢复协程来控制回包顺序，不依赖线程调度时机。
local controlledWorker = { awaitRequest = awaitControlledRequest }
local function startParse(version, configRevision)
    vm:setParseState('a.lua', version, configRevision)
    local request = coroutine.create(function ()
        return vm:parseSnapshot(controlledWorker, 'a.lua', { text = '', version = version, configRevision = configRevision })
    end)
    assert(coroutine.resume(request))
    return request
end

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

require 'config'
require 'scope'
local scope <close> = ls.scope.create('snapshot-test-scope', test.rootUri)
local visiblePaths = scope.visiblePathCache
scope:invalidateVisiblePaths()
assert(scope.visiblePathCache ~= visiblePaths)
ls.file.setServerText(test.fileUri, 'return 1')
local document = assert(scope:getDocument(test.fileUri))
local firstDocument = assert(scope:awaitSnapshot(test.fileUri))
assert(document.ast == firstDocument and scope.vm:evaluate(test.fileUri, returnRead(firstDocument)) == 1)
ls.file.setServerText(test.fileUri, 'return 2')
assert(document.ast == nil)
local secondDocument = assert(scope:awaitSnapshot(test.fileUri))
assert(document.ast == secondDocument and scope.vm:evaluate(test.fileUri, returnRead(secondDocument)) == 2)

require 'language-server.capability'
require 'language-server.capability.language-features.hover'
local modelUri = test.rootUri / 'model.lua'
scope.roots[1] = { uri = test.rootUri, uriSet = { [test.fileUri] = true, [modelUri] = true } }
ls.file.setServerText(test.fileUri, [[
local value = require 'model'
return value]])
ls.file.setServerText(modelUri, 'return 21')
assert(scope:awaitSnapshot(modelUri))
---@async
local function request(method, line, character)
    local response
    local handler = ls.capability.registered[method].callback
    handler({ positionEncoding = 'utf-16', client = { capabilities = {} } }, {
        textDocument = { uri = test.fileUri },
        position = { line = line, character = character },
    }, {
        resolve = function (_, result)
            response = result
        end,
    })
    return response
end

---@async
local function requestHover()
    local response = request('textDocument/hover', 1, 8)
    assert(response and response.range.start.line == 1 and response.range.start.character == 7)
    assert(response.range['end'].character == 12)
    return response.contents.value
end

assert(requestHover() == '```lua\n21\n```')
ls.file.setServerText(modelUri, 'return 22')
assert(scope:awaitSnapshot(modelUri))
assert(requestHover() == '```lua\n22\n```')
ls.file.setServerText(modelUri, [[return 'loaded']])
assert(scope:awaitSnapshot(modelUri))
assert(requestHover() == '```lua\n"loaded"\n```')

require 'language-server.capability.language-features.go-to-definition'
local location = request('textDocument/definition', 1, 8)?[1]
assert(location and location.uri == test.fileUri)
assert(location.range.start.line == 0 and location.range.start.character == 6)
assert(location.range['end'].character == 11)

require 'language-server.capability.language-features.completion'
ls.file.setServerText(test.fileUri, 'local value = 1; do local vacant = 2 end; return va')
local suggestions = request('textDocument/completion', 0, 50)
assert(suggestions and #suggestions == 1 and suggestions[1].label == 'value')
assert(suggestions[1].textEdit.range.start.character == 49)
assert(suggestions[1].textEdit.range['end'].character == 51)
