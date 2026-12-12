local transport = require 'transport'
local client    = require 'language-server.language-client'

---@class LanguageServer: Class.Base
local M = Class 'LanguageServer'

---@type 'starting' | 'initializing' | 'initialized' | 'shutdown'
M.status = 'starting'
M.pullDiagnostics = false

---@class LanguageServer.Options
---@field transport? 'stdio' | 'socket' # 通讯方式，默认为 'stdio'
---@field port? integer # 当 transport 为 'socket' 时使用的端口
---@field workers? integer # 编译线程数，默认为4

function M:__init()
    ---@type Scope[]
    self.scopes = {}
    self.client = client.create()
end

---@param options? LanguageServer.Options
function M:start(options)
    ---@type LanguageServer.Options
    self.options = options or {}
    log.info('Language Server starting with options: ', ls.inspect(self.options))

    self:startTransport()
end

---@private
function M:startTransport()
    self.transport = transport.create()
    self.client:setTransport(self.transport)

    if not self.options.transport or self.options.transport == 'stdio' then
        self.transport:useStdio()
    end

    ---@async
    ls.await.call(function ()
        for task in self.transport:listen() do
            self:resolveTask(task)
        end
    end)
end

---@private
---@param task Task
function M:resolveTask(task)
    task:executeSync(function () ---@async
        local method = task.context.method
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

        callback(self, task.context.params, task)

        task:resolve(nil)
    end)
end

---@param params LSP.InitializeParams
function M:initializing(params)
    assert(self.status == 'starting', 'Invalid server state when initializing: ' .. self.status)
    self.client:initialize(params)
    local document = self.client.capabilities.textDocument
    self.pullDiagnostics = type(document?.diagnostic) == 'table'
                       and not document?.publishDiagnostics
    self.status = 'initializing'
end

function M:initialized()
    assert(self.status == 'initializing', 'Invalid server state when initialized: ' .. self.status)
    self.status = 'initialized'

    ---@async
    ls.await.call(function ()
        if self.client.params.workspaceFolders then
            for i, folder in ipairs(self.client.params.workspaceFolders) do
                local scope = ls.scope.create(folder.name, folder.uri, ls.afs)
                self:loadClientConfig(scope)
                scope:reload({})
                self.scopes[i] = scope
            end
        end
    end)
end

---@async
---@param scope Scope
function M:loadClientConfig(scope)
    local configs = self.client:awaitRequest('workspace/configuration', {
        items = {
            {
                scopeUri = scope.uri,
                section  = 'Lua',
            },
        },
    })
    if type(configs) ~= 'table'
    or type(configs[1]) ~= 'table' then
        return
    end
    scope.config:applyClientConfig(configs[1])
end

function M:shutdown()
    assert(self.status ~= 'shutdown', 'Invalid server state when shutting down: ' .. self.status)
    self.status = 'shutdown'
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
    local clientEncodings =  self.client.capabilities.general?.positionEncodings or {}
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
