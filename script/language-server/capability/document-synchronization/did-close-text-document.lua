ls.capability.registerCapability.textDocumentSync = {
    openClose = true,
}

ls.capability.register('textDocument/didClose', function (server, params, task)
    ---@cast params LSP.DidCloseTextDocumentParams

    local uri = params.textDocument.uri

    if server.activeUri == uri then server.activeUri = nil end
    local workspace = ls.scope.find(uri)?.diagnostic
    if workspace then workspace.orderChanged = true end
    ls.file.removeByClient(uri)
    if ls.scope.find(uri)?.standalone then
        server:reconcileFolders()
    end
end)
