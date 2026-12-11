local navigate = require 'language-server.capability.language-features.navigation'

ls.capability.registerCapability.declarationProvider = {
    workDoneProgress = true,
}

---@async
ls.capability.register('textDocument/declaration', function (server, params, task)
    ---@cast params LSP.DeclarationParams
    local linkSupport = server.client.capabilities.textDocument?.declaration?.linkSupport
    local results = navigate(server, params, ls.feature.declaration, linkSupport)
    if results then
        task:resolve(results)
    end
end)
