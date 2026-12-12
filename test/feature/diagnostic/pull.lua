local harness = require 'test.lsp.harness'

require 'language-server.progress'
require 'language-server.capability.language-features.diagnostic'

require 'language-server.capability.lifecycle-messages.initialize'
local languageServer = require 'language-server.language-server'

---@async
---@param document? LSP.TextDocumentClientCapabilities
---@param encoding Encoder.Encoding
---@return LanguageServer
---@return LSP.DiagnosticOptions?
local function initialize(document, encoding)
    local server = languageServer.create()
    local task <close> = ls.task.create()
    ls.capability.registered['initialize'].callback(server, {
        capabilities = {
            textDocument = document,
            general = { positionEncodings = { encoding } },
        },
    }, task)
    return server, task:await().capabilities.diagnosticProvider
end

local _, defaultProvider = initialize(nil, 'utf-8')
lt.assertEquals(defaultProvider, nil)

---@type table<string, LanguageServer>
local servers = {}
local published = 0
for _, encoding in ipairs { 'utf-8', 'utf-16' } do
    local server, provider = initialize({ diagnostic = {} }, encoding)
    lt.assertEquals(provider, {
        interFileDependencies = true,
        workspaceDiagnostics = true,
    })
    function server.client:notify(method)
        if method == 'textDocument/publishDiagnostics' then
            published = published + 1
        end
        return true
    end
    servers[encoding] = server
end

for _, document in ipairs {
    {},
    { publishDiagnostics = {} },
    { diagnostic = {}, publishDiagnostics = {} },
} do
    local server, provider = initialize(document, 'utf-8')
    lt.assertEquals(provider, nil)
    for _, method in ipairs { 'textDocument/diagnostic', 'workspace/diagnostic' } do
        local task <close> = ls.task.create()
        ls.capability.registered[method].callback(server, {}, task)
        lt.assertEquals(task.err.code, ls.spec.ErrorCodes.MethodNotFound)
    end
end

local oldServer = ls.server
ls.server = servers['utf-8']

---@async
---@param method string
---@param params table
---@param encoding Encoder.Encoding
---@return any
local function invoke(method, params, encoding)
    return harness.invoke(method, params, encoding, servers[encoding])
end

---@async
---@param uri Uri
---@param scope Scope
local function checkDocument(_, uri, scope)
    local report = invoke('textDocument/diagnostic', {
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
    local cached = invoke('textDocument/diagnostic', {
        textDocument = { uri = uri },
    }, 'utf-8')
    lt.assertEquals(cached, report)
    local unchanged = invoke('textDocument/diagnostic', {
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
    local changed = invoke('textDocument/diagnostic', {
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
    local resolved = invoke('workspace/diagnostic', { previousResultIds = {} }, 'utf-8')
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

    local unchanged = invoke('workspace/diagnostic', {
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

---@async
---@param uri Uri
local function checkBinding(_, uri)
    for encoding, prefix in pairs { ['utf-8'] = 11, ['utf-16'] = 9 } do
        local report = invoke('textDocument/diagnostic', {
            textDocument = { uri = uri },
        }, encoding)
        lt.assertEquals(#report.items, 1)
        local jump = report.items[1]
        lt.assertEquals(jump.code, 'jump-local-scope')
        lt.assertEquals(jump.severity, ls.spec.DiagnosticSeverity.Error)
        lt.assertEquals(jump.range, {
            start = { line = 0, character = prefix },
            ['end'] = { line = 0, character = prefix + 9 },
        })
        lt.assertEquals(jump.relatedInformation[1].location, {
            uri = uri,
            range = {
                start = { line = 1, character = prefix + 6 },
                ['end'] = { line = 1, character = prefix + 7 },
            },
        })
    end
end

TEST_FRAME('WorkspacePullDependency()\nbreak', checkDocument)
TEST_FRAME('break', checkWorkspace)
---@async
TEST_FRAME('break', function (_, uri, scope)
    local savedTest = test
    test = nil
    ---@async
    local pull = ls.task.create():executeSync(function ()
        return invoke('textDocument/diagnostic', {
            textDocument = { uri = uri },
        }, 'utf-8')
    end)
    test = savedTest
    ls.await.sleep(0.1)
    assert(not pull.resolved, 'document pull should wait until the scope is ready')
    scope.loaded = true
    scope:checkReady()
    local report = assert(pull:await())
    lt.assertEquals(report.items[1].code, 'break-outside')
    scope.loaded = false
    scope.ready = false
end)
TEST_FRAME([=[
--[[😀]] goto done
--[[😀]] local x = 1
::done::
return x
]=], checkBinding)

ls.server = oldServer
lt.assertEquals(published, 0)
