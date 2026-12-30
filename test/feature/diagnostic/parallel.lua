local native = require 'luals.native'
if not native.packSnapshotColumn then return end

local parallel = require 'feature.diagnostic.parallel'
local memory = require 'tools.memory'
local pool = ls.async.create('diagnostic-test', 2, 'parser.worker')

-- 一次性线程的文件目录保留路径、大小写和遍历语义。已读取的正文独立于批次生存。
do
    local inputs = require 'feature.diagnostic.shared-input'
    local first = test.rootUri / 'First.lua'
    local second = test.rootUri / 'Second.lua'
    local cold = test.rootUri / 'Cold.lua'
    local function prepare()
        local id = native.beginGraphTransfer()
        local options = { id = id, files = {}, uris = { first, second, cold } }
        for _, uri in ipairs(options.uris) do
            local key = assert(native.storeGraphData(id, ('-- ' .. uri .. '\n'):rep(8)))
            options.files[uri] = { source = key, snapshot = key }
        end
        ls.file.all = inputs.fileView(options)
        return options
    end
    local previous = ls.file.all
    local options = prepare()
    assert(not ls.file.get(test.rootUri / 'missing.lua') and not options.invalid)
    local file = assert(ls.file.get(first))
    assert(file.uri == first and not file:isOpenedByClient() and ls.file.get(first) == file)
    if ls.env.IGNORE_CASE then
        assert(ls.file.get(test.rootUri / 'first.lua') == file)
    end
    local count = 0
    for uri, item in pairs(ls.file.all) do
        assert(item.uri == uri and item.serverText == ('-- ' .. uri .. '\n'):rep(8))
        count = count + 1
    end
    assert(count == 3)
    native.endGraphTransfer(options.id)
    for _, uri in ipairs(options.uris) do
        local item = assert(ls.file.get(uri))
        assert(item:getText() == ('-- ' .. uri .. '\n'):rep(8))
        item:remove()
    end
    options = prepare()
    file = assert(ls.file.get(first))
    native.endGraphTransfer(options.id)
    assert(ls.file.get(first) == file and not options.invalid)
    assert(not ls.file.get(cold) and options.invalid)
    file:remove()
    ls.file.all = previous
end

-- 直传、分块和分布式目录均保留长读点。读取首个文件不能展开其他文件或主线程的列表。
do
    local inputs = require 'feature.diagnostic.shared-input'
    local declarations = require 'vm.declarations'
    local serialization = require 'bee.serialization'
    local name = 'type-use:T'
    ---@async
    ---@param size integer
    ---@param distributed boolean
    local function batch(size, distributed)
        local vm = ls.vm.create()
        local options = { id = native.beginGraphTransfer(), files = {}, uris = {}, declarations = {} }
        vm.declarations[name] = {}
        for i = 1, size do
            local uri = ('file:///list%03d.lua'):format(i)
            local nodes = {}
            for j = 1, 12 do nodes[j] = i + j end
            local lists = declarations.openLists(declarations.packReads({ [name] = nodes }, 1024))
            vm.fileDeclarations[uri] = lists
            vm.declarations[name][uri] = lists[name]
            options.files[uri] = { snapshot = i, source = i }
            options.uris[i] = uri
        end
        assert(inputs.store(options, vm, distributed, function () end))
        local first, last = options.uris[1], options.uris[size]
        local reader = ls.vm.create()
        local received = serialization.unpack(serialization.packstring(options))
        assert(inputs.open(received, reader, function () end))
        local forward = reader.fileDeclarations[first][name]
        local inverted = assert(reader.declarations[name])
        assert(rawget(forward, 'bytes') and rawget(inverted[first], 'bytes'))
        assert(forward[12] == 13 and inverted[first][1] == 2)
        assert(rawget(inverted[last], 'bytes') and rawget(reader.fileDeclarations[last][name], 'bytes'))
        assert(rawget(vm.fileDeclarations[first][name], 'bytes') and rawget(vm.declarations[name][last], 'bytes'))
        assert(inverted[last][1] == size + 1 and reader.fileDeclarations[last][name][12] == size + 12)
        native.endGraphTransfer(options.id)
    end
    batch(2, false)
    batch(257, false)
    batch(257, true)
end

-- 分派后取消批次、移动目录序号、改写同名声明，都不能还原已被替换的来源。
if native.retainGraphData then
    local parser = require 'parser'
    local inputs = require 'feature.diagnostic.shared-input'
    local serialization = require 'bee.serialization'
    local vm = ls.vm.create()
    ---@type Uri[]
    local uris = {}
    local name = 'name-use:Shared'
    for i = 1, 2048 do
        local uri = 'file:///entry{}.lua' % { i }
        uris[i] = uri
        if i <= 20 then vm:publish(uri, parser.parse('return Shared')) end
    end
    local first, last = uris[1], uris[20]
    local function check(reader, uri, count)
        local forward = reader.fileDeclarations[uri]?[name]
        local inverted = reader:getDeclarations(name)?[uri]
        assert(#(forward or {}) == count and #(inverted or {}) == count)
        for i = 1, count do assert(forward[i] == inverted[i]) end
    end
    ---@async
    local function dispatch(count)
        local id = native.beginGraphTransfer()
        local options = { id = id, files = {}, uris = { table.unpack(uris) }, declarations = {} }
        for i, uri in ipairs(uris) do options.files[uri] = { snapshot = i, source = i } end
        local ok, archive = inputs.store(options, vm, true, function () end)
        assert(ok and archive)
        local reader = ls.vm.create()
        assert(inputs.open(serialization.unpack(serialization.packstring(options)), reader, function () end))
        check(reader, first, count)
        check(reader, last, 1)
        vm.declarations, vm.fileDeclarations = archive.names, archive.files
        native.endGraphTransfer(id)
    end
    dispatch(1)
    dispatch(1)
    vm:publish(first, parser.parse('return Shared, Shared'))
    dispatch(2)
    vm:publish(first, nil)
    uris[1], uris[20] = last, 'file:///new.lua'
    dispatch(0)
    check(vm, first, 0)
    check(vm, last, 1)
    assert(next(assert(vm:getDeclarations(name))))
    dispatch(0)
    for i = 1, 19 do vm:publish(uris[i], nil) end
    assert(not vm:getDeclarations(name) and not next(vm.fileDeclarations))
end

-- 多根同时分派时，取消排队中的任务不影响当前持有者和下一位。
do
    local threads = require 'feature.diagnostic.threads'
    local release = threads.reserve()
    local cancelled = ls.task.create():executeSync(threads.reserve)
    local nextRoot = ls.task.create():executeSync(threads.reserve)
    assert(not cancelled.resolved and not nextRoot.resolved)
    cancelled:cancel()
    assert(not nextRoot.resolved)
    release()
    local finish = assert(nextRoot:await())
    finish()
end

---@async
---@param name string
---@param count? integer
---@param typeRoots? boolean
---@return Scope, Scope.GraphBatch
local function prepareScope(name, count, typeRoots)
    count = count or 8
    local scope = ls.scope.create(name, 'file:///' .. name)
    local text = 'local unused = 12\nreturn {' .. ('42,'):rep(count > 8 and 50 or 300) .. '}'
    if typeRoots then
        scope.checkAllFiles = true
        scope:buildRoots({})
        local builtin = scope.roots[2]
        local uri = builtin.uri / 'diagnostic-type-roots.lua'
        builtin.uriSet[uri] = true
        scope:bindGC(ls.file.setServerText(uri, [[
---@class StandardRecord
---@field standard integer
---@alias RootValue StandardRecord
---@return RootValue
function readRootValue() end
]]))
        assert(scope:awaitSnapshot(uri))
        text = [[
---@class RootValue
---@field project string
local Project = {}
---@type RootValue
local item
local value = readRootValue()
return value.standard, item.missing, Project.project, {
]] .. ('42,'):rep(300) .. '}'
    else
        scope.roots[1] = New 'Scope.Root' (scope, 'workspace', scope.uri, ls.fs, scope.config)
    end
    local root = scope.roots[1]
    local batch = New 'Scope.GraphBatch' (scope, pool)
    batch.shared = true
    scope.graphBatch = batch
    for i = 1, count do
        local uri = scope.uri / ('file{}.lua' % { i })
        scope.uris[i] = uri
        root.uriSet[uri] = true
        local file = ls.file.setServerText(uri, i <= 4 and 'break\n' .. text or text)
        scope:bindGC(file)
        assert(scope:awaitSnapshot(uri))
    end
    batch:start(scope.uris)
    assert(batch.task):await()
    assert(scope.diagnosticInput == batch and batch.published + batch.deferred == count)
    return scope, batch
end

-- 索引已经封装完毕时遇到新发布，旧批次不能覆盖最新声明。
do
    local inputs = require 'feature.diagnostic.shared-input'
    local scope <close>, batch = prepareScope('cancel-index-publication')
    local task = ls.task.create()
    local vm = scope.vm
    local store = inputs.store
    local restore <close> = function () inputs.store = store end
    inputs.store = function (...) ---@async
        assert(store(...))
        vm:publish(scope.uris[1], require 'parser'.parse('Latest = 1'))
        return true, { names = {}, files = {} }
    end
    assert(not parallel.start(scope, scope.uris, task))
    assert(not native.graphTransferActive(batch.id))
    assert(vm:getDeclarations('global:Latest')?[scope.uris[1]])
    assert(vm.fileDeclarations[scope.uris[1]]['global:Latest'])
    task:resolve()
end

---@async
---@param name string
---@param count? integer
---@param typeRoots? boolean
---@return Scope, Scope.GraphBatch, Task, Feature.Diagnostic.Parallel
local function start(name, count, typeRoots)
    local scope, batch = prepareScope(name, count, typeRoots)
    local size = #scope.uris
    local task = ls.task.create()
    local uris = table.move(scope.uris, 1, #scope.uris, 1, {})
    local work = assert(parallel.start(scope, uris, task))
    assert(not work.versions[uris[1]] and work.versions[uris[size]])
    return scope, batch, task, work
end

do
    local report = memory.report
    local restore <close> = function () memory.report = report end
    local seen = {}
    memory.report = function (name, kb)
        report(name, kb)
        if kb then seen[name] = memory.snapshot().threads[name] end
    end
    local path = ls.env.LOG_PATH / 'parallel-watchdog.test.log'
    local stop <close> = ls.gc.node(ls.watch.stop)
    assert(ls.watch.start({ scopes = {} } --[[@as LanguageServer]], path))
    local scope <close>, batch, task, work = start('parallel-diagnostic')
    ---@param i integer
    ---@return Feature.Diagnostic.File, Document
    local function diagnostic(i)
        local uri = scope.uris[i]
        local doc = assert(scope:getDocument(uri))
        local file = New 'Feature.Diagnostic.File' (scope, uri)
        doc.diagnostic = file
        return file, doc
    end
    local first, open = diagnostic(2)
    open.file:setClientText(open.text, 1)
    assert(not work:receive(first) and not first.fullResults)
    local second, doc = diagnostic(4)
    local results = assert(work:receive(second))
    assert(second:isCurrent(doc))
    local name = 'diagnostic-' .. batch.id
    assert(seen[name] and seen[name] > 0)
    local monitor = name .. '-monitor'
    assert(seen[monitor] and seen[monitor] > 0)
    parallel.shutdown()
    ls.watch.stop()
    local recorded = assert(ls.fsu.loadFile(path))
    assert(recorded:find(name .. ':1/', 1, true))
    assert(recorded:find('begin diagnose ' .. second.uri, 1, true))
    assert(recorded:find('received ' .. name, 1, true))
    assert(recorded:find('joined ' .. name, 1, true))
    os.remove(path)
    assert(not memory.snapshot().threads[monitor])
    assert(not memory.snapshot().threads[name])
    assert(#results > 0 and results[1].code == 'syntax-break-outside-loop')
    lt.assertEquals(results, ls.feature.diagnostic(second.uri))
    assert(not native.graphTransferActive(batch.id))
    local third, edited = diagnostic(6)
    local old = assert(scope.vm:getCurrentSnapshot(third.uri))
    assert(scope.vm:tryWhitespaceEdit(third.uri, edited.version + 1, scope.configRevision, edited.text, 0, 0, ' '))
    assert(scope.vm.files[third.uri] ~= old)
    assert(not work:receive(third))
    scope.configRevision = scope.configRevision + 1
    local fourth = diagnostic(8)
    assert(not work:receive(fourth))
    task:resolve()
end

-- 标准库的返回值绑定自己的别名，不能改用项目声明的同名类。
do
    local scope <close>, _, task, work = start('diagnostic-type-roots', 8, true)
    local uri = scope.uris[8]
    local doc = assert(scope:getDocument(uri))
    local file = New 'Feature.Diagnostic.File' (scope, uri)
    doc.diagnostic = file
    assert(work.versions[uri])
    local results = assert(work:receive(file))
    lt.assertEquals(results, ls.feature.diagnostic(uri))
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].code, 'type-undefined-field')
    assert(results[1].message:find('missing', 1, true))
    task:resolve()
end

do
    local scope <close>, batch, task, work = start('split-diagnostic', 258)
    local uris = ls.util.getTableKeys(work.versions, true)
    local uri = uris[#uris]
    assert(#uris == 129 and batch.deferred == 258)
    assert(not scope.vm.graphs[uri])
    assert(batch.published == 129)
    local doc = assert(scope:getDocument(uri))
    local file = New 'Feature.Diagnostic.File' (scope, uri)
    doc.diagnostic = file
    local results = assert(work:receive(file))
    assert(file:isCurrent(doc) and not native.graphTransferActive(batch.id))
    lt.assertEquals(results, ls.feature.diagnostic(uri))
    task:resolve()
end

do
    local scope <close>, batch, task, work = start('cancel-diagnostic')
    task:cancel()
    assert(work.promise.resolved and not native.graphTransferActive(batch.id))
    parallel.shutdown()
    assert(not memory.snapshot().threads['diagnostic-' .. batch.id])
    assert(not memory.snapshot().threads['diagnostic-' .. batch.id .. '-monitor'])
    assert(scope.vm:getBindings(scope.uris[1]))
end

---@param scope Scope
---@param alias string
local function recheckModules(scope, alias) ---@async
    local uri = scope.uris[1]
    local doc = assert(scope:getDocument(uri))
    local file = assert(doc.diagnostic)
    local previous = assert(file:ensureRefresh():await())
    local other = assert(scope:getDocument(scope.uris[2]))
    local conflict = alias == 'sample'
    local revision = scope.vm:diagnosticRevision(uri)
    local changed = conflict and 'sample.init' or 'sample'
    for _, path in ipairs { changed, alias } do
        other.file:setServerText("local t = {}\nt.ok = true\nrequire '" .. path .. "'")
        assert(scope:awaitSnapshot(scope.uris[2]))
        lt.assertEquals(scope.vm:diagnosticRevision(uri), revision)
        assert(file:matchesDocument(doc) and not file:isCurrent(doc))
        previous = assert(file:ensureRefresh():await())
        local found = false
        for _, item in ipairs(previous) do
            if item.code == 'different-requires' then found = true end
        end
        lt.assertEquals(found, path ~= 'sample')
    end
    -- 未知接收者的写入必须重新检查普通语义，不能只更新引用冲突。
    other.file:setServerText("local t = ...\nt.ok = true\nrequire '" .. changed .. "'")
    assert(scope:awaitSnapshot(scope.uris[2]))
    assert(scope.vm:diagnosticRevision(uri) ~= revision)
    assert(not file:isCurrent(doc) and not file:canDelegate())
    local task = ls.task.create()
    local pending = table.move(scope.uris, 1, #scope.uris, 1, {})
    local batch = require 'feature.diagnostic.batch'.start(scope, pending, task)
    local reports = { [uri] = assert(batch:collect(file, doc)) }
    if #scope.uris == 2 then
        assert(not batch.worker)
    else
        assert(batch.worker and batch.worker.versions[uri].accepted)
    end
    assert(batch.pending[uri] and file.fullResults == previous)
    if conflict then
        local newer = assert(file:refreshNow():await())
        assert(newer ~= previous and not batch:finish(reports))
        assert(file.fullResults == newer and file:isCurrent(doc))
        local found = false
        for _, item in ipairs(newer) do
            if item.code == 'different-requires' then found = true end
        end
        assert(found)
    else
        assert(batch:finish(reports))
        local latest = assert(file.fullResults)
        assert(file:isCurrent(doc) and latest ~= previous)
        for _, item in ipairs(latest) do
            assert(item.code ~= 'different-requires' and not item.moduleTarget)
        end
    end
    task:resolve()
end

-- 固定单文件请求的等待点，等首诊实际分工后才恢复主线程。
---@async
---@param scope Scope
---@param graphs Scope.GraphBatch
---@param gate Task
---@param uri Uri
---@return Task
local function holdModuleScan(scope, graphs, gate, uri)
    local previous, finished = scope.graphBatch, graphs.task
    scope.graphBatch, graphs.task = graphs, gate
    local doc = assert(scope:getDocument(uri))
    local file = New 'Feature.Diagnostic.File' (scope, uri)
    doc.diagnostic = file
    local arrived <close> = ls.task.create()
    local wait = gate.await
    gate.await = function (self) ---@async
        arrived:resolve(true)
        return wait(self)
    end
    local request = file:ensureRefresh()
    request:bindGC(ls.gc.node(function () arrived:resolve(false) end))
    assert(arrived:await())
    scope.graphBatch, graphs.task = previous, finished
    assert(not request.resolved and require 'feature.diagnostic'.modules.waiting(scope))
    return request
end

---@async
---@param mode string
---@param scope Scope
---@param worker Feature.Diagnostic.Parallel
---@param task Task
---@param request Task
---@param gate Task
---@param uri Uri
---@param conflict boolean
local function checkPreview(mode, scope, worker, task, request, gate, uri, conflict)
    local reply = assert(worker.modulePreview)
    local doc = assert(worker:currentDocument(scope, uri))
    if mode == 'cancel' then
        task:cancel()
        assert(reply.resolved and not reply.result)
    else
        local files = assert(reply:await())
        local expected = conflict and uri == scope.uris[2] and 'sample.init' or 'sample'
        assert(files[uri][1].name == expected)
        if mode == 'opened' then
            doc.file:setClientText(doc.text, 1)
            assert(not worker:currentDocument(scope, uri))
        elseif mode == 'changed' then
            doc.file:setServerText("require 'sample'")
            assert(scope:awaitSnapshot(uri))
            assert(not worker:currentDocument(scope, uri))
            assert(request.resolved and request.err)
            task:cancel()
            gate:resolve()
            for _, item in ipairs(ls.feature.diagnostic(scope.uri / 'entry.lua')) do
                assert(item.code ~= 'different-requires')
            end
            return
        end
    end
    gate:resolve()
    local count = 0
    for _, item in ipairs(assert(request:await())) do
        if item.code == 'different-requires' then count = count + 1 end
        assert(not item.moduleTarget)
    end
    lt.assertEquals(count, conflict and 1 or 0)
    if mode ~= 'cancel' then
        assert(worker.promise:await())
        task:resolve()
    end
end

-- 让单文件先从建图中恢复，分派尚未结束时不得抢着在本地重建全部流图。
---@async
---@param scope Scope
---@param graphs Scope.GraphBatch
---@param uris Uri[]
---@param request Task
---@param gate Task
---@param cancel boolean
local function checkDispatch(scope, graphs, uris, request, gate, cancel)
    local barrier <close> = ls.task.create()
    local arrived <close> = ls.task.create()
    local owner <close> = ls.task.create()
    local previous, finished = scope.graphBatch, graphs.task
    scope.graphBatch, graphs.task = graphs, barrier
    local start = ls.task.create():executeSync(function () ---@async
        return require 'feature.diagnostic.batch'.start(scope, uris, owner)
    end)
    scope.graphBatch, graphs.task = previous, finished
    local dispatch = assert(scope.diagnosticDispatch)
    local await = dispatch.await
    dispatch.await = function (self) ---@async
        arrived:resolve(true)
        return await(self)
    end
    request:bindGC(ls.gc.node(function () arrived:resolve(false) end))
    gate:resolve()
    assert(arrived:await() and not request.resolved)
    if cancel then
        start:cancel()
    else
        barrier:resolve()
        local batch = assert(start:await())
        assert(batch.worker.modulePreview)
    end
    local count = 0
    for _, item in ipairs(assert(request:await())) do
        if item.code == 'different-requires' then count = count + 1 end
        assert(not item.moduleTarget)
    end
    assert(count == 1 and dispatch.resolved and not scope.diagnosticDispatch)
end

-- 只请求一个文件时，分派的是模块引用，其他文件不应生成诊断。
local function checkOnDemand(scope, graphs, entry, limited) ---@async
    assert(graphs.closed and not graphs.task and not native.graphTransferActive(graphs.id))
    local plan = assert(scope.diagnosticPlan)
    assert(plan.onDemand and not scope.diagnosticInput and not scope.graphBatch)
    local threads = require 'feature.diagnostic.threads'
    local modules = require 'feature.diagnostic'.modules
    local function startRead()
        return ls.task.create():executeSync(function () ---@async
            return ls.feature.diagnostic(entry)
        end)
    end
    do
        local release <close> = ls.gc.node(threads.reserve())
        local cancelled = startRead()
        while not cancelled.resolved and not modules.waiting(scope)?.dispatch do
            ls.await.sleep(0)
        end
        assert(not cancelled.resolved)
        cancelled:cancel()
        assert(not modules.waiting(scope))
    end

    local launch = threads.launch
    local restore <close> = function () threads.launch = launch end
    -- 自动诊断尚未分派时也能单独补查。已交给线程的请求被取消，两批数据一起撤销。
    do
        local active
        threads.launch = function (_, _, work, release)
            active = work
            release()
        end
        plan.onDemand = false
        local cancelled = startRead()
        while not active and not cancelled.resolved do ls.await.sleep(0) end
        assert(active?.previewBatch and native.graphTransferActive(active.previewBatch))
        cancelled:cancel()
        assert(not native.graphTransferActive(active.id))
        assert(not native.graphTransferActive(active.previewBatch))
        assert(not scope.vm.diagnosticGraphs)
        plan.onDemand = true
    end
    local submitted = {}
    threads.launch = function (options, queues, work, release)
        submitted[#submitted+1] = work
        if limited then options.previewBudget = 1 end
        launch(options, queues, work, release)
    end
    local first, second = startRead(), startRead()
    local results = assert(first:await())
    lt.assertEquals(results, assert(second:await()))
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].code, 'different-requires')
    local worker = assert(submitted[1])
    assert(#submitted == 1 and worker.onlyModules)
    assert(not native.graphTransferActive(worker.id))
    for _, output in ipairs(assert(worker.promise:await())) do
        assert(not next(output.results) and output.loads)
    end
    local uri = scope.uris[2]
    local other = assert(scope:getDocument(uri))
    assert(worker.versions[uri] and scope.vm.moduleConsumers[uri])
    assert(not other.diagnostic and not scope.vm.graphs[uri])
    assert(worker.previewBatch and not native.graphTransferActive(worker.previewBatch))
    if limited then
        -- 没有一张图放得下时，模块冲突报告仍与正常预算一致。
        assert(not scope.vm.diagnosticGraphs)
        return
    end
    assert(scope.vm.diagnosticGraphs?[uri] and scope.vm.diagnosticGraphs?[scope.uris[3]])
    assert(scope.vm.diagnosticGraphs[scope.uris[4]])
    assert(scope.vm.moduleConsumers[scope.uris[5]] and not scope.vm.diagnosticGraphs[scope.uris[5]])
    local batchId = native.beginGraphTransfer()
    local inputs = require 'feature.diagnostic.shared-input'
    local opts = assert(inputs.prepare(scope, nil, batchId))
    local key = assert(opts.files[uri].graph)
    local bytes = assert(native.readGraphData(batchId, key, true))
    local receive = require 'vm.graph-transfer'.receive
    local restored = assert(receive(bytes, batchId))
    local writes = assert(opts.files[scope.uris[4]].graph)
    local caller = assert(receive(assert(native.readGraphData(batchId, writes, true)), batchId))
    assert(caller.callWrites and next(caller.callWrites) and not caller.confirmedGlobals)
    native.endGraphTransfer(batchId)
    assert(restored.flowReady and not scope.vm.graphs[uri])
    -- 更新另一文件只补这一份。再次读到的冲突结果必须消失。
    other.file:setServerText("require 'sample'")
    assert(scope:awaitSnapshot(uri))
    lt.assertEquals(ls.feature.diagnostic(entry), {})
    assert(#submitted == 1)
    assert(not scope.vm.diagnosticGraphs?[uri] and scope.vm.diagnosticGraphs?[scope.uris[3]])
    scope.vm:compactIdle()
    assert(not scope.vm.diagnosticGraphs)

    -- 单文件还在排队时收到工作区请求，交由完整批次一次产出引用和诊断。
    other.file:setServerText("local t = {}\nt.ok = true\nrequire 'sample.init'")
    assert(scope:awaitSnapshot(uri))
    local release = threads.reserve()
    local read = startRead()
    while not read.resolved and not modules.waiting(scope)?.dispatch do
        ls.await.sleep(0)
    end
    local owner <close> = ls.task.create()
    local pending = table.move(scope.uris, 1, #scope.uris, 1, {})
    local refresh = ls.task.create():executeSync(function () ---@async
        return require 'feature.diagnostic.batch'.start(scope, pending, owner)
    end)
    release()
    local batch = assert(refresh:await())
    lt.assertEquals(assert(read:await()), results)
    assert(batch.worker and batch.worker.modulePreview)
    assert(#submitted == 2 and submitted[2] == batch.worker)
    assert(batch.worker.promise:await())
end

-- 两个文件各自看不到冲突，汇总前不能将候选作为完整报告发布。
local function checkModules(name, alias, stale, mode) ---@async
    local scope <close> = ls.scope.create(name, 'file:///' .. name)
    if mode == 'distributed' then scope.checkAllFiles = true end
    scope:buildRoots({})
    local root, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local packageUri = meta.uri / 'package.lua'
    local library <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    assert(scope:awaitSnapshot(packageUri))
    local module = scope.uri / 'sample' / 'init.lua'
    local export <close> = ls.file.setServerText(module, 'return {}')
    root.uriSet[module] = true
    assert(scope:awaitSnapshot(module))

    local entry = scope.uri / 'entry.lua'
    if mode then
        root.uriSet[entry] = true
        scope:bindGC(ls.file.setServerText(entry, "require 'sample'"))
        assert(scope:awaitSnapshot(entry))
    end

    local graphs = New 'Scope.GraphBatch' (scope, pool)
    graphs.shared = true
    scope.graphBatch = graphs
    for index, path in ipairs { 'sample', alias } do
        local uri = scope.uri / ('use{}.lua' % { index })
        root.uriSet[uri] = true
        scope.uris[index] = uri
        local source = ("require '{}'\n" % { path }) .. 'return {' .. ('42,'):rep(300) .. '}'
        if mode == 'distributed' then source = 'local unused = 12\n' .. source end
        if (mode == 'on-demand' or mode == 'limited') and index == 2 then
            source = "local import = require\n" .. source:gsub("^require ", "import ")
        end
        scope:bindGC(ls.file.setServerText(uri, source))
        assert(scope:awaitSnapshot(uri))
    end
    graphs.onDemand = mode == 'on-demand' or mode == 'limited'
    local distributed = graphs.onDemand or mode == 'late' or mode == 'distributed' or mode == 'split-cancel' or mode == 'retry'
    if distributed then
        -- 先查询过的文件仍未在编辑器打开，首诊也可以分派它。
        assert(scope.vm:getGraph(scope.uris[1]))
        local text = 'return {' .. ('42,'):rep(520) .. '}'
        for i = 3, 257 do
            local uri = scope.uri / ('data{}.lua' % { i })
            root.uriSet[uri] = true
            scope.uris[i] = uri
            local contents = text
            if graphs.onDemand and i == 3 then
                contents = "local import = require\nimport 'sample'\nreturn {" .. ('42,'):rep(4500) .. '}'
            elseif graphs.onDemand and i == 4 then
                contents = [[
---@generic K, V
---@param key K
---@param value V
---@writes target[K]: V
local function put(target, key, value) end
local t = {}
put(t, 'name', 1)
]] .. text
            elseif graphs.onDemand and i == 5 then
                contents = "require 'sample'\nreturn {" .. ('42,'):rep(32768) .. '}'
            end
            scope:bindGC(ls.file.setServerText(uri, contents))
            assert(scope:awaitSnapshot(uri))
        end
    end
    graphs:start(scope.uris)
    if graphs.onDemand then
        checkOnDemand(scope, graphs, entry, mode == 'limited')
        return
    end
    assert(graphs.task):await()
    local gate <close> = ls.task.create()
    local request = mode and mode ~= 'late' and mode ~= 'retry' and holdModuleScan(scope, graphs, gate, entry)
    local uris = table.move(scope.uris, 1, 2, 1, {})
    if request and (mode == 'dispatch' or mode == 'dispatch-cancel') then
        checkDispatch(scope, graphs, uris, request, gate, mode == 'dispatch-cancel')
        return
    end
    local task = ls.task.create()
    -- 跨过多个回收批次。分派会重排队列，两个入口仍按原始 URI 检查。
    local jobs = mode == 'distributed' and table.move(scope.uris, 1, 256, 1, {}) or uris
    local batch = require 'feature.diagnostic.batch'.start(scope, jobs, task)
    local worker = assert(batch.worker)
    if distributed then
        local left, right = worker.versions[uris[1]], worker.versions[uris[2]]
        assert(left and right and left.slot ~= right.slot)
        if mode == 'split-cancel' then
            assert(request)
            checkPreview('cancel', scope, worker, task, request, gate, uris[2], true)
            parallel.shutdown()
            assert(not scope.diagnosticWorker and not native.graphTransferActive(graphs.id))
            assert(not native.graphTransferActive(worker.id))
            local prefix = 'diagnostic-' .. worker.id
            local threads = memory.snapshot().threads
            assert(not threads[prefix] and not threads[prefix .. '-2'] and not threads[prefix .. '-monitor'])
            return
        elseif mode == 'retry' then
            require 'feature.diagnostic.generation' (scope.vm, task)
            local doc = assert(scope:getDocument(uris[2]))
            doc.file:setServerText("require 'sample'\nreturn true")
            assert(scope:awaitSnapshot(uris[2]))
            assert(task.err and worker.promise.resolved and not scope.diagnosticWorker)
            assert(not scope.diagnosticInput and not native.graphTransferActive(graphs.id))
            assert(not native.graphTransferActive(worker.id))
            parallel.shutdown()

            -- 旧批次已撤销。使用当前快照重新分派，应能消除原有冲突。
            local previous = worker.id
            task = ls.task.create()
            local pending = table.move(scope.uris, 1, #scope.uris, 1, {})
            batch = require 'feature.diagnostic.batch'.start(scope, pending, task)
            worker = assert(batch.worker)
            assert(worker.id ~= previous and worker.id ~= graphs.id)
            assert(worker.versions[uris[1]] and worker.versions[uris[2]])
            alias = 'sample'
        elseif mode == 'late' then
            local count = 0
            for _, item in ipairs(ls.feature.diagnostic(entry)) do
                if item.code == 'different-requires' then count = count + 1 end
                assert(not item.moduleTarget)
            end
            assert(count == 1)
            assert(not scope.vm.graphs[uris[2]])
        else
            local preview = assert(worker.modulePreview)
            local files = assert(preview:await())
            assert(files[uris[1]][1].name == 'sample' and files[uris[2]][1].name == alias)
            -- 前台接管第一份，第二份的有效预览仍应复用。
            assert(request)
            checkPreview('opened', scope, worker, task, request, gate, uris[1], true)
            local doc = assert(scope:getDocument(uris[2]))
            local file = New 'Feature.Diagnostic.File' (scope, uris[2])
            doc.diagnostic = file
            local unused = 0
            for _, item in ipairs(assert(worker:receive(file))) do
                if item.code == 'unused-local' then unused = unused + 1 end
            end
            assert(right.accepted and unused == 1)
            assert(not scope.vm.graphs[uris[2]])
            return
        end
    else
        assert(not worker.versions[uris[1]] and worker.versions[uris[2]])
    end
    if request then
        checkPreview(mode, scope, worker, task, request, gate, uris[2], alias ~= 'sample')
        return
    end
    assert(not worker.modulePreview)
    local reports = {}
    for _, uri in ipairs(uris) do
        local doc = assert(scope:getDocument(uri))
        local file = New 'Feature.Diagnostic.File' (scope, uri)
        doc.diagnostic = file
        reports[uri] = assert(batch:collect(file, doc))
        assert(batch.pending[uri] and not file.fullResults)
        if mode == 'retry' then
            assert(worker.versions[uri].accepted and batch.loads[uri][1].name == 'sample')
        end
    end
    if stale then
        local doc = assert(scope:getDocument(uris[2]))
        doc.file:setClientText(doc.text, 1)
        assert(not batch:finish(reports))
        local file = assert(doc.diagnostic)
        assert(not file.fullResults)
    else
        assert(batch:finish(reports))
        for _, uri in ipairs(uris) do
            local doc = assert(scope:getDocument(uri))
            local file = assert(doc.diagnostic)
            assert(file:isCurrent(doc))
            local count = 0
            for _, item in ipairs(reports[uri]) do
                assert(not item.moduleTarget)
                if item.code == 'different-requires' then count = count + 1 end
            end
            lt.assertEquals(count, alias == 'sample' and 0 or 1)
            lt.assertEquals(file.fullResults, ls.feature.diagnostic(uri))
        end
    end
    task:resolve()
    if not stale then recheckModules(scope, alias) end
    assert(not native.graphTransferActive(graphs.id))
end

checkModules('module-conflict', 'sample.init', false)
checkModules('module-same', 'sample', false)
checkModules('module-open', 'sample.init', true)
checkModules('module-preview', 'sample.init', false, 'ready')
checkModules('module-preview-same', 'sample', false, 'ready')
checkModules('module-preview-cancel', 'sample.init', false, 'cancel')
checkModules('module-preview-opened', 'sample.init', false, 'opened')
checkModules('module-preview-changed', 'sample.init', false, 'changed')
checkModules('module-dispatch', 'sample.init', false, 'dispatch')
checkModules('module-dispatch-cancel', 'sample.init', false, 'dispatch-cancel')
parallel.shutdown()
checkModules('module-scan-only', 'sample.init', false, 'on-demand')
checkModules('module-scan-limited', 'sample.init', false, 'limited')
checkModules('module-split-late', 'sample.init', false, 'late')
checkModules('module-split-preview', 'sample.init', false, 'distributed')
checkModules('module-split-cancel', 'sample.init', false, 'split-cancel')
checkModules('module-split-retry', 'sample.init', false, 'retry')
