local File = require 'feature.diagnostic.file'

require 'language-server.progress'

do
    local syntax = require 'feature.diagnostic.providers.syntax'
    local ast = require 'parser'.parse([=[
---@alias F fun(any...): boolean
---@type '\q'
---@cast x[ integer
local x = 1 --[[@as {id: integer]]
local y = '\q'
--[[@@@
]=])
    local results = {}
    syntax.collect(test.rootUri / 'severity.lua', ast, function (item)
        results[#results+1] = { item.code, item.level }
    end)
    local severity = ls.spec.DiagnosticSeverity
    lt.assertEquals(results, {
        { 'syntax-expected-cat-function-delimiter', severity.Warning },
        { 'syntax-invalid-string-escape', severity.Warning },
        { 'syntax-expected-close-bracket', severity.Warning },
        { 'syntax-expected-cat-type-delimiter', severity.Warning },
        { 'syntax-invalid-string-escape', severity.Error },
        { 'syntax-unfinished-comment', severity.Error },
    })
end

-- 只与上一条保留的错误比较，跳过被包含的范围后仍以原范围为准。
do
    local syntax = require 'feature.diagnostic.providers.syntax'
    local ast = require 'parser'.parse('return value')
    ast.errors = {
        { code = 'expected-expression',  start = 0, finish = 6 },
        { code = 'expected-close-paren', start = 1, finish = 2 },
        { code = 'expected-close-brace', start = 4, finish = 5 },
        { code = 'expected-then',        start = 5, finish = 8 },
        { code = 'expected-end',         start = 9, finish = 9 },
    }
    local codes = {}
    syntax.collect(test.rootUri / 'syntax.lua', ast, function (item)
        codes[#codes+1] = item.code
    end)
    lt.assertEquals(codes, { 'syntax-expected-expression', 'syntax-expected-then', 'syntax-expected-end' })
    lt.assertEquals(#ast.errors, 5)
end

do
    local scope <close> = ls.scope.create('diagnostic-files', test.rootUri / 'diagnostic-files')
    local a, b, c = scope.uri / 'a.lua', scope.uri / 'b.lua', scope.uri / 'c.lua'
    scope.uris = { c, a, c }
    local first <close> = ls.file.setServerText(a, '')
    local second <close> = ls.file.setServerText(b, '')
    assert(scope:getDocument(a))
    assert(scope:getDocument(b))
    local workspace = New 'Feature.Diagnostic.Scope' (scope)
    lt.assertEquals(workspace:collectUris(), { a, b, c })
    local ast = require 'parser'.parse('return {' .. ('1,'):rep(16384) .. '}')
    scope.vm:publish(c, ast)
    lt.assertEquals(workspace:collectUris(), { c, a, b })
    local server = ls.server
    local restore <close> = ls.gc.node(function ()
        ls.server = server
        ls.file.removeByClient(a)
        ls.file.removeByClient(b)
    end)
    first:setClientText('', 1)
    second:setClientText('', 1)
    ls.server = { activeUri = b } --[[@as LanguageServer]]
    lt.assertEquals(workspace:collectUris(), { b, a, c })
    ls.server.activeUri = a
    lt.assertEquals(workspace:collectUris(), { a, b, c })
    assert(scope.vm:getGraph(c))
    lt.assertEquals(workspace:collectUris(), { a, b, c })
end

do
    local scope <close> = ls.scope.create('diagnostic-batch', test.rootUri / 'diagnostic-batch')
    local cleanup <close> = ls.gc.node(function ()
        for _, uri in ipairs(scope.uris) do
            ls.file.removeByClient(uri)
            ls.file.removeByServer(uri)
        end
    end)
    local code = 'local n = 1\nreturn {' .. ('n,'):rep(150) .. '}'
    for i = 1, 256 do
        local uri = scope.uri / ('file{}.lua' % { i })
        scope.uris[i] = uri
        local file = ls.file.setServerText(uri, i <= 2 and code or 'return 1')
        if i == 1 then file:setClientText(code, 1) end
        assert(scope:awaitSnapshot(uri))
    end
    local vm = scope.vm
    local opened = assert(vm:getGraph(scope.uris[1]))
    local closed = assert(vm:getGraph(scope.uris[2]))
    local workspace = New 'Feature.Diagnostic.Scope' (scope)
    local values = vm.values
    local results = assert(workspace:refreshNow():await())
    assert(vm.values ~= values and not opened.packedColumns)
    if require 'luals.native'.packGraphColumn then
        assert(closed.packedColumns and not rawget(closed, 'definitions'))
    end
    local current = vm.values
    local cached = assert(workspace:refreshNow():await())
    assert(vm.values == current)
    for _, uri in ipairs(scope.uris) do
        assert(results[uri] and results[uri] == cached[uri])
    end
end

do
    local scope <close> = ls.scope.create('parallel-ready', test.rootUri / 'parallel-ready')
    local uri = scope.uri / 'start.lua'
    local file <close> = ls.file.setServerText(uri, 'return 1')
    scope.uris = { uri }
    local workspace = New 'Feature.Diagnostic.Scope' (scope)
    scope.diagnostic = workspace
    local refresh = workspace:refreshNow()
    assert(not refresh.resolved)
    ls.scope.onDidLoad:fire(scope)
    assert(workspace.task == refresh and not workspace.refreshTimer)
    assert(refresh:await())
    ls.scope.onDidLoad:fire(scope)
    assert(workspace.refreshTimer)
end

-- 等待单文件任务期间，工作区事件不得打断同一代的首诊。完成后只补查仍然过期的报告。
do
    local scope <close> = ls.scope.create('diagnostic-timer', test.rootUri / 'diagnostic-timer')
    local uri = scope.uri / 'start.lua'
    local file <close> = ls.file.setServerText(uri, 'return 1')
    scope.uris = { uri }
    scope.config:set(scope.uri, 'Lua.diagnostics.workspaceDelay', 0)
    scope.config:set(scope.uri, 'Lua.diagnostics.workspaceEvent', 'OnSave')
    assert(scope:awaitSnapshot(uri))
    local document = assert(scope:getDocument(uri))
    local workspace = New 'Feature.Diagnostic.Scope' (scope)
    for _, action in ipairs { 'missing', 'current', 'cancel', 'explicit', 'changed' } do
        local diagnostic = New 'Feature.Diagnostic.File' (scope, uri)
        document.diagnostic = diagnostic
        local pending = ls.task.create()
        diagnostic.refreshTask = pending
        local task = workspace:refreshNow()
        workspace:schedule('OnSave')
        ls.await.sleep(0.02)
        assert(workspace.task == task and not task.resolved and not workspace.refreshTimer)
        if action == 'cancel' then
            task:cancel()
        elseif action == 'explicit' then
            workspace:refreshNow()
            assert(task.resolved and workspace.task ~= task)
        elseif action == 'current' then
            diagnostic:acceptResults(document, {})
        elseif action == 'changed' then
            diagnostic:acceptResults(document, {})
            scope.vm:publish(scope.uri / 'other.lua', require('parser').parse('a = 1'))
            assert(task.err == ls.task.CANCELED and workspace.refreshTimer)
        end
        pending:resolve({})
        if action == 'missing' or action == 'current' then
            assert(task:await())
        end
        ls.await.sleep(action == 'changed' and 0.42 or 0.02)
        if action == 'missing' or action == 'changed' then
            assert(workspace.task ~= task and workspace.task:await())
            assert(diagnostic:isCurrent(document))
        elseif action == 'explicit' then
            assert(workspace.task:await())
        else
            assert(workspace.task == task and not workspace.refreshTimer)
        end
    end
end

---@alias Test.DiagnosticNotification { method: string, params: LSP.PublishDiagnosticsParams }

---@async
---@param callback async fun(notifications: Test.DiagnosticNotification[])
---@return Test.DiagnosticNotification[]
local function withMockServer(callback)
    ---@type Test.DiagnosticNotification[]
    local notifications = {}
    local oldServer = ls.server
    ---@diagnostic disable-next-line: missing-fields
    ls.server = {
        positionEncoding = 'utf-8',
        client = {
            capabilities = { textDocument = { publishDiagnostics = { versionSupport = true } } },
            notify = function (_, method, params)
                notifications[#notifications+1] = { method = method, params = params }
            end,
        },
    } --[[@as LanguageServer]]
    callback(notifications)
    ls.server = oldServer
    return notifications
end

do
    local scope <close> = ls.scope.create('diagnostic-order', test.rootUri / 'diagnostic-order')
    local cleanup <close> = ls.gc.node(function ()
        for _, uri in ipairs(scope.uris) do
            ls.file.removeByClient(uri)
            ls.file.removeByServer(uri)
        end
    end)
    for _, name in ipairs { 'a', 'b', 'c', 'd' } do
        local uri = scope.uri / (name .. '.lua')
        scope.uris[#scope.uris+1] = uri
        local file = ls.file.setServerText(uri, 'break')
        if name ~= 'a' then file:setClientText('break', 1) end
        assert(scope:awaitSnapshot(uri))
    end
    local a, b, c, d = table.unpack(scope.uris)
    local workspace = New 'Feature.Diagnostic.Scope' (scope)
    scope.diagnostic = workspace
    require 'language-server'
    local invoke = require 'test.lsp.harness'.invoke
    withMockServer(function () ---@async
        local server = assert(ls.server)
        local published = {}
        invoke('$/activeDocument', { textDocument = { uri = c } }, 'utf-8', server)
        server.client.notify = function (_, method, params)
            if method ~= 'textDocument/publishDiagnostics' then return end
            published[#published+1] = params.uri
            if #published == 1 then
                ls.await.call(function () ---@async
                    invoke('$/activeDocument', { textDocument = { uri = d } }, 'utf-8', server)
                end)
            end
        end
        assert(workspace:refreshNow():await())
        lt.assertEquals(published, { c, d, b, a })
        for _, uri in ipairs(scope.uris) do
            local file = ls.file.setServerText(uri, 'return 1')
            if uri ~= a then file:setClientText('return 1', 2) end
            assert(scope:awaitSnapshot(uri))
        end
        published = {}
        assert(workspace:refreshNow():await())
        lt.assertEquals(published, { d, b, c, a })
    end)
end

---@async
TEST_FRAME('return 1', function (_, uri, scope)
    local workspace = New 'Feature.Diagnostic.Scope' (scope)
    local document = assert(scope:getDocument(uri))
    local previous = ls.server
    local restore <close> = ls.gc.node(function ()
        ls.server = previous
    end)
    local server = require 'language-server'.create()
    server.client.capabilities = {}
    ls.server = server
    local cancelled = workspace:refreshNow()
    cancelled:cancel()
    assert(not server.pendingFullGC)
    assert(workspace:refreshNow():await())
    assert(server.pendingFullGC)
    server.pendingFullGC = nil
    local cached = assert(document.diagnostic).fullResults
    local results = assert(workspace:refreshNow():await())
    assert(results[uri] == cached and not server.pendingFullGC)
end)

TEST_FRAME([=[
break
--[[😀]] goto done
--[[😀]] local x = 1
::done::
return x
]=], function (_, uri, scope)
    local document = scope:getDocument(uri)
    assert(document)

    -- 等待后台事件触发的刷新完成，避免污染 mock 窗口
    ---@diagnostic disable-next-line: await-in-sync
    ls.await.sleep(0.5)

    local file = document.diagnostic
    if not file then
        file = New 'Feature.Diagnostic.File' (scope, uri)
        document.diagnostic = file
    end
    file.lastResults = nil

    local notifications = withMockServer(function ()
        ---@diagnostic disable-next-line: await-in-sync
        file:refreshNow()
        ---@diagnostic disable-next-line: await-in-sync
        ls.await.sleep(0.5)
    end)

    assert(#notifications == 1, 'expected 1 notification, actual ' .. #notifications)
    local n = notifications[1]
    assert(n.method == 'textDocument/publishDiagnostics', tostring(n.method))
    assert(n.params.uri == uri, tostring(n.params.uri))
    lt.assertEquals(#n.params.diagnostics, 2)
    assert(n.params.diagnostics[1].code == 'syntax-break-outside-loop', tostring(n.params.diagnostics[1].code))
    local jump = n.params.diagnostics[2]
    lt.assertEquals(jump.code, 'syntax-jump-local-scope')
    lt.assertEquals(jump.severity, ls.spec.DiagnosticSeverity.Error)
    lt.assertEquals(jump.range, {
        start = { line = 1, character = 11 },
        ['end'] = { line = 1, character = 20 },
    })
    lt.assertEquals(jump.relatedInformation?[1]?.location, {
        uri = uri,
        range = {
            start = { line = 2, character = 17 },
            ['end'] = { line = 2, character = 18 },
        },
    })
end)

TEST_FRAME([[
local x = 1
print(x)
]], function (_, uri, scope)
    local document = scope:getDocument(uri)
    assert(document)
    local file = document.diagnostic
    if not file then
        file = New 'Feature.Diagnostic.File' (scope, uri)
        document.diagnostic = file
    end

    local notifications = withMockServer(function ()
        file:remove()
    end)

    assert(#notifications == 1, 'expected 1 notification, actual ' .. #notifications)
    local n = notifications[1]
    assert(n.method == 'textDocument/publishDiagnostics', tostring(n.method))
    assert(n.params.uri == uri, tostring(n.params.uri))
    assert(#n.params.diagnostics == 0, 'expected 0 diagnostics, actual ' .. #n.params.diagnostics)
end)

TEST_FRAME([[
local x = 1
print(x)
]], function (_, uri, scope)
    local document = assert(scope:getDocument(uri))
    assert(document)
    document.diagnostic = New 'Feature.Diagnostic.File' (scope, uri)

    -- 等待后台事件触发的刷新完成，避免污染 mock 窗口
    ---@diagnostic disable-next-line: await-in-sync
    ls.await.sleep(0.5)

    local notifications = withMockServer(function ()
        assert(document.diagnostic):contribute {
            code    = 'new',
            level   = 1,
            start   = 0,
            finish  = 1,
            message = 'new',
        }
        ---@diagnostic disable-next-line: await-in-sync
        ls.await.sleep(0.2)
    end)

    assert(#notifications == 1, 'expected 1 notification, actual ' .. #notifications)
    local pushed = notifications[1].params.diagnostics
    assert(#pushed == 1, 'expected 1 diagnostic, actual ' .. #pushed)
    assert(pushed[1].code == 'new', 'expected code new, actual ' .. tostring(pushed[1].code))
end)

---@async
TEST_FRAME('break', function (_, uri, scope)
    local document = assert(scope:getDocument(uri))
    local file = New 'Feature.Diagnostic.File' (scope, uri)
    document.diagnostic = file
    local pending = file:refreshNow()
    assert(not pending.resolved)
    file:contribute { code = 'old', level = 1, start = 0, finish = 1, message = 'old' }
    local other = uri .. '.dependency'
    scope.vm:publish(other, document.ast)
    assert(pending.err == ls.task.CANCELED)
    assert(not file.pushTimer and #file.contributions == 0)
    ls.await.sleep(0)
    assert(not file.lastResults and file.generation == -1)
    local workspace = New 'Feature.Diagnostic.Scope' (scope)
    local parent = workspace:refreshNow()
    local child = assert(file.refreshTask)
    assert(not child.resolved)
    scope.vm:publish(other, nil)
    assert(parent.err == ls.task.CANCELED and child.err == ls.task.CANCELED)
    assert(workspace.refreshTimer)
    local fresh = file:refreshNow()
    local short = ls.task.create():executeAsync(function ()
        return not fresh.resolved
    end)
    assert(short:await())
    local results = assert(fresh:await())
    assert(results[1].code == 'syntax-break-outside-loop' and file.generation == scope.vm.generation)
end)

TEST_FRAME('local x = 1', function (_, uri, scope)
    local file = New 'Feature.Diagnostic.File' (scope, uri)
    local previous = { code = 'unused-local', level = 4, start = 6, finish = 7, message = 'previous' }
    local updated = { code = 'unused-local', level = 4, start = 6, finish = 7, message = 'updated' }
    local syntax = { code = 'miss-exp', level = 1, start = 9, finish = 10, message = 'error', fromParser = true }
    file.contributions = { previous }
    file:pushNow()
    file:pushPartial({ syntax })
    lt.assertEquals(file.lastResults, { previous, syntax })
    file.contributions = { syntax }
    file:pushPartial()
    lt.assertEquals(file.lastResults, { previous, syntax })
    file.contributions = { syntax, updated }
    file:pushPartial()
    lt.assertEquals(file.lastResults, { updated, syntax })
    file:pushPartial({})
    lt.assertEquals(file.lastResults, { updated })
    file.contributions = {}
    file:pushNow()
    lt.assertEquals(file.lastResults, {})
end)

---@async
TEST_FRAME('break', function (_, uri, scope)
    local document = assert(scope:getDocument(uri))
    local file = New 'Feature.Diagnostic.File' (scope, uri)
    document.diagnostic = file
    local pending
    do
        local first <close> = scope:beginCompletion()
        do
            local second <close> = scope:beginCompletion()
            pending = file:refreshNow()
            assert(scope.activeCompletions == 2)
            -- 补全仍在等待时，后台诊断可以继续推进。
            assert(pending:await()[1].code == 'syntax-break-outside-loop')
        end
        assert(pending.resolved and scope.activeCompletions == 1)
    end
    local results = assert(pending:await())
    assert(results[1].code == 'syntax-break-outside-loop' and scope.activeCompletions == 0)
end)

---@async
TEST_FRAME('do do end do local x = 1 end end do end', function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local blockScope = require 'feature.diagnostic.block-scope'
    local blocks = blockScope.build(assert(scope.vm:getCurrentSnapshot(uri)))
    for start = 0, #text + 1 do
        for finish = start, #text + 1 do
            local owner
            for _, info in ipairs(blocks.list) do
                if info.start <= start and finish <= info.finish then
                    owner = info.node
                end
            end
            lt.assertEquals(blockScope.ownerOf(blocks, start, finish), owner)
        end
    end
end)

---@async
TEST_FRAME(('do end\n'):rep(520), function (_, uri, scope)
    local blockScope = require 'feature.diagnostic.block-scope'
    local track = require 'feature.diagnostic.generation'
    local ast = assert(scope.vm:getCurrentSnapshot(uri))
    local completed = false
    ---@async
    local scan = ls.task.create():executeSync(function (task)
        track(scope.vm, task)
        blockScope.build(ast)
        completed = true
    end)
    assert(not completed)
    local publisher = ls.task.create():executeSync(function (task)
        track(scope.vm, task)
        scope.vm:publish(uri, nil)
        completed = true
    end)
    ls.await.sleep(0)
    assert(not completed and scan.err == ls.task.CANCELED and publisher.err == ls.task.CANCELED)
end)

---@async
TEST_FRAME('goto missing', function (_, uri, scope)
    local target = uri
    ls.feature.provider.diagnostic(function (param, accept)
        if param.uri ~= target then
            return
        end
        for _, finish in ipairs { 12, 8 } do
            accept { code = 'undefined-global', level = 2, start = 5, finish = finish, message = 'first' }
        end
        accept { code = 'unused-local', level = 4, start = 5, finish = 12, message = 'second' }
    end)
    local file = New 'Feature.Diagnostic.File' (scope, uri)
    local results = assert(file:refreshNow():await())
    local cached = file:refreshNow():await()
    assert(results == cached and #results == 3, ls.inspect(results))
    assert(results[1].code == 'syntax-no-visible-label')
    assert(results[2].code == 'undefined-global' and results[2].finish == 12)
    assert(results[3].code == 'unused-local')
    local pushed = assert(file.lastResults)
    assert(#pushed == 3 and pushed ~= results)
    for _, item in ipairs(pushed) do
        assert(item.start == 5 and item.finish == 12, ls.inspect(item))
    end
end, {
    ['Lua.diagnostics.neededFileStatus'] = {
        ['unused-local'] = 'Any!',
        ['undefined-global'] = 'Any!',
    },
})

TEST_FRAME('return 1', function (_, uri, scope)
    local document = assert(scope:getDocument(uri))
    local diag = New 'Feature.Diagnostic.File' (scope, uri)
    local notifications = withMockServer(function ()
        document.file:setClientText('return 1', 1)
        diag:pushNow()
        document.file:setClientText('return 2', 7)
        diag:pushNow()
        diag:pushNow()
    end)
    document.file:removeByClient()
    lt.assertEquals(#notifications, 2)
    lt.assertEquals(notifications[1].params.version, 1)
    lt.assertEquals(notifications[2].params.version, 7)
    lt.assertEquals(notifications[2].params.diagnostics, {})
end)

---@async
TEST_FRAME("---@type Filter<'open'>\nlocal value\nreturn value", function (_, uri, scope)
    local vm = scope.vm
    local source = scope.uri / 'filter.lua'
    local parse = require 'parser'.parse
    local file = New 'Feature.Diagnostic.File' (scope, uri)
    ---@async
    local function check(constraint, count)
        vm:publish(source, parse("---@alias Filter<T: " .. constraint .. "> T"))
        local diagnostics = assert(file:refreshNow():await())
        lt.assertEquals(diagnostics, ls.feature.diagnostic(uri))
        local invalid = 0
        for _, item in ipairs(diagnostics) do
            if item.code == 'cats-type-argument-mismatch' then invalid = invalid + 1 end
        end
        lt.assertEquals(invalid, count)
    end
    check('string', 0)
    check("'close'", 1)
    check("'open'|'close'", 0)
    vm:publish(source, nil)
end)

---@async
TEST_FRAME('---@type FutureRecord\nlocal t\nreturn t', function (_, uri, scope)
    local vm = scope.vm
    scope:buildRoots({})
    local builtin = scope.roots[2].uri / 'rules.lua'
    local source = scope.uri / 'future-record.lua'
    local unrelated = scope.uri / 'other-record.lua'
    local parse = require 'parser'.parse
    vm:publish(builtin, parse('--[[@@@diagnostic readonly-rule\nreturn\n]]'))
    vm:publish(source, parse('return 1'))
    vm:publish(unrelated, parse('return 2'))
    local document = assert(scope:getDocument(uri))
    local file = New 'Feature.Diagnostic.File' (scope, uri)
    ---@async
    local function compare(missing, arity)
        local cached = assert(file:refreshNow():await())
        local actual = ls.feature.diagnostic(uri)
        lt.assertEquals(cached, actual)
        local count, invalid = 0, 0
        for _, item in ipairs(actual) do
            if item.code == 'cats-undefined-name' then count = count + 1 end
            if item.code == 'cats-type-argument-count' then invalid = invalid + 1 end
        end
        lt.assertEquals(count, missing)
        lt.assertEquals(invalid, arity or 0)
        return cached
    end
    local original = compare(1)
    vm:publish(unrelated, parse('return 3'))
    assert(file:isCurrent(document))
    assert(compare(1) == original)
    vm:publish(source, parse('---@class FutureRecord'))
    assert(not file:isCurrent(document))
    compare(0)
    vm:publish(source, parse('---@class FutureRecord<T>'))
    assert(not file:isCurrent(document))
    compare(0, 1)
    vm:publish(source, parse('---@class FutureRecord<T = integer>'))
    compare(0)
    vm:publish(source, parse('---@alias FutureRecord<T> T'))
    compare(0, 1)
    vm:publish(source, parse('---@class ChangedName'))
    compare(1)
    vm:publish(source, parse('---@class FutureRecord'))
    compare(0)
    vm:publish(source, nil)
    compare(1)
    vm:publish(unrelated, nil)
    vm:publish(builtin, nil)
end, { ['Lua.diagnostics.neededFileStatus'] = { ['cats-undefined-name'] = 'Any' } })
