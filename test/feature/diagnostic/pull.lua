local harness = require 'test.lsp.harness'

require 'language-server.progress'
require 'language-server.capability.language-features.diagnostic'

lt.assertEquals(ls.capability.serverCapabilities.diagnosticProvider, {
    interFileDependencies = true,
    workspaceDiagnostics = true,
})

---@async
---@param uri Uri
---@param scope Scope
local function checkDocument(_, uri, scope)
    local report = harness.invoke('textDocument/diagnostic', {
        textDocument = { uri = uri },
    }, 'utf-8')
    lt.assertEquals(report.kind, ls.spec.DocumentDiagnosticReportKind.Full)
    lt.assertEquals(#report.items, 2)
    lt.assertEquals(report.items[1].code, 'break-outside')
    lt.assertEquals(report.items[2].code, 'undefined-global')
    lt.assertEquals(report.items[1].range, {
        start = { line = 1, character = 0 },
        ['end'] = { line = 1, character = 5 },
    })
    local cached = harness.invoke('textDocument/diagnostic', {
        textDocument = { uri = uri },
    }, 'utf-8')
    lt.assertEquals(cached, report)
    local unchanged = harness.invoke('textDocument/diagnostic', {
        textDocument = { uri = uri },
        previousResultId = report.resultId,
    }, 'utf-8')
    lt.assertEquals(unchanged, {
        kind = ls.spec.DocumentDiagnosticReportKind.Unchanged,
        resultId = report.resultId,
    })

    local dependencyUri = uri:gsub('case%d+%.lua$', 'pull-dependency.lua')
    local dependencyFile = ls.file.setServerText(dependencyUri, 'WorkspacePullDependency = function() end')
    assert(scope:awaitSnapshot(dependencyUri))
    local changed = harness.invoke('textDocument/diagnostic', {
        textDocument = { uri = uri },
        previousResultId = report.resultId,
    }, 'utf-8')
    assert(changed.resultId ~= report.resultId, 'expected workspace changes to invalidate the document result')
    lt.assertEquals(changed.kind, ls.spec.DocumentDiagnosticReportKind.Full)
    lt.assertEquals(#changed.items, 1)
    lt.assertEquals(changed.items[1].code, 'break-outside')
    dependencyFile:remove()
    scope.vm:publish(dependencyUri, nil)
    scope.vm:flushPublications()
end

---@async
---@param uri Uri
local function checkWorkspace(_, uri)
    local resolved = harness.invoke('workspace/diagnostic', { previousResultIds = {} }, 'utf-8')
    local report
    for _, item in ipairs(resolved.items) do
        if item.uri == uri then
            report = item
            break
        end
    end
    assert(report, 'missing report for test file')
    lt.assertEquals(report.kind, ls.spec.DocumentDiagnosticReportKind.Full)
    assert(type(report.resultId) == 'string')
    lt.assertEquals(#report.items, 1)
    lt.assertEquals(report.items[1].code, 'break-outside')
    lt.assertEquals(report.items[1].range, {
        start = { line = 0, character = 0 },
        ['end'] = { line = 0, character = 5 },
    })

    local unchanged = harness.invoke('workspace/diagnostic', {
        previousResultIds = {
            { uri = uri, value = report.resultId },
        },
    }, 'utf-8')
    local previous
    for _, item in ipairs(unchanged.items) do
        if item.uri == uri then
            previous = item
            break
        end
    end
    assert(previous, 'missing unchanged workspace report')
    lt.assertEquals(previous.kind, ls.spec.DocumentDiagnosticReportKind.Unchanged)
    lt.assertEquals(previous.resultId, report.resultId)
end

TEST_FRAME('WorkspacePullDependency()\nbreak', checkDocument)
TEST_FRAME('break', checkWorkspace)
