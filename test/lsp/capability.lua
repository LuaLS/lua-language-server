local harness = require 'test.lsp.harness'
local clientOptions = require 'language-server.initialization-options'

require 'language-server.capability.workspace.did-change-configuration'
require 'language-server.capability.document-synchronization.did-open-text-document'
require 'language-server.capability.document-synchronization.did-close-text-document'
require 'language-server.capability.language-features.completion'
require 'language-server.capability.language-features.go-to-definition'
require 'language-server.capability.language-features.go-to-declaration'
require 'language-server.capability.language-features.go-to-implementation'

-- LSP 协议回归：能力注册与服务器入口与功能语义无关，独立于 feature 测试保留
assert(harness.invoke ~= nil)

do
    assert(clientOptions(nil) == nil)
    for _, value in ipairs { false, 42, 'text' } do
        ---@type LSP.InitializeParams
        local params = { processId = nil, rootUri = nil, initializationOptions = value, capabilities = {} }
        assert(clientOptions(params) == nil and params.initializationOptions == value)
    end
    local options = { statusBar = true }
    assert(clientOptions { processId = nil, rootUri = nil, initializationOptions = options, capabilities = {} } == options)
end
assert(ls.capability.registered['workspace/didChangeConfiguration'] ~= nil)

do
    local scope <close> = ls.scope.create('status-count', test.rootUri / 'status-count')
    local uri = scope.uri / 'test.lua'
    local parse = require 'parser'.parse
    local before = ls.scope.countSnapshots()
    scope.vm:publish(uri, parse('return 1'))
    lt.assertEquals(ls.scope.countSnapshots(), before + 1)
    scope.vm:publish(uri, parse('return 2'))
    lt.assertEquals(ls.scope.countSnapshots(), before + 1)
    scope.vm:publish(uri, nil)
    lt.assertEquals(ls.scope.countSnapshots(), before)
end

do
    require 'language-server.capability.language-features.actions'
    local scope <close> = ls.scope.create('lenses', test.rootUri / 'lenses')
    local uri = scope.uri / 'lens.lua'
    local file <close> = ls.file.setServerText(uri, [=[
--[[@@@hover help
return 'help'
]]
local function f() end
]=])
    assert(scope:awaitSnapshot(uri))
    assert(ls.feature.hover(uri, 0))
    ---@async
    ---@param meta boolean
    ---@param references boolean
    local function check(meta, references)
        local lenses = harness.invoke('textDocument/codeLens', { textDocument = { uri = uri } }, 'utf-16') or {}
        lt.assertEquals(#lenses, (meta and 1 or 0) + (references and 1 or 0))
        if meta then
            lt.assertEquals(lenses[1].range.start, { line = 0, character = 13 })
            assert(lenses[1].command.title:find('Callback · Executions 1 | CPU time', 1, true))
        end
        if references then
            lt.assertEquals(lenses[#lenses].range.start.line, 3)
            lt.assertEquals(lenses[#lenses].data.uri, uri)
        end
    end
    check(true, true)
    scope.config:set(scope.uri, 'Lua.codeLens.enable', false)
    check(true, false)
    scope.config:set(scope.uri, 'Lua.codeLens.enable', true)
    check(true, true)
    scope.config:set(scope.uri, 'Lua.codeLens.metaprogram', false)
    check(false, true)
    scope.config:set(scope.uri, 'Lua.codeLens.enable', false)
    check(false, false)
end

local languageServer = require 'language-server.language-server'
assert(type(languageServer.create) == 'function')

do
    local server = languageServer.create()
    local scope <close> = ls.scope.create('config-change', test.rootUri / 'config-change')
    server.scopes[1] = scope
    server.client.capabilities = {}
    ---@async
    local function configure(settings)
        harness.invoke('workspace/didChangeConfiguration', { settings = settings }, 'utf-16', server)
    end
    local changes = 0
    function scope:reload()
        changes = changes + 1
        self.configRevision = self.configRevision + 1
    end
    configure({})
    configure({})
    lt.assertEquals(changes, 1)
    configure({ Lua = { runtime = { path = { 'a/?.lua' } } } })
    configure({ Lua = { runtime = { path = { 'a/?.lua' } } } })
    lt.assertEquals(changes, 2)
    configure({})
    lt.assertEquals(changes, 3)
    server.client.capabilities = { workspace = { configuration = true } }
    server.client.params = {}
    local associations = { ['*.luax'] = 'lua' }
    function server.client:awaitRequest()
        return { {}, associations }
    end
    configure({})
    configure({})
    lt.assertEquals(changes, 4)
    associations = {}
    configure({})
    lt.assertEquals(changes, 5)
end

require 'language-server.capability.lifecycle-messages.cancel-request'
do
    local server = languageServer.create()
    server.transport = require 'transport'.create()
    local delivered = 0
    local function reject(err)
        assert(err == ls.task.CANCELED or err == ls.task.CLOSED)
        delivered = delivered + 1
    end
    local function run()
        delivered = delivered + 100
    end
    local pending = server.transport.pendingMap
    pending[1] = ls.task.create():onRejected(reject):executeAsync(run)
    pending[2] = ls.task.create():onRejected(reject):executeAsync(run)
    ls.capability.registered['$/cancelRequest'].callback(server, { id = 1 }, ls.task.create())
    assert(pending[1].err == ls.task.CANCELED and delivered == 1)
    local _, _, _, close = server.transport:listen()
    close()
    ls.await.sleep(0)
    assert(pending[2].err == ls.task.CLOSED and delivered == 2)
end

do
    local transport = require 'transport'.create()
    local input = ''
    local written = {}
    for id = 1, 2 do
        input = input .. require 'transport.jsonrpc'.encode { id = id, method = 'workspace/diagnostic', params = {} }
    end
    transport.io = {
        read = function (_, len)
            local chunk
            if len == 'L' then
                chunk = input:match '^[^\n]*\n'
            else
                chunk = input:sub(1, len)
            end
            input = input:sub(#chunk + 1)
            return chunk
        end,
        write = function (_, text)
            written[#written+1] = ls.json.decode(text:match '\r\n\r\n(.*)$')
        end,
    }
    local clientTask = assert(transport:next())
    local serverTask = assert(transport:next())
    for _, task in ipairs { clientTask, serverTask } do
        transport:allowServerCancel(task, { retriggerRequest = true })
    end
    transport:cancelByClient(1)
    serverTask:cancel()
    ls.await.sleep(0)
    lt.assertEquals(written[1].error.code, ls.spec.ErrorCodes.RequestCancelled)
    lt.assertEquals(written[2].error.code, ls.spec.ErrorCodes.ServerCancelled)
    lt.assertEquals(written[2].error.data, { retriggerRequest = true })
end

require 'language-server.capability.lifecycle-messages.initialize'
for _, case in ipairs {
    { { general = { positionEncodings = { 'utf-16', 'utf-8' } } }, 'utf-8' },
    { { offsetEncoding = { 'utf-8' } }, 'utf-8' },
    { { general = { positionEncodings = { 'utf-16' } }, offsetEncoding = { 'utf-8' } }, 'utf-16' },
    { {}, 'utf-16' },
} do
    local server = languageServer.create()
    local task <close> = ls.task.create()
    ls.capability.registered['initialize'].callback(server, { capabilities = case[1] }, task)
    lt.assertEquals(task:await().capabilities.positionEncoding, case[2])
    lt.assertEquals(ls.capability.serverCapabilities.positionEncoding, nil)
end

local root = test.rootUri / 'lsp-completion'
local uri = root / 'usage.lua'
local scope <close> = ls.scope.create('lsp-completion-test', root)
local encoding = 'utf-16'

harness.invoke('textDocument/didOpen', {
    textDocument = {
        uri = uri,
        languageId = 'lua',
        version = 1,
        text = "local t = { ['a.b.c'] = 1 }\nreturn '😀', t.",
    },
}, encoding)
assert(scope:awaitSnapshot(uri))

local items = harness.invoke('textDocument/completion', {
    textDocument = { uri = uri },
    position = { line = 1, character = 15 },
}, encoding)
lt.assertEquals(#items, 1)
lt.assertEquals(items[1].label, "'a.b.c'")
lt.assertEquals(items[1].textEdit, {
    range = { start = { line = 1, character = 15 }, ['end'] = { line = 1, character = 15 } },
    newText = "['a.b.c']",
})
lt.assertEquals(items[1].additionalTextEdits, {
    {
        range = { start = { line = 1, character = 14 }, ['end'] = { line = 1, character = 15 } },
        newText = '',
    },
})

local byteConverter = assert(scope:getDocument(uri)):makeLSPConverter('utf-8')
lt.assertEquals(byteConverter:at { line = 1, character = 16 }, 44)
do
    local converter = scope:makeLSPConverter('utf-8')
    ---@type Range
    local offsets = { 0, 5 }
    ---@type LSP.Range
    local range = { start = { line = 0, character = 0 }, ['end'] = { line = 0, character = 5 } }
    lt.assertEquals(byteConverter:range(0, 5), range)
    lt.assertEquals(byteConverter:range(offsets), range)
    lt.assertEquals(byteConverter:range(range), range)
    local location = { uri = uri, range = offsets, originRange = offsets }
    lt.assertEquals(converter:location(location), { uri = uri, range = range })
    lt.assertEquals(converter:location(uri, offsets), { uri = uri, range = range })
    local link = {
        targetUri = uri,
        targetRange = range,
        targetSelectionRange = range,
        originSelectionRange = range,
    }
    lt.assertEquals(converter:locationLink(location), link)
    lt.assertEquals(converter:locationLink(uri, offsets, offsets, offsets), link)
end
local byteItems = harness.invoke('textDocument/completion', {
    textDocument = { uri = uri },
    position = { line = 1, character = 17 },
}, 'utf-8')
lt.assertEquals(#byteItems, 1)
lt.assertEquals(byteItems[1].label, "'a.b.c'")
lt.assertEquals(byteItems[1].textEdit.range, {
    start = { line = 1, character = 17 }, ['end'] = { line = 1, character = 17 },
})
lt.assertEquals(byteItems[1].additionalTextEdits[1].range, {
    start = { line = 1, character = 16 }, ['end'] = { line = 1, character = 17 },
})

---@type CompletionItem
local legacyDeprecatedItem = {
    label = 'legacy-deprecated',
    tags = { ls.spec.CompletionItemTag.Deprecated },
}
rawset(legacyDeprecatedItem, 'deprecated', true)
local removeDeprecatedProvider = ls.feature.provider.completion(function (_, action)
    action.push(legacyDeprecatedItem)
end)
local taggedItems = harness.invoke('textDocument/completion', {
    textDocument = { uri = uri },
    position = { line = 1, character = 15 },
}, encoding)
removeDeprecatedProvider()
local forwarded
for _, item in ipairs(taggedItems) do
    if item.label == legacyDeprecatedItem.label then
        forwarded = item
        break
    end
end
assert(forwarded)
lt.assertEquals(forwarded.tags, { ls.spec.CompletionItemTag.Deprecated })
assert(rawget(forwarded, 'deprecated') == nil)

harness.invoke('textDocument/didClose', { textDocument = { uri = uri } }, encoding)

assert(ls.capability.serverCapabilities.declarationProvider)
local navigationUri = root / 'navigation.lua'
local text, marks = test.catch([[
---@class A
---@field <!f!> fun()
local M = {}
function M.<!f!>() end

---@class Other
local N = {}
function N.f() end

---@type A
local m
print(m.<?f?>)
]], '!?')
harness.invoke('textDocument/didOpen', {
    textDocument = { uri = navigationUri, languageId = 'lua', version = 1, text = text },
}, encoding)
assert(scope:awaitSnapshot(navigationUri))
local document = assert(scope:getDocument(navigationUri))
local converter = document:makeLSPConverter(encoding)
local params = {
    textDocument = { uri = navigationUri },
    position = converter:position(marks['?'][1][1]),
}
local annotated = { uri = navigationUri, range = converter:range(marks['!'][1]) }
local implemented = { uri = navigationUri, range = converter:range(marks['!'][2]) }
lt.assertEquals(harness.invoke('textDocument/definition', params, encoding), { annotated, implemented })
lt.assertEquals(harness.invoke('textDocument/declaration', params, encoding), { annotated })
lt.assertEquals(harness.invoke('textDocument/implementation', params, encoding), { implemented })
harness.invoke('textDocument/didClose', { textDocument = { uri = navigationUri } }, encoding)

do
    local server = languageServer.create()
    local root = test.rootUri / 'folder-game'
    local sdk = test.rootUri / 'folder-tools'
    local nextSdk = test.rootUri / 'folder-tools-next'
    server.client.capabilities = {}
    server.client.params = {
        workspaceFolders = {
            { uri = root, name = 'Game' },
            { uri = sdk, name = 'Team SDK' },
        },
    }
    function server:loadClientConfig()
        return false
    end
    function server:reconcileFolders() end
    server:initialized()
    local scope = assert(server.scopes[1])
    local config = scope.config
    config:applyClientConfig { ['workspace.library'] = { '${workspaceFolder:Team SDK}/api' } }
    local function libraries()
        return config:get(root, 'Lua.workspace.library')
    end
    local changes = 0
    function scope:reload()
        changes = changes + 1
    end
    ---@async
    local function change(removed, added)
        harness.invoke('workspace/didChangeWorkspaceFolders', {
            event = { removed = removed, added = added },
        }, 'utf-16', server)
    end
    lt.assertEquals(libraries(), { sdk / 'api' })
    change({ { uri = sdk, name = 'Team SDK' } }, {})
    lt.assertEquals(libraries(), {})
    change({}, { { uri = nextSdk, name = 'Team SDK' } })
    lt.assertEquals(libraries(), { nextSdk / 'api' })
    change({ { uri = nextSdk, name = 'Team SDK' } }, { { uri = nextSdk, name = 'Renamed' } })
    lt.assertEquals(libraries(), {})
    change({ { uri = nextSdk, name = 'Renamed' } }, {})
    lt.assertEquals(changes, 3)
    scope:remove()
end

do
    local server = languageServer.create()
    local project = test.rootUri / 'safe-project'
    local other = test.rootUri / 'second-project'
    local virtual = { uri = 'craftos-pc://129/', name = 'CraftOS' }
    local disk = { uri = 'file:///c%3A/', name = 'Disk' }
    local rootFolder = { uri = 'file:///', name = 'Root' }
    local added = {}
    server.client.capabilities = {}
    function server:addFolder(folderUri)
        added[#added+1] = folderUri
    end
    function server:reconcileFolders() end
    server.client.params = {
        workspaceFolders = {
            virtual,
            { uri = project, name = 'Project' },
            disk,
            rootFolder,
            { uri = 'file:///tmp/..', name = 'Parent' },
        },
    }
    server:initialized()
    lt.assertEquals(added, { project })
    lt.assertEquals(server.workspaceFolderNames, { [project] = 'Project' })
    harness.invoke('workspace/didChangeWorkspaceFolders', {
        event = {
            removed = {},
            added = {
                virtual,
                { uri = 'fmtk:/game', name = 'Game' },
                { uri = 'file:///C:', name = 'Drive' },
                rootFolder,
                { uri = other, name = 'Other' },
            },
        },
    }, 'utf-16', server)
    lt.assertEquals(added, { project, other })
    lt.assertEquals(server.workspaceFolderNames, { [project] = 'Project', [other] = 'Other' })
    local mixed = languageServer.create()
    mixed.client.capabilities = {}
    mixed.client.params = { workspaceFolders = { virtual }, rootUri = other }
    mixed.addFolder = server.addFolder
    mixed:initialized()
    lt.assertEquals(added, { project, other })
    for _, folderUri in ipairs { virtual.uri, disk.uri, rootFolder.uri, project } do
        local legacy = languageServer.create()
        legacy.client.capabilities = {}
        legacy.client.params = { rootUri = folderUri }
        legacy.addFolder = server.addFolder
        legacy:initialized()
    end
    lt.assertEquals(added, { project, other, project })
end
