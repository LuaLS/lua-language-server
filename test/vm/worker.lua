local snapshot   = require 'parser'
local guide      = require 'parser.guide'
local newVM      = ls.vm.create
local returnRead = require 'test.vm.return-read'
local native     = require 'luals.native'

---@param expected table<integer, integer?>
---@param actual table<integer, integer?>
---@param count integer
local function checkColumn(expected, actual, count)
    if native.packIndices then
        assert(getmetatable(actual))
    end
    for node = 1, count do
        assert(expected[node] == actual[node])
    end
    local remaining = 0
    for _ in pairs(expected) do
        remaining = remaining + 1
    end
    for node, value in pairs(actual) do
        assert(value == expected[node])
        remaining = remaining - 1
    end
    lt.assertEquals(remaining, 0)
end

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

    local properties = [[
---@class WorkerBase
local Base = {}
function Base:valid() end
---@class WorkerOther: WorkerBase
---@field a integer
---@field b integer
---@field c integer
local Other = {}
function Other:valid() end
---@class WorkerActor: WorkerBase
---@field d integer
---@field e integer
---@field alive boolean
local Actor = {}
---@return any
local function get() end
local subject = get()
subject:valid()
local active = subject.alive
return subject
]]
    vm:setParseState('actor.lua', 1, 1)
    assert(vm:parseSnapshot(worker, 'actor.lua', {
        text = properties,
        version = 1,
        configRevision = 1,
    }))
    lt.assertEquals(ls.vm.viewValue(vm:getMainReturn('actor.lua')), 'WorkerActor~')
    local actor = assert(vm:getCurrentSnapshot('actor.lua'))
    local index = require 'vm.declarations'
    local lists = index.packReads(index.collect(actor), #actor.kind)
    assert(type(lists['property-keys']) == 'string')
    local nodes = index.openLists(lists)['property-keys']
    lt.assertEquals(#nodes, 12)
    lt.assertEquals(actor.data[nodes[1]], 'WorkerOther')
    lt.assertEquals(actor.data[nodes[11]], 'WorkerActor')
    lt.assertEquals(actor.data[nodes[12]], 'alive')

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
    lt.assertEquals(snapshot.parse(versionedCode, { version = 'Lua 5.4' }).errors[1].code, 'unsupported-version-symbol')

    local functions = ([[
---@param n integer
---@return integer
local function clamp(n)
    if n < 0 then return 0 end
    if n > 10 then return 10 end
    return n
end
]]):rep(24)
    local plain = snapshot.parse(functions)
    vm:setParseState('functions.lua', 1, 1)
    assert(vm:parseSnapshot(worker, 'functions.lua', {
        text = functions,
        version = 1,
        configRevision = 1,
    }))
    local packed = assert(vm:getCurrentSnapshot('functions.lua'))
    checkColumn(plain.annotationComments, packed.annotationComments, #plain.kind)
    checkColumn(plain.annotationGroups, packed.annotationGroups, #plain.kind)

    -- 大型声明文件经真实线程传输后，所有结构链接和注解分组都与直接解析一致。
    local lines = { '---@meta' }
    for i = 1, 100 do
        lines[#lines+1] = '---@class Config{}\n---@field id integer\n' % { i }
    end
    local text = table.concat(lines, '\n')
    local expected = snapshot.parse(text)
    vm:setParseState('meta.lua', 1, 1)
    assert(vm:parseSnapshot(worker, 'meta.lua', {
        text = text,
        version = 1,
        configRevision = 1,
    }))
    local meta = assert(vm:getCurrentSnapshot('meta.lua'))
    checkColumn(expected.first, meta.first, #expected.kind)
    checkColumn(expected.next, meta.next, #expected.kind)
    checkColumn(expected.annotationComments, meta.annotationComments, #expected.kind)
    checkColumn(expected.annotationGroups, meta.annotationGroups, #expected.kind)

    -- 消费者自身的修改不影响声明文件。同名类型合并仍需刷新诊断。
    vm:publish('user.lua', snapshot.parse('---@param x Config100\nlocal function get(x) return x.id end'))
    local graph = assert(vm:getGraph('meta.lua'))
    local revision = vm:diagnosticRevision('meta.lua')
    vm:publish('user.lua', snapshot.parse('---@param x Config100\nlocal function get(x) return x end'))
    lt.assertEquals(vm:diagnosticRevision('meta.lua'), revision)
    assert(vm:getGraph('meta.lua') == graph)
    vm:publish('user.lua', snapshot.parse('---@class Config100\n---@field extra string'))
    assert(vm:diagnosticRevision('meta.lua') > revision)
    assert(vm:getCurrentSnapshot('meta.lua') == meta)

    assert(vm:tryWhitespaceEdit('meta.lua', 2, 1, text, 0, 0, ' '))
    local moved = assert(vm:getCurrentSnapshot('meta.lua'))
    assert(moved.first == meta.first and moved.next == meta.next)
    local node = assert(moved.first[moved.root])
    local start, finish = guide.getRange(meta, node)
    lt.assertEquals({ guide.getRange(moved, node) }, { start + 1, finish + 1 })
end

---@async
local function awaitControlledRequest()
    return coroutine.yield()
end

local controlledWorker = { awaitRequest = awaitControlledRequest }
local function startParse(vm, version, configRevision, prefix)
    vm:setParseState('a.lua', version, configRevision, prefix)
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

do
    local vm = newVM()
    local prefix = [[
local items = {}
local function add() items[#items+1] = 42 end
local function get() return items[1] end
]]
    ---@async
    local function edit(version, change, expected)
        local ast = snapshot.parse(prefix .. change)
        finishParse(startParse(vm, version, 1, #prefix), ast, true)
        local ret = assert(guide.eachKind(ast, 'return')())
        local value, ready = vm:evaluate('a.lua', ast.first[ret])
        lt.assertEquals(ready, true, change)
        lt.assertEquals(ls.vm.viewValue(value), expected, change)
    end
    edit(1, 'local function clear() items = {} end', 'integer')
    edit(2, 'local function mix() items.name = "x" end', 'nil')
    edit(3, '', 'integer')
    edit(4, 'local function reset() items = { "x" } end', 'nil | "x"')
end

do
    local vm = newVM()
    local prefix = [[
local items = { 1 }
local function add() items[#items+1] = 'a' end
local function get() return items[1] end
]]
    for version, change in ipairs { '', 'local function mix() items.name = true end', '' } do
        local ast = snapshot.parse(prefix .. change)
        finishParse(startParse(vm, version, 1, #prefix), ast, true)
        local ret = assert(guide.eachKind(ast, 'return')())
        local value, ready = vm:evaluate('a.lua', ast.first[ret])
        lt.assertEquals(ready, true)
        lt.assertEquals(ls.vm.viewValue(value), change == '' and 'integer | string' or '1')
    end
end

do
    local vm = newVM()
    local prefix = [[
local function make(flag)
    local result = { value = 0 }
    if flag then result.value = 1 else result.value = 2 end
    return result
end
]]
    for version, change in ipairs { '', 'local unused = true\n', 'local unused = false\n', '' } do
        local ast = snapshot.parse(prefix .. change .. 'return make(...).value')
        finishParse(startParse(vm, version, 1, #prefix), ast, true)
        local value, ready = vm:evaluate('a.lua', returnRead(ast))
        lt.assertEquals(ready, true)
        lt.assertEquals(ls.vm.viewValue(value), '1 | 2')
        local graph = assert(vm:getGraph('a.lua'))
        local ret = assert(guide.eachKind(ast, 'return')())
        local writes = assert(graph.fieldReadWrites[ast.first[ret]])
        lt.assertEquals(#writes, 2)
        for _, candidate in ipairs(writes) do
            lt.assertEquals(candidate.branch, 'last')
            assert(candidate.write == graph.fieldWritesByNode[candidate.write.target])
        end
    end
end

do
    local vm = newVM()
    local prefix = [[
local function tree(flag)
    local leaf = {}
    if flag then leaf.n = 1 else leaf.n = 2 end
    return { leaf = leaf }
end
local function wrap(flag)
    local result = tree(flag)
    result.label = 3
    return result
end
local first = wrap(...)
local second = wrap(...)
]]
    for version, pair in ipairs {
        { '', '1 | 2' },
        { 'first.leaf.n = false', 'false' },
        { 'first.leaf.n = nil', 'nil' },
        { '', '1 | 2' },
    } do
        local ast = snapshot.parse(prefix .. pair[1] .. '\nreturn first.leaf.n, second.leaf.n, first.label')
        finishParse(startParse(vm, version, 1, #prefix), ast, true)
        local read = returnRead(ast)
        for _, expected in ipairs { pair[2], '1 | 2', '3' } do
            local value, ready = vm:evaluate('a.lua', read)
            lt.assertEquals(ready, true)
            lt.assertEquals(ls.vm.viewValue(value), expected, pair[1])
            read = ast.next[read]
        end
    end
end

do
    local vm = newVM()
    local prefix = [[
local function make(flag)
    local t = { child = { n = 0 } }
    if flag then t.child.n = 1 else t.child.n = 2 end
    return t.child,t
end
local first,parent = make(...)
]]
    for version, change in ipairs {
        { '', '1 | 2' },
        { 'first.n = false', 'false' },
        { 'parent.child.n = nil', 'nil' },
        { '', '1 | 2' },
    } do
        local ast = snapshot.parse(prefix .. change[1] .. '\nreturn first.n, parent.child.n, make(...).n')
        finishParse(startParse(vm, version, 1, #prefix), ast, true)
        local read = returnRead(ast)
        for _, expected in ipairs { change[2], change[2], '1 | 2' } do
            local value, ready = vm:evaluate('a.lua', read)
            lt.assertEquals(ready, true)
            lt.assertEquals(ls.vm.viewValue(value), expected, change[1])
            read = ast.next[read]
        end
    end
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

-- 同一轮求值期间排队的局部读取和外部写入一起发布，不能保留旧的全局值。
do
    local vm = newVM()
    local prefix = 'local v = answer\n'
    vm:publish('b.lua', snapshot.parse('answer = 1'))
    finishParse(startParse(vm, 1, 1), snapshot.parse(prefix), true)
    local name = assert(vm:getDeclarations('v'))['a.lua'][1]
    local read = vm.files['a.lua'].next[name]
    lt.assertEquals(vm:evaluate('a.lua', read), 1)
    local generation = vm.generation
    local pending = startParse(vm, 2, 1, #prefix)
    vm:withEvaluation(function () ---@async
        finishParse(pending, snapshot.parse(prefix .. 'local probe = v'), true)
        vm:publish('b.lua', snapshot.parse('answer = 2'))
        lt.assertEquals(vm:evaluate('a.lua', read), 1)
    end)
    lt.assertEquals(vm.generation, generation + 1)
    lt.assertEquals(vm:evaluate('a.lua', read), 2)
end

-- 后台流分析尚未完成时，其他查询只能看到此前的词法图或前台生成的完整图。
do
    local vm = newVM()
    local uri = 'sliced.lua'
    local ast = snapshot.parse('local x = 1\nreturn x')
    local function start()
        vm:publish(uri, nil)
        vm:publish(uri, ast)
        local lexical = assert(vm:getBindings(uri))
        local steps = 0
        local job = ls.task.create():executeSync(function (task) ---@async
            return vm:prepareGraph(uri, function () ---@async
                steps = steps + 1
                if steps == 2 then
                    task:delay()
                end
            end)
        end)
        assert(not job.resolved and not lexical.flowReady and vm.graphs[uri] == lexical)
        return job
    end

    local canceled = start()
    canceled:cancel()
    assert(not vm.graphs[uri].flowReady)
    local foreground = start()
    local graph = assert(vm:getGraph(uri))
    assert(foreground:await() == graph and vm.graphs[uri] == graph)
    local stale = start()
    vm:publish(uri, snapshot.parse('return 2'))
    assert(not stale:await() and not vm.graphs[uri])
    lt.assertEquals(vm:getMainReturn(uri), 2)
    local ready = assert(start():await())
    assert(ready.flowReady and not ready.flowCheckpoint and vm.graphs[uri] == ready)
    lt.assertEquals(vm:getMainReturn(uri), 1)
end
