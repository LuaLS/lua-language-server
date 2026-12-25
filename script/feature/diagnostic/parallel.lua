local nodeCount = require 'parser.shared-snapshot'.nodeCount
local native = require 'luals.native'
local threads = require 'feature.diagnostic.threads'
local inputs = require 'feature.diagnostic.shared-input'

---@class Scope
---@field diagnosticWorker? Feature.Diagnostic.Parallel

---@class Feature.Diagnostic.Output
---@field loads? Feature.ModuleFiles
---@field results table<Uri, Feature.Diagnostic[]>
---@field graphs? table<Uri, integer>
---@field modules table<Uri, true>
---@field observed table<Uri, true>
---@field types? table<Uri, table<string, true>>
---@field files? table<Uri, table<Uri, true>>

---@class Feature.Diagnostic.Parallel
---@field id integer
---@field loads? Feature.ModuleFiles
---@field promise Task
---@field modulePreview? Task
---@field onlyModules? boolean
---@field previewBatch? integer
---@field generation integer
---@field config integer
---@field epoch? integer
---@field onProgress? fun(completed: integer)
---@field versions table<Uri, { slot: integer, graphKey?: integer, accepted?: boolean, previous?: Feature.Diagnostic[], version: integer, session: integer, revision: integer, ast: LuaParser.Ast }>
local Parallel = {}
Parallel.__index = Parallel

Parallel.shutdown = threads.shutdown

local previewBytes = 192 * 1024 * 1024

---@async
---@param scope Scope
---@param batch Scope.GraphBatch?
---@param uris Uri[]
---@param id integer
---@param versions table
---@param count integer
---@param reservation { release?: fun() }
---@return Feature.Diagnostic.Input?
---@return Uri[][]?
local function prepare(scope, batch, uris, id, versions, count, reservation)
    local vm = scope.vm
    local revision = scope.configRevision
    local generation = vm.generation
    if batch and (batch.revision ~= revision or batch.generation ~= generation) then
        log.debug('[Scope] Diagnostic inputs expired before dispatch.')
        return nil
    end
    local distributed = not batch or batch.diagnosticThreads ~= nil
    local step = ls.await.step(16)
    local checkpoint = ls.await.step(1)
    local nodes = 0
    local remoteWeight, localSize = 2, 0
    local candidates = {}
    local sizes = {}
    for _, uri in ipairs(uris) do
        step()
        local doc = scope:getDocument(uri)
        local diagnostic = doc?.diagnostic
        local refresh = diagnostic?.refreshTask
        if refresh and not refresh.resolved and doc?.file:isOpenedByClient() then
            remoteWeight = 3
        end
        local file = batch?.files[uri]
        local ast = vm.files[uri]
        if doc and ast and not doc.file:isOpenedByClient()
        and (not diagnostic or diagnostic:canDelegate(doc))
        and (file?.graph and file.ast == ast or distributed and scope:findRoot(uri)?.kind == 'workspace') then
            candidates[#candidates+1] = uri
            sizes[uri] = nodeCount(ast)
            nodes = nodes + sizes[uri]
        end
    end
    if #candidates < 2 or not batch and (#candidates <= 256 or nodes < 131072) then
        log.debug('[Scope] No diagnostic work to split.')
        return nil
    end
    if distributed then reservation.release = threads.reserve() end
    if batch?.released or generation ~= vm.generation or revision ~= scope.configRevision then return nil end
    local options, published = inputs.prepare(scope, batch, id)
    if not options or not published then return nil end
    checkpoint()
    table.sort(candidates, function (a, b)
        local left, right = sizes[a], sizes[b]
        if left == right then return a < b end
        return left > right
    end)
    checkpoint()
    local weights, queues = {}, {}
    for slot = 1, math.min(count, #candidates) do
        weights[slot], queues[slot] = 0, {}
    end
    for _, uri in ipairs(candidates) do
        step()
        local size, slot = sizes[uri], 1
        for i = 2, #weights do
            if weights[i] < weights[slot] then slot = i end
        end
        if distributed or weights[slot] * 2 < localSize * remoteWeight then
            local doc = scope.documents[uri]
            if not doc then return nil end
            versions[uri] = {
                slot = slot,
                version = doc.version,
                session = doc.file.clientSession,
                ast = published[uri],
                previous = doc.diagnostic?.fullResults,
                revision = vm:diagnosticRevision(uri),
            }
            weights[slot] = weights[slot] + size
        else
            if batch and batch.deferred > 0 then
                checkpoint()
                batch:publishLocal(uri)
            end
            localSize = localSize + size
        end
    end
    -- 每条队列保留工作区原始顺序，前台文档不等待批量检查。
    for _, uri in ipairs(uris) do
        local version = versions[uri]
        if version then
            local queue = queues[version.slot]
            queue[#queue+1] = uri
        end
    end
    local stored, archive = inputs.store(options, vm, distributed, checkpoint)
    if not stored then return nil end
    if batch?.released or generation ~= vm.generation or options.revision ~= scope.configRevision then return nil end
    if archive then
        vm.declarations = archive.names
        vm.fileDeclarations = archive.files
    end
    return options, queues
end

--- 让主线程先完成本地文件，只有取用辅助结果时才等待。
---@async
---@param scope Scope
---@param uris Uri[]
---@param task Task
---@param loads? Feature.ModuleFiles
---@param onlyModules? boolean
---@return Feature.Diagnostic.Parallel?
function Parallel.start(scope, uris, task, loads, onlyModules)
    local batch = scope.diagnosticInput
    local plan = scope.diagnosticPlan
    local id, limit
    if batch then
        scope.diagnosticInput = nil
        batch.expiry?:remove()
        task:bindGC(ls.gc.node(function () batch:release() end))
        id, limit = batch.id, batch.diagnosticThreads or 1
    elseif plan and plan.revision == scope.configRevision and #uris > 256 then
        id, limit = native.beginGraphTransfer(), plan.threads
        task:bindGC(ls.gc.node(function () native.endGraphTransfer(id) end))
    else
        return nil
    end
    ---@type { release?: fun() }
    local reservation = {}
    local guard <close> = ls.gc.node(function () reservation.release?() end)
    local versions = {}
    local prepared, options, queues = pcall(prepare, scope, batch, uris, id, versions, limit, reservation)
    -- 等待线程配额或准备快照时，显式工作区请求可能已经接手，应让整批检查一并返回模块引用。
    if not prepared or not options or not queues
    or onlyModules and (scope.diagnosticDispatch or scope.diagnosticWorker) then
        if not prepared then log.warn(options) end
        if batch then batch:release() else native.endGraphTransfer(id) end
        return nil
    end
    options.collectModules = loads ~= nil
    local scan = loads and require 'feature.diagnostic'.modules.waiting(scope)
    local preview = scan and ls.task.create()
    options.moduleScan = onlyModules and 'only' or preview and 'preview'
    if onlyModules and native.retainGraphData and not scope.vm.diagnosticGraphs then
        local previewBatch = native.beginGraphTransfer()
        task:bindGC(ls.gc.node(function () native.endGraphTransfer(previewBatch) end))
        options.previewBatch = previewBatch
        options.previewBudget = previewBytes // #queues
    end
    local promise = ls.task.create()
    local work = setmetatable({
        previewBatch = options.previewBatch,
        id = id,
        modulePreview = preview,
        onlyModules = onlyModules,
        versions = versions,
        loads = loads,
        promise = promise,
        generation = scope.vm.generation,
        epoch = scope.vm.metaEpoch,
        config = scope.configRevision,
    }, Parallel)
    local ok, err = pcall(threads.launch, options, queues, work, reservation.release)
    if not ok then
        if batch then batch:release() else native.endGraphTransfer(id) end
        promise:cancel()
        preview?:cancel()
        log.warn(err)
        return nil
    end
    reservation.release = nil -- 监护线程退出后再归还名额。
    if batch then batch.files = {} end
    if scan then scan.worker = work end
    if options.lookup and loads then scope.diagnosticWorker = work end
    task:bindGC(ls.gc.node(function ()
        if scope.diagnosticWorker == work then scope.diagnosticWorker = nil end
        work.onProgress = nil
        promise:cancel()
        preview?:cancel()
    end))
    local count = 0
    for _, uri in ipairs(uris) do
        if not versions[uri] then
            count = count + 1
            uris[count] = uri
        end
    end
    local localCount = count
    for _, queue in ipairs(queues) do
        table.move(queue, 1, #queue, count + 1, uris)
        count = count + #queue
    end
    log.info('[Scope] Scheduled {} of {} files on {} temporary diagnostic threads ({}).' % {
        count - localCount, count, #queues, onlyModules and 'modules' or 'diagnostics',
    })
    return work
end

--- 核对辅助线程使用的快照、会话与版本，拒绝已由前台接管的文档。
---@param scope Scope
---@param uri Uri
---@return Document?
function Parallel:currentDocument(scope, uri)
    local version = self.versions[uri]
    if not version then return nil end
    local vm = scope.vm
    local doc = scope:getDocument(uri)
    if not doc or doc.version ~= version.version
    or doc.file.clientSession ~= version.session or doc.file:isOpenedByClient()
    or scope.configRevision ~= self.config or vm.generation ~= self.generation
    or vm.metaEpoch ~= self.epoch or vm:diagnosticRevision(uri) ~= version.revision
    or doc.diagnostic?.fullResults ~= version.previous or doc.diagnostic?:canDelegate(doc) == false
    or vm:getCurrentSnapshot(uri) ~= version.ast then return nil end
    return doc
end

---@param vm VM
---@param output Feature.Diagnostic.Output
local function observe(vm, output)
    if output.types then
        for source, names in pairs(output.types) do
            vm:mergeTypeQueries(source, names)
        end
        for source in pairs(output.observed) do
            vm.observedModules[source] = vm.observedModules[source] or true
        end
        for source, targets in pairs(output.files or {}) do
            for target in pairs(targets) do vm:observeFile(source, target) end
        end
        output.types = nil
        output.files = nil
    end
end

--- 迟到的单文件请求仍能复用已经分派的检查，无需在主线程重建整个项目。
---@async
---@param vm VM
---@return Feature.ModuleFiles?
function Parallel:awaitModules(vm)
    local preview = self.modulePreview
    local wait <close> = not (preview or self.promise).resolved and ls.watch.begin('wait-modules', self.id) or nil
    if preview then
        local modules = preview:await()
        wait?:finish()
        return modules
    end
    ---@type Feature.Diagnostic.Output[]?
    local outputs = self.promise:await()
    wait?:finish()
    if not outputs then return nil end
    local files = {}
    for _, output in ipairs(outputs) do
        if self.onlyModules then
            if not output.loads or vm.generation ~= self.generation or vm.metaEpoch ~= self.epoch then return nil end
            observe(vm, output)
            for uri, key in pairs(output.graphs or {}) do
                self.versions[uri].graphKey = key
            end
        end
        for uri, loads in pairs(output.loads or {}) do files[uri] = loads end
    end
    return files
end

--- 仅接收未被编辑器接管的模块。保留建图结果供连续编辑期间的下一批线程使用。
---@param scope Scope
---@param uri Uri
---@return boolean
function Parallel:acceptModule(scope, uri)
    if not self:currentDocument(scope, uri) then return false end
    local vm = scope.vm
    local key = self.versions[uri].graphKey
    if self.previewBatch and key then
        local ref = native.retainGraphData(self.previewBatch, key, true)
        if ref then
            local graphs = vm.diagnosticGraphs
            if not graphs then
                graphs = {}
                vm.diagnosticGraphs = graphs
                if ls.server then ls.server.pendingFullGC = true end
            end
            graphs[uri] = ref
        end
    end
    return true
end

--- 核对文档会话与语义版本后才接收完整诊断。
---@async
---@param diagnostic Feature.Diagnostic.File
---@return Feature.Diagnostic[]?
function Parallel:receive(diagnostic)
    local uri = diagnostic.uri
    local version = self.versions[uri]
    if not version then return nil end
    local wait <close> = not self.promise.resolved and ls.watch.begin('wait-results', uri) or nil
    ---@type Feature.Diagnostic.Output[]?
    local outputs = self.promise:await()
    wait?:finish()
    if not outputs then return nil end
    local output = outputs[version.slot]
    if not output or not output.results[uri] then return nil end
    local scope = diagnostic.scope
    local vm = scope.vm
    local doc = self:currentDocument(scope, uri)
    if not doc or doc.diagnostic ~= diagnostic then return nil end
    observe(vm, output)
    version.accepted = true
    vm.moduleConsumers[uri] = output.modules[uri]
    if self.loads then
        self.loads[uri] = output.loads?[uri]
        return output.results[uri]
    end
    return diagnostic:acceptResults(doc, output.results[uri])
end

return Parallel
