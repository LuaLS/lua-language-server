---@param server LanguageServer
---@param params { id: integer | string }
ls.capability.register('$/cancelRequest', function (server, params)
    local id = params and params.id
    if not id then
        return
    end
    server.transport:cancelByClient(id)
end, { needInitialized = false, validAfterShutdown = true })
