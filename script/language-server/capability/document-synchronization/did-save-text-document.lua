ls.capability.registerCapability.textDocumentSync = {
    save = true,
}

ls.capability.register('textDocument/didSave', function (_, params) ---@async
    local uri = params.textDocument.uri
    local document, scope = ls.scope.findDocument(uri)
    if not document or not scope then return end
    for _, workspace in ipairs(ls.scope.all) do
        if workspace.documents[uri] then
            workspace.diagnostic?:schedule('OnSave')
        end
    end
    local opened = document.file:isOpenedByClient()
    if document.completionView then
        scope:awaitSnapshot(uri)
    end
    if opened then
        for _, workspace in ipairs(ls.scope.all) do
            workspace:refreshClientPath(uri, 'save')
        end
    end
end)
