local native = require 'luals.native'
local serialization = require 'bee.serialization'

---@param options Feature.Diagnostic.Input
---@param scope Scope
---@param uri Uri
---@return boolean
local function restore(options, scope, uri)
    local vm = scope.vm
    local file = options.files[uri]
    local ast, text = require 'parser.shared-snapshot'.read(options.id, file.snapshot, true)
    if not ast or not text then return false end
    local source = ls.file.setServerText(uri, text)
    local doc = scope:getDocument(uri)
    if not doc then return false end
    vm:setParseState(uri, doc.version, scope.configRevision, nil, source.clientSession)
    vm.fileStates[uri] = vm.parseStates[uri]
    vm.files[uri] = ast
    if file.trusted then vm.trustedCustomSnapshots[ast] = true end
    if ast.metaBlocks then
        require 'metaprogram.registry'.update(vm, uri, ast)
    end
    return true
end

---@param options Feature.Diagnostic.Input
---@param report fun()
---@return Scope?
local function prepare(options, report)
    local scope = ls.scope.create(options.name, options.uri)
    scope.clientRoot = options.clientRoot
    scope.configRevision = options.revision
    scope.config.clientMap = options.clientMap
    scope.config.overrides = options.overrides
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
    scope.uris = options.uris
    local vm = scope.vm
    local index = 0
    for _, key in ipairs(options.batches or {}) do
        local data = native.readGraphData(options.id, key, true)
        if not data then return nil end
        for _, file in ipairs(serialization.unpack(data)) do
            index = index + 1
            local uri = options.uris[index]
            if not uri then return nil end
            options.files[uri], options.declarations[uri] = file[1], file[2]
        end
        report()
    end
    if options.batches and index ~= #options.uris then return nil end
    vm.fileDeclarations = options.declarations
    vm.memberPermissions = options.permissions
    vm.writeShapes = options.shapes
    for uri, declarations in pairs(vm.fileDeclarations) do
        for name, nodes in pairs(declarations) do
            local index = vm.declarations[name] or {}
            index[uri] = nodes
            vm.declarations[name] = index
        end
    end
    for i, uri in ipairs(options.uris) do
        if i % 64 == 0 then report() end
        local root = scope:findRoot(uri)
        if not root or not restore(options, scope, uri) then return nil end
        root.uriSet[uri] = true
    end
    scope:invalidateVisiblePaths()
    scope.ready = true
    scope.loaded = true
    vm:resetValues()
    local transfer = require 'vm.graph-transfer'
    setmetatable(vm.graphs, {
        __index = function (graphs, uri)
            local key = options.files[uri]?.graph
            if not key then return nil end
            local data = native.readGraphData(options.id, key, true)
            if not data then return nil end
            local graph = transfer.receive(data, options.id)
            rawset(graphs, uri, graph)
            return graph
        end,
    })
    return scope
end

--- 在一次性语义线程中只读本批快照，返回完整文件结果。
---@param bytes string
---@param report fun()
---@param sendModules fun(files: Feature.ModuleFiles?)
---@return Feature.Diagnostic.Output?
return function (bytes, report, sendModules)
    ---@type Feature.Diagnostic.Input
    local options = serialization.unpack(bytes)
    arg = { [0] = options.root .. '/main.lua', '--locale=' .. options.locale }
    require 'luals'
    ls.threadName = 'diagnostic'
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
    local sleeping = false
    ls.await.setSleepWaker(function (delay)
        sleeping = delay == 0
    end)
    local nextFull = 0
    local function afterFile(i, uri)
        vm:compactGraph(uri)
        if i % 128 == 0 and vm:releaseValues() then
            if collectgarbage('count') >= nextFull then
                collectgarbage('collect')
                nextFull = collectgarbage('count') * 1.35
            else
                collectgarbage('step', 128)
            end
        end
        report()
    end
    local co = coroutine.create(function () ---@async
        ls.await.diagnosticBudget(vm.evaluations)
        if options.previewModules then
            sendModules(diagnostic.modules.preview(scope, options.jobs, afterFile))
        end
        for i, uri in ipairs(options.jobs) do
            results[uri] = loads and diagnostic.collect(uri, loads) or ls.feature.diagnostic(uri)
            afterFile(i, uri)
        end
    end)
    repeat
        if not native.graphTransferActive(options.id) then
            coroutine.close(co)
            return nil
        end
        sleeping = false
        local ok, err = coroutine.resume(co)
        report()
        if not ok then error(debug.traceback(co, err)) end
        if coroutine.status(co) == 'dead' then break end
        if not sleeping then
            coroutine.close(co)
            return nil
        end
    until false
    local observed = {}
    for uri in pairs(vm.observedModules) do observed[uri] = true end
    return {
        observed = observed,
        results = results,
        loads = loads,
        modules = vm.moduleConsumers,
        types = vm.typeQueries,
        files = vm.fileQueries,
    }
end
