local converter = require 'feature.diagnostic.converter'
local track = require 'feature.diagnostic.generation'

---@param server LanguageServer
---@param task Task
---@return boolean
local function beginPull(server, task)
    if not server.pullDiagnostics then
        task:reject {
            code = ls.spec.ErrorCodes.MethodNotFound,
            message = 'Diagnostic pull is disabled.',
        }
        return false
    end
    server.transport?:allowServerCancel(task, { retriggerRequest = true })
    return true
end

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
    if not beginPull(server, task) then
        return
    end
    local uri = params.textDocument.uri
    ls.scope.waitReady(uri)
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
    track(scope.vm, task)
    local results, err = diagnostic:refreshNow():awaitChild()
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
    if not beginPull(server, task) then
        return
    end
    local items = {}
    local previousResultIds = {}
    for _, previous in ipairs(params.previousResultIds) do
        previousResultIds[previous.uri] = previous.value
    end
    local scopes = table.move(ls.scope.all, 1, #ls.scope.all, 1, {})
    for _, scope in ipairs(scopes) do
        if not scope.diagnostic then
            scope.diagnostic = New 'Feature.Diagnostic.Scope' (scope)
        end
        local refresh = scope.diagnostic:refreshNow()
        refresh:onResolved(function ()
            track(scope.vm, task)
        end)
        ---@type table<Uri, Feature.Diagnostic[]>
        local results, err = refresh:awaitChild()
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
