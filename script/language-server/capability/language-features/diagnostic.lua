local class = require 'class'
local reports = require 'feature.diagnostic.reports'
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

---@param scope Scope
---@param document Document
---@return Feature.Diagnostic.File
local function getFile(scope, document)
    if not document.diagnostic then
        document.diagnostic = New 'Feature.Diagnostic.File' (scope, document.file.uri)
    end
    return assert(document.diagnostic)
end

ls.capability.register('textDocument/diagnostic', function (server, params, task) ---@async
    ---@cast params LSP.DocumentDiagnosticParams
    if not beginPull(server, task) then
        return
    end
    local uri = params.textDocument.uri
    ls.scope.waitReady(uri)
    local document, scope = ls.scope.findDocument(uri)
    if not document or not scope then
        task:resolve {
            kind     = ls.spec.DocumentDiagnosticReportKind.Full,
            resultId = uri,
            items    = {},
        }
        return
    end
    local file = getFile(scope, document)
    if not file:isCurrent(document) then
        if reports.supportsRefresh(server) then
            file:scheduleRefresh()
        else
            local _, err = file:ensureRefresh():await()
            if err then
                task:reject(err)
                return
            end
        end
    end
    task:resolve(reports.read(server, document, file, params.previousResultId))
end)

---@param scope Scope
---@param uris Uri[]
---@return boolean
local function needsRefresh(scope, uris)
    for _, uri in ipairs(uris) do
        local document = scope:getDocument(uri)
        if document and not document.diagnostic?:isCurrent(document) then
            return true
        end
    end
    return false
end

ls.capability.register('workspace/diagnostic', function (server, params, task) ---@async
    ---@cast params LSP.WorkspaceDiagnosticParams
    if not beginPull(server, task) then
        return
    end
    local progress <close> = ls.progress.request(task, nil, '读取工作区诊断', 0.5)
    local items = {}
    local previousResultIds = {}
    local checkpoint = ls.await.step(256)
    local seen = {}
    for _, previous in ipairs(params.previousResultIds) do
        checkpoint()
        local uri = previous.uri
        if ls.file.get(uri)?.uri ~= uri then
            uri = ls.uri.normalize(uri)
        end
        previousResultIds[uri] = previous.value
    end
    local scopes = table.move(ls.scope.all, 1, #ls.scope.all, 1, {})
    for _, scope in ipairs(scopes) do
        ls.scope.waitReady(scope.uri)
        if not class.isValid(scope) then
            task:cancel()
            return
        end
        if not scope.diagnostic then
            scope.diagnostic = New 'Feature.Diagnostic.Scope' (scope)
        end
        local workspace = scope.diagnostic
        local uris = workspace:collectUris()
        if needsRefresh(scope, uris) then
            local active = workspace.task
            local pending = active and not active.resolved
            if reports.supportsRefresh(server) then
                workspace.awaitingReport = true
                if not pending and not workspace.refreshTimer then
                    workspace:refreshAfter(0.35)
                end
            else
                local refresh = pending and active or workspace:refreshNow()
                local _, err = refresh:await()
                if err then
                    task:reject(err)
                    return
                end
            end
        end
        track(scope.vm, task)
        for _, uri in ipairs(uris) do
            checkpoint()
            local document = scope:getDocument(uri)
            if document and not seen[uri] and ls.scope.find(uri) == scope then
                seen[uri] = true
                local file = getFile(scope, document)
                local item = reports.read(server, document, file, previousResultIds[uri])
                item.uri = uri
                if document.file:isOpenedByClient() and file.publishedVersion == document.version then
                    item.version = document.file.clientVersion
                end
                items[#items+1] = item
            end
        end
    end
    for uri in pairs(previousResultIds) do
        if not seen[uri] then
            items[#items+1] = { uri = uri, kind = 'full', items = {} }
        end
    end
    table.sort(items, function (left, right)
        return left.uri < right.uri
    end)
    if params.partialResultToken then
        for first = 1, #items, 64 do
            local batch = table.move(items, first, math.min(first + 63, #items), 1, {})
            server.client:notify('$/progress', { token = params.partialResultToken, value = { items = batch } })
            task:delay()
        end
        items = {}
    end
    task:resolve { items = items }
end)
