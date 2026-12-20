local referenceLocations = require 'language-server.reference-locations'

ls.capability.registerCapability.referencesProvider = {
    workDoneProgress = true,
}

---@async
ls.capability.register('textDocument/references', function (server, params, task)
    ---@cast params LSP.ReferenceParams

    local uri = params.textDocument.uri
    local document, scope = ls.scope.findDocument(uri)
    if not document or not scope then
        return
    end

    local dconverter = document:makeLSPConverter(server.positionEncoding)

    local prog <close> = ls.progress.request(task, uri, '正在查找引用', 0.5)

    local locations = referenceLocations(scope, document, dconverter:at(params.position),
        params.context?.includeDeclaration, server.positionEncoding, task)
    if locations and #locations > 0 then
        task:resolve(locations)
    end
end)
