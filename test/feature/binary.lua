local root = test.rootUri / 'binary'
local scope <close> = ls.scope.create('binary-test', root)
local uri = root / 'resource.lua'
local source = 'BinaryTestSymbol = 42\nUnknownCall()'
local resource = 'FXAP\1\0\2\nBinaryPayloadWord = 1'
local file <close> = ls.file.setServerText(uri, source)

---@async
local function checkBinary()
    local ast = assert(scope:awaitSnapshot(uri))
    local document = assert(scope:getDocument(uri))
    assert(ast.binary)
    lt.assertEquals(#ast.kind, 1)
    lt.assertEquals(#ast.errors, 0)
    lt.assertEquals(#ls.feature.diagnostic(uri), 0)
    lt.assertEquals(#ls.feature.completion(uri, 0), 0)
    assert(not scope.vm:getFileReturns(uri))
    local _, complete = scope.vm:getModuleReturn(uri)
    assert(not complete)
    assert(not scope.vm:getDeclarations('global:BinaryTestSymbol'))
    assert(not scope.vm:getDeclarations('global:BinaryPayloadWord'))
    assert(not next(document.words))
    assert(file:getTransferText() == '')
end

---@async
local function checkSource()
    assert(scope:awaitSnapshot(uri))
    local document = assert(scope:getDocument(uri))
    assert(document.words.BinaryTestSymbol)
    assert(scope.vm:getDeclarations('global:BinaryTestSymbol'))
    local diagnostics = ls.feature.diagnostic(uri)
    assert(document.words.UnknownCall)
    local found = false
    for _, item in ipairs(diagnostics) do
        if item.code == 'undefined-global' then found = true end
    end
    assert(found)
end

checkSource()
file:setServerText(resource)
checkBinary()
assert(file:getText() == resource)
file:compactServerText()
assert(file:getText() == resource)
file:setClientText(source, 1)
checkSource()
file:applyClientChanges({ { text = resource } }, 2, 'utf-16')
checkBinary()
assert(file:getText() == resource)
file:applyClientChanges({ {
    range = { start = { line = 0, character = 0 }, ['end'] = { line = 1, character = 21 } },
    text = source,
} }, 3, 'utf-16')
assert(file:getText() == source)
checkSource()
file:removeByClient()
checkBinary()

for _, text in ipairs {
    '\x1bLua\x54',
    '\x1bLJ\2',
    '\x89PNG\r\n\x1a\n\0\0',
    '\1\2\3\4\5\6\7\8',
} do
    file:setServerText(text)
    checkBinary()
end

for _, text in ipairs {
    'FXAP_VERSION = 1',
    'local s = "a\0b"',
    "local s = 'c\\'\0d'",
    'local s = [==[\0\1\2\3]==]',
    '--[=[\0\1\2\3]=]',
    '--\0\1\2\3',
    'local s = "中文🐾"',
    'local s = "\255\254"',
    'local x = \1',
} do
    file:setServerText(text .. '\n' .. source)
    checkSource()
end
