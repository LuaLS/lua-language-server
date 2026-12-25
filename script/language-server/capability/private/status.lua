---@async
ls.capability.register('$/status/refresh', function (server, params, task)
    server:refreshStatusReporting()
end)

ls.capability.register('$/activeDocument', function (server, params)
    if type(params) ~= 'table' then return end
    if params.textDocument ~= nil and type(params.textDocument) ~= 'table' then return end
    local uri = params.textDocument?.uri
    if uri ~= nil and type(uri) ~= 'string' then return end
    server.activeUri = uri
    if uri then
        local workspace = ls.scope.find(uri)?.diagnostic
        if workspace then workspace.orderChanged = true end
    end
end)
