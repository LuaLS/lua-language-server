require 'language-server.task'

local File = require 'feature.diagnostic.file'

local function withMockServer(callback)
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

TEST_FRAME([[
break
]], function (_, uri, scope)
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
    file.calculated = false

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
    assert(#n.params.diagnostics == 1, 'expected 1 diagnostic, actual ' .. #n.params.diagnostics)
    assert(n.params.diagnostics[1].code == 'break-outside', tostring(n.params.diagnostics[1].code))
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
