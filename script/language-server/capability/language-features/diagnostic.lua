local converter = require 'feature.diagnostic.converter'

ls.capability.registerCapability.diagnosticProvider = {
    interFileDependencies = true,
    workspaceDiagnostics = true,
}

---@param document Document
---@param scope Scope
---@return string
local function makeResultId(document, scope)
    local generation = document.diagnostic?.generation or scope.vm.generation
    return ('{}:{}:{}' % { document.version, scope.configRevision, generation })
end

---@async
ls.capability.register('textDocument/diagnostic', function (server, params, task)
    ---@cast params LSP.DocumentDiagnosticParams

    local uri = params.textDocument.uri
    local scope = ls.scope.find(uri)
    if not scope then
        task:resolve {
            kind     = ls.spec.DocumentDiagnosticReportKind.Full,
            resultId = uri,
            items    = {},
        }
        return
    end
    local _, document = ls.feature.helper.awaitSnapshot(uri)
    if not document then
        task:resolve {
            kind     = ls.spec.DocumentDiagnosticReportKind.Full,
            resultId = uri,
            items    = {},
        }
        return
    end
    local diagnostic = document.diagnostic
    if not diagnostic then
        diagnostic = New 'Feature.Diagnostic.File' (scope, uri)
        document.diagnostic = diagnostic
    end
    local results, err = diagnostic:refreshNow():await()
    if err then
        task:reject(err)
        return
    end
    local resultId = makeResultId(document, scope)
    if params.previousResultId == resultId then
        task:resolve {
            kind     = ls.spec.DocumentDiagnosticReportKind.Unchanged,
            resultId = resultId,
        }
        return
    end
    task:resolve {
        kind     = ls.spec.DocumentDiagnosticReportKind.Full,
        resultId = resultId,
        items    = converter.convert(document, results, server.positionEncoding),
    }
end)

---@async
ls.capability.register('workspace/diagnostic', function (server, params, task)
    ---@cast params LSP.WorkspaceDiagnosticParams

    local items = {}
    local previousResultIds = {}
    for _, previous in ipairs(params.previousResultIds) do
        previousResultIds[previous.uri] = previous.value
    end
    for _, scope in ipairs(ls.scope.all) do
        if not scope.diagnostic then
            scope.diagnostic = New 'Feature.Diagnostic.Scope' (scope)
        end
        ---@type table<Uri, Feature.Diagnostic[]>
        local results, err = scope.diagnostic:refreshNow():await()
        if err then
            task:reject(err)
            return
        end
        for uri, diagnostics in pairs(results) do
            local document = scope:getDocument(uri)
            if document then
                local resultId = makeResultId(document, scope)
                local item = {
                    uri      = uri,
                    resultId = resultId,
                }
                if document.file:isOpenedByClient() then
                    item.version = document.version
                end
                if previousResultIds[uri] == resultId then
                    item.kind = ls.spec.DocumentDiagnosticReportKind.Unchanged
                else
                    item.kind = ls.spec.DocumentDiagnosticReportKind.Full
                    item.items = converter.convert(document, diagnostics, server.positionEncoding)
                end
                items[#items+1] = item
            end
        end
    end
    table.sort(items, function (left, right)
        return left.uri < right.uri
    end)

    task:resolve {
        items = items,
    }
end)
