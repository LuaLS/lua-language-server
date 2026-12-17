local harness = require 'test.lsp.harness'

require 'language-server.capability.document-synchronization.did-open-text-document'
require 'language-server.capability.document-synchronization.did-change-text-document'
require 'language-server.capability.document-synchronization.did-close-text-document'
require 'language-server.capability.language-features.hover'

local root = test.rootUri / 'lsp-hover'
local uri = root / 'usage.lua'
local modelUri = root / 'model.lua'
local scope <close> = ls.scope.create('lsp-hover-test', root)
local encoding = 'utf-16'

---@async
---@param uri Uri
---@param text string
local function open(uri, text)
    harness.invoke('textDocument/didOpen', {
        textDocument = { uri = uri, languageId = 'lua', version = 1, text = text },
    }, encoding)
end

local text, marks = test.catch([[
local value = model
return "😀", <?value?>
]], '?')

open(uri, text)
open(modelUri, 'model = 21')
assert(scope:awaitSnapshot(modelUri))

local document = assert(scope:getDocument(uri))
local offset = marks['?'][1][1] + 1
local position = document:makeLSPConverter(encoding):position(offset)

---@async
---@param name string
local function expectHover(name)
    local result = harness.invoke('textDocument/hover', {
        textDocument = { uri = uri },
        position = position,
    }, encoding)
    lt.assertEquals(result, {
        contents = { kind = 'markdown', value = '```lua\nlocal value: {}\n```' % { name } },
        range = {
            start = { line = 1, character = 13 },
            ['end'] = { line = 1, character = 18 },
        },
    })
end

expectHover('21')
local ast = assert(document.ast)
for index, case in ipairs {
    { 'model = false', 'false' },
    { "model = 'loaded'", "'loaded'" },
    { '---@type string | false | nil\nlocal value\nmodel = value', 'string | false | nil' },
} do
    harness.invoke('textDocument/didChange', {
        textDocument = { uri = modelUri, version = index + 1 },
        contentChanges = { { text = case[1] } },
    }, encoding)
    assert(scope:awaitSnapshot(modelUri))
    expectHover(case[2])
    assert(document.ast == ast)
end

for _, openedUri in ipairs { uri, modelUri } do
    harness.invoke('textDocument/didClose', { textDocument = { uri = openedUri } }, encoding)
end

lt.assertEquals(harness.invoke('textDocument/hover', {
    textDocument = { uri = uri },
    position = position,
}, encoding), nil)
