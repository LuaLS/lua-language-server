ls.capability.registerCapability.textDocumentSync = {
    openClose = true,
}

ls.capability.register('textDocument/didOpen', function (server, params, task)
    ---@cast params LSP.DidOpenTextDocumentParams

    local uri = params.textDocument.uri
    local text = params.textDocument.text

    for _, scope in ipairs(ls.scope.all) do
        scope:checkOpenedUri(uri)
    end
    if server.addFolder and not ls.scope.find(uri) then
        server:addFolder(uri, uri, true)
    end
    ls.file.setClientText(uri, text, params.textDocument.version)
    local workspace = ls.scope.find(uri)?.diagnostic
    if workspace then workspace.orderChanged = true end
end)
