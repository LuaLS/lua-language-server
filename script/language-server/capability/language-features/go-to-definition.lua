local navigate = require 'language-server.capability.language-features.navigation'

ls.capability.registerCapability.definitionProvider = {
    workDoneProgress = true,
}

---@async
ls.capability.register('textDocument/definition', function (server, params, task)
    ---@cast params LSP.DefinitionParams
    local linkSupport = server.client.capabilities.textDocument?.definition?.linkSupport
    local results = navigate(server, params, ls.feature.definition, linkSupport)
    if results then
        task:resolve(results)
    end
end)
