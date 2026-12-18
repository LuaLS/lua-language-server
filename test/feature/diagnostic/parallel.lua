local native = require 'luals.native'
if not native.packSnapshotColumn then return end

local parallel = require 'feature.diagnostic.parallel'
local memory = require 'tools.memory'
local pool = ls.async.create('diagnostic-test', 2, 'parser.worker')

---@async
---@param name string
---@return Scope, Scope.GraphBatch, Task, Feature.Diagnostic.Parallel
local function start(name)
    local scope = ls.scope.create(name, 'file:///' .. name)
    local root = New 'Scope.Root' (scope, 'workspace', scope.uri, ls.fs, scope.config)
    scope.roots[1] = root
    local batch = New 'Scope.GraphBatch' (scope, pool)
    batch.shared = true
    scope.graphBatch = batch
    local text = 'local unused = 12\nreturn {' .. ('42,'):rep(300) .. '}'
    for i = 1, 8 do
        local uri = scope.uri / ('file{}.lua' % { i })
        scope.uris[i] = uri
        root.uriSet[uri] = true
        local file = ls.file.setServerText(uri, i <= 4 and 'break\n' .. text or text)
        scope:bindGC(file)
        assert(scope:awaitSnapshot(uri))
    end
    batch:start(scope.uris)
    assert(batch.task):await()
    assert(scope.diagnosticInput == batch and batch.published == 8)
    local task = ls.task.create()
    local uris = table.move(scope.uris, 1, #scope.uris, 1, {})
    local work = assert(parallel.start(scope, uris, task))
    assert(not work.versions[uris[1]] and work.versions[uris[8]])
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
    local scope <close>, batch, task, work = start('cancel-diagnostic')
    task:cancel()
    assert(work.promise.resolved and not native.graphTransferActive(batch.id))
    parallel.shutdown()
    assert(not memory.snapshot().threads['diagnostic-' .. batch.id])
    assert(scope.vm:getBindings(scope.uris[1]))
end
