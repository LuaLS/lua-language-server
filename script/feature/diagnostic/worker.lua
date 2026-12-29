local native = require 'luals.native'
local serialization = require 'bee.serialization'
local inputs = require 'feature.diagnostic.shared-input'
local snapshots = require 'parser.shared-snapshot'

local maxCachedNodes = 32768

--- 分布式批次只读且没有编辑器会话，文件首次打开前后共用相同的初始版本。
---@param options Feature.Diagnostic.Input
---@param report fun()
---@return Scope?
local function prepare(options, report)
    local scope = ls.scope.create(options.name, options.uri)
    scope.clientRoot = options.clientRoot
    scope.checkAllFiles = options.checkAllFiles
    scope.configRevision = options.revision
    scope.config.clientMap = options.clientMap
    scope.config.overrides = options.overrides
    scope.config:setAddonSettings(options.addonSettings)
    for uri, config in pairs(options.configMap) do
        scope.config.configMap[uri] = config
    end
    scope.includeUris = options.mounts
    scope.config:setRoots(options.clientRoot, options.mounts)
    local unavailable = require 'scope.meta-builder'.unavailable
    for _, item in ipairs(options.roots) do
        unavailable[item.uri] = item.unavailable
        scope.roots[#scope.roots+1] = New 'Scope.Root' (scope, item.kind, item.uri, ls.fs, scope.config)
    end
    scope.typeLibraries = options.typeLibraries
    scope:bindTypeRoots()
    scope.uris = options.uris
    local vm = scope.vm
    if not inputs.open(options, vm, report) then return nil end
    vm.memberPermissions = options.permissions
    vm.writeShapes = options.shapes
    if options.lookup then
        ls.file.all = inputs.fileView(options)
        vm.files = inputs.view(options.files, function (uri)
            local ast = snapshots.read(options.id, options.files[uri].snapshot)
            if not ast then options.invalid = true end
            return ast
        end)
    end
    local initialVersion = require 'scope.document'.version
    local initial = { version = initialVersion, configRevision = scope.configRevision, session = 0 }
    for i, uri in ipairs(options.uris) do
        if i % 64 == 0 then report() end
        local root = scope:findRoot(uri)
        if not root then return nil end
        local file = options.files[uri]
        if options.lookup then
            vm.parseStates[uri] = initial
            vm.fileStates[uri] = initial
        else
            local text
            vm.files[uri], text = snapshots.read(options.id, file.snapshot, true)
            if not vm.files[uri] or not text then return nil end
            local source = ls.file.setServerText(uri, text)
            local version = scope.documents[uri]?.version or initialVersion
            vm:setParseState(uri, version, scope.configRevision, nil, source.clientSession)
            vm.fileStates[uri] = vm.parseStates[uri]
        end
        -- 元编程注册发生在首个查询之前，不能依赖某个线程的访问顺序。
        if file.trusted or root.kind == 'builtin' then
            local ast = vm.files[uri]
            if not ast then return nil end
            if file.trusted then vm.trustedCustomSnapshots[ast] = true end
            if ast.metaBlocks then require 'metaprogram.registry'.update(vm, uri, ast) end
        end
        root.uriSet[uri] = true
    end
    scope:invalidateVisiblePaths()
    scope.ready = true
    scope.loaded = true
    vm:resetValues()
    local transfer = require 'vm.graph-transfer'
    setmetatable(vm.graphs, {
        __index = function (graphs, uri)
            local file = options.files[uri]
            if not file then return nil end
            local data = file.previewGraph
            if data then
                file.previewGraph = nil
                if type(data) == 'userdata' then data = native.openGraphData(data) end
            elseif file.graph then
                data = native.readGraphData(options.id, file.graph, not options.lookup)
            end
            if not data then return nil end
            local graph = transfer.receive(data, options.id, options.lookup ~= nil)
            rawset(graphs, uri, graph)
            return graph
        end,
    })
    return scope
end

--- 暂存是可选优化。图过大、含未展开的列或超出序列化深度时仍可从快照重建。
---@param vm VM
---@param uri Uri
---@param shared boolean
---@return string|userdata?
---@return integer? size
local function packPreview(vm, uri, shared)
    local graph = rawget(vm.graphs, uri)
    if not graph?.flowReady or graph.packedColumns then return nil end
    local ast = vm.files[uri]
    if not ast then return nil end
    local transfer = require 'vm.graph-transfer'
    if shared then
        if #ast.kind >= maxCachedNodes then return nil end
    elseif not transfer.canDefer(ast) then
        return nil
    end
    local ok, bytes = pcall(transfer.pack, graph)
    if not ok or not bytes then return nil end
    -- 线程内暂存与跨批次复用共用同一种编码，预算按实际保存的大小扣减。
    local packed, length = native.packColdData?(bytes)
    return packed or bytes, length or #bytes
end

--- 分布式线程可以从批次重读输入。共享模块仍保留本线程的图，复查需要的结果另存。
---@param scope Scope
---@param options Feature.Diagnostic.Input
---@param uri Uri
---@param preview boolean
---@param saved? table<Uri, integer>
local function releaseFile(scope, options, uri, preview, saved)
    local vm = scope.vm
    local file = options.files[uri]
    if file.trusted or scope:findRoot(uri)?.kind ~= 'workspace' then
        vm:compactGraph(uri)
        return
    end
    local batch, budget = options.previewBatch, options.previewBudget
    if saved and batch and budget and budget > 0 and not file.graph then
        local data, size = packPreview(vm, uri, true)
        if data and size and size <= budget then
            saved[uri] = native.storeGraphData(batch, data)
            options.previewBudget = budget - size
        end
    end
    if vm:hasGraphReferences(uri) then
        vm:compactGraph(uri)
        return
    end
    if preview and not file.graph and rawget(vm.graphs, uri) then
        file.previewGraph = packPreview(vm, uri, false)
        if not file.previewGraph then
            vm:compactGraph(uri)
            return
        end
    end
    local doc = scope.documents[uri]
    if doc then
        require 'class'.flush(doc)
        if native.packColdData and type(doc.file:getTransferContent()) == 'string' then
            local ref = native.retainGraphData(options.id, file.source)
            if ref then doc.file:useSharedText(ref) end
        end
    end
    vm.graphs[uri] = nil
    vm.files[uri] = nil
    vm.fileDeclarations[uri] = nil
end

--- 跨文件求值还会展开队列以外的图，随整轮回收压缩，已压缩的图不重复处理。
---@param vm VM
local function compactDependencies(vm)
    for uri, graph in pairs(vm.graphs) do
        if graph.flowReady and not graph.packedColumns then
            vm:compactGraph(uri)
        end
    end
end

--- 在一次性语义线程中只读本批快照，返回完整文件结果。
---@param bytes string
---@param jobs Uri[]
---@param report fun(completed?: integer)
---@param sendModules fun(files: Feature.ModuleFiles?)
---@param name string
---@return Feature.Diagnostic.Output?
return function (bytes, jobs, report, sendModules, name)
    ---@type Feature.Diagnostic.Input
    local options = serialization.unpack(bytes)
    arg = { [0] = options.root .. '/main.lua', '--locale=' .. options.locale }
    require 'luals'
    ls.threadName = 'diagnostic'
    ls.watch.attach(name)
    local worker <close> = ls.watch.begin('worker', #jobs)
    worker?:stage('prepare', options.uri)
    _G.log = New 'Log' {
        level = 'warn',
        print = function (_, level, _, message)
            io.stderr:write(level, ' ', tostring(message), '\n')
            return true
        end,
    }
    require 'runtime'
    require 'filesystem.sync'
    package.loaded.filesystem = true
    ls.afs = ls.fs
    require 'config'
    require 'scope'
    require 'feature'
    report()
    local scope = prepare(options, report)
    report()
    if not scope then return nil end
    collectgarbage('param', 'pause', 115)
    local vm = scope.vm
    local results = {}
    local diagnostic = require 'feature.diagnostic'
    local loads = options.collectModules and {} or nil
    local saved = options.previewBatch and {} or nil
    local sleeping = false
    ls.await.setSleepWaker(function (delay)
        sleeping = delay == 0
    end)
    local releaseInterval = options.moduleScan == 'only' and 64 or 16
    local nextFull = 0
    local function afterFile(i, uri, completed)
        if not options.lookup then vm:compactGraph(uri) end
        if (i % releaseInterval == 0 or saved and i == #jobs) and vm:releaseValues() then
            if options.lookup then
                local preview = not completed and options.moduleScan == 'preview'
                for j = i - (i - 1) % releaseInterval, i do
                    releaseFile(scope, options, jobs[j], preview, saved)
                end
            end
            if collectgarbage('count') >= nextFull then
                if completed and options.lookup then compactDependencies(vm) end
                collectgarbage('collect')
                nextFull = collectgarbage('count') * 1.35
            else
                collectgarbage('step', 128)
            end
        end
        worker?:stage(completed and 'checked' or 'scanned', i)
        report(completed)
    end
    local co = coroutine.create(function () ---@async
        ls.await.diagnosticBudget(vm.evaluations)
        if options.moduleScan then
            worker?:stage('module-scan')
            local files = diagnostic.modules.preview(scope, jobs, afterFile)
            if options.moduleScan == 'only' then
                loads = files
                return
            end
            if not options.invalid then sendModules(files) end
        end
        for i, uri in ipairs(jobs) do
            worker?:stage('check', uri)
            results[uri] = loads and diagnostic.collect(uri, loads) or ls.feature.diagnostic(uri)
            worker?:stage('cleanup', uri)
            afterFile(i, uri, i)
        end
    end)
    repeat
        if options.invalid or not native.graphTransferActive(options.id) then
            coroutine.close(co)
            return nil
        end
        sleeping = false
        ls.await.beginSlice()
        local ok, err = coroutine.resume(co)
        report()
        if not ok then error(debug.traceback(co, err)) end
        if coroutine.status(co) == 'dead' then break end
        if not sleeping then
            coroutine.close(co)
            return nil
        end
    until false
    if options.invalid then return nil end
    worker?:finish(#jobs)
    local observed = {}
    for uri in pairs(vm.observedModules) do observed[uri] = true end
    return {
        observed = observed,
        results = results,
        loads = loads,
        graphs = saved,
        modules = vm.moduleConsumers,
        types = vm.typeQueries,
        files = vm.fileQueries,
    }
end
