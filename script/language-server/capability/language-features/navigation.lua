--- 执行位置查询并将跳转结果转换为客户端支持的 LSP 位置。
---@async
---@param server LanguageServer
---@param params LSP.TextDocumentPositionParams
---@param query async fun(uri: Uri, offset: integer): Location[]
---@param linkSupport? boolean
---@return (LSP.Location|LSP.LocationLink)[]?
return function (server, params, query, linkSupport)
    local uri = params.textDocument.uri
    local document, scope = ls.scope.findDocument(uri)
    if not document or not scope then
        return
    end

    local converter = document:makeLSPConverter(server.positionEncoding)
    local results = query(uri, converter:at(params.position))
    local scopeConverter = scope:makeLSPConverter(server.positionEncoding)
    local locations = {}
    for _, result in ipairs(results) do
        local source = require 'metaprogram.library'.document(result.uri)
        local target = source and New 'Document.LSPConverter' (source, server.positionEncoding) or scopeConverter
        if linkSupport then
            local link = target:locationLink(result)
            if link and result.originRange then
                link.originSelectionRange = converter:range(result.originRange)
            end
            locations[#locations+1] = link
        else
            locations[#locations+1] = target:location(result)
        end
    end
    if #locations > 0 then
        return locations
    end
    return
end
