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
---@type Encoder.Encoding[]
local encodings = { 'utf-8', 'utf-16' }
for _, encoding in ipairs(encodings) do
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
    lt.assertEquals(report.items[1].code, 'undefined-global')
    lt.assertEquals(report.items[2].code, 'syntax-break-outside-loop')
    lt.assertEquals(report.items[2].range, {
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
    lt.assertEquals(changed.items[1].code, 'syntax-break-outside-loop')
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
    lt.assertEquals(report.items[1].code, 'syntax-break-outside-loop')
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

    local ids = {}
    for i = 1, 512 do
        ids[i] = { uri = uri, value = report.resultId }
    end
    local pending <close> = ls.task.create()
    pending:executeSync(function () ---@async
        ls.capability.registered['workspace/diagnostic'].callback(servers['utf-8'], { previousResultIds = ids }, pending)
    end)
    assert(not pending.resolved)
    pending:cancel()
    assert(pending.err == ls.task.CANCELED)

    local encoded = uri:gsub('%.lua$', '%%2elua')
    local missing = uri .. '.gone'
    local repeated = invoke('workspace/diagnostic', {
        previousResultIds = {
            { uri = uri, value = 'outdated' },
            { uri = missing, value = 'deleted' },
            { uri = encoded, value = report.resultId },
            { uri = encoded .. '.gone', value = 'removed' },
        },
    }, 'utf-8')
    local matched, cleared = 0, 0
    for _, item in ipairs(repeated.items) do
        if item.uri == uri then
            matched = matched + 1
            lt.assertEquals(item, previous)
        elseif item.uri == missing then
            cleared = cleared + 1
            lt.assertEquals(item, { uri = missing, kind = 'full', items = {} })
        end
        assert(item.uri ~= encoded and item.uri ~= encoded .. '.gone')
    end
    lt.assertEquals(matched, 1)
    lt.assertEquals(cleared, 1)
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
        lt.assertEquals(jump.code, 'syntax-jump-local-scope')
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

local mismatch = [[
---@param body string
local function send(body) end
send(42)
]]

---@async
---@param uri Uri
---@return boolean
local function hasParameterMismatch(uri)
    local file = assert(ls.file.get(uri))
    assert(not file:isOpenedByClient())
    local report = invoke('textDocument/diagnostic', { textDocument = { uri = uri } }, 'utf-8')
    for _, item in ipairs(report.items) do
        if item.code == 'type-param-mismatch' then
            lt.assertEquals(item.severity, ls.spec.DiagnosticSeverity.Warning)
            lt.assertEquals(item.range.start, { line = 2, character = 5 })
            return true
        end
    end
    return false
end

---@async
TEST_FRAME(mismatch, function (_, uri)
    assert(hasParameterMismatch(uri))
end)
---@async
TEST_FRAME(mismatch, function (_, uri)
    assert(not hasParameterMismatch(uri))
end, { ['Lua.diagnostics.neededFileStatus'] = { ['type-param-mismatch'] = 'Opened' } })

-- 只改变打开状态也会影响 Opened 诊断，不需要重建同一份快照。
---@async
TEST_FRAME('MissingWhenOpened()', function (_, uri, scope)
    ---@async
    local function pull(previous)
        return invoke('textDocument/diagnostic', {
            textDocument = { uri = uri },
            previousResultId = previous,
        }, 'utf-8')
    end
    local file = assert(ls.file.get(uri))
    local disk = pull()
    lt.assertEquals(#disk.items, 0)
    local ast = assert(scope.vm:getCurrentSnapshot(uri))
    file:setClientText(assert(file.serverText), 20)
    local opened = pull(disk.resultId)
    lt.assertEquals(opened.kind, ls.spec.DocumentDiagnosticReportKind.Full)
    lt.assertEquals(opened.items[1].code, 'undefined-global')
    local generation = scope.vm.generation
    local pos = { line = 0, character = 0 }
    file:applyClientChanges({ { range = { start = pos, ['end'] = pos }, text = '  ' } }, 21, 'utf-8')
    local shifted = pull(opened.resultId)
    lt.assertEquals(shifted.kind, ls.spec.DocumentDiagnosticReportKind.Full)
    lt.assertEquals(shifted.items[1].range.start.character, 2)
    assert(shifted.resultId ~= opened.resultId and scope.vm.generation == generation)
    file:applyClientChanges({ {
        range = { start = pos, ['end'] = { line = 0, character = 2 } }, text = '',
    } }, 22, 'utf-8')
    local current = assert(scope.vm:getCurrentSnapshot(uri))
    assert(current.kind == ast.kind)
    file:removeByClient()
    local closed = pull(shifted.resultId)
    lt.assertEquals(closed.kind, ls.spec.DocumentDiagnosticReportKind.Full)
    lt.assertEquals(#closed.items, 0)
    lt.assertEquals(scope.vm:getCurrentSnapshot(uri), ast)
    lt.assertEquals(scope.vm.generation, generation)
end, { ['Lua.diagnostics.neededFileStatus'] = { ['undefined-global'] = 'Opened' } })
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
    lt.assertEquals(report.items[1].code, 'syntax-break-outside-loop')
    scope.loaded = false
    scope.ready = false
end)
TEST_FRAME([=[
--[[😀]] goto done
--[[😀]] local x = 1
::done::
return x
]=], checkBinding)

-- 支持 refresh 的客户端先读缓存。语法快报和完整诊断共用同一文档版本。
---@async
TEST_FRAME('local x =', function (_, uri, scope)
    local server = servers['utf-8']
    server.client.capabilities.workspace = { diagnostics = { refreshSupport = true } }
    local count, reply = 0, nil
    function server.client:request(method, _, callback)
        assert(method == 'workspace/diagnostic/refresh')
        count = count + 1
        reply = callback
        return true
    end
    local document = assert(scope:getDocument(uri))
    ---@async
    local function pull(previous)
        return invoke('textDocument/diagnostic', {
            textDocument = { uri = uri },
            previousResultId = previous,
        }, 'utf-8')
    end
    local empty = pull()
    lt.assertEquals(empty.items, {})
    local file = assert(document.diagnostic)
    assert(not file.refreshTask)
    scope.ready = true
    document.file:setClientText('---@alias F fun(any...): boolean\nlocal x = MissingName\nlocal y = (', 1)
    local snapshot = assert(scope:awaitSyntaxSnapshot(uri))
    lt.assertEquals(#snapshot.errors, 3)
    ls.await.sleep(0.02)
    local preview = pull(empty.resultId)
    assert(preview.kind == 'full')
    lt.assertEquals(#preview.items, 2)
    lt.assertEquals(preview.items[1].code, 'syntax-expected-cat-function-delimiter')
    lt.assertEquals(preview.items[1].message, ~'Expected a comma or a closing delimiter in the function type.')
    lt.assertEquals(preview.items[1].severity, ls.spec.DiagnosticSeverity.Warning)
    lt.assertEquals(preview.items[2].code, 'syntax-expected-expression')
    lt.assertEquals(preview.items[2].severity, ls.spec.DiagnosticSeverity.Error)
    local initial = assert(file.lastResults)
    for _, item in ipairs(initial) do
        assert(item.fromParser)
    end
    assert(file:ensureRefresh():await())
    local completed = file.refreshTask
    ls.await.sleep(0.13)
    lt.assertEquals(count, 1)
    local final = pull(preview.resultId)
    assert(final.kind == 'full' and #final.items > #preview.items)
    local levels = {}
    for _, item in ipairs(final.items) do
        levels[item.code] = item.severity
    end
    for _, item in ipairs(preview.items) do
        lt.assertEquals(levels[item.code], item.severity)
    end
    local parserCodes = {}
    for _, item in ipairs(assert(file.lastResults)) do
        if item.fromParser then
            parserCodes[#parserCodes+1] = item.code
        end
    end
    lt.assertEquals(parserCodes, { 'syntax-expected-cat-function-delimiter', 'syntax-expected-expression' })
    lt.assertEquals(#snapshot.errors, 3)
    lt.assertEquals(pull(final.resultId).kind, 'unchanged')
    assert(file.refreshTask == completed)
    document.file:setClientText('return 1', 2)
    assert(scope:awaitSyntaxSnapshot(uri))
    ls.await.sleep(0.02)
    for _, item in ipairs(assert(file.lastResults)) do
        assert(not item.fromParser)
    end
    assert(#assert(file.lastResults) > 0)
    assert(file:ensureRefresh():await())
    ls.await.sleep(0.12)
    lt.assertEquals(count, 1)
    assert(reply)()
    ls.await.sleep(0.13)
    lt.assertEquals(count, 2)
    assert(reply)()
    local clean = pull(final.resultId)
    lt.assertEquals(clean.items, {})
    assert(clean.resultId ~= final.resultId)
    assert(file:refreshNow():await())
    ls.await.sleep(0.12)
    lt.assertEquals(count, 2)
    -- 已读取缓存的文件被其他文档的发布打断后，后台应重新计算。
    local other = scope.uri / 'changed.lua'
    scope.vm:publish(other, require('parser').parse('a = 1'))
    local pending = file:refreshNow()
    assert(not pending.resolved)
    lt.assertEquals(pull(clean.resultId).kind, 'unchanged')
    scope.vm:publish(other, nil)
    assert(pending.err == ls.task.CANCELED)
    ls.await.sleep(0.45)
    assert(file:isCurrent(document))
    lt.assertEquals(count, 2)

    -- 恢复原文时只复用快照。中间版本的语法错误仍需从客户端的缓存报告中撤回。
    document.file:setClientText('local t = {}\nreturn t', 3)
    local original = assert(scope:awaitSnapshot(uri))
    assert(file:ensureRefresh():await())
    local function change(last, text, version)
        document.file:applyClientChanges({ {
            range = { start = { line = 1, character = 8 }, ['end'] = { line = 1, character = last } },
            text = text,
        } }, version, 'utf-8')
    end
    change(8, '.', 4)
    assert(scope:awaitSyntaxSnapshot(uri) ~= original)
    ls.await.sleep(0.02)
    local broken = pull()
    assert(#broken.items > 0)
    change(9, '', 5)
    assert(scope:awaitSyntaxSnapshot(uri) == original)
    ls.await.sleep(0.02)
    local restored = pull(broken.resultId)
    assert(restored.kind == 'full' and #restored.items == 0)
    assert(scope:awaitSnapshot(uri) == original)
    scope.ready = false
    server.client.capabilities.workspace = nil
    server.client.request = nil
end)

ls.server = oldServer
lt.assertEquals(published, 0)
