local time = require 'bee.time'
local class = require 'class'
local metaBuilder = require 'scope.meta-builder'
require 'file'

---@class Scope: Class.Base, GCHost
---@field refreshProjects? fun()
---@field watchClientRoot? boolean
---@field checkAllFiles? boolean
---@field snapshotThreads? integer
---@field standalone? boolean
---@field configProject? Scope
---@field projectRevision? integer
---@field overrideUri? Uri
---@field loadingProgress? Progress
---@field indexStatus? { indexed: integer, found: integer }
---@field diagnosticDispatch? Task
---@field diagnosticStatus? { current: integer, total: integer, state: string }
---@field loadCancelled? boolean
---@field clientRevision? integer
---@field vm VM
---@field (get) visiblePathCache Scope.VisiblePathCache
---@field (set) visiblePathCache Scope.VisiblePathCache?
local M = Class 'Scope'

---@type Scope[]
ls.scope.all = {}

Extends('Scope', 'GCHost')

local native = require 'luals.native'
require 'scope.graph-batch'

---@type Async.Master?
local snapshotWorker

---@param scope Scope
---@return Async.Master
local function parserPool(scope)
    if not snapshotWorker then
        local threads = scope.snapshotThreads or ls.args.NUM_THREADS
        if math.type(threads) ~= 'integer' or not threads or threads < 1 then
            threads = ls.server and native.beginGraphTransfer and 4 or 2
        end
        snapshotWorker = ls.async.create('snapshot', threads, 'parser.worker')
    end
    return assert(snapshotWorker)
end

--- 大工程可单独共享快照。关闭自动工作区诊断时，按需查询模块引用。
---@param count integer
function M:beginGraphBatch(count)
    if not native.beginGraphTransfer or self.graphBatch or not self.loadingProgress
    or self.standalone or count < 32 then
        return
    end
    local shared = ls.server and native.packSnapshotColumn and self.config:get(self.uri, 'Lua.diagnostics.enable')
               and self.config:get(self.uri, 'Lua.diagnostics.workspaceRate') >= 100
    local onDemand = self.config:get(self.uri, 'Lua.diagnostics.workspaceDelay') < 0
    if onDemand and (not shared or count <= 256) then return end
    local pool = parserPool(self)
    if pool.num > 1 then
        local batch = New 'Scope.GraphBatch' (self, pool)
        self.graphBatch = batch
        if shared then batch.shared = true end
        batch.onDemand = onDemand
    end
end

---@type table<Document, { version: integer, revision: integer, task: Task }>
local parsing = ls.util.weakKTable()

M.activeCompletions = 0

---@return GCNode
function M:beginCompletion()
    self.activeCompletions = self.activeCompletions + 1
    return ls.gc.node(function ()
        self.activeCompletions = self.activeCompletions - 1
    end)
end

--- 文件是否已加载完毕（扫描 + 读取）。
M.loaded = false
--- loaded 且所有文件均已索引后才会为 true。
M.ready = false

---@type Feature.Diagnostic.Scope?
M.diagnostic = nil

---@alias Scope.VisiblePathCache {
---    fingerprint?: string,
---    moduleGeneration?: integer,
---    missGeneration?: integer,
---    byFile?: table<Scope.Root, table<string, Uri[]>>,
---    byFolder?: table<Scope.Root, table<string, Uri[]>>,
---    misses?: table<string, true>,
---    metaNames: table<Uri, string>,
---    metaModules: table<string, {uris: Uri[], searchers: string[]}>,
---    data: table<Uri, {name: string, searcher: string}[]>,
---    modules?: table<string, {uris: Uri[], searchers: string[]}>,
---}

--- 反向模块路径缓存，文件集变更时随 scope 缓存清除。
---@type Scope.VisiblePathCache
M.visiblePathCache = nil

---@param self Scope
---@return Scope.VisiblePathCache
---@return boolean cache
M.__getter.visiblePathCache = function (self)
    return { data = {}, metaNames = {}, metaModules = {} }, true
end

---@param name string
---@param uri Uri
---@param fs? FileSystem
function M:__init(name, uri, fs)
    self.name = name
    self.uri = uri
    self.fs  = fs or ls.fs
    self.scope = self
    table.insert(ls.scope.all, self)

    ---@type Uri[]
    self.includeUris = {}
    ---@type table<Uri, true>
    self.apiDocuments = {}
    ---@type Scope.Root[]
    self.roots = {}
    ---@type Config
    self.config = ls.config.create(self.uri)
    self.clientRoot = uri
    self.excludedProjects = {}
    self.ignoredUris = ls.fs.newMap()

    ---@type Uri[]
    self.uris = {}
    ---@type table<Uri, Document?>
    self.documents = {}

    self.wordIndex = New 'Scope.WordIndex' (self)

    self.configRevision = 0
    self.vm = ls.vm.create(true, function (name, callUri)
        local uris = self:searchFiles(name, callUri)
        return uris[1]
    end)
    self.vm.metaScope = self
    self.onDidLoad  = ls.sevent.create()
    self.onDidReady = ls.sevent.create()
end

function M:__del()
    self.graphBatch?:cancel()
    self.diagnosticInput?:release()
    self:stopWatchers()
    self.addonStore?:close()
    self.loadingProgress?:remove()
    ls.util.arrayRemove(ls.scope.all, self)
    self.onDidReady:fire(self)
    for uri, document in pairs(self.documents) do
        Delete(document)
        local other = ls.scope.find(uri)
        if not other or not other.documents[uri] then
            ls.file.removeByServer(uri)
        end
    end
end

function M:__close()
    self:remove()
end

---@param options Scope.Load.Options
function M:reload(options)
    self.graphBatch?:cancel()
    self.diagnosticInput?:release()
    self.loadingProgress?:remove()
    self.loadCancelled = false
    self.configRevision = self.configRevision + 1
    local revision = self.configRevision
    for uri, document in pairs(self.documents) do
        document:clearCompletionView()
        self.vm:setParseState(uri, document.version, self.configRevision, nil, document.file.clientSession)
    end
    self.loaded = false
    self.ready  = false
    ---@async
    ls.await.call(function ()
        if self.configProject then
            local project = self.configProject
            self.projectRevision = project.configRevision
            self.config = ls.config.create(project.uri)
            for key, value in pairs(project.config.clientMap) do
                self.config.clientMap[key] = value
            end
            self.config.overrides = project.config.overrides
            self.config:setRoots(project.clientRoot, {})
        elseif ls.args.CONFIGPATH ~= '' then
            self.overrideUri = self:resolveLibraryUri(ls.args.CONFIGPATH)
            local override = self.overrideUri
            if override then
                self.config:loadOverride(override)
            end
        end
        if self.uri and (not self.standalone or self.configProject) then
            local current = self.configProject and ls.fs.parent(self.uri) or self.uri
            while current do
                local rc = current / '.luarc.json'
                if ls.fs.getType(rc) or ls.fs.getType(rc .. 'c') then
                    self.config:loadRC(rc)
                else
                    self.config:removeRC(rc)
                end
                if current == (self.configProject?.clientRoot or self.clientRoot) then
                    break
                end
                local parent = ls.fs.parent(current)
                if parent == current then
                    break
                end
                current = parent
            end
        end
        if not class.isValid(self) or self.configRevision ~= revision then
            return
        end
        self:buildRoots(options)
        if not class.isValid(self) or self.configRevision ~= revision then
            return
        end

        local startTime = time.monotonic()
        local prog <close> = ls.progress.create(self.uri, ('正在加载工作区: %s'):format(self.name), 0.5)
        self.loadingProgress = prog
        local release <close> = ls.gc.node(function ()
            local batch = self.graphBatch
            if batch and batch.revision == revision and not batch.task then batch:cancel() end
        end)
        prog:onCancel(function ()
            if class.isValid(self) and self.configRevision == revision then
                self.graphBatch?:cancel()
                self.loadCancelled = true
                self.loaded = true
                self:checkReady()
            end
        end)
        local result = self:load(options, function (event, status, uri)
            self.indexStatus = status
            if event == 'start' then
                log.info('[Scope] Start loading: {}' % { self.name })
                return
            end
            if event == 'finding' then
                log.debug('[Scope]({}) Found file({}): {}' % { self.name, status.found, uri })
                return
            end
            if event == 'found' then
                log.info('[Scope]({}) Found {} files in {%.3f} seconds.' % { self.name, status.found, (time.monotonic() - startTime) / 1000 })
                prog:setMessage(('%d/%d'):format(status.indexed, status.found))
                return
            end
            if event == 'loading' then
                log.debug('[Scope]({}) Loading file({}/{}): {}' % { self.name, status.loaded, status.found, uri })
                return
            end
            if event == 'loaded' then
                log.info('[Scope]({}) Loaded {} files in {%.3f} seconds.' % { self.name, status.loaded, (time.monotonic() - startTime) / 1000 })
                return
            end
            if event == 'indexing' then
                log.debug('[Scope]({}) Indexing file({}/{}): {}' % { self.name, status.indexed, status.loaded, uri })
                return
            end
            if event == 'indexed' then
                log.info('[Scope]({}) Indexed {} files in {%.3f} seconds.' % { self.name, status.indexed, (time.monotonic() - startTime) / 1000 })
                prog:setMessage(('%d/%d'):format(status.indexed, status.found))
                return
            end
            if event == 'finish' then
                log.info('[Scope] Finished loading: {} in {%.3f} seconds.' % { self.name, (time.monotonic() - startTime) / 1000 })
                prog:remove()
                return
            end
        end)
        if not class.isValid(self) or self.configRevision ~= revision then
            return
        end
        self.loadingProgress = nil
        self.indexStatus = nil
        if self.loadCancelled then
            return
        end
        local retained = ls.util.arrayToHash(result.uris)
        for uri, document in pairs(self.documents) do
            if not retained[uri] and not self.apiDocuments[uri]
            and (self.ignoredUris[uri] or self.preloadExcluded?[uri] or not document.file:isOpenedByClient()) then
                if self.ignoredUris[uri] or not document.file:isOpenedByClient() then
                    Delete(document)
                    self.vm:publish(uri, nil)
                    self.wordIndex:markRemoved(uri)
                end
                local owned = false
                for _, other in ipairs(ls.scope.all) do
                    if other ~= self and other.documents[uri] and not other.preloadExcluded?[uri] then
                        owned = true
                        break
                    end
                end
                if not owned then
                    ls.file.removeByServer(uri)
                end
            end
        end
        if self.standalone then
            self:getDocument(self.uri)
        else
            for uri, file in pairs(ls.file.all) do
                if file:isOpenedByClient() and not retained[uri] and self:testUri(uri) then
                    self:awaitSnapshot(uri)
                    if not class.isValid(self) or self.configRevision ~= revision then
                        return
                    end
                end
            end
        end
        self.uris = result.uris
        self.graphBatch?:start(result.uris)
        self.loaded = true
        self:checkReady()
        ls.scope.onDidLoad:fire(self)
        self.onDidLoad:fire(self)
    end)
end

---@return boolean
function M:checkReady()
    if not self.loaded or self.ready then
        return self.ready
    end
    self.ready = true
    ls.scope.onDidReady:fire(self)
    self.onDidReady:fire(self)
    return true
end

--- 判断源码是否属于单独注册的嵌套工作区。
---@param uri Uri
---@return boolean
function M:isNestedProject(uri)
    for _, child in ipairs(self.excludedProjects) do
        if uri == child or ls.uri.relativePath(uri, child) then
            return true
        end
    end
    return false
end

--- 查询文件在当前项目中的归属。
---@param uri Uri
---@return 'workspace' | 'include' | nil
function M:testUri(uri)
    if self.apiDocuments[uri] then
        return 'include'
    end
    if self.ignoredUris[uri] then
        return nil
    end
    local root = self:findRoot(uri)
    if root then
        return root.kind == 'workspace' and 'workspace' or 'include'
    end
    if self.uri and not self:isNestedProject(uri) then
        if self.uri == uri or ls.uri.relativePath(uri, self.uri) then
            return 'workspace'
        end
    end
    for _, iuri in ipairs(self.includeUris) do
        if iuri == uri or ls.uri.relativePath(uri, iuri) then
            return 'include'
        end
    end
    return nil
end

---@param uri Uri
---@return string?
function M:getRelativePath(uri)
    if not self.uri then
        return nil
    end
    return ls.uri.relativePath(uri, self.uri)
end

---@param uri Uri
---@return Document?
function M:getDocument(uri)
    if self.ignoredUris[uri] then
        return nil
    end
    local file = ls.file.get(uri)
    if not file or self.preloadExcluded?[uri] and not file:isOpenedByClient() then
        return nil
    end
    if self.preloadExcluded then self:trackPreloadOpen(uri, true) end
    local document = self.documents[file.uri]
    if not document then
        ---@type Document
        document = New 'Document' (file, self)
        self.documents[file.uri] = document
        document:bindGC(function ()
            self.documents[file.uri] = nil
        end)
    end
    return document
end

--- 获取当前版本的 AST 快照，尚未解析时等待解析。
---@async
---@param uri Uri
---@return LuaParser.Ast?
function M:awaitSnapshot(uri)
    local document = self:getDocument(uri)
    if not document then
        return nil
    end
    document:clearCompletionView()
    if not self:awaitSyntaxSnapshot(uri) then
        return nil
    end
    self.vm:publishPreparedSnapshot(uri)
    return self.vm:getCurrentSnapshot(uri)
end

--- 等待解析，不切换连续补全持有的语义版本。
---@async
---@param uri Uri
---@return LuaParser.Ast?
function M:awaitSyntaxSnapshot(uri)
    local document = self:getDocument(uri)
    if not document then
        return nil
    end
    local version = document.version
    local configRevision = self.configRevision
    self.vm:setParseState(uri, version, configRevision, nil, document.file.clientSession)
    local snapshot = self.vm:getSyntaxSnapshot(uri)
    if snapshot then
        return snapshot
    end
    local pool = parserPool(self)
    -- 前台请求和文件监听共享解析任务，取消一个等待者不影响其他等待者。
    local pending = parsing[document]
    if ls.tracy then
        ls.tracy.message((pending and 'snapshot.wait ' or 'snapshot.request ') .. version)
    end
    if not pending then
        local task = ls.task.create()
        pending = { version = version, revision = configRevision, task = task }
        parsing[document] = pending
        ---@async
        task:executeSync(function ()
            local release <close> = ls.gc.node(function ()
                if parsing[document] == pending then
                    parsing[document] = nil
                end
            end)
            local text = document.text
            local batch = self.graphBatch
            local retain = batch and not batch.task and not document.file:isOpenedByClient()
                       and self:findRoot(uri)?.kind == 'workspace'
            self.vm:prepareSnapshot(retain and batch or pool, uri, {
                uri = retain and uri or nil,
                text = text,
                version = version,
                configRevision = configRevision,
                options = document.file.binary and { binary = true } or self:makeCompileOptions(uri),
            }, metaBuilder.isTrustedPackageSource(uri, text))
        end)
    end
    pending.task:await()
    if not class.isValid(self) or not class.isValid(document)
    or document.version ~= version or self.configRevision ~= configRevision then
        return nil
    end
    -- 不同版本只排队等待。唤醒时过时的请求已退出，最新版本发起或加入下一次解析。
    if pending.version ~= version or pending.revision ~= configRevision then
        return self:awaitSyntaxSnapshot(uri)
    end
    return self.vm:getSyntaxSnapshot(uri)
end

--- 根据配置构建 parser 编译选项
---@param uri Uri
---@return LuaParser.CompileOptions?
function M:makeCompileOptions(uri)
    local options = {}

    local version = self.config:get(uri, 'Lua.runtime.version')
    if version == 'LuaJIT' then
        options.version = 'Lua 5.1'
        options.jit = true
        if self.config:get(uri, 'Lua.runtime.enableLuaJITExtensions') then
            options.enableLuaJITExtensions = true
        end
    elseif version and version ~= 'Lua 5.5' then
        options.version = version
    end

    if self.config:get(uri, 'Lua.runtime.unicodeName') then
        options.unicodeName = true
    end

    local environment = self.config:get(uri, 'Lua.runtime.environment')
    if environment and environment ~= '' then
        options.environment = environment
    end
    if self.config:get(uri, 'Lua.runtime.optionalChainMode') == 'falsy' then
        options.optionalChainFalsy = true
    end
    local symbols = self.config:get(uri, 'Lua.runtime.nonstandardSymbol')
    if type(symbols) == 'table' and #symbols > 0 then
        options.nonestandardSymbols = symbols
    end

    if not next(options) then
        return nil
    end
    return options
end

--- 返回包含该文件的最具体根目录。
---@param uri Uri
---@return Scope.Root?
function M:findRoot(uri)
    local owner
    for _, root in ipairs(self.roots) do
        if  (root.kind ~= 'workspace' or not self:isNestedProject(uri))
        and (not owner or #root.uri > #owner.uri)
        and (root.uri == uri or ls.uri.relativePath(uri, root.uri)) then
            owner = root
        end
    end
    return owner
end

---@async
---@param uri Uri
---@return boolean
function M:isIgnored(uri)
    if self.configProject and uri == self.uri then
        return true
    end
    local root = self:findRoot(uri)
    if root?.kind == 'builtin' then
        local workspace = self.roots[1]
        if workspace?.kind == 'workspace' then
            if ls.uri.relativePath(uri, workspace.uri) then
                root = workspace
            end
        end
    end
    if not root or not root.glob then
        return false
    end
    return root.glob:check(uri)
end

---@param uri Uri
---@return boolean
function M:isValidUri(uri)
    if ls.util.stringEndWith(uri, '.lua') then
        return true
    end
    local associations = self.config:get(uri, 'files.associations')
    for pattern, language in pairs(associations or {}) do
        if language == 'lua' then
            local glob = ls.glob.glob(pattern, { ignoreCase = ls.env.IGNORE_CASE })
            if glob:check(self:getRelativePath(uri) or uri) then
                return true
            end
        end
    end
    return false
end

---@param encoding Encoder.Encoding
---@return Scope.LSPConverter
function M:makeLSPConverter(encoding)
    return New 'Scope.LSPConverter' (self, encoding)
end

function M:remove()
    Delete(self)
end

--- 统计各工作区 VM 已发布的快照，不包含正在解析或等待发布的版本。
---@return integer
function ls.scope.countSnapshots()
    local count = 0
    for _, scope in ipairs(ls.scope.all) do
        count = count + ls.util.countTable(scope.vm.files)
    end
    return count
end

---@param name string
---@param uri Uri
---@param fs? FileSystem
---@return Scope
function ls.scope.create(name, uri, fs)
    return New 'Scope' (name, uri, fs)
end

local contexts = ls.fs.newMap()

--- 查找为独立文件提供配置的最内层项目。
---@param uri Uri
---@return Scope?
function ls.scope.ignoredProject(uri)
    local project
    for _, scope in ipairs(ls.scope.all) do
        if scope.ignoredUris[uri] and (not project or #scope.uri > #project.uri) then
            project = scope
        end
    end
    return project
end

--- 在已挂载共享文件的项目中切换当前编辑上下文。
---@param uri Uri
---@param root Uri
---@return boolean
function ls.scope.selectContext(uri, root)
    local selected
    for _, scope in ipairs(ls.scope.all) do
        if scope:testUri(uri) == 'workspace' and not scope.standalone then
            return false
        end
        if scope.uri == root and scope:testUri(uri) == 'include' then
            selected = scope
        end
    end
    if not selected then
        return false
    end
    contexts[uri] = root
    return true
end

--- 查找直接所属的项目或已选中的编辑上下文。
---@param uri Uri
---@return Scope?
function ls.scope.find(uri)
    local owner, included, single
    for _, scope in ipairs(ls.scope.all) do
        local kind = scope:testUri(uri)
        if kind == 'workspace' then
            if scope.standalone then
                single = scope
            elseif not owner or #scope.uri > #owner.uri then
                owner = scope
            end
        elseif kind == 'include' then
            if not included or contexts[uri] == scope.uri then
                included = scope
            end
        end
    end
    return owner or included or single
end

---@async
---@param uri Uri
function ls.scope.waitReady(uri)
    if test then
        return
    end
    local scope = ls.scope.find(uri)
    if not scope or scope.ready then
        return
    end
    ls.await.yield(function (resume)
        scope.onDidReady:once(resume)
    end)
end

---@param uri Uri
---@return Document?
---@return Scope?
function ls.scope.findDocument(uri)
    local scope = ls.scope.find(uri)
    if not scope then
        return nil
    end
    local doc = scope:getDocument(uri)
    if not doc then
        return nil
    end
    return doc, scope
end

function ls.scope.watchFiles()
    ls.timer.loop(1, ls.scope.pollWatchers)

    local function update(scope, uri)
        if scope.preloadExcluded?[uri] and not ls.file.isOpenedByClient(uri) then
            scope:trackPreloadOpen(uri, false)
            local document = scope.documents[uri]
            if document then
                Delete(document)
                scope.vm:publish(uri, nil)
                scope.wordIndex:markRemoved(uri)
            end
            return
        end
        scope.wordIndex:markDirty(uri)
        local document = scope:getDocument(uri)
        if not document then
            return
        end
        local function refresh()
            if not class.isValid(document) or not class.isValid(scope) then
                return
            end
            if document.completionView and scope.activeCompletions > 0 then
                document.completionTimer = ls.timer.wait(0.05, refresh)
                return
            end
            document.completionTimer = nil
            ---@async
            ls.await.call(function ()
                scope:awaitSnapshot(uri)
            end)
        end
        document.completionTimer?:remove()
        document.completionTimer = nil
        if document.completionView and document.file:isOpenedByClient() then
            document.completionTimer = ls.timer.wait(0.3, refresh)
        else
            refresh()
        end
    end

    ls.file.onDidChange:on(function (uri)
        local owner = ls.scope.find(uri)
        for _, scope in ipairs(ls.scope.all) do
            if scope == owner or scope.documents[uri] then
                update(scope, uri)
                if scope ~= owner and scope.ready then
                    scope.diagnostic?:schedule(ls.file.isOpenedByClient(uri) and 'OnChange' or 'OnSave')
                end
            end
        end
    end)

    ls.file.onDidRemove:on(function (uri)
        for _, scope in ipairs(ls.scope.all) do
            scope:trackPreloadOpen(uri, false)
            if scope.vm.files[uri] or scope.documents[uri] then
                scope.wordIndex:markRemoved(uri)
                scope.vm:publish(uri, nil)
            end
        end
    end)

end
