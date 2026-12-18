local completion = require 'language-server.capability.language-features.completion-options'
local workspaceLog = require 'language-server.workspace-log'

ls.capability.register('initialize', function (server, params, task)
    ---@cast params LSP.InitializeParams

    ls.locale.select(params.locale)
    local path = workspaceLog(params)
    local switched, err = log:finishStartup(path)
    if switched and path then
        ls.env.LOG_FILE = path
        log.info('Log path: ', path)
    elseif err then
        log.warn('Cannot switch workspace log:', path, err)
    end
    log.info('Initializing, client params: {}' % { ls.inspect(params) })
    server:initializing(params)
    if switched then
        server.client:logMessage('Log', 'Log path: ' .. ls.uri.encode(ls.env.LOG_FILE))
    end

    local capabilities = ls.util.tableMerge({}, ls.capability.serverCapabilities)
    capabilities.experimental = capabilities.experimental or {}
    capabilities.experimental.luals = { mode = 'lsp', help = 'luals help' }
    capabilities.positionEncoding = server.positionEncoding
    if params.capabilities and rawget(params.capabilities, 'offsetEncoding') then
        capabilities.offsetEncoding = server.positionEncoding
    end
    if params.initializationOptions?.useSemanticByRange then
        local semantic = ls.util.tableMerge({}, capabilities.semanticTokensProvider)
        semantic.full = nil
        capabilities.semanticTokensProvider = semantic
    end
    if completion.dynamic(server) then
        capabilities.completionProvider = nil
    end
    if server.pullDiagnostics then
        capabilities.diagnosticProvider = {
            interFileDependencies = true,
            workspaceDiagnostics = true,
            workDoneProgress = params.capabilities?.window?.workDoneProgress or nil,
        }
    end
    local serverParams = {
        capabilities = capabilities,
        serverInfo = {
            name    = 'lua-language-server',
            version = ls.env.version,
        }
    }
    log.info('Initializing, server params: {}' % { ls.inspect(serverParams) })
    task:resolve(serverParams)
end, { needInitialized = false })
