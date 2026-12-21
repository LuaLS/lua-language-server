require 'language-server'
local converter = require 'feature.diagnostic.converter'

assert(ls.encoder.decode('utf-16-le', '\x41\x00\x42') == 'A�')
assert(ls.encoder.decode('utf-16-be', '\x00\x41\x42') == 'A�')
assert(ls.encoder.decode('utf-16-le', '\x00\xD8\x42') == '��')

---@type Encoder.Encoding[]
local encodings = { 'utf-16-le', 'utf-16-be' }
for _, encoding in ipairs(encodings) do
    lt.assertEquals(ls.encoder.offset(encoding, 'A', 1, 2), 2)
    lt.assertEquals(ls.encoder.offset(encoding, 'A', 1, 3), nil)
end
assert(ls.uri.split('no-scheme') == nil)
assert(ls.encoder.decode('utf-8', '') == '')
assert(ls.encoder.decode('utf-8', 'A\0中😀') == 'A\0中😀')
assert(ls.encoder.decode('utf-8', 'A\xFF中\x80B') == 'A�中�B')
assert(ls.encoder.decode('utf-8', '\xE4\xB8') == '�')
assert(ls.encoder.decode('utf-8', '\xF0\x9F\x98A') == '�A')
assert(ls.encoder.decode('utf-8', '\xC0\xAF') == '��')
assert(ls.encoder.decode('utf-8', '\xED\xA0\x80') == '���')
assert(ls.encoder.decode('utf-8', '\xF4\x90\x80\x80') == '����')

local root = test.rootUri / 'related'
local scope <close> = ls.scope.create('related', root)
local uri, other = root / 'one.lua', root / 'two.lua'
ls.file.setServerText(uri, 'a')
ls.file.setServerText(other, 'first\n中文😀name')
local document = assert(scope:getDocument(uri))
local start = #'first\n中文😀'
local diagnostic = {
    code = 'related', level = 2, start = 0, finish = 1, message = 'test',
    tags = { 1 },
    related = {
        { uri = other, start = start, finish = start + 4, message = 'other' },
        { uri = root / 'absent.lua', start = 0, finish = 3, message = 'missing' },
    },
}
for encoding, column in pairs { ['utf-8'] = 10, ['utf-16'] = 4 } do
    local result = converter.convert(document, { diagnostic }, encoding)[1]
    assert(result.tags and result.tags[1] == 1)
    local related = assert(result.relatedInformation)
    assert(#related == 1)
    local location = related[1].location
    assert(location.uri == other and location.range.start.line == 1)
    assert(location.range.start.character == column and location.range['end'].character == column + 4)
end
