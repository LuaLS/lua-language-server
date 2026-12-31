local harness = require 'test.lsp.harness'
local languageServer = require 'language-server.language-server'
require 'language-server.capability.language-features.completion'
require 'language-server.capability.lifecycle-messages.initialize'

local scope <close> = ls.scope.create('completion-defaults', test.rootUri / 'completion-defaults')
scope.config:set(scope.uri, 'Lua.completion.callSnippet', 'Both')
local uri = scope.uri / 'main.lua'
local file <close> = ls.file.setServerText(uri, '')

---@async
local function complete(defaults, trigger, minimal)
    local server = languageServer.create()
    harness.invoke('initialize', {
        capabilities = { textDocument = { completion = {
            completionItem = not minimal and {
                snippetSupport = true,
                labelDetailsSupport = true,
                resolveSupport = { properties = { 'detail', 'documentation' } },
            } or nil,
            completionList = defaults and { itemDefaults = defaults },
        } } },
    }, 'utf-16', server)
    local list = harness.invoke('textDocument/completion', {
        textDocument = { uri = uri },
        position = { line = 2, character = 18 },
        context = trigger and { triggerKind = 2, triggerCharacter = '.' } or { triggerKind = 1 },
    }, 'utf-16', server)
    return list, server
end

file:setClientText([=[
local t = { count = 1 }
function t.read(id) end
--[[😀]] return t.]=], 1)
local plain = complete(nil, true)
local shared, server = complete({ 'editRange' }, true)
assert(plain.isIncomplete and not plain.itemDefaults)
assert(shared.isIncomplete and shared.itemDefaults)
local range = { start = { line = 2, character = 18 }, ['end'] = { line = 2, character = 18 } }
lt.assertEquals(shared.itemDefaults.editRange, range)
lt.assertEquals(#shared.items, #plain.items)
local count, method, snippet
for i, item in ipairs(shared.items) do
    local original = plain.items[i]
    lt.assertEquals(item.label, original.label)
    lt.assertEquals(item.sortText, original.sortText)
    lt.assertEquals(item.insertTextFormat, original.insertTextFormat)
    lt.assertEquals(item.filterText, original.filterText)
    lt.assertEquals(original.textEdit.range, range)
    lt.assertEquals(item.textEditText or item.label, original.textEdit.newText)
    assert(not item.textEdit)
    if item.label == 'count' then
        count = item
    elseif item.insertTextFormat == 2 then
        snippet = item
    else
        method = item
    end
end
assert(count and not count.textEditText)
lt.assertEquals(assert(method).textEditText, 'read')
lt.assertEquals(assert(snippet).textEditText, 'read(${1:id})')
local resolved = harness.invoke('completionItem/resolve', snippet, 'utf-16', server)
lt.assertEquals(resolved.textEditText, snippet.textEditText)
assert(resolved.detail)
local manual = complete({ 'editRange' })
lt.assertEquals(manual.isIncomplete, false)
lt.assertEquals(manual.itemDefaults.editRange, range)
local minimal = complete({ 'editRange' }, true, true)
lt.assertEquals(minimal.isIncomplete, false)
lt.assertEquals(minimal.itemDefaults.editRange, range)
for _, item in ipairs(minimal.items) do
    assert(item.insertTextFormat ~= 2 and not item.textEdit)
end
local other = complete({ 'data' })
assert(not other.items and other[1].textEdit)

file:setClientText([=[
---@type { count: integer, [7]: boolean }
local t
--[[😀]] return t.]=], 2)
local mixed = complete({ 'editRange' }, true)
assert(not mixed.itemDefaults)
local starts = {}
for _, item in ipairs(mixed.items) do
    starts[item.label] = item.textEdit.range.start.character
end
lt.assertEquals(starts.count, 18)
lt.assertEquals(starts['7'], 17)
