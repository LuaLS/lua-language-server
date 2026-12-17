local harness = require 'test.lsp.harness'

require 'language-server.capability.workspace.did-change-configuration'
require 'language-server.capability.document-synchronization.did-open-text-document'
require 'language-server.capability.document-synchronization.did-close-text-document'
require 'language-server.capability.language-features.completion'
require 'language-server.capability.language-features.go-to-definition'
require 'language-server.capability.language-features.go-to-declaration'
require 'language-server.capability.language-features.go-to-implementation'

-- LSP 协议回归：能力注册与服务器入口与功能语义无关，独立于 feature 测试保留
assert(harness.invoke ~= nil)
assert(ls.capability.registered['workspace/didChangeConfiguration'] ~= nil)

local languageServer = require 'language-server.language-server'
assert(type(languageServer.create) == 'function')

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
