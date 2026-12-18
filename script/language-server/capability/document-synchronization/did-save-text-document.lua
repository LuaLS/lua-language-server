ls.capability.registerCapability.textDocumentSync = {
    save = true,
}

ls.capability.register('textDocument/didSave', function (_, params) ---@async
    local uri = params.textDocument.uri
    local document, scope = ls.scope.findDocument(uri)
    if document and scope then
        for _, workspace in ipairs(ls.scope.all) do
            if workspace.documents[uri] then
                workspace.diagnostic?:schedule('OnSave')
            end
        end
    end
    if document and scope and document.completionView then
        scope:awaitSnapshot(uri)
    end
end)
