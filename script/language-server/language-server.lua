local class = require 'class'
local completion = require 'language-server.capability.language-features.completion-options'
local transport = require 'transport'
local client    = require 'language-server.language-client'

---@class LanguageServer: Class.Base
---@field settings? table
---@field completionOptions? LSP.CompletionOptions
---@field pendingCompletionOptions? LSP.CompletionOptions
---@field updatingCompletion? boolean
---@field activeUri? Uri
---@field pendingDiagnostics table<Uri, true>
---@field diagnosticRefreshTimer? Timer
---@field refreshingDiagnostics? boolean
---@field pendingFullGC? boolean
---@field idleGCTimer? Timer
---@field savedGC? { pause: integer, stepmul: integer }
---@field releaseSession? fun()
local M = Class 'LanguageServer'

---@type 'starting' | 'initializing' | 'initialized' | 'shutdown'
M.status = 'starting'
M.pullDiagnostics = false

---@class LanguageServer.Options
---@field transport? 'stdio' | 'socket' # 通讯方式，默认为 'stdio'
---@field port? integer # 客户端监听的回环 TCP 端口
---@field localId? integer # 服务端监听的本地套接字编号
---@field workers? integer # 编译线程数，默认为4

function M:__init()
    ---@type table<Uri, string>
    self.workspaceFolderNames = {}
    ---@type Scope[]
    self.scopes = {}
    self.client = client.create()
    self.pendingDiagnostics = {}
end

---@param options? LanguageServer.Options
function M:start(options)
    ---@type LanguageServer.Options
    self.options = options or {}
    log.info('Language Server starting with options: ', ls.inspect(self.options))

    self:startIdleGC()
    self:startTransport()
end

---@private
function M:startTransport()
    self.transport = transport.create()
    self.client:setTransport(self.transport)

    local options = self.options
    if not options.transport or options.transport == 'stdio' then
        self.transport:useStdio()
    elseif options.transport ~= 'socket' then
        os.exit(1)
    end

    ---@async
    ls.await.call(function ()
        if options.transport == 'socket' then
            ls.await.sleep(0)
            local socket = require 'transport.socket'
            local channel, reason
            if options.port then
                channel, reason = socket.connect(options.port)
            elseif options.localId then
                channel, reason = socket.create(options.localId)
            end
            if not channel then
                local message = reason or 'Missing socket endpoint.'
                log.error(message)
                io.stderr:write(message, '\n')
                os.exit(1, true)
            end
            ---@cast channel -nil
            self.transport.io = channel
        end
        for task in self.transport:listen() do
            self:resolveTask(task)
        end
        if options.transport == 'socket' then
            self.transport.io:close()
        end
        if self.status ~= 'shutdown' then
            self:shutdown()
        end
        ls.eventLoop.stop()
    end)
end

local function normalizeDocument(item, folder)
    if type(item) == 'table' and type(item.uri) == 'string' then
        item.uri = folder and ls.uri.normalize(item.uri) or ls.capability.documentUri(item.uri)
    end
end

local function normalizeUris(method, params)
    if type(params) ~= 'table' then
        return
    end
    normalizeDocument(params.textDocument)
    local items
    if method == 'initialize' then
        if type(params.rootUri) == 'string' then
            params.rootUri = ls.uri.normalize(params.rootUri)
        end
        items = params.workspaceFolders
    elseif method == 'workspace/didChangeWorkspaceFolders' then
        for _, folder in ipairs(params.event?.added or {}) do
            normalizeDocument(folder, true)
        end
        items = params.event?.removed
    elseif method == 'workspace/executeCommand' then
        items = params.arguments
    elseif method == '$/psi/view' or method == '$/psi/select' then
        normalizeDocument(params)
    end
    if type(items) == 'table' then
        for _, item in ipairs(items) do
            normalizeDocument(item, method ~= 'workspace/executeCommand')
        end
    end
end

local slowRequests = {
    ['textDocument/hover']          = '正在获取悬浮信息',
    ['textDocument/completion']     = '正在获取补全',
    ['textDocument/signatureHelp']  = '正在获取签名',
    ['textDocument/definition']     = '正在查找定义',
    ['textDocument/declaration']    = '正在查找声明',
    ['textDocument/typeDefinition'] = '正在查找类型定义',
    ['textDocument/implementation'] = '正在查找实现',
}

--- 将编辑器或本地会话请求送入同一能力处理器。
---@param task Task
function M:resolveTask(task)
    task:executeSync(function () ---@async
        local method = task.context.method
        if self.status == 'shutdown' and method ~= 'exit' and method ~= '$/cancelRequest'
        or method == 'initialize' and self.status ~= 'starting'
        or method == 'initialized' and self.status ~= 'initializing' then
            task:reject { code = ls.spec.ErrorCodes.InvalidRequest, message = 'Invalid server state.' }
            return
        end
        local registered = ls.capability.registered[method]
        if not registered then
            task:reject {
                code = ls.spec.ErrorCodes.MethodNotFound,
                message = 'Method not found: ' .. tostring(method),
            }
            return
        end
        local callback = registered.callback
        local options  = registered.options

        if self.status ~= 'initialized' and options.needInitialized then
            task:reject {
                code = ls.spec.ErrorCodes.ServerNotInitialized,
                message = 'Server not initialized.',
            }
            return
        end
        if self.status == 'shutdown' and not options.validAfterShutdown then
            task:reject {
                code = ls.spec.ErrorCodes.InvalidRequest,
                message = 'Server is shut down.',
            }
            return
        end

        local params = task.context.params
        normalizeUris(method, params)
        if (method == 'initialize' or method:match('^textDocument/')) and type(params) ~= 'table'
        or method:match('^textDocument/') and type(params?.textDocument?.uri) ~= 'string' then
            task:reject { code = ls.spec.ErrorCodes.InvalidParams, message = 'Invalid parameters.' }
            return
        end
        local request <close> = ls.watch.begin(method, params?.textDocument?.uri)
        local title = slowRequests[method]
        local progress <close> = title and ls.progress.slow(task, params.textDocument.uri, title)
        if params?.textDocument?.uri and method:match('^textDocument/') and not method:match('^textDocument/did')
        and not ls.file.get(params.textDocument.uri) then
            ls.scope.waitReady(params.textDocument.uri)
        end
        callback(self, params, task)
        request?:finish(task.err and 'rejected' or 'ok')
        if self == ls.server and method == 'shutdown' then ls.watch.stop() end

        task:resolve(nil)
    end)
end

---@param params LSP.InitializeParams
function M:initializing(params)
    assert(self.status == 'starting', 'Invalid server state when initializing: ' .. self.status)
    if self == ls.server and log.path and not ls.args.TEST and not ls.args.LOGFILE
    and log:allowsLevel('info') then
        local path = log.path .. '.watch'
        if ls.watch.start(self, path) then
            log.info('Watchdog log: ', path)
        else
            log.warn('Cannot start watchdog: ', path)
        end
    end
    self.client:initialize(params)
    local document = self.client.capabilities.textDocument
    self.pullDiagnostics = type(document?.diagnostic) == 'table'
                       and not document?.publishDiagnostics
    self.status = 'initializing'
end

--- 建立工作区或单文档作用域，配置响应返回前即可定位打开的文档。
---@param uri Uri
---@param name string
---@param standalone? boolean
---@param group? { root: Uri, name: string, folders: Uri[], refreshing?: boolean }
function M:addFolder(uri, name, standalone, group)
    if not group and not standalone then
        local config = ls.config.create(uri)
        config:loadRC(uri / '.luarc.json')
        local folders = config:get(uri, 'Lua.workspace.folders')
        if #folders == 0 then
            folders = { uri }
        end
        local projects = { root = uri, name = name, folders = folders }
        for _, sub in ipairs(folders) do
            if sub == uri or ls.uri.relativePath(sub, uri) then
                self:addFolder(sub, sub == uri and name or sub:match('[^/]+$'), false, projects)
            end
        end
        return
    end
    for _, scope in ipairs(self.scopes) do
        if scope.uri == uri then
            return
        end
    end
    local scope = ls.scope.create(name, uri, ls.afs)
    scope.onDidReady:on(ls.eventLoop.markBusy)
    scope.standalone = standalone
    if ls.args.SERVE_PATH then scope.checkAllFiles = true end
    if standalone then
        scope.configProject = ls.scope.ignoredProject(uri)
    end
    if group then
        scope.clientRoot = group.root
        scope.config.workspaceFolderNames = self.workspaceFolderNames
        scope.config:setRoots(group.root, {})
        scope.watchClientRoot = group.folders[1] == uri and not ls.util.arrayHas(group.folders, group.root)
        for _, sub in ipairs(group.folders) do
            if ls.uri.relativePath(sub, uri) then
                scope.excludedProjects[#scope.excludedProjects+1] = sub
            end
        end
        scope.refreshProjects = function ()
            if group.refreshing then
                return
            end
            group.refreshing = true
            for i = #self.scopes, 1, -1 do
                local old = self.scopes[i]
                if not old.standalone and old.clientRoot == group.root then
                    table.remove(self.scopes, i)
                    old:remove()
                end
            end
            self:addFolder(group.root, group.name)
            self:reconcileFolders()
        end
    end
    self.scopes[#self.scopes+1] = scope
    scope.onDidLoad:on(function ()
        self:reconcileFolders()
        self:refreshLanguageConfiguration()
        for _, feature in ipairs { 'semanticTokens', 'inlayHint', 'codeLens' } do
            if self.client.capabilities.workspace?[feature]?.refreshSupport then
                self.client:request('workspace/' .. feature .. '/refresh', nil, function () end)
            end
        end
    end)
    ---@async
    ls.await.call(function ()
        if self:loadClientConfig(scope) and class.isValid(scope) then
            scope:reload({})
        end
    end)
end

--- 重新分配仍由客户端打开的文档。
function M:reconcileFolders()
    for i = #self.scopes, 1, -1 do
        local scope = self.scopes[i]
        if scope and scope.standalone then
            local project = ls.scope.ignoredProject(scope.uri)
            if not ls.file.isOpenedByClient(scope.uri) or ls.scope.find(scope.uri) ~= scope
            or scope.configProject ~= project then
                table.remove(self.scopes, i)
                scope:remove()
            elseif project and scope.projectRevision ~= project.configRevision then
                scope:reload({})
            end
        end
    end
    for uri, file in pairs(ls.file.all) do
        if file:isOpenedByClient() and not ls.scope.find(uri) then
            self:addFolder(uri, uri, true)
        end
    end
    completion.refresh(self)
    self:refreshStatusReporting()
end

function M:initialized()
    self.status = 'initialized'
    if self == ls.server and self.transport and not ls.args.TEST then
        local ok, attached, err = pcall(function ()
            return require 'service.host'.attach(self)
        end)
        if not ok or not attached then log.warn('CLI session unavailable:', err or attached) end
    end
    local params = self.client.params
    if self.client.capabilities.workspace?.didChangeConfiguration?.dynamicRegistration then
        self.client:request('client/registerCapability', {
            registrations = { { id = 'lua.configuration', method = 'workspace/didChangeConfiguration' } },
        }, function () end)
    end
    local folders = params.workspaceFolders
    local root = rawget(params, 'rootUri')
    if folders and #folders > 0 then
        for _, folder in ipairs(folders) do
            self.workspaceFolderNames[folder.uri] = folder.name
        end
        for _, folder in ipairs(folders) do
            self:addFolder(folder.uri, folder.name)
        end
    elseif type(root) == 'string' and root ~= '' then
        self:addFolder(root, root)
    end
    if #self.scopes == 0 then
        completion.refresh(self)
    end
end

--- 只接受最后发出的配置请求，错误响应保留最近一次有效设置。
---@async
---@param scope Scope
---@return boolean
function M:loadClientConfig(scope)
    if scope.configProject then
        return true
    end
    if not self.client.capabilities.workspace?.configuration then
        if self.settings then
            scope.config:applyClientConfig(self.settings)
        end
        return true
    end
    scope.clientRevision = (scope.clientRevision or 0) + 1
    local revision = scope.clientRevision
    local name = self.client.params.clientInfo?.name
    local scopeUri = scope.uri
    if name == 'Visual Studio Code' or name == 'Visual Studio Code - Insiders' or name == 'vscode' then
        scopeUri = nil
    end
    local configs = self.client:awaitRequest('workspace/configuration', {
        items = {
            { scopeUri = scopeUri, section = 'Lua' },
            { scopeUri = scopeUri, section = 'files.associations' },
            { scopeUri = scopeUri, section = 'editor.acceptSuggestionOnEnter' },
        },
    })
    if not class.isValid(scope) or scope.clientRevision ~= revision or self.status == 'shutdown' then
        return false
    end
    if type(configs) ~= 'table' then
        return true
    end
    if type(configs[1]) == 'table' then
        scope.config:applyClientConfig(configs[1])
    end
    if type(configs[2]) == 'table' then
        scope.config:setClient('files.associations', configs[2])
    end
    if type(configs[3]) == 'string' then
        scope.config:setClient('editor.acceptSuggestionOnEnter', configs[3])
    end
    return true
end

function M:shutdown()
    assert(self.status ~= 'shutdown', 'Invalid server state when shutting down: ' .. self.status)
    self.releaseSession?()
    self:stopIdleGC()
    self.diagnosticRefreshTimer?:remove()
    self.status = 'shutdown'
    self.transport?:cancelPending(ls.task.getCurrentTask())
    self:refreshStatusReporting()
    ls.progress.clear()
    for _, scope in ipairs(self.scopes) do
        scope:remove()
    end
    self.scopes = {}
    require 'feature.diagnostic.parallel'.shutdown()
end

---@type Encoder.Encoding
M.positionEncoding = nil

---@param self LanguageServer
---@return Encoder.Encoding
---@return boolean
M.__getter.positionEncoding = function (self)
    if not self.client.params then
        return 'utf-16', false
    end
    local legacy = rawget(self.client.capabilities, 'offsetEncoding')
    local clientEncodings = self.client.capabilities.general?.positionEncodings or type(legacy) == 'table' and legacy or {}
    if ls.util.arrayHas(clientEncodings, 'utf-8') then
        return 'utf-8', true
    end
    return 'utf-16', true
end

---@class LanguageServer.API
local API = {}

---@return LanguageServer
function API.create()
    local server = New 'LanguageServer' ()
    return server
end

return API
