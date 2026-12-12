local File = require 'feature.diagnostic.file'

require 'language-server.progress'

---@alias Test.DiagnosticNotification { method: string, params: LSP.PublishDiagnosticsParams }

---@param callback fun(notifications: Test.DiagnosticNotification[])
---@return Test.DiagnosticNotification[]
local function withMockServer(callback)
    ---@type Test.DiagnosticNotification[]
    local notifications = {}
    local oldServer = ls.server
    ---@diagnostic disable-next-line: missing-fields
    ls.server = {
        positionEncoding = 'utf-8',
        client = {
            notify = function (_, method, params)
                notifications[#notifications+1] = { method = method, params = params }
            end,
        },
    }
    callback(notifications)
    ls.server = oldServer
    return notifications
end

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
    assert(n.params.diagnostics[1].code == 'break-outside', tostring(n.params.diagnostics[1].code))
    local jump = n.params.diagnostics[2]
    lt.assertEquals(jump.code, 'jump-local-scope')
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
    local document = scope:getDocument(uri)
    assert(document)
    document.diagnostic = New 'Feature.Diagnostic.File' (scope, uri)

    -- 等待后台事件触发的刷新完成，避免污染 mock 窗口
    ---@diagnostic disable-next-line: await-in-sync
    ls.await.sleep(0.5)

    local notifications = withMockServer(function ()
        document.diagnostic:contribute {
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
    local fresh = file:refreshNow()
    local short = ls.task.create():executeAsync(function ()
        return not fresh.resolved
    end)
    assert(short:await())
    local results = assert(fresh:await())
    assert(results[1].code == 'break-outside' and file.generation == scope.vm.generation)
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
    assert(results[1].code == 'no-visible-label')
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
