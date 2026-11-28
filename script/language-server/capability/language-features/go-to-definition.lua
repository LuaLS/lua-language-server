ls.capability.registerCapability.definitionProvider = {
    workDoneProgress = true,
}

---@async
ls.capability.register('textDocument/definition', function (server, params, task)
    ---@cast params LSP.DefinitionParams

    local uri = params.textDocument.uri
    local document, scope = ls.scope.findDocument(uri)
    if not document or not scope then
        return
    end

    local converter = document:makeLSPConverter(server.positionEncoding)
    local results = ls.feature.definition(uri, converter:at(params.position))
    local scopeConverter = scope:makeLSPConverter(server.positionEncoding)
    local linkSupport = server.client.capabilities.textDocument?.definition?.linkSupport
    local locations = {}
    for _, result in ipairs(results) do
        if linkSupport then
            local link = scopeConverter:locationLink(result)
            if link and result.originRange then
                link.originSelectionRange = converter:range(result.originRange)
            end
            locations[#locations+1] = link
        else
            locations[#locations+1] = scopeConverter:location(result)
        end
    end
    if #locations > 0 then
        task:resolve(locations)
    end
end)
