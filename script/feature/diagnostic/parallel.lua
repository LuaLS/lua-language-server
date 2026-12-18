local native = require 'luals.native'
local thread = require 'bee.thread'
local channel = require 'bee.channel'
local serialization = require 'bee.serialization'
local memory = require 'tools.memory'

---@class Feature.Diagnostic.Input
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
---@field results table<Uri, Feature.Diagnostic[]>
---@field modules table<Uri, true>
---@field observed table<Uri, true>
---@field types? table<Uri, table<string, true>>
---@field files? table<Uri, table<Uri, true>>

---@class Feature.Diagnostic.Parallel
---@field promise Task
---@field generation integer
---@field config integer
---@field epoch? integer
---@field versions table<Uri, { version: integer, session: integer, revision: integer, ast: LuaParser.Ast }>
local Parallel = {}
Parallel.__index = Parallel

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
        uris = {},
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
    for uri, ast in pairs(vm.files) do
        local file = batch.files[uri]
        local doc = scope:getDocument(uri)
        local trusted = vm.trustedCustomSnapshots[ast]
        if not doc or vm:getCurrentSnapshot(uri) ~= ast then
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
        options.uris[#options.uris+1] = uri
        options.files[uri] = { snapshot = snapshot, graph = current and file.graph or nil, trusted = trusted }
    end
    table.sort(options.uris)
    local localSize, remoteSize = 0, 0
    local candidates = {}
    for _, uri in ipairs(uris) do
        local doc = scope:getDocument(uri)
        local diagnostic = doc?.diagnostic
        if options.files[uri]?.graph and doc and not doc.file:isOpenedByClient()
        and (not diagnostic or diagnostic:canDelegate()) then
            candidates[#candidates+1] = uri
        end
    end
    if #candidates < 2 then
        log.debug('[Scope] No diagnostic work to split.')
        return nil
    end
    table.sort(candidates, function (a, b)
        local left, right = #vm.files[a].kind, #vm.files[b].kind
        if left == right then return a < b end
        return left > right
    end)
    for _, uri in ipairs(candidates) do
        local size = #vm.files[uri].kind
        if remoteSize < localSize then
            local doc = scope.documents[uri]
            versions[uri] = {
                version = doc.version,
                session = doc.file.clientSession,
                ast = vm.files[uri],
                revision = vm:diagnosticRevision(uri),
            }
            remoteSize = remoteSize + size
        else
            localSize = localSize + size
        end
    end
    for _, uri in ipairs(uris) do
        if versions[uri] then options.jobs[#options.jobs+1] = uri end
    end
    return options
end

local run = [[
local path, name, data = ...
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
    local response = require 'feature.diagnostic.worker' (data, report)
    out:push(true, response)
end, debug.traceback)
if not ok then out:push(false, err) end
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
local function launch(batch, options, promise)
    local name = 'diagnostic-' .. batch.id
    local bytes = serialization.packstring(options)
    local out = channel.create(name)
    local ok, handle = pcall(thread.create, run, package.path, name, bytes)
    if not ok then
        channel.destroy(name)
        error(handle)
    end
    batch.files = {}
    local timer = ls.timer.loop(0.01, function ()
        local received, success, value = out:pop()
        while received and success == 'memory' do
            memory.report(name, value)
            received, success, value = out:pop()
        end
        if not received then return end
        running[name]()
        if not success then log.warn(value) end
        if IsValid(promise) then promise:resolve(success and value or false) end
    end)
    running[name] = function ()
        running[name] = nil
        timer:remove()
        batch:release()
        thread.wait(handle)
        memory.report(name)
        channel.destroy(name)
    end
end

--- 让主线程先完成本地文件，只有取用辅助结果时才等待。
---@param scope Scope
---@param uris Uri[]
---@param task Task
---@return Feature.Diagnostic.Parallel?
function Parallel.start(scope, uris, task)
    local batch = scope.diagnosticInput
    if not batch then return nil end
    scope.diagnosticInput = nil
    batch.expiry?:remove()
    local versions = {}
    local prepared, options = pcall(prepare, scope, batch, uris, versions)
    if not prepared or not options then
        if not prepared then log.warn(options) end
        batch:release()
        return nil
    end
    local promise = ls.task.create()
    local ok, err = pcall(launch, batch, options, promise)
    if not ok then
        batch:release()
        promise:cancel()
        log.warn(err)
        return nil
    end
    task:bindGC(ls.gc.node(function ()
        batch:release()
        promise:cancel()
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
    return setmetatable({
        versions = versions,
        promise = promise,
        generation = scope.vm.generation,
        epoch = scope.vm.metaEpoch,
        config = scope.configRevision,
    }, Parallel)
end

--- 核对文档会话与语义版本后才接收完整诊断。
---@async
---@param diagnostic Feature.Diagnostic.File
---@return Feature.Diagnostic[]?
function Parallel:receive(diagnostic)
    local uri = diagnostic.uri
    local version = self.versions[uri]
    if not version then return nil end
    ---@type Feature.Diagnostic.Output?
    local output = self.promise:await()
    if not output or not output.results[uri] then return nil end
    local scope = diagnostic.scope
    local vm = scope.vm
    local doc = scope:getDocument(uri)
    if not doc or doc.diagnostic ~= diagnostic or doc.version ~= version.version
    or doc.file.clientSession ~= version.session or doc.file:isOpenedByClient()
    or scope.configRevision ~= self.config or vm.generation ~= self.generation
    or vm.metaEpoch ~= self.epoch or vm:diagnosticRevision(uri) ~= version.revision
    or not diagnostic:canDelegate() or vm:getCurrentSnapshot(uri) ~= version.ast then return nil end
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
    return diagnostic:acceptResults(doc, output.results[uri])
end

return Parallel
