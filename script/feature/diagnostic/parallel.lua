local native = require 'luals.native'
local thread = require 'bee.thread'
local channel = require 'bee.channel'
local createChannel = require 'tools.channel'.create
local serialization = require 'bee.serialization'
local memory = require 'tools.memory'

---@class Feature.Diagnostic.Input
---@field collectModules? boolean
---@field previewModules? boolean
---@field batches? integer[]
---@field id integer
---@field name string
---@field uri Uri
---@field root string
---@field locale string
---@field clientRoot Uri
---@field revision integer
---@field clientMap table
---@field overrides table
---@field configMap table
---@field mounts Uri[]
---@field roots { kind: 'workspace'|'library'|'shared'|'builtin'|'client', uri: Uri, unavailable?: table<string, string> }[]
---@field files table<Uri, { snapshot: integer, graph?: integer, trusted?: boolean }>
---@field uris Uri[]
---@field jobs Uri[]
---@field declarations table<Uri, table<string, integer[]>>
---@field permissions table
---@field shapes VM.WriteEffect[]

---@class Feature.Diagnostic.Output
---@field loads? Feature.ModuleFiles
---@field results table<Uri, Feature.Diagnostic[]>
---@field modules table<Uri, true>
---@field observed table<Uri, true>
---@field types? table<Uri, table<string, true>>
---@field files? table<Uri, table<Uri, true>>

---@class Feature.Diagnostic.Parallel
---@field loads? Feature.ModuleFiles
---@field promise Task
---@field modulePreview? Task
---@field generation integer
---@field config integer
---@field epoch? integer
---@field versions table<Uri, { version: integer, session: integer, revision: integer, ast: LuaParser.Ast }>
local Parallel = {}
Parallel.__index = Parallel

---@async
---@param options Feature.Diagnostic.Input
---@param checkpoint async fun()
---@return boolean
local function shareFiles(options, checkpoint)
    local size = 256
    if #options.uris <= size then return true end
    local batches = {}
    for first = 1, #options.uris, size do
        checkpoint()
        local chunk = {}
        for index = first, math.min(first + size - 1, #options.uris) do
            local uri = options.uris[index]
            chunk[#chunk+1] = { options.files[uri], options.declarations[uri] }
        end
        local key = native.storeGraphData(options.id, serialization.packstring(chunk))
        if not key then return false end
        batches[#batches+1] = key
    end
    options.files, options.declarations = {}, {}
    options.batches = batches
    return true
end

---@async
---@param scope Scope
---@param batch Scope.GraphBatch
---@param uris Uri[]
---@param versions table
---@return Feature.Diagnostic.Input?
local function prepare(scope, batch, uris, versions)
    local vm = scope.vm
    local config = scope.config
    if batch.revision ~= scope.configRevision or batch.generation ~= vm.generation then
        log.debug('[Scope] Diagnostic inputs expired before dispatch.')
        return nil
    end
    ---@type Feature.Diagnostic.Input
    local options = {
        id = batch.id,
        root = ls.env.ROOT_PATH,
        locale = require 'tools.locale'.resolve(),
        name = scope.name,
        uri = scope.uri,
        clientRoot = scope.clientRoot,
        mounts = scope.includeUris,
        revision = scope.configRevision,
        clientMap = config.clientMap,
        overrides = config.overrides,
        configMap = {},
        roots = {},
        uris = ls.util.getTableKeys(vm.files, true),
        files = {},
        jobs = {},
        declarations = vm.fileDeclarations,
        permissions = vm.memberPermissions,
        shapes = vm.writeShapes,
    }
    for dir, pack in pairs(config.configMap) do options.configMap[dir] = pack end
    local unavailable = require 'scope.meta-builder'.unavailable
    for i, root in ipairs(scope.roots) do
        options.roots[i] = { kind = root.kind, uri = root.uri, unavailable = unavailable[root.uri] }
    end
    local step = ls.await.step(256)
    local checkpoint = ls.await.step(1)
    for _, uri in ipairs(options.uris) do
        step()
        if batch.released or batch.generation ~= vm.generation or batch.revision ~= scope.configRevision then return nil end
        local ast = vm.files[uri]
        local file = batch.files[uri]
        local doc = scope:getDocument(uri)
        local trusted = vm.trustedCustomSnapshots[ast]
        if not ast or not doc or vm:getCurrentSnapshot(uri) ~= ast then
            log.debug('[Scope] Incomplete diagnostic snapshot for {}.' % { uri })
            return nil
        end
        if not trusted and (ast.metaBlocks or ast.customOffsets) and scope:findRoot(uri)?.kind ~= 'builtin' then
            log.debug('[Scope] Local metaprogram in {}.' % { uri })
            return nil
        end
        local current = file and file.ast == ast
        local snapshot = current and file.snapshot or require 'parser.shared-snapshot'.store(batch.id, ast, nil, doc.text)
        if not snapshot then
            log.debug('[Scope] Cannot share diagnostic snapshot for {}.' % { uri })
            return nil
        end
        options.files[uri] = { snapshot = snapshot, graph = current and file.graph or nil, trusted = trusted }
    end
    local remoteWeight = 2
    local localSize, remoteSize = 0, 0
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
        if options.files[uri]?.graph and doc and vm.files[uri] and not doc.file:isOpenedByClient()
        and (not diagnostic or diagnostic:canDelegate()) then
            candidates[#candidates+1] = uri
            sizes[uri] = #vm.files[uri].kind
        end
    end
    if #candidates < 2 then
        log.debug('[Scope] No diagnostic work to split.')
        return nil
    end
    checkpoint()
    table.sort(candidates, function (a, b)
        local left, right = sizes[a], sizes[b]
        if left == right then return a < b end
        return left > right
    end)
    checkpoint()
    for _, uri in ipairs(candidates) do
        local size = sizes[uri]
        if remoteSize * 2 < localSize * remoteWeight then
            local doc = scope.documents[uri]
            if not doc then return nil end
            versions[uri] = {
                version = doc.version,
                session = doc.file.clientSession,
                ast = vm.files[uri],
                revision = vm:diagnosticRevision(uri),
            }
            remoteSize = remoteSize + size
        else
            if batch.deferred > 0 then
                step()
                batch:publishLocal(uri)
            end
            localSize = localSize + size
        end
    end
    for _, uri in ipairs(uris) do
        if versions[uri] then options.jobs[#options.jobs+1] = uri end
    end
    if not shareFiles(options, checkpoint) then return nil end
    if batch.released or batch.generation ~= vm.generation or batch.revision ~= scope.configRevision then return nil end
    return options
end

local run = [[
local path, name, data, id = ...
package.path = path
local out = require 'bee.channel'.query(name)
local clock = require 'bee.time'.monotonic
local nextReport = 0
local function report()
    local now = clock()
    if now < nextReport then return end
    nextReport = now + 200
    out:push('memory', collectgarbage('count'))
end
local ok, err = xpcall(function ()
    report()
    local response = require 'feature.diagnostic.worker' (data, report, function (files)
        out:push('modules', files)
    end)
    require 'luals.native'.endGraphTransfer(id)
    out:push(true, response)
end, debug.traceback)
if not ok then out:push(false, err) end
]]

local supervise = [[
local source, path, name, data, id = ...
local thread = require 'bee.thread'
local out = require 'bee.channel'.query(name)
out:push('monitor', collectgarbage('count'))
local ok, worker = pcall(thread.create, source, path, name, data, id)
if ok then
    thread.wait(worker)
else
    out:push(false, worker)
end
out:push('closed')
]]

---@type table<string, fun()>
local running = {}

--- 服务退出前撤销未完成的共享读取并等待临时线程退出。
function Parallel.shutdown()
    for _, finish in pairs(running) do finish() end
end

---@param batch Scope.GraphBatch
---@param options Feature.Diagnostic.Input
---@param promise Task
---@param preview? Task
local function launch(batch, options, promise, preview)
    local name = 'diagnostic-' .. batch.id
    local monitor = name .. '-monitor'
    local bytes = serialization.packstring(options)
    local out = assert(createChannel(name))
    local ok, handle = pcall(thread.create, supervise, run, package.path, name, bytes, batch.id)
    if not ok then
        channel.destroy(name)
        error(handle)
    end
    batch.files = {}
    local answered = false
    local timer = ls.timer.loop(0.01, function ()
        local received, success, value = out:pop()
        while received and (success == 'memory' or success == 'monitor') do
            memory.report(success == 'monitor' and monitor or name, value)
            received, success, value = out:pop()
        end
        if not received then return end
        if success == 'modules' then
            if preview and IsValid(preview) then preview:resolve(value) end
            return
        end
        if success == 'closed' then
            running[name]()
            if not answered and IsValid(promise) then promise:resolve(false) end
            return
        end
        answered = true
        if not success then log.warn(value) end
        if IsValid(promise) then promise:resolve(success and value or false) end
    end)
    running[name] = function ()
        running[name] = nil
        preview?:cancel()
        timer:remove()
        batch:release()
        thread.wait(handle)
        memory.report(name)
        memory.report(monitor)
        channel.destroy(name)
    end
end

--- 让主线程先完成本地文件，只有取用辅助结果时才等待。
---@async
---@param scope Scope
---@param uris Uri[]
---@param task Task
---@param loads? Feature.ModuleFiles
---@return Feature.Diagnostic.Parallel?
function Parallel.start(scope, uris, task, loads)
    local batch = scope.diagnosticInput
    if not batch then return nil end
    scope.diagnosticInput = nil
    batch.expiry?:remove()
    task:bindGC(ls.gc.node(function () batch:release() end))
    local versions = {}
    local prepared, options = pcall(prepare, scope, batch, uris, versions)
    if not prepared or not options then
        if not prepared then log.warn(options) end
        batch:release()
        return nil
    end
    options.collectModules = loads ~= nil
    local promise = ls.task.create()
    local scan = loads and require 'feature.diagnostic'.modules.waiting(scope)
    local preview = scan and ls.task.create()
    options.previewModules = preview ~= nil
    local ok, err = pcall(launch, batch, options, promise, preview)
    if not ok then
        batch:release()
        promise:cancel()
        preview?:cancel()
        log.warn(err)
        return nil
    end
    task:bindGC(ls.gc.node(function ()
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
    table.move(options.jobs, 1, #options.jobs, count + 1, uris)
    log.info('[Scope] Scheduled {} of {} files on a temporary diagnostic thread.' % { #options.jobs, #uris })
    local work = setmetatable({
        modulePreview = preview,
        versions = versions,
        loads = loads,
        promise = promise,
        generation = scope.vm.generation,
        epoch = scope.vm.metaEpoch,
        config = scope.configRevision,
    }, Parallel)
    if scan then scan.worker = work end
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
    or doc.diagnostic?:canDelegate() == false
    or vm:getCurrentSnapshot(uri) ~= version.ast then return nil end
    return doc
end

--- 核对文档会话与语义版本后才接收完整诊断。
---@async
---@param diagnostic Feature.Diagnostic.File
---@return Feature.Diagnostic[]?
function Parallel:receive(diagnostic)
    local uri = diagnostic.uri
    if not self.versions[uri] then return nil end
    ---@type Feature.Diagnostic.Output?
    local output = self.promise:await()
    if not output or not output.results[uri] then return nil end
    local scope = diagnostic.scope
    local vm = scope.vm
    local doc = self:currentDocument(scope, uri)
    if not doc or doc.diagnostic ~= diagnostic then return nil end
    if output.types then
        for source, names in pairs(output.types) do
            for name in pairs(names) do vm:observeTypeName(source, name) end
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
    vm.moduleConsumers[uri] = output.modules[uri]
    if self.loads then
        self.loads[uri] = output.loads?[uri]
        return output.results[uri]
    end
    return diagnostic:acceptResults(doc, output.results[uri])
end

return Parallel
