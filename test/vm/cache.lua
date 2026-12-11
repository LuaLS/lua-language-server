local snapshot   = require 'parser'
local newVM      = ls.vm.create
local returnRead = require 'test.vm.return-read'

local function publishCode(vm, uri, code)
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast, returnRead(ast)
end

local function firstLocalName(ast)
    local declaration = ast.first[ast.root]
    return ast.first[declaration]
end

local function expectType(vm, uri, node, expected)
    local value, complete = vm:evaluate(uri, node)
    lt.assertEquals(complete, true)
    if ls.vm.asType(value)?.aliases and ls.vm.viewValue(value) ~= expected then
        value, complete = ls.vm.expandAliases(value)
    end
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), expected)
    return value
end

do
    local vm = newVM()
    local lines = { 'local object = { child = {} }' }
    for index = 1, 12 do
        lines[#lines+1] = 'object.child.key{} = {}' % { index, index }
    end
    lines[#lines+1] = 'return object.child.key12'
    local _, read = publishCode(vm, 'nested.lua', table.concat(lines, '\n'))
    local evaluateField = ls.vm.evaluateField
    local calls = 0
    ---@diagnostic disable-next-line: duplicate-set-field
    ls.vm.evaluateField = function (...)
        calls = calls + 1
        return evaluateField(...)
    end
    local ok, value, complete = pcall(vm.evaluate, vm, 'nested.lua', read)
    ls.vm.evaluateField = evaluateField
    lt.assertEquals(ok, true)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), '12')
    assert(calls < 100, 'nested field reads repeated {} evaluations' % { calls })
end

do
    local vm = newVM()
    publishCode(vm, 'members.lua', '---@class string\n---@field marker integer\nreturn nil')
    local _, read = publishCode(vm, 'usage.lua', "return ('text').marker")
    expectType(vm, 'usage.lua', read, 'integer')

    publishCode(vm, 'members.lua', '---@class string\n---@field marker boolean\nreturn nil')
    expectType(vm, 'usage.lua', read, 'boolean')
    vm:publish('members.lua', nil)
    local value, complete = vm:evaluate('usage.lua', read)
    lt.assertEquals(value, nil)
    lt.assertEquals(complete, false)
end

do
    local vm = newVM()
    local _, localRead = publishCode(vm, 'local.lua', [[
---@class(local) string
---@field marker integer
return ('text').marker
]])
    local _, otherRead = publishCode(vm, 'other.lua', "return ('text').marker")
    expectType(vm, 'local.lua', localRead, 'integer')
    local value, complete = vm:evaluate('other.lua', otherRead)
    lt.assertEquals(value, nil)
    lt.assertEquals(complete, false)
end

do
    local vm = newVM()
    publishCode(vm, 'declaration.lua', [[
---@class(local) string
---@field marker integer
---@alias StringMarker string['marker']
return nil
]])
    local _, read = publishCode(vm, 'caller.lua', [[
---@class(local) string
---@field marker boolean
---@type StringMarker
local value
return value
]])
    expectType(vm, 'caller.lua', read, 'integer')
end

-- 重发同一份快照保留缓存；替换任一文件的快照使整代缓存失效。
do
    local vm = newVM()
    local first, firstRead = publishCode(vm, 'a.lua', [[
    local value = 1
    return value
    ]])
    local second, secondRead = publishCode(vm, 'b.lua', [[
    local value = 'second'
    return value
    ]])
    local firstValue = expectType(vm, 'a.lua', firstRead, '1')
    local secondValue = expectType(vm, 'b.lua', secondRead, ls.vm.viewValue('second'))

    local firstGraph, secondGraph = vm.graphs['a.lua'], vm.graphs['b.lua']
    local firstValues = assert(vm.values['a.lua'])
    local secondValues = assert(vm.values['b.lua'])
    assert(vm:getGraph('a.lua') == firstGraph, 'expected the cached binding graph')
    assert(firstValues[firstRead] == firstValue)
    assert(secondValues[secondRead] == secondValue)

    vm:publish('b.lua', second)
    assert(vm.graphs['b.lua'] == secondGraph, 'publishing the same snapshot replaced the binding graph')
    assert(vm.values['b.lua'] == secondValues, 'publishing the same snapshot replaced the value cache')

    local originalLocations = assert(vm:getDeclarations('value'))
    lt.assertEquals(originalLocations['a.lua'][1], firstLocalName(first))
    lt.assertEquals(originalLocations['b.lua'][1], firstLocalName(second))

    local updated, updatedRead = publishCode(vm, 'b.lua', [[
    local renamed = false
    return renamed
    ]])
    assert(vm.files['a.lua'] == first, 'publishing b.lua replaced the snapshot for a.lua')
    local remainingLocations = assert(vm:getDeclarations('value'))
    lt.assertEquals(remainingLocations['a.lua'][1], firstLocalName(first))
    lt.assertEquals(remainingLocations['b.lua'], nil)
    local renamedLocations = assert(vm:getDeclarations('renamed'))
    lt.assertEquals(renamedLocations['b.lua'][1], firstLocalName(updated))
    lt.assertEquals(next(vm.graphs), nil)
    lt.assertEquals(next(vm.values), nil)

    expectType(vm, 'a.lua', firstRead, '1')
    expectType(vm, 'b.lua', updatedRead, 'false')
    assert(vm.graphs['a.lua'] ~= firstGraph)
    assert(vm.graphs['b.lua'] ~= secondGraph)
    assert(vm.values['a.lua'] ~= firstValues)
    assert(vm.values['b.lua'] ~= secondValues)
end

do
    local vm = newVM()
    local ast, call = publishCode(vm, 'caller.lua', [[
    return annotated(false), annotated
    ]])
    publishCode(vm, 'declaration.lua', [[
    ---@param item boolean
    ---@return integer
    function annotated(item) end
    return annotated
    ]])
    expectType(vm, 'caller.lua', call, 'integer')
    local signature, complete = vm:evaluate('caller.lua', assert(ast.next[call]))
    assert(complete and type(signature) == 'table')
    lt.assertEquals(#signature.parameters, 1)
    lt.assertEquals(signature.parameters[1].name, 'item')
    lt.assertEquals(signature.parameters[1].type, 'boolean')

    publishCode(vm, 'declaration.lua', [[
    ---@return string
    function annotated(item) end
    return annotated
    ]])
    expectType(vm, 'caller.lua', call, 'string')

    vm:publish('declaration.lua', nil)
    local value, found = vm:evaluate('caller.lua', call)
    lt.assertEquals(found, false)
    lt.assertEquals(value, nil)
    lt.assertEquals(vm.values['caller.lua']?[call], nil)
end

-- 嵌套求值复用上下文；异常退出最外层时应用待处理的删除。
do
    local vm = newVM()
    local ast, read = publishCode(vm, 'test.lua', [[
    local value = 3
    return value
    ]])
    local original = expectType(vm, 'test.lua', read, '3')

    local expectedFailure = {}
    local ok, failure = pcall(function ()
        vm:withEvaluation(function (context)
            vm:publish('test.lua', nil)
            assert(vm.files['test.lua'] == ast, 'deletion must wait for evaluation to end')
            vm:withEvaluation(function (nested)
                assert(nested == context, 'nested evaluation did not reuse the context')
                local locations = assert(vm:getDeclarations('value'))
                lt.assertEquals(locations['test.lua'][1], firstLocalName(ast))
                assert(vm:evaluate('test.lua', read) == original)
            end)
            error(expectedFailure)
        end)
    end)
    lt.assertEquals(ok, false)
    assert(failure == expectedFailure, tostring(failure))
    lt.assertEquals(vm.files['test.lua'], nil)
    lt.assertEquals(vm:getDeclarations('value'), nil)
    lt.assertEquals(next(vm.graphs), nil)
    lt.assertEquals(next(vm.values), nil)
end

-- 循环依赖不写入求值缓存，修复依赖后可以重新求值。
do
    local vm = newVM()
    local _, read = publishCode(vm, 'test.lua', [[
    local value = 1
    return value
    ]])
    local graph = assert(vm:getGraph('test.lua'))
    local initializer = graph.initializers[read]
    graph.initializers[read] = read

    local value, complete = vm:evaluate('test.lua', read)
    lt.assertEquals(complete, false)
    lt.assertEquals(value, nil)
    lt.assertEquals(vm.values['test.lua'], nil)

    graph.initializers[read] = initializer
    expectType(vm, 'test.lua', read, '1')
end

do
    local vm = newVM()
    publishCode(vm, 'a.lua', '---@alias Id integer\nreturn nil')
    publishCode(vm, 'b.lua', '---@alias Id string\nreturn nil')
    local _, read = publishCode(vm, 'usage.lua', '---@type Id\nlocal value\nreturn value')

    local value, complete = vm:evaluate('usage.lua', read)
    lt.assertEquals(complete, true)
    assert(type(value) == 'table')
    lt.assertEquals(ls.vm.viewValue(value), 'Id')
    local expanded, expandedComplete = ls.vm.expandAliases(value)
    lt.assertEquals(expandedComplete, true)
    lt.assertEquals(ls.vm.viewValue(expanded), 'integer | string')

    publishCode(vm, 'b.lua', '---@alias Id Id\nreturn nil')
    lt.assertEquals(select(2, ls.vm.expandAliases(value)), false)
    local recursive = expectType(vm, 'usage.lua', read, 'Id')
    local partial, finished = ls.vm.expandAliases(recursive)
    lt.assertEquals(partial, nil)
    lt.assertEquals(finished, false)

    publishCode(vm, 'b.lua', '---@alias Id nil\nreturn nil')
    local updated = expectType(vm, 'usage.lua', read, 'Id')
    local result, resolved = ls.vm.expandAliases(updated)
    lt.assertEquals(resolved, true)
    local union = assert(ls.vm.asUnion(result))
    lt.assertEquals(union.n, 2)
    lt.assertEquals(union[2], nil)
end

do
    local vm = newVM()
    publishCode(vm, 'a.lua', '---@class Record\n---@field id integer\nreturn nil')
    publishCode(vm, 'b.lua', '---@class Record\n---@field id string\nreturn nil')
    local _, read = publishCode(vm, 'usage.lua', '---@type Record\nlocal record\nreturn record.id')
    expectType(vm, 'usage.lua', read, 'integer')

    publishCode(vm, 'a.lua', '---@class Record\n---@field id boolean\nreturn nil')
    expectType(vm, 'usage.lua', read, 'boolean')
    vm:publish('a.lua', nil)
    expectType(vm, 'usage.lua', read, 'string')
end

do
    local vm = newVM()
    publishCode(vm, 'a.lua', '---@alias Id integer\nreturn nil')
    publishCode(vm, 'b.lua', '---@alias Id string\nreturn nil')
    publishCode(vm, 'declaration.lua', [[
    ---@class(local) Record
    ---@field id Id
    ---@param item Record
    ---@return Record, nil, Id
    function exported(item) end
    return exported
    ]])
    local ast, signatureRead = publishCode(vm, 'caller.lua', [[
    ---@alias(local) Record boolean
    ---@alias(local) Id false
    local record, empty, id = exported()
    return exported, record.id, empty, id
    ]])
    local signature, complete = vm:evaluate('caller.lua', signatureRead)
    lt.assertEquals(complete, true)
    assert(type(signature) == 'table')
    lt.assertEquals(signature.parameters[1].type, 'Record')
    lt.assertEquals(signature.parameters[1].value.classes[1].uri, 'declaration.lua')
    local field = assert(ast.next[signatureRead])
    local empty = assert(ast.next[field])
    local id = assert(ast.next[empty])
    expectType(vm, 'caller.lua', field, 'integer | string')
    local nilValue, nilComplete = vm:evaluate('caller.lua', empty)
    lt.assertEquals(nilValue, nil)
    lt.assertEquals(nilComplete, true)
    expectType(vm, 'caller.lua', id, 'integer | string')

    publishCode(vm, 'b.lua', '---@alias Id boolean\nreturn nil')
    expectType(vm, 'caller.lua', field, 'integer | boolean')
    expectType(vm, 'caller.lua', id, 'integer | boolean')
    vm:publish('a.lua', nil)
    vm:publish('b.lua', nil)
    local unresolved = expectType(vm, 'caller.lua', id, 'Id')
    lt.assertEquals(select(2, ls.vm.expandAliases(unresolved)), true)
    expectType(vm, 'caller.lua', field, 'Id')

    publishCode(vm, 'a.lua', '---@alias Id string\nreturn nil')
    expectType(vm, 'caller.lua', id, 'string')
    lt.assertEquals(select(2, ls.vm.expandAliases(unresolved)), true)
end

do
    local vm = newVM()
    publishCode(vm, 'declaration.lua', [[
    ---@alias(local) Result false
    ---@type fun<T>(item: Result, input: T): (T, Result)
    function exported(item) end
    return exported
    ]])
    local ast, signatureRead = publishCode(vm, 'caller.lua', [[
    ---@alias(local) Result string
    local results = { exported(false, 'text') }
    return exported, results[2]
    ]])
    local call = assert(ast.next[signatureRead])
    local signature, complete = vm:evaluate('caller.lua', signatureRead)
    assert(complete and type(signature) == 'table')
    local parameter = signature.parameters[1].value
    lt.assertEquals(ls.vm.viewValue(parameter), 'Result')
    local value, callComplete = vm:evaluate('caller.lua', call)
    lt.assertEquals(callComplete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'Result')
    lt.assertEquals(ls.vm.sameTypeMember(parameter, value), true)
    local expanded, resolved = ls.vm.expandAliases(value)
    lt.assertEquals(resolved, true)
    lt.assertEquals(expanded, false)

    publishCode(vm, 'declaration.lua', [[
    ---@alias(local) Result integer
    ---@type fun<T>(item: Result, input: T): (T, Result)
    function exported(item) end
    return exported
    ]])
    expectType(vm, 'caller.lua', call, 'integer')

    publishCode(vm, 'declaration.lua', [[
    ---@type fun<T>(item: Result, input: T): (T, Result)
    function exported(item) end
    return exported
    ]])
    local unresolved = expectType(vm, 'caller.lua', call, 'Result')
    lt.assertEquals(select(2, ls.vm.expandAliases(unresolved)), true)
end

-- 关闭暂停中的求值协程也会应用待处理的删除。
do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
    local value = 1
    return value
    ]])

    ---@async
    local evaluation = coroutine.create(function ()
        vm:withEvaluation(coroutine.yield)
    end)
    assert(coroutine.resume(evaluation))

    vm:publish('test.lua', nil)
    local locations = assert(vm:getDeclarations('value'))
    lt.assertEquals(locations['test.lua'][1], firstLocalName(ast))

    assert(coroutine.close(evaluation))
    lt.assertEquals(vm.files['test.lua'], nil)
    lt.assertEquals(vm:getDeclarations('value'), nil)
end
