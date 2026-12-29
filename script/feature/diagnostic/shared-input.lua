local declarationArchive = require 'vm.declaration-archive'
local declarationIndex = require 'vm.declarations'
local native = require 'luals.native'
local serialization = require 'bee.serialization'
local snapshots = require 'parser.shared-snapshot'

---@class Feature.Diagnostic.Input
---@field checkAllFiles? boolean
---@field typeLibraries? table<string, VM.TypeLibrary>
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
---@field addonSettings? table[]
---@field overrides table
---@field configMap table
---@field mounts Uri[]
---@field roots { kind: 'workspace'|'library'|'shared'|'builtin'|'client', uri: Uri, unavailable?: table<string, string> }[]
---@field files table<Uri, { snapshot: integer, source: integer, graph?: integer, previewGraph?: string|userdata, trusted?: boolean, declarations?: integer }>
---@field lookup? integer
---@field invalid? boolean
---@field uris Uri[]
---@field declarations table<Uri, table<string, VM.StoredNodes>>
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
        addonSettings = config.addonSettings,
        overrides = config.overrides,
        configMap = {},
        roots = {},
        typeLibraries = scope.typeLibraries,
        uris = ls.util.getTableKeys(vm.files, true),
        files = {},
        declarations = {},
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
            snapshot, source = snapshots.store(id, ast, nil, doc.file:getTransferContent())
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

---@class Feature.Diagnostic.Archive
---@field names table<string, VM.Declarations>
---@field files table<Uri, table<string, integer[]>>

---@param id integer
---@param values table|userdata
---@return integer?
local function storeData(id, values)
    if type(values) == 'userdata' then return native.storeGraphData(id, values) end
    local bytes = serialization.packstring(values)
    local packed = #bytes >= 1024 and native.packColdData?(bytes)
    return native.storeGraphData(id, packed or bytes)
end

--- 多个读者按名字或文件取声明。目录只保存批次编号，节点列表不随每个线程复制。
---@async
---@param options Feature.Diagnostic.Input
---@param vm VM
---@param archive? Feature.Diagnostic.Archive
---@return boolean
local function storeIndex(options, vm, archive)
    local ids, directory = {}, {}
    local checkpoint = ls.await.step(256)
    local uris = options.uris
    for i, uri in ipairs(uris) do
        ids[uri] = i
        checkpoint()
    end
    local previous, same = nil, false
    ---@async
    ---@param order Uri[]
    ---@return boolean
    local function matches(order)
        if previous == order then return same end
        previous = order
        same = #order == #uris
        if same then
            for i, uri in ipairs(order) do
                checkpoint()
                if uris[i] ~= uri then
                    same = false
                    break
                end
            end
        end
        return same
    end
    for name, sources in pairs(vm.declarations) do
        checkpoint()
        local compact, count = declarationArchive.encode(sources, ids, matches, checkpoint)
        if not compact then return false end
        local key = storeData(options.id, compact)
        if not key then return false end
        directory[name] = key
        if archive then
            local ref
            if count and count >= 16 then
                ref = type(compact) == 'userdata' and compact or native.retainGraphData(options.id, key)
            end
            archive.names[name] = ref and declarationArchive.defer(ref, uris, count) or declarationArchive.open(sources)
        end
    end
    options.lookup = storeData(options.id, directory)
    return options.lookup ~= nil
end

--- 生成线程输入。主线程在校验批次和版本后才能采用新的只读索引。
---@async
---@param options Feature.Diagnostic.Input
---@param vm VM
---@param distributed boolean
---@param checkpoint async fun()
---@return boolean
---@return Feature.Diagnostic.Archive?
function M.store(options, vm, distributed, checkpoint)
    local size = 256
    ---@type Feature.Diagnostic.Archive?
    local archive
    if distributed then
        if #options.uris >= 2048 and native.retainGraphData then
            archive = { names = {}, files = {} }
        end
        if not storeIndex(options, vm, archive) then return false end
    elseif #options.uris <= size then
        for uri, lists in pairs(vm.fileDeclarations) do
            options.declarations[uri] = declarationIndex.transferLists(lists)
        end
        return true
    end
    local batches = {}
    for first = 1, #options.uris, size do
        checkpoint()
        local chunk = {}
        for i = first, math.min(first + size - 1, #options.uris) do
            local uri = options.uris[i]
            local file, lists = options.files[uri], vm.fileDeclarations[uri]
            local declarations
            if lists and distributed then
                local data = declarationArchive.fileData(lists)
                local key = storeData(options.id, data or declarationIndex.transferLists(lists))
                if not key then return false end
                file.declarations = key
                if archive then
                    local ref = not data and native.retainGraphData(options.id, key)
                    archive.files[uri] = ref and declarationArchive.defer(ref) or lists
                end
            elseif lists then
                declarations = declarationIndex.transferLists(lists)
            end
            chunk[#chunk+1] = { file, declarations }
        end
        local key = storeData(options.id, chunk)
        if not key then return false end
        batches[#batches+1] = key
    end
    options.files = {}
    options.batches = batches
    return true, archive
end

--- 沿用源目录的键和迭代状态，读取值时才展开当前条目。
---@param directory table
---@return function
local function enumerate(directory)
    return function (view)
        local step, state, first = pairs(directory)
        return function (_, key)
            local name = step(state, key)
            if name then return name, view[name] end
        end, nil, first
    end
end

--- 只挂到一次性诊断线程的文件目录。首次读取时由 ls.file.create 将路径换成文件对象。
---@param options Feature.Diagnostic.Input
---@return table<Uri, File>
function M.fileView(options)
    local entries = ls.fs.newMap()
    for _, uri in ipairs(options.uris) do entries[uri] = uri end
    return setmetatable({}, {
        __index = function (_, key)
            local uri = entries[key]
            if type(uri) ~= 'string' then return uri end
            local source = options.files[uri].source
            local content = native.packColdData and native.retainGraphData(options.id, source)
                         or native.readGraphData(options.id, source)
            if not content then
                options.invalid = true
                return nil
            end
            local file = ls.file.create(uri)
            file:useSharedText(content)
            return file
        end,
        __newindex = entries,
        __pairs = enumerate(entries),
    })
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
        __pairs = enumerate(directory),
    })
end

---@param options Feature.Diagnostic.Input
---@param vm VM
---@param report fun()
---@return boolean
function M.open(options, vm, report)
    local openLists = declarationIndex.openLists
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
            return openLists(sources)
        end)
        vm.fileDeclarations = M.view(options.files, function (uri)
            local key = options.files[uri].declarations
            local lists = key and read(key)
            if lists then return openLists(lists) end
        end)
    else
        for uri, lists in pairs(options.declarations) do
            local declarations = openLists(lists)
            vm.fileDeclarations[uri] = declarations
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
