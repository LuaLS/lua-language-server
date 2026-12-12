ls.capability.registerCapability.documentHighlightProvider = true

---@async
ls.capability.register('textDocument/documentHighlight', function (server, params, task)
    ---@cast params LSP.DocumentHighlightParams
    local uri = params.textDocument.uri
    local document = ls.scope.findDocument(uri)
    if not document then
        return
    end
    local converter = document:makeLSPConverter(server.positionEncoding)
    local matches = ls.feature.documentHighlight(uri, converter:at(params.position))
    local results = {}
    local kinds = ls.spec.DocumentHighlightKind
    for _, match in ipairs(matches) do
        results[#results+1] = {
            range = converter:range(match.range),
            kind = match.write == nil and kinds.Text or match.write and kinds.Write or kinds.Read,
        }
    end
    task:resolve(results)
end)
