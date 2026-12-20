local native = require 'luals.native'
local serialization = require 'bee.serialization'
local snapshots = require 'parser.shared-snapshot'

---@class Feature.Diagnostic.Input
---@field checkAllFiles? boolean
---@field collectModules? boolean
---@field moduleScan? 'preview' | 'only'
---@field previewBatch? integer
---@field previewBudget? integer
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
---@field files table<Uri, { snapshot: integer, source: integer, graph?: integer, previewGraph?: string, trusted?: boolean, declarations?: integer }>
---@field lookup? integer
---@field invalid? boolean
---@field uris Uri[]
---@field declarations table<Uri, table<string, integer[]>>
---@field permissions table
---@field shapes? VM.WriteEffect[]

local M = {}

--- 固定整批文件的快照身份。后续版本校验使用实际移交的那一棵树。
---@async
---@param scope Scope
---@param batch Scope.GraphBatch?
---@param id integer
---@return Feature.Diagnostic.Input?
---@return table<Uri, LuaParser.Ast>?
function M.prepare(scope, batch, id)
    local vm, config = scope.vm, scope.config
    local generation, revision = vm.generation, scope.configRevision
    local step = ls.await.step(16)
    local checkpoint = ls.await.step(1)
    ---@type Feature.Diagnostic.Input
    local options = {
        id = id,
        root = ls.env.ROOT_PATH,
        locale = require 'tools.locale'.resolve(),
        name = scope.name,
        uri = scope.uri,
        clientRoot = scope.clientRoot,
        checkAllFiles = scope.checkAllFiles,
        mounts = scope.includeUris,
        revision = revision,
        clientMap = config.clientMap,
        overrides = config.overrides,
        configMap = {},
        roots = {},
        uris = ls.util.getTableKeys(vm.files, true),
        files = {},
        declarations = vm.fileDeclarations,
        permissions = vm.memberPermissions,
        shapes = vm.writeShapes,
    }
    for dir, pack in pairs(config.configMap) do options.configMap[dir] = pack end
    local unavailable = require 'scope.meta-builder'.unavailable
    for i, root in ipairs(scope.roots) do
        options.roots[i] = { kind = root.kind, uri = root.uri, unavailable = unavailable[root.uri] }
    end
    local published = {}
    for _, uri in ipairs(options.uris) do
        step()
        if batch?.released or generation ~= vm.generation or options.revision ~= scope.configRevision then return nil end
        local ast = vm.files[uri]
        local file = batch?.files[uri]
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
        local current = file and file.ast == ast and file or nil
        local snapshot = current?.snapshot
        local source = current?.source
        if not snapshot then
            checkpoint()
            snapshot, source = snapshots.store(id, ast, nil, doc.file:getTransferText())
        end
        if not snapshot or not source then
            log.debug('[Scope] Cannot share diagnostic snapshot for {}.' % { uri })
            return nil
        end
        published[uri] = ast
        local saved = vm.diagnosticGraphs?[uri]
        options.files[uri] = {
            snapshot = snapshot,
            source = source,
            graph = current?.graph or saved and native.storeGraphData(id, saved),
            trusted = trusted,
        }
    end
    return options, published
end

--- 多个读者按名字或文件取声明。目录只保存批次编号，节点列表不随每个线程复制。
---@async
---@param options Feature.Diagnostic.Input
---@param vm VM
---@return boolean
local function storeIndex(options, vm)
    local ids, directory = {}, {}
    local checkpoint = ls.await.step(256)
    for i, uri in ipairs(options.uris) do ids[uri] = i end
    for name, sources in pairs(vm.declarations) do
        local compact = {}
        for uri, nodes in pairs(sources) do
            checkpoint()
            local id = ids[uri]
            if not id then return false end
            compact[id] = nodes
        end
        local key = native.storeGraphData(options.id, serialization.packstring(compact))
        if not key then return false end
        directory[name] = key
    end
    options.lookup = native.storeGraphData(options.id, serialization.packstring(directory))
    return options.lookup ~= nil
end

---@async
---@param options Feature.Diagnostic.Input
---@param vm VM
---@param distributed boolean
---@param checkpoint async fun()
---@return boolean
function M.store(options, vm, distributed, checkpoint)
    local size = 256
    if distributed then
        if not storeIndex(options, vm) then return false end
    elseif #options.uris <= size then
        return true
    end
    local batches = {}
    for first = 1, #options.uris, size do
        checkpoint()
        local chunk = {}
        for i = first, math.min(first + size - 1, #options.uris) do
            local uri = options.uris[i]
            local file, declarations = options.files[uri], options.declarations[uri]
            if distributed then
                if declarations then
                    file.declarations = native.storeGraphData(options.id, serialization.packstring(declarations))
                    if not file.declarations then return false end
                end
                declarations = nil
            end
            chunk[#chunk+1] = { file, declarations }
        end
        local key = native.storeGraphData(options.id, serialization.packstring(chunk))
        if not key then return false end
        batches[#batches+1] = key
    end
    options.files, options.declarations = {}, {}
    options.batches = batches
    return true
end

--- 遍历按完整目录取值，避免只枚举本线程访问过的键。
---@param directory table
---@param read fun(key: string): any
---@return table
function M.view(directory, read)
    return setmetatable({}, {
        __index = function (view, key)
            if not directory[key] then return nil end
            local value = read(key)
            view[key] = value
            return value
        end,
        __pairs = function (view)
            return function (_, key)
                local name = next(directory, key)
                if name then return name, view[name] end
            end
        end,
    })
end

---@param options Feature.Diagnostic.Input
---@param vm VM
---@param report fun()
---@return boolean
function M.open(options, vm, report)
    local index = 0
    for _, key in ipairs(options.batches or {}) do
        local data = native.readGraphData(options.id, key, not options.lookup)
        if not data then return false end
        for _, file in ipairs(serialization.unpack(data)) do
            index = index + 1
            local uri = options.uris[index]
            if not uri then return false end
            options.files[uri], options.declarations[uri] = file[1], file[2]
        end
        report()
    end
    if options.batches and index ~= #options.uris then return false end
    if options.lookup then
        local function read(key)
            local data = native.readGraphData(options.id, key)
            if not data then
                options.invalid = true
                return nil
            end
            return serialization.unpack(data)
        end
        local directory = read(options.lookup)
        if not directory then return false end
        vm.declarations = M.view(directory, function (name)
            local sources = {}
            for id, nodes in pairs(read(directory[name]) or {}) do
                sources[options.uris[id]] = nodes
            end
            return sources
        end)
        vm.fileDeclarations = M.view(options.files, function (uri)
            local key = options.files[uri].declarations
            if key then return read(key) end
        end)
    else
        vm.fileDeclarations = options.declarations
        for uri, declarations in pairs(vm.fileDeclarations) do
            for name, nodes in pairs(declarations) do
                local sources = vm.declarations[name] or {}
                sources[uri] = nodes
                vm.declarations[name] = sources
            end
        end
    end
    return true
end

return M
