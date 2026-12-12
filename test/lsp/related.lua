require 'language-server'
local converter = require 'feature.diagnostic.converter'

assert(ls.encoder.decode('utf-16-le', '\x41\x00\x42') == 'A�')
assert(ls.encoder.decode('utf-16-be', '\x00\x41\x42') == 'A�')
assert(ls.encoder.decode('utf-16-le', '\x00\xD8\x42') == '��')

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
