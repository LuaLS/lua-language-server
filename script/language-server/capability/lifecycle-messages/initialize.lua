ls.capability.register('initialize', function (server, params, task)
    ---@cast params LSP.InitializeParams

    log.info('Initializing, client params: {}' % { ls.inspect(params) })
    server:initializing(params)

    local capabilities = ls.util.tableMerge({}, ls.capability.serverCapabilities)
    capabilities.positionEncoding = server.positionEncoding
    if server.pullDiagnostics then
        capabilities.diagnosticProvider = {
            interFileDependencies = true,
            workspaceDiagnostics = true,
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
