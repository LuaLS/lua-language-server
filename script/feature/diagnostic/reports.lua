local converter = require 'feature.diagnostic.converter'

---@class Feature.Diagnostic.Reports
local M = {}

-- refresh 影响整个客户端。只为已经交付、之后又变化的结果请求刷新。
local nextId = 0

---@param server LanguageServer
---@return boolean
function M.supportsRefresh(server)
    return server.pullDiagnostics and server.client.capabilities?.workspace?.diagnostics?.refreshSupport == true
end

---@param server LanguageServer
local function schedule(server)
    if server.diagnosticRefreshTimer or server.refreshingDiagnostics then
        return
    end
    server.diagnosticRefreshTimer = ls.timer.wait(0.1, function ()
        server.diagnosticRefreshTimer = nil
        if server.status == 'shutdown' or not next(server.pendingDiagnostics) then
            return
        end
        server.pendingDiagnostics = {}
        server.refreshingDiagnostics = true
        local sent = server.client:request('workspace/diagnostic/refresh', nil, function ()
            server.refreshingDiagnostics = false
            if next(server.pendingDiagnostics) then
                schedule(server)
            end
        end)
        if not sent then
            server.refreshingDiagnostics = false
        end
    end)
end

---@param server LanguageServer
---@param file Feature.Diagnostic.File
---@param items LSP.Diagnostic[]
function M.publish(server, file, items)
    if ls.util.equal(file.report?.items or {}, items) then
        return
    end
    nextId = nextId + 1
    file.report = { resultId = tostring(nextId), items = items, encoding = server.positionEncoding }
    if file.reportRead and M.supportsRefresh(server) then
        server.pendingDiagnostics[file.uri] = true
        schedule(server)
    end
    file.reportRead = false
end

---@param server LanguageServer
---@param document Document
---@param file Feature.Diagnostic.File
---@param previous? string
---@return LSP.DocumentDiagnosticReport
function M.read(server, document, file, previous)
    local report = file.report
    local id = report?.resultId or '0'
    server.pendingDiagnostics[file.uri] = nil
    file.reportRead = true
    if previous == id then
        return { kind = ls.spec.DocumentDiagnosticReportKind.Unchanged, resultId = id }
    end
    local items = report?.items or {}
    if report and report.encoding ~= server.positionEncoding then
        items = converter.convert(document, file.lastResults or {}, server.positionEncoding)
    end
    return { kind = ls.spec.DocumentDiagnosticReportKind.Full, resultId = id, items = items }
end

return M
