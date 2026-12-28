local clientOptions = require 'language-server.initialization-options'
local completion = require 'language-server.capability.language-features.completion-options'
local workspaceLog = require 'language-server.workspace-log'

ls.capability.register('initialize', function (server, params, task)
    ---@cast params LSP.InitializeParams

    ls.locale.select(params.locale)
    local path = workspaceLog(params)
    local switched, err = log:finishStartup(path)
    if switched and log.path then
        ls.env.LOG_FILE = log.path
        log.info('Log path: ', log.path)
    elseif err then
        log.warn('Cannot switch workspace log:', path, err)
    end
    log.info('Initializing, client params: {}' % { ls.inspect(params) })
    server:initializing(params)
    if log.path and not ls.args.TEST and not ls.args.LOGFILE then
        server.client:logMessage('Log', 'Log path: ' .. ls.uri.encode(log.path))
    end

    local capabilities = ls.util.tableMerge({}, ls.capability.serverCapabilities)
    local experimental = {}
    local extensions = capabilities.experimental
    if type(extensions) == 'table' then ls.util.tableMerge(experimental, extensions) end
    experimental.luals = { mode = 'lsp', help = 'luals help' }
    capabilities.experimental = experimental
    capabilities.positionEncoding = server.positionEncoding
    if params.capabilities and rawget(params.capabilities, 'offsetEncoding') then
        capabilities.offsetEncoding = server.positionEncoding
    end
    local provider = capabilities.semanticTokensProvider
    if clientOptions(params)?.useSemanticByRange and provider then
        local semantic = ls.util.tableMerge({}, provider)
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
