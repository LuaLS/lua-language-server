local harness = require 'test.lsp.harness'

require 'language-server.progress'
require 'language-server.capability.language-features.diagnostic'

lt.assertEquals(ls.capability.serverCapabilities.diagnosticProvider, nil)

---@async
---@param uri Uri
local function checkDocument(_, uri)
    local report = harness.invoke('textDocument/diagnostic', {
        textDocument = { uri = uri },
    }, 'utf-8')
    lt.assertEquals(report, {
        kind = ls.spec.DocumentDiagnosticReportKind.Unchanged,
        resultId = uri,
    })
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
    lt.assertEquals(#report.items, 1)
    lt.assertEquals(report.items[1].code, 'break-outside')
    lt.assertEquals(report.items[1].range, {
        start = { line = 0, character = 0 },
        ['end'] = { line = 0, character = 5 },
    })
end

TEST_FRAME('break', checkDocument)
TEST_FRAME('break', checkWorkspace)
