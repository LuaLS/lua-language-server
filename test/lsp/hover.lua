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

-- 编辑期间磁盘也被修改。关闭后恢复最新磁盘文本，重新打开允许从低版本开始。
local disk <close> = ls.file.setServerText(modelUri, 'model = 42')
expectHover('string | false | nil')
harness.invoke('textDocument/didClose', { textDocument = { uri = modelUri } }, encoding)
assert(scope:awaitSnapshot(modelUri))
expectHover('42')
harness.invoke('textDocument/didChange', {
    textDocument = { uri = modelUri, version = 99 },
    contentChanges = { { text = 'model = 99' } },
}, encoding)
assert(not disk:isOpenedByClient())
open(modelUri, 'model = 55')
assert(scope:awaitSnapshot(modelUri))
expectHover('55')
harness.invoke('textDocument/didChange', {
    textDocument = { uri = modelUri, version = 2 },
    contentChanges = { {
        range = { start = { line = 0, character = 8 }, ['end'] = { line = 0, character = 10 } },
        text = '63',
    } },
}, encoding)
assert(scope:awaitSnapshot(modelUri))
expectHover('63')

for _, openedUri in ipairs { uri, modelUri } do
    harness.invoke('textDocument/didClose', { textDocument = { uri = openedUri } }, encoding)
end

lt.assertEquals(harness.invoke('textDocument/hover', {
    textDocument = { uri = uri },
    position = position,
}, encoding), nil)

local serial = 0
---@async
local function sample(code)
    serial = serial + 1
    local file = root / ('preview{}.lua' % { serial })
    local content, positions = test.catch(code, '?')
    open(file, content)
    assert(scope:awaitSnapshot(file))
    local converter = assert(scope:getDocument(file)):makeLSPConverter(encoding)
    ---@async
    local function query(level, index)
        return harness.invoke('textDocument/hover', {
            textDocument = { uri = file },
            position = converter:position(positions['?'][index or 1][1]),
            level = level,
        }, encoding)
    end
    return query, file
end

local function set(name, value)
    scope.config:set(root, 'Lua.hover.' .. name, value)
end

local function has(result, label)
    return result and result.contents.value:find(label, 1, true) ~= nil
end

---@async
local function record(size)
    local keys = {}
    for i = size, 1, -1 do keys[#keys+1] = 'k{%02d} = {}' % { i, i } end
    return sample('local <?row?> = { ' .. table.concat(keys, ', ') .. ' }\nreturn <?row?>')
end

local exact = record(20)
lt.assertEquals(exact(1).maxLevel, 1)
assert(has(exact(1), 'k20: 20') and not has(exact(1), '...(+'))
local row = record(21)
for _, index in ipairs { 1, 2 } do
    local expanded = row(2, index)
    lt.assertEquals(expanded.maxLevel, 2)
    assert(has(expanded, 'k21: 21') and not has(expanded, '...(+'))
    local first = row(1, index)
    lt.assertEquals(first.maxLevel, 2)
    assert(has(first, 'k01: 1') and has(first, 'k20: 20') and not has(first, 'k21: 21'))
    assert(has(first, '...(+1)'))
    lt.assertEquals(row(nil, index).contents.value, first.contents.value)
    lt.assertEquals(row(2, index), expanded)
    assert(has(row(0, index), 'local row: table'))
end
set('previewFields', 0)
assert(has(row(1), 'local row: table') and not has(row(1), 'k01'))
set('previewFields', -1)
assert(has(row(1), 'k21: 21') and not has(row(1), '...(+'))
set('previewFields', 1)
local class = sample([[
---@class ConfigPreviewBase
---@field z integer
---@class ConfigPreview: ConfigPreviewBase
---@field a string
---@field z integer
---@type <?ConfigPreview?>
local <?obj?>
]])
assert(has(class(0), '(class) ConfigPreview'))
assert(has(class(1, 2), 'a: string') and has(class(1, 2), '...(+1)'))
assert(has(class(2, 2), 'z: integer') and not has(class(2, 2), '...(+'))
do
    local preview, file = sample([[
---@class DeferredPreview
---@field private alpha integer
---@field title string
local Panel = {}
function Panel:zeta() return 42 end
---@type DeferredPreview
local item
return <?item?>, item:<?zeta?>()
]])
    local snapshot = assert(scope.vm.files[file])
    local method
    for node, kind in ipairs(snapshot.kind) do
        if kind == 'function' then method = node end
    end
    assert(method)
    local first = preview(1)
    assert(has(first, 'title: string') and has(first, '...(+1)'))
    assert(not has(first, 'zeta') and not has(first, 'alpha'))
    lt.assertEquals(first.maxLevel, 2)
    lt.assertEquals(scope.vm.values[file]?[method], nil)
    local expanded = preview(2)
    assert(has(expanded, 'zeta: function') and not has(expanded, '...(+'))
    assert(ls.vm.isSignature(scope.vm.values[file]?[method]))
    lt.assertEquals(preview(1), first)
    assert(has(preview(1, 2), 'zeta'))
    set('previewFields', 0)
    assert(not has(preview(1), 'title'))
    set('previewFields', -1)
    local unlimited = preview(1)
    assert(has(unlimited, 'title: string') and has(unlimited, 'zeta: function'))
    assert(not has(unlimited, 'alpha') and not has(unlimited, '...(+'))
    set('previewFields', 1)
end
do
    set('previewFields', 2)
    local preview, file = sample([[
---@class SummaryPreview
local Panel = {}
function Panel:fetch(<?id?>) return { value = 73 } end
---@return string
function Panel:title() end
---@type SummaryPreview
local <?item?>
local <?answer?> = item:<?fetch?>(1).value
local <?title?> = item:title()
]])
    local methods = {}
    for node in require 'parser.guide'.eachKind(assert(scope.vm.files[file]), 'function') do
        methods[#methods+1] = node
    end
    lt.assertEquals(#methods, 2)
    assert(has(preview(1, 1), 'id'))
    local graph = assert(scope.vm:getBindings(file))
    lt.assertEquals(graph.callbackContexts[methods[1]]?.source, 'field')
    lt.assertEquals(scope.vm.values[file]?[methods[1]], nil)
    local first = preview(1, 2)
    assert(has(first, 'fetch: function') and has(first, 'title: function') and not has(first, '...(+'))
    lt.assertEquals(scope.vm.values[file]?[methods[1]], nil)
    assert(ls.vm.isSignature(scope.vm.values[file]?[methods[2]]))
    local result = preview(1, 3)
    assert(has(result, 'local answer: 73'), result.contents.value)
    assert(ls.vm.isSignature(scope.vm.values[file]?[methods[1]]))
    assert(has(preview(1, 4), 'fetch'))
    assert(has(preview(1, 5), 'local title: string'))
    lt.assertEquals(preview(1, 2), first)
    set('previewFields', 1)
end
local nested = sample([[
---@type { inner: { z: integer, a: string } }
local <?nested?>
]])
assert(has(nested(1), 'a: string') and not has(nested(1), 'z: integer'))
assert(has(nested(2), 'z: integer'))
local similar = sample([[
local function choose(k)
    if k then return { a = 1, b = 2 } end
    return { a = 1, c = 3 }
end
local <?value?> = choose(key)
]])
local summary = similar(1)
lt.assertEquals(summary.maxLevel, 2)
assert(has(summary, 'a: 1') and not has(summary, ' | '), summary.contents.value)
local details = similar(2)
assert(has(details, 'b: 2') and has(details, 'c: 3'), details.contents.value)
set('previewFields', 20)

local choice = sample([[
---@type 'nil'|1|2|3|4|5|6|7|8|9|10|11|nil
local <?choice?>
]])
local first = choice(1)
lt.assertEquals(first.maxLevel, 2)
assert(has(first, "'nil'") and has(first, ' | nil') and has(first, '...(+2)'))
assert(has(choice(2), ' | 11') and not has(choice(2), '...(+'))
set('maxTypes', 1)
local repeated = sample([[
local function choose(k)
    if k then return {} end
    if other then return {} end
    return nil
end
local <?value?> = choose(key)
]])
local unique = repeated(1)
assert(has(unique, '{} | nil') and not has(unique, '...(+'), unique.contents.value)
assert((unique.maxLevel or 0) <= 1)
set('previewFields', 1)
local extra = sample([[
local function choose(k)
    if k then return {} end
    if other then return {} end
    return { a = 1, b = 2, c = 3, d = 4, e = 5 }
end
local <?value?> = choose(key)
]])
lt.assertEquals(extra(1).maxLevel, 2)
assert(has(extra(1), '{} | ...(+1)'))
lt.assertEquals(extra(2).maxLevel, 3)
assert(has(extra(3), 'e: 5'))
set('previewFields', 20)
assert(has(choice(1), '...(+11)') and has(choice(1), ' | nil'))
local signature = sample([[
---@param mode 'a'|'b'|'c'|nil
---@return 1|2|3|nil
local function <?parse?>(mode) end
]])
local limited = signature(1)
lt.assertEquals(limited.maxLevel, 2)
assert(has(limited, "#### `mode`\n\n- `'a'`") and not has(limited, "- `'b'`"), limited.contents.value)
assert(has(limited, '#### `return #1`\n\n- `1`') and not has(limited, '- `2`'), limited.contents.value)
local expanded = signature(2)
assert(has(expanded, "- `'c'`") and has(expanded, '- `3`'), expanded.contents.value)
lt.assertEquals(signature(1), limited)
assert(has(limited, "mode: 'a' | nil | ...(+2)") and has(limited, '-> 1 | nil | ...(+2)'), limited.contents.value)
assert(not has(signature(2), '...(+') and has(signature(2), ' | 3'))
local array = sample([[
---@type (1|2|3|nil)[]
local <?list?>
]])
assert(has(array(1), '(1 | nil | ...(+2))[]'), array(1).contents.value)
assert(has(array(2), '(1 | 2 | 3 | nil)[]'))
set('maxTypes', -1)
assert(not has(choice(1), '...(+') and has(choice(1), ' | 11'))
set('maxTypes', 10)

local alias = sample([[
---@alias HoverUserId integer
---@alias(transparent) HoverResolved HoverUserId
---@type HoverResolved
local <?id?>
---@type <?HoverUserId?>
local other
]])
for _, enabled in ipairs { true, false } do
    set('expandAlias', enabled)
    assert(has(alias(1), 'local id: HoverUserId') and not has(alias(1), 'integer'))
    lt.assertEquals(alias(1).maxLevel, 2)
    assert(has(alias(2), 'local id: HoverUserId') and has(alias(2), '(alias) HoverUserId = integer'))
    assert(has(alias(1, 2), 'integer'))
end
set('previewFields', 1)
local moduleFields = sample([[
---@alias PublicId integer
---@alias(transparent) Export<T> T
---@class FieldOwner
---@field a Export<PublicId>
---@field b Export<string>
---@field c PublicId
local <?owner?> = {}
]])
local firstField = moduleFields(1)
assert(has(firstField, 'a: PublicId') and has(firstField, '...(+2)'), firstField.contents.value)
local allFields = moduleFields(2)
assert(has(allFields, 'b: string') and has(allFields, 'c: PublicId'), allFields.contents.value)
assert(not has(allFields, 'Export<'))
set('previewFields', 20)
local unresolved = sample([[
---@alias(transparent) First Second
---@alias(transparent) Second First
---@class Parent
---@field value First
local <?parent?> = {}
---@type First
local <?child?>
]])
assert(has(unresolved(1), 'value: any'))
assert(has(unresolved(1, 2), 'local child: any'))
local recursive = sample([[
---@alias(transparent) Branch<T> { child: Branch<T>, leaf: T }
---@class Tree
---@field root Branch<string>
local <?tree?> = {}
]])(1)
assert(has(recursive, 'child: Branch<string>') and has(recursive, 'leaf: string'), recursive.contents.value)
set('previewFields', 1)
local recordAlias = sample([[
---@alias HoverRecord { z: integer, a: string }
---@type <?HoverRecord?>
local <?data?>
]])
assert(has(recordAlias(1), 'a: string') and has(recordAlias(1), '...(+1)'))
assert(has(recordAlias(2), 'z: integer'))
assert(not has(recordAlias(1, 2), 'a: string'))
assert(has(recordAlias(2, 2), 'a: string') and has(recordAlias(2, 2), '...(+1)'))
lt.assertEquals(recordAlias(2, 2).maxLevel, 3)
assert(has(recordAlias(3, 2), 'z: integer'))
set('previewFields', 20)
local literal = sample([[
local a = <?'a\xE4\xB8\xAD!'?>
local b = <?0xff?>
local c = <?1e3?>
local d = <?'\xC2'?>
]])
assert(has(literal(1), 'a中!') and has(literal(1, 4), '\\194'))
assert(has(literal(1, 2), '255') and has(literal(1, 3), '1000'))
set('viewStringMax', 3)
assert(has(literal(1), 'a...') and utf8.len(literal(1).contents.value))
set('viewString', false)
assert(not has(literal(1), 'a...') and has(literal(1), '5 个字节'))
set('viewNumber', false)
lt.assertEquals(literal(1, 2), nil)
lt.assertEquals(literal(1, 3), nil)
set('enable', false)
lt.assertEquals(row(1), nil)
set('enable', true)
assert(has(row(1), 'k01: 1'))

for i = 1, serial do
    harness.invoke('textDocument/didClose', {
        textDocument = { uri = root / ('preview{}.lua' % { i }) },
    }, encoding)
end
