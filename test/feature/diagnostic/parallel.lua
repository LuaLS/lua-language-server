local native = require 'luals.native'
if not native.packSnapshotColumn then return end

local parallel = require 'feature.diagnostic.parallel'
local memory = require 'tools.memory'
local pool = ls.async.create('diagnostic-test', 2, 'parser.worker')

---@async
---@param name string
---@param count? integer
---@return Scope, Scope.GraphBatch, Task, Feature.Diagnostic.Parallel
local function start(name, count)
    count = count or 8
    local scope = ls.scope.create(name, 'file:///' .. name)
    local root = New 'Scope.Root' (scope, 'workspace', scope.uri, ls.fs, scope.config)
    scope.roots[1] = root
    local batch = New 'Scope.GraphBatch' (scope, pool)
    batch.shared = true
    scope.graphBatch = batch
    local text = 'local unused = 12\nreturn {' .. ('42,'):rep(300) .. '}'
    if count > 8 then
        text = 'local unused = 12\nreturn {' .. ('42,'):rep(50) .. '}'
    end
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
    local task = ls.task.create()
    local uris = table.move(scope.uris, 1, #scope.uris, 1, {})
    local work = assert(parallel.start(scope, uris, task))
    assert(not work.versions[uris[1]] and work.versions[uris[count]])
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
    other.file:setServerText("require '{}'" % { conflict and 'sample.init' or 'sample' })
    assert(scope:awaitSnapshot(scope.uris[2]))
    assert(not file:isCurrent(doc) and not file:canDelegate())
    local task = ls.task.create()
    local batch = require 'feature.diagnostic.batch'.start(scope, scope.uris, task)
    assert(not batch.worker)
    local reports = { [uri] = assert(batch:collect(file, doc)) }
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
        assert(files[uri][1].name == (conflict and 'sample.init' or 'sample'))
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

-- 两个文件各自看不到冲突，汇总前不能将候选作为完整报告发布。
local function checkModules(name, alias, stale, mode) ---@async
    local scope <close> = ls.scope.create(name, 'file:///' .. name)
    scope:buildRoots({})
    local root, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools.lua')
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
        scope:bindGC(ls.file.setServerText(uri, source))
        assert(scope:awaitSnapshot(uri))
    end
    graphs:start(scope.uris)
    assert(graphs.task):await()
    local gate <close> = ls.task.create()
    local request = mode and holdModuleScan(scope, graphs, gate, entry)
    local task = ls.task.create()
    local uris = table.move(scope.uris, 1, 2, 1, {})
    local batch = require 'feature.diagnostic.batch'.start(scope, uris, task)
    local worker = assert(batch.worker)
    assert(not worker.versions[uris[1]] and worker.versions[uris[2]])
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
        recheckModules(scope, alias)
    end
    task:resolve()
end

checkModules('module-conflict', 'sample.init', false)
checkModules('module-same', 'sample', false)
checkModules('module-open', 'sample.init', true)
checkModules('module-preview', 'sample.init', false, 'ready')
checkModules('module-preview-same', 'sample', false, 'ready')
checkModules('module-preview-cancel', 'sample.init', false, 'cancel')
checkModules('module-preview-opened', 'sample.init', false, 'opened')
checkModules('module-preview-changed', 'sample.init', false, 'changed')
