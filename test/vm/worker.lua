local snapshot   = require 'parser'
local guide      = require 'parser.guide'
local newVM      = ls.vm.create
local returnRead = require 'test.vm.return-read'

do
    local worker = require 'parser.worker'
    ---@type fun(method: string, input: VM.ParseInput): LuaParser.Ast?
    local resolve = worker.resolve
    local result = resolve('unknown', { text = '', version = 1, configRevision = 1 })
    lt.assertEquals(result, nil)
end

-- 真实 worker 保留 CRLF 字节范围，并接收主线程传来的解析选项。
do
    local vm = newVM()
    local worker = ls.async.create('snapshot-test', 1, 'parser.worker')
    local code = ([[
    local x = 1
    return x]]):gsub('\n', '\r\n')

    vm:setParseState('a.lua', 1, 1)
    assert(vm:parseSnapshot(worker, 'a.lua', {
        text = code,
        version = 1,
        configRevision = 1,
    }))
    local ast = assert(vm:getCurrentSnapshot('a.lua'))
    assert(vm.files['a.lua'] == ast)
    lt.assertEquals(#ast.errors, 0)

    local declarations = assert(vm:getDeclarations('x'))
    local declaration = declarations['a.lua'][1]
    local read = returnRead(ast)
    lt.assertEquals(ast.kind[declaration], 'name')
    lt.assertEquals(ast.kind[read], 'read')
    lt.assertEquals({ guide.getRange(ast, declaration) }, { 10, 11 })
    lt.assertEquals({ guide.getRange(ast, read) }, { 28, 29 })
    local value, complete = vm:evaluate('a.lua', read)
    lt.assertEquals(complete, true)
    lt.assertEquals(value, 1)

    local versionedCode = 'global item = 1'
    vm:setParseState('a.lua', 1, 2)
    assert(vm:parseSnapshot(worker, 'a.lua', {
        text = versionedCode,
        version = 1,
        configRevision = 2,
        options = { version = 'Lua 5.5' },
    }))
    local configured = assert(vm:getCurrentSnapshot('a.lua'))
    local statement = configured.first[configured.root]
    lt.assertEquals(configured.kind[statement], 'global')
    lt.assertEquals(#configured.errors, 0)
    lt.assertEquals(snapshot.parse(versionedCode).errors[1].code, 'unsupported-version-symbol')
end

---@async
local function awaitControlledRequest()
    return coroutine.yield()
end

local controlledWorker = { awaitRequest = awaitControlledRequest }
local function startParse(vm, version, configRevision)
    vm:setParseState('a.lua', version, configRevision)
    local request = coroutine.create(function ()
        return vm:parseSnapshot(controlledWorker, 'a.lua', {
            text = '',
            version = version,
            configRevision = configRevision,
        })
    end)
    assert(coroutine.resume(request))
    return request
end

local function finishParse(request, ast, expected)
    local resumed, accepted = coroutine.resume(request, ast)
    assert(resumed, accepted)
    lt.assertEquals(accepted, expected)
end

-- 旧文档、旧配置和已删除文件的解析结果都不能覆盖当前状态。
do
    local vm = newVM()
    local stale = snapshot.parse [[
    local x = 1
    return x
    ]]
    local updated = snapshot.parse [[
    local y = 'new'
    return y
    ]]

    local older = startParse(vm, 2, 1)
    lt.assertEquals(vm:getCurrentSnapshot('a.lua'), nil)
    local newer = startParse(vm, 3, 1)
    finishParse(newer, updated, true)
    assert(vm:getCurrentSnapshot('a.lua') == updated)
    local value, complete = vm:evaluate('a.lua', returnRead(updated))
    lt.assertEquals(complete, true)
    lt.assertEquals(value, 'new')
    local graphs, values = vm.graphs, vm.values

    finishParse(older, stale, false)
    assert(vm.files['a.lua'] == updated)
    lt.assertEquals(vm:getDeclarations('x'), nil)
    assert(vm.graphs == graphs)
    assert(vm.values == values)

    local queued = startParse(vm, 4, 1)
    vm:withEvaluation(function ()
        finishParse(queued, stale, true)
        assert(vm.files['a.lua'] == updated)
        vm:setParseState('a.lua', 4, 2)
    end)
    assert(vm.files['a.lua'] == updated)
    assert(vm.graphs == graphs)
    assert(vm.values == values)
    lt.assertEquals(vm:parseSnapshot(controlledWorker, 'a.lua', {
        text = '',
        version = 4,
        configRevision = 1,
    }), false)

    local pending = startParse(vm, 4, 2)
    vm:publish('a.lua', nil)
    finishParse(pending, stale, false)
    lt.assertEquals(vm.files['a.lua'], nil)
end
