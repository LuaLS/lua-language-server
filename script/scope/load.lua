local clientOptions = require 'language-server.initialization-options'
local beefw       = require 'bee.filewatch'
local platform    = require 'bee.platform'.os
local inotify     = platform == 'linux'
local windows     = platform == 'windows'
local bfs         = require 'bee.filesystem'
local metaBuilder = require 'scope.meta-builder'
local class       = require 'class'

---@type table<string, Encoder.Encoding>
local encodings = { utf8 = 'utf-8', ansi = 'ansi', utf16le = 'utf-16-le', utf16be = 'utf-16-be' }

---@param root Scope.Root
---@param uri Uri
---@return string?
---@return integer
local function readSource(root, uri)
    local content = root.fs.read(uri)
    if not content or root.kind == 'builtin' then
        return content, content and #content or 0
    end
    local config = root.config
    for _, scope in ipairs(ls.scope.all) do
        if scope:findRoot(uri) then
            config = scope.config
            break
        end
    end
    local encoding = encodings[config:get(uri, 'Lua.runtime.fileEncoding')]
    if encoding then
        return ls.encoder.decode(encoding, content), #content
    end
    return content, #content
end

---@class Scope
---@field openMatcher? Scope.Root
---@field directoryWatcher? Scope.DirectoryWatch
---@field addonStore? Addon.Store
---@field addonRevisions? table<string, integer|false>
---@field addonIgnores? string[]
---@field typeLibraries? table<string, VM.TypeLibrary>
local Scope = Class 'Scope'

---@class Scope.Root
---@field pendingWatchEvents? integer
---@field libraryIgnores? string[]
---@field openGlob? Glob
---@field typeSources? table<Uri, true>
---@field uriSet table<Uri, true>
---@field private _watcher? bee.filewatch.watch | Scope.DirectoryWatch
---@field watchDirectories? Uri[]
---@field watchedLinks? table<Uri, true>
local Root = Class 'Scope.Root'

---@param scope Scope
---@param kind 'workspace' | 'library' | 'shared' | 'builtin' | 'client'
---@param uri Uri
---@param fs FileSystem
---@param config Config
function Root:__init(scope, kind, uri, fs, config)
    self.scope    = scope
    self.kind     = kind
    self.priority = kind == 'builtin' and -100 or 0
    self.uri      = uri
    self.fs       = fs
    self.config   = config
    self.uriSet   = ls.fs.newMap()
    self.reading  = ls.fs.newMap()
    self._watcher = nil
end

---@param path string
---@return string
local function literalDirectory(path)
    return (path:gsub('[%[%]{},\\]', '\\%0'):gsub('[*?]', '[%0]'))
end

--- 初始化根目录的文件扫描器及忽略规则。
---@param options Scope.Load.Options
function Root:initGlob(options)
    if self.glob then
        return
    end
    local ignores = {}
    if self.kind == 'workspace' then
        for _, path in ipairs(self.scope.addonIgnores or {}) do
            ignores[#ignores+1] = literalDirectory(ls.uri.decodeComponent(path))
        end
        for _, child in ipairs(self.scope.excludedProjects) do
            local path = ls.uri.relativePath(child, self.uri)
            if path then
                ignores[#ignores+1] = '/' .. literalDirectory(ls.uri.decodeComponent(path)) .. '/'
            end
        end
    end
    if options.ignores then
        ls.util.arrayMerge(ignores, options.ignores)
    end
    local ignoreDirs = self.config:get(self.uri, 'Lua.workspace.ignoreDir')
    if ignoreDirs then
        ls.util.arrayMerge(ignores, ignoreDirs)
    end
    if self.libraryIgnores then
        ls.util.arrayMerge(ignores, self.libraryIgnores)
    end
    ignores[#ignores+1] = '.git'
    ignores[#ignores+1] = '.svn'
    ignores[#ignores+1] = '.hg'
    ignores[#ignores+1] = '.DS_Store'
    self.glob = ls.glob.gitignore(ignores)
    self.glob:setOption('root', self.uri)
    self.glob:setInterface('decodeName', ls.uri.decodeComponent)
    self.glob:setOption('ignoreCase', ls.env.IGNORE_CASE)
    self.glob:setInterface('type', function (uri)
        return self.fs.getType(uri)
    end)
    ---@param uri Uri
    ---@return Uri[]?
    local function list(uri)
        if (inotify or windows) and uri ~= self.uri then
            self:_watchDirectory(uri)
        end
        if self.kind == 'builtin' and metaBuilder.generated[uri] then
            return metaBuilder.generated[uri]
        end
        do -- 顺便加载该目录下的 `.luarc.json` 配置文件
            local rcUri = uri / '.luarc.json'
            self.config:loadRC(rcUri)
        end
        return self.fs.getChilds(uri)
    end
    self.glob:setInterface('list', list)

    ---@param uri Uri
    ---@return string[]
    local function patternsFor(uri)
        local patterns = {}
        -- 应用 .gitignore 中定义的规则
        if self.config:get(uri, 'Lua.workspace.useGitIgnore') then
            local ignoreUri = uri / '.gitignore'
            local content = self.fs.read(ignoreUri)
            if content then
                for line in ls.util.eachLine(content) do
                    local path = ls.util.trim(line)
                    if  #path > 0
                    and not ls.util.stringStartWith(path, '#') then
                        patterns[#patterns+1] = path:gsub('[{},]', '\\%0')
                    end
                end
            end
        end
        -- 忽略子模块
        if self.config:get(uri, 'Lua.workspace.ignoreSubmodules') then
            local submoduleUri = uri / '.gitmodules'
            local content = self.fs.read(submoduleUri)
            if content then
                for line in ls.util.eachLine(content) do
                    local trimmedLine = ls.util.trim(line)
                    if ls.util.stringStartWith(trimmedLine, 'path = ') then
                        local path = trimmedLine:sub(8)
                        if #path > 0 then
                            patterns[#patterns+1] = literalDirectory(path)
                        end
                    end
                end
            end
        end
        return patterns
    end
    self.glob:setInterface('patterns', patternsFor)
end

---@alias Scope.Load.Event
---| 'start'
---| 'scanning'
---| 'finding'
---| 'found'
---| 'loading'
---| 'loaded'
---| 'indexing'
---| 'indexed'
---| 'finish'

---@class Scope.Load.Status
---@field scanned integer
---@field found integer
---@field loaded integer
---@field indexed integer
---@field uris Uri[]

---@class Scope.Load.Options
---@field ignores? string[]
---@field watch? boolean

---@alias Scope.Load.Callback fun(event: Scope.Load.Event, status: Scope.Load.Status, uri?: Uri)

--- 扫描并加载指定根目录，报告进度并返回统计。
---@package
---@async
---@param uri Uri
---@param options Scope.Load.Options
---@param callback Scope.Load.Callback
---@return Scope.Load.Status
function Root:load(uri, options, callback)
    self:initGlob(options)

    ---@type Scope.Load.Status
    local status = {
        scanned = 0,
        found = 0,
        loaded = 0,
        indexed = 0,
        uris = {},
    }

    xpcall(callback, log.error, 'start', status)

    ---@async
    local function load()
        self:loadFiles(uri, callback, status)
    end
    ls.util.withDuration(load, function (duration)
        log.info('Load files for "{}:{}" in {%.2f} seconds.' % { self.scope.name, self.kind, duration })
    end)

    xpcall(callback, log.error, 'finish', status)

    return status
end

--- 收集匹配的文件，并等待其快照解析完成。
---@package
---@async
---@param targetUri Uri
---@param callback Scope.Load.Callback
---@param status Scope.Load.Status
function Root:loadFiles(targetUri, callback, status)
    local candidates = {}
    ---@param uri Uri
    local function collect(uri)
        if self.scope.loadCancelled or not class.isValid(self.scope) then
            return
        end
        status.scanned = status.scanned + 1
        xpcall(callback, log.error, 'scanning', status, uri)
        if self.scope:isValidUri(uri) and self.scope:findRoot(uri)?.uri == self.uri then
            candidates[#candidates+1] = uri
        end
    end
    self.glob:scan(targetUri, collect)
    self:selectPreload(candidates, function (uri)
        status.uris[#status.uris+1] = uri
        self.uriSet[uri] = true
        status.found = status.found + 1
        xpcall(callback, log.error, 'finding', status, uri)
    end)
    if self.scope.loadCancelled or not class.isValid(self.scope) or self.scope:findRoot(self.uri) ~= self then
        return
    end
    -- 扫描完成后批量失效 require 缓存（扫描过程中 uriSet 逐渐完整）
    self.scope:invalidateVisiblePaths()
    xpcall(callback, log.error, 'found', status)

    if self.kind == 'workspace' then
        self.scope:beginGraphBatch(#status.uris)
    end
    local loadTasks = {}

    for _, uri in ipairs(status.uris) do
        ---@async
        loadTasks[#loadTasks+1] = function ()
            local content = readSource(self, uri)
            if self.scope.loadCancelled or not class.isValid(self.scope) or self.scope:findRoot(uri) ~= self then
                return
            end
            if content then
                ls.file.setServerText(uri, content)
            end
            status.loaded = status.loaded + 1

            xpcall(callback, log.error, 'loading', status, uri)

            if status.loaded == status.found then
                xpcall(callback, log.error, 'loaded', status)
            end

            ls.await.sleep(0)

            if self.scope.loadCancelled or not class.isValid(self.scope) or self.scope:findRoot(uri) ~= self then
                return
            end
            self.scope:awaitSnapshot(uri)
            status.indexed = status.indexed + 1

            xpcall(callback, log.error, 'indexing', status, uri)
        end
    end

    ls.await.waitAll(loadTasks)

    xpcall(callback, log.error, 'indexed', status)
end

--- 全局待轮询 Root 列表
---@type Scope.Root[]
local watchRoots = {}

--- 登记递归监听无法覆盖的已扫描目录。
---@private
---@param uri Uri
function Root:_watchDirectory(uri)
    local pending = self.watchDirectories
    local watcher = self._watcher or self.scope.directoryWatcher
    if not pending and not watcher then return end
    if windows then
        if self.watchedLinks?[uri] then return end
        local kind = bfs.symlink_status(bfs.path(ls.uri.decode(uri))):type()
        if kind ~= 'junction' and kind ~= 'symlink' then return end
        if self.scope:findRoot(uri) ~= self then return end
        self.watchedLinks = self.watchedLinks or ls.fs.newMap()
        self.watchedLinks[uri] = true
    end
    if pending then
        pending[#pending+1] = uri
    elseif watcher and self.scope:findRoot(uri) == self then
        watcher:add(ls.uri.decode(uri))
    end
end

---启动文件监控，在 load 完成后调用
---@package
function Root:startWatch()
    if self._watcher then
        return
    end
    ---@type bee.filewatch.watch | Scope.DirectoryWatch | nil
    local watcher = self.scope.directoryWatcher
    if not watcher then
        if inotify then
            watcher = require 'scope.inotify'.create()
            self.scope.directoryWatcher = watcher
        else
            watcher = beefw.create()
            watcher:set_recursive(true)
            watcher:set_follow_symlinks(false)
        end
        self._watcher = watcher
        watchRoots[#watchRoots+1] = self
    end
    watcher:add(ls.uri.decode(self.uri))
    for _, uri in ipairs(self.watchDirectories or {}) do
        watcher:add(ls.uri.decode(uri))
    end
    self.watchDirectories = nil
end

---停止文件监控
---@package
function Root:stopWatch()
    if not self._watcher then
        return
    end
    for i = #watchRoots, 1, -1 do
        if watchRoots[i] == self then
            table.remove(watchRoots, i)
            break
        end
    end
    local closing <close> = self._watcher
    self.scope.directoryWatcher = nil
    self.watchedLinks = nil
    self._watcher = nil
end

---轮询一次底层 watcher 事件
---@package
function Root:pollWatch()
    if not self._watcher then
        return
    end
    local watcher = self._watcher
    while watcher and self._watcher == watcher do
        local eventType, nativePath = watcher:select()
        if not eventType or not nativePath then
            break
        end
        local event, path = eventType, nativePath
        self.pendingWatchEvents = (self.pendingWatchEvents or 0) + 1
        ls.await.call(function () ---@async
            local finished <close> = ls.gc.node(function ()
                ---@cast self.pendingWatchEvents integer?~
                self.pendingWatchEvents = self.pendingWatchEvents - 1
            end)
            local root = self.scope.directoryWatcher and self.scope:findRoot(ls.uri.encode(path)) or self
            root:_onWatchEvent(event, path)
        end)
    end
end

---处理单条 bee.filewatch 原始事件
---@package
---@param eventType string
---@param nativePath string
---@async
function Root:_onWatchEvent(eventType, nativePath)
    local uri = ls.uri.encode(nativePath)
    if class.isValid(self.scope) then
        if self.kind == 'client' then
            for _, scope in ipairs(ls.scope.all) do
                if scope.clientRoot == self.uri then
                    require 'metaprogram.resources'.changed(scope, uri)
                end
            end
        end
        if self.scope.refreshProjects and uri:match('/%.luarc%.jsonc?$')
        and ls.fs.parent(uri) == self.scope.clientRoot then
            self.scope.refreshProjects()
            return
        end
        require 'metaprogram.resources'.changed(self.scope, uri)
    end
    if not class.isValid(self.scope) or self.scope:findRoot(uri) ~= self then
        return
    end

    if eventType == 'rename' and self.watchedLinks then
        for link in pairs(self.watchedLinks) do
            if link == uri or ls.uri.relativePath(link, uri) then
                self.scope:reload({})
                return
            end
        end
    end
    if uri == self.scope.overrideUri then
        self.scope:reload({})
        return
    end
    if uri:match('/%.luarc%.jsonc?$') then
        if not self.glob?:check(ls.fs.parent(uri)) then
            self:_onRCEvent(eventType, nativePath, uri)
        end
        return
    end

    if eventType == 'modify' then
        if self.uriSet[uri] and not self.scope.preloadExcluded?[uri] then
            self:refreshFile(uri)
        elseif self.scope.preloadExcluded?[uri] == 'size' then
            local sizes = self.fs.fileSizes?({ uri })
            if class.isValid(self.scope) and self.scope:findRoot(uri) == self
            and (not sizes or sizes[1] >= 0 and not self:tooLarge(uri, sizes[1])) then
                self.scope:reload({})
            end
        end
        return
    end

    if eventType == 'relink' then
        self:_expandDirDelete(uri)
        if not class.isValid(self.scope) or self.scope:findRoot(uri) ~= self then return end
    end

    -- 'rename' 事件：通过 exists + is_directory 区分四种情况
    local bPath = bfs.path(nativePath)
    ---@type 'file' | 'directory' | nil
    local kind
    if bfs.exists(bPath) then
        kind = bfs.is_directory(bPath) and 'directory' or 'file'
    end
    self:syncPath(uri, kind)
end

---按当前路径类型同步文件或目录。
---@package
---@async
---@param uri Uri
---@param kind 'file' | 'directory' | nil
function Root:syncPath(uri, kind)
    if kind then
        -- 出现了：目录 → 扫描新文件；文件 → 直接创建
        if kind == 'directory' then
            self:_expandDirCreate(uri)
        elseif self.uriSet[uri] and not self.scope.preloadExcluded?[uri] then
            self:refreshFile(uri)
        elseif self.scope:isValidUri(uri) and not self.scope:isIgnored(uri)
        and class.isValid(self.scope) and self.scope:findRoot(uri) == self then
            self:_onFileCreate(uri)
        end
    else
        -- 消失了：已知文件 → 删除；未知路径 → 尝试目录展开
        if self.uriSet[uri] then
            self:_onFileDelete(uri)
        else
            self:_expandDirDelete(uri)
        end
    end
end

---处理 `.luarc.json` 变更：重新加载配置，配置变化时重建 scope
---@package
---@param eventType string
---@param nativePath string
---@param uri Uri
function Root:_onRCEvent(eventType, nativePath, uri)
    local json = uri:gsub('%.jsonc$', '.json')
    local changed
    if ls.fs.getType(json) or ls.fs.getType(json .. 'c') then
        changed = self.config:loadRC(json)
    else
        changed = self.config:removeRC(json)
    end
    if changed then
        self.scope:reload({})
    end
end

---目录消失：遍历 uriSet 找前缀匹配的所有已知文件并删除
---@package
---@param dirUri Uri
function Root:_expandDirDelete(dirUri)
    local toDelete = {}
    for uri in pairs(self.uriSet) do
        if ls.uri.relativePath(uri, dirUri) then
            toDelete[#toDelete+1] = uri
        end
    end
    for _, uri in ipairs(toDelete) do
        if not class.isValid(self.scope) or self.scope:findRoot(uri) ~= self then return end
        self:_onFileDelete(uri)
    end
end

---目录出现：用 glob 扫描新目录，将尚未记录的文件加入
---@package
---@param dirUri Uri
---@async
function Root:_expandDirCreate(dirUri)
    if not self.glob then
        return
    end
    self.glob:scan(dirUri, function (uri) ---@async
        if self.scope:isValidUri(uri) and not self.uriSet[uri] and self.scope:findRoot(uri) == self then
            self:_onFileCreate(uri)
        end
    end)
end

---文件出现：写入 ls.file 并记录到 uriSet
---@package
---@param uri Uri
---@async
function Root:_onFileCreate(uri)
    if self:limitPreload() and (not self.uriSet[uri] or self.scope.preloadExcluded?[uri]) then
        if self:preloadFull() then
            if self.scope.preloadExcluded?[uri] == 'count' then return end
            self.scope:reload({})
            return
        end
        if self.scope.preloadExcluded then self.scope.preloadExcluded[uri] = nil end
        self.scope.preloaded = (self.scope.preloaded or 0) + 1
    end
    self.uriSet[uri] = true
    self.scope:invalidateVisiblePaths()
    self:refreshFile(uri)
end

--- 只发布当前监听器对文件发起的最后一次读取结果。
---@async
---@param uri Uri
function Root:refreshFile(uri)
    local ticket = {}
    self.reading[uri] = ticket
    if self:limitPreload() and self.fs.fileSizes then
        local sizes = self.fs.fileSizes({ uri })
        if self.reading[uri] ~= ticket or not class.isValid(self.scope) or self.scope:findRoot(uri) ~= self then
            return
        end
        if sizes and sizes[1] >= 0 and self:tooLarge(uri, sizes[1]) then
            self.reading[uri] = nil
            self.scope:reload({})
            return
        end
    end
    local content, bytes = readSource(self, uri)
    -- Windows 可能在重命名完成前通知新路径，首次打开失败后未必还有修改事件。
    for attempt = 1, 2 do
        if content or self.reading[uri] ~= ticket then
            break
        end
        ls.await.sleep(0.02 * attempt)
        if self.reading[uri] ~= ticket or not class.isValid(self.scope) or self.scope:findRoot(uri) ~= self then
            return
        end
        content, bytes = readSource(self, uri)
    end
    if self.reading[uri] ~= ticket then
        return
    end
    self.reading[uri] = nil
    if content and self.uriSet[uri] and class.isValid(self.scope) and self.scope:findRoot(uri) == self then
        if self:limitPreload() and self:tooLarge(uri, bytes) then
            self.scope:reload({})
            return
        end
        local file = ls.file.setServerText(uri, content)
        if not file:isOpenedByClient() and not self.scope.vm:getCurrentSnapshot(uri) then
            self.scope:awaitSnapshot(uri)
        end
    end
end

---文件消失：从 uriSet 移除并通知 ls.file
---@package
---@param uri Uri
function Root:_onFileDelete(uri)
    if self.scope.preloadExcluded?[uri] then return end
    if self:limitPreload() and self.uriSet[uri] then
        if self.scope.preloadExcluded and self:preloadFull() then
            self.scope:reload({})
            return
        end
        self.scope.preloaded = math.max(0, (self.scope.preloaded or 0) - 1)
    end
    self.reading[uri] = nil
    self.uriSet[uri] = nil
    self.scope:invalidateVisiblePaths()
    local file = ls.file.get(uri)
    if file then
        file:removeByServer()
    end
end

---用磁盘现状核对客户端的文件通知，补足没有监听事件的路径。
---@async
---@param uri Uri
---@param event 'save' | 'create' | 'delete'
function Scope:refreshClientPath(uri, event)
    if not class.isValid(self) or not ls.uri.isFile(uri) then return end
    uri = ls.uri.normalize(uri)
    local root = self:findRoot(uri)
    if not root or root.kind == 'builtin' or uri == root.uri
    or uri:find('/%.%./') or uri:find('/%.%.$') then
        return
    end
    if event == 'save' then
        if self.preloadExcluded?[uri] or not self:isValidUri(uri) then return end
        if root.uriSet[uri] then
            local file = ls.file.get(uri)
            if not file or not file.clientText or file.serverText ~= file.clientText or root.reading[uri] then
                root:refreshFile(uri)
            end
            return
        end
    end
    local kind = self.fs.getType(uri)
    if not class.isValid(self) or self:findRoot(uri) ~= root then return end
    if event == 'save' then
        if kind ~= 'file' or root.uriSet[uri] or self.preloadExcluded?[uri] then return end
    elseif event == 'delete' then
        if kind then return end
    elseif not kind then
        return
    end
    root:syncPath(uri, kind)
end

---轮询所有活跃 Root 的 watcher（供 event loop 调用）
function ls.scope.pollWatchers()
    for _, root in ipairs(watchRoots) do
        root:pollWatch()
    end
end

--- 主动收取文件变更，等待本轮异步读取与配置刷新。
---@async
function ls.scope.flushWatchers()
    ls.scope.pollWatchers()
    for _, root in ipairs(watchRoots) do
        while (root.pendingWatchEvents or 0) > 0 do
            ls.await.sleep(0.005)
        end
    end
end

--- 将配置中的库路径解析为文件 URI。
---@param path string
---@return Uri?
function Scope:resolveLibraryUri(path)
    if path == '' then
        return nil
    end
    if ls.uri.isFile(path) then
        return ls.uri.normalize(path)
    end
    if path:find('^%a+://') then
        return nil
    end
    if  path:find('^%a:[/\\]')
    or  path:find('^[/\\][/\\]')
    or  path:sub(1, 1) == '/' then
        return ls.uri.encode(path)
    end
    if not self.uri then
        return nil
    end
    return ls.uri.normalize(self.uri / path)
end

---@param scope Scope
---@param path string
---@return Uri?
local function libraryPath(scope, path)
    if path:sub(1, 9) ~= '${addons}' then
        return scope:resolveLibraryUri(path)
    end
    local suffix = path:sub(10):gsub('\\', '/')
    if suffix ~= '' and suffix:sub(1, 1) ~= '/' then return nil end
    local options = clientOptions(ls.server?.client?.params)
    local base = options?.addonsPath
    if type(base) ~= 'string' or base == '' then
        base = scope.config.overrides['Lua.addonRepositoryPath']
            or scope.config.clientMap['Lua.addonRepositoryPath']
    end
    local storage = options?.storagePath
    if (type(base) ~= 'string' or base == '') and type(storage) == 'string' and storage ~= '' then
        base = storage:gsub('[/\\]+$', '') .. '/addonManager/addons'
    end
    if type(base) ~= 'string' or base == '' then return nil end
    local root = scope:resolveLibraryUri(base)
    if not root then return nil end
    if suffix == '' or suffix == '/' then return root end
    local parts = { (ls.uri.decode(root):gsub('[/\\]+$', '')) }
    for part in suffix:gmatch('[^/]+') do
        if part == '..' or part:find(':', 1, true) then return nil end
        if part ~= '.' then parts[#parts+1] = part end
    end
    return ls.uri.encode(table.concat(parts, '/'))
end

--- 轮询列表强引用根目录，重建和关闭工作区时都必须注销。
function Scope:stopWatchers()
    for i = #watchRoots, 1, -1 do
        local root = watchRoots[i]
        if root.scope == self then
            root:stopWatch()
        end
    end
end

--- 同步确定打开文档的归属，避免等待扫描期间的编辑进入被忽略的项目。
---@param uri Uri
function Scope:checkOpenedUri(uri)
    local root = self:findRoot(uri)
    local glob = root?.kind == 'workspace' and self.openMatcher?.glob or root?.openGlob
    if glob then
        self.ignoredUris[uri] = glob:check(uri) or nil
    end
end

--- 重建工作区、标准库和配置库的根目录列表。
---@async
---@param options Scope.Load.Options
function Scope:buildRoots(options)
    self:stopWatchers()
    self.roots = {}
    self.includeUris = {}
    local addons = require 'addon.workspace'.prepare(self)

    if self.uri and not self.standalone then
        self.roots[#self.roots+1] = New 'Scope.Root' (self, 'workspace', self.uri, self.fs, self.config)
        self.openMatcher = New 'Scope.Root' (self, 'workspace', self.uri, ls.fs, self.config)
        self.openMatcher:initGlob(options)
        self.ignoredUris = ls.fs.newMap()
    end

    do
        local version = self.config:get(self.uri, 'Lua.runtime.version')
        local metaUri = metaBuilder.compile(version, ls.args.LOCALE, 'utf-8', self.config:get(self.uri, 'Lua.runtime.builtin'))
        self.roots[#self.roots+1] = New 'Scope.Root' (self, 'builtin', metaUri, self.fs, self.config)
        for _, uri in ipairs(metaBuilder.generated[metaUri] or {}) do
            self.ignoredUris[uri] = nil
        end
    end

    local libraries = not self.standalone and self.config:get(self.uri, 'Lua.workspace.library')
    local shared = not self.standalone and self.config:get(self.uri, 'Lua.workspace.shared')
    local fileRoots = not self.standalone and self.config:get(self.uri, 'Lua.workspace.dofileRoots')

    local seen = ls.fs.newMap()
    for _, root in ipairs(self.roots) do
        seen[root.uri] = true
    end

    for _, group in ipairs {
        { 'shared', shared },
        { 'library', libraries },
        { 'library', addons },
        { 'library', fileRoots, search = true },
    } do
        for _, path in ipairs(group[2] or {}) do
            local uri
            if group[1] == 'library' then
                uri = libraryPath(self, path)
            else
                uri = self:resolveLibraryUri(path)
            end
            if uri and not seen[uri] and not (group.search and self:findRoot(uri)) then
                seen[uri] = true
                if self.fs.getType(uri) == 'directory' then
                    self.roots[#self.roots+1] = New 'Scope.Root' (self, group[1], uri, self.fs, self.config)
                    self.includeUris[#self.includeUris+1] = uri
                else
                    log.warn('[Scope] Ignore unavailable directory: {}' % { path })
                end
            end
        end
    end
    ---@type table<string, VM.TypeLibrary>
    local typeLibraries = {}
    local bindings = self.config:getLibraryBindings()
    for _, name in ipairs(ls.util.getTableKeys(bindings, true)) do
        local entry = bindings[name]
        local uri = libraryPath(self, entry.path)
        local root = uri and self:findRoot(uri)
        if root and root.uri == uri then
            typeLibraries[name] = { uri = root.uri, imports = entry.imports }
            if root.kind == 'library' and entry.ignoreDir?[1] then
                root.libraryIgnores = root.libraryIgnores or {}
                ls.util.arrayMerge(root.libraryIgnores, entry.ignoreDir)
            end
        end
    end
    self.typeLibraries = typeLibraries
    self.config:setRoots(self.configProject?.clientRoot or self.clientRoot, self.includeUris)
    for _, root in ipairs(self.roots) do
        if root.libraryIgnores then
            self.config:loadRC(root.uri / '.luarc.json')
            local matcher = New 'Scope.Root' (self, 'library', root.uri, ls.fs, self.config)
            matcher.libraryIgnores = root.libraryIgnores
            matcher:initGlob(options)
            root.openGlob = matcher.glob
        end
    end
    if self.uri and not self.standalone then
        for uri, file in pairs(ls.file.all) do
            if file:isOpenedByClient() then
                self:checkOpenedUri(uri)
            end
        end
    end
    if options.watch ~= false and self.watchClientRoot and self.clientRoot ~= self.uri then
        local client = New 'Scope.Root' (self, 'client', self.clientRoot, self.fs, self.config)
        client:startWatch()
    end
    self:bindTypeRoots()
end

--- 根目录就绪后、装入快照前绑定类型可见性。诊断线程也使用相同的根身份和优先级。
function Scope:bindTypeRoots()
    local libraries = self.typeLibraries or {}
    self.vm.typeLibraries = libraries
    local lists = {}
    for _, name in ipairs(ls.util.getTableKeys(libraries, true)) do
        local item = libraries[name]
        if item?.imports then lists[item.uri] = item.imports end
    end
    if self.uri then lists[self.uri] = self.config:get(self.uri, 'Lua.workspace.imports') end
    for _, root in ipairs(self.roots) do
        local imports = lists[root.uri]
        if imports and root.kind ~= 'builtin' then
            local sources = { [root.uri] = true }
            for _, name in ipairs(imports) do
                if name == '*' then
                    sources = nil
                    break
                end
                local item = libraries[name]
                if item then sources[item.uri] = true end
            end
            root.typeSources = sources
        else
            root.typeSources = nil
        end
    end
    local owners = {} ---@type table<Uri, VM.TypeRoot>
    self.vm:setTypeRootResolver(function (uri)
        if not owners[uri] then
            owners[uri] = self:findRoot(uri) or { priority = 0 }
        end
        return owners[uri]
    end)
end

--- 加载所有根目录，并汇总扫描、加载和索引进度。
---@async
---@param options Scope.Load.Options
---@param callback Scope.Load.Callback
---@return Scope.Load.Status
function Scope:load(options, callback)
    if #self.roots == 0 then
        if self.uri then
            self.config:loadRC(self.uri / '.luarc.json')
        end
        self:buildRoots(options)
    end

    ---@type Scope.Load.Status
    local status = {
        scanned = 0,
        found = 0,
        loaded = 0,
        indexed = 0,
        uris = {},
    }

    xpcall(callback, log.error, 'start', status)

    ---@type Scope.Load.Callback
    local function onRootProgress(event, _, uri)
        if event == 'start' or event == 'finish' then
            return
        end
        if event == 'scanning' then
            status.scanned = status.scanned + 1
        elseif event == 'finding' then
            status.found = status.found + 1
            status.uris[#status.uris+1] = uri
        elseif event == 'loading' then
            status.loaded = status.loaded + 1
        elseif event == 'indexing' then
            status.indexed = status.indexed + 1
        end
        xpcall(callback, log.error, event, status, uri)
    end

    self:beginPreload()
    local roots = self.roots
    for _, root in ipairs(roots) do
        if (inotify or windows) and options.watch ~= false then root.watchDirectories = {} end
        root:load(root.uri, options, onRootProgress)
        -- 加载期间可能已关闭工作区或被下一轮扫描替换。
        if self.loadCancelled or not class.isValid(self) or self.roots ~= roots then
            break
        end
        if options.watch ~= false then
            root:startWatch()
        end
    end

    xpcall(callback, log.error, 'finish', status)

    return status
end
