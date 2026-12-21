---@class Feature.Diagnostic.Converter
local M = {}

---@param diag Feature.Diagnostic
---@param converter Document.LSPConverter
---@return LSP.Diagnostic
---@param document Document
---@param encoding? Encoder.Encoding
local function convertDiagnostic(diag, converter, document, encoding)
    ---@type LSP.Diagnostic
    local result = {
        range    = converter:range(diag.start, diag.finish),
        severity = diag.level --[[@as LSP.DiagnosticSeverity]],
        code     = diag.code,
        source   = 'Lua',
        message  = diag.message,
    }
    if diag.tags then
        result.tags = diag.tags
    end
    if diag.related then
        local relatedInformation = {}
        for _, rel in ipairs(diag.related) do
            local target = converter
            if rel.uri ~= document.file.uri then
                local other = document.scope?.documents?[rel.uri] or ls.scope.findDocument(rel.uri)
                if not other then
                    goto continue
                end
                target = other:makeLSPConverter(encoding)
            end
            relatedInformation[#relatedInformation+1] = {
                location = {
                    uri   = rel.uri,
                    range = target:range(rel.start, rel.finish),
                },
                message = rel.message,
            }
            ::continue::
        end
        result.relatedInformation = relatedInformation
    end
    return result
end

---@param document Document
---@param diagnostics Feature.Diagnostic[]
---@param encoding? Encoder.Encoding
---@return LSP.Diagnostic[]
function M.convert(document, diagnostics, encoding)
    local converter = document:makeLSPConverter(encoding)
    local results = {}
    for i, diag in ipairs(diagnostics) do
        results[i] = convertDiagnostic(diag, converter, document, encoding)
    end
    return results
end

return M
