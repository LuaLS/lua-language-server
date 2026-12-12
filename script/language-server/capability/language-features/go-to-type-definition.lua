local navigate = require 'language-server.capability.language-features.navigation'

ls.capability.registerCapability.typeDefinitionProvider = {
    workDoneProgress = true,
}

---@async
ls.capability.register('textDocument/typeDefinition', function (server, params, task)
    ---@cast params LSP.TypeDefinitionParams
    local linkSupport = server.client.capabilities.textDocument?.typeDefinition?.linkSupport
    local results = navigate(server, params, ls.feature.typeDefinition, linkSupport)
    if results then
        task:resolve(results)
    end
end)
