local converter = require 'feature.diagnostic.converter'



---@async
ls.capability.register('textDocument/diagnostic', function (_, params, task)
    ---@cast params LSP.DocumentDiagnosticParams

    local uri = params.textDocument.uri
    local scope = ls.scope.find(uri)
    if not scope then
        task:resolve {
            kind     = ls.spec.DocumentDiagnosticReportKind.Unchanged,
            resultId = uri,
        }
        return
    end
    local _, document = ls.feature.helper.awaitSnapshot(uri)
    if document then
        local diagnostic = document.diagnostic
        if not diagnostic then
            diagnostic = New 'Feature.Diagnostic.File' (scope, uri)
            document.diagnostic = diagnostic
        end
        diagnostic:refreshNow()
    end

    task:resolve {
        kind     = ls.spec.DocumentDiagnosticReportKind.Unchanged,
        resultId = uri,
    }
end)

---@async
ls.capability.register('workspace/diagnostic', function (server, params, task)
    ---@cast params LSP.WorkspaceDiagnosticParams

    local items = {}
    for _, scope in ipairs(ls.scope.all) do
        if not scope.diagnostic then
            scope.diagnostic = New 'Feature.Diagnostic.Scope' (scope)
        end
        ---@type table<Uri, Feature.Diagnostic[]>
        local results = scope.diagnostic:refreshNow():await()
        for uri, diagnostics in pairs(results) do
            local document = scope:getDocument(uri)
            if document then
                items[#items+1] = {
                    uri    = uri,
                    kind   = ls.spec.DocumentDiagnosticReportKind.Full,
                    items  = converter.convert(document, diagnostics, server.positionEncoding),
                }
            end
        end
    end

    task:resolve {
        items = items,
    }
end)
