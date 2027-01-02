require 'test.lsp.harness'
local formatEdits = require 'language-server.format-edits'

local scope <close> = ls.scope.create('format-edits', test.rootUri / 'format-edits')
local uri = scope.uri / 'main.lua'
local file <close> = ls.file.setServerText(uri, '')
local version = 0

---@param before string
---@param after string
---@param count integer
local function check(before, after, count)
    local prefix = '-- 🐈\r\n'
    local original = prefix .. before
    version = version + 1
    file:setClientText(original, version)
    local document = assert(scope:getDocument(uri))
    for _, encoding in ipairs { 'utf-8', 'utf-16' } do
        local converter = document:makeLSPConverter(encoding)
        local edits = formatEdits(converter, #prefix, before, after)
        if count == 0 then
            lt.assertEquals(edits, nil)
        else
            assert(edits)
            lt.assertEquals(#edits, count)
            local result = {}
            local offset = #prefix
            for _, edit in ipairs(edits) do
                local first = converter:at(edit.range.start)
                local last = converter:at(edit.range['end'])
                assert(first >= offset and last >= first and last <= #original)
                assert(utf8.len(edit.newText))
                result[#result + 1] = original:sub(offset + 1, first) .. edit.newText
                offset = last
            end
            result[#result + 1] = original:sub(offset + 1)
            lt.assertEquals(table.concat(result), after)
        end
    end
end

check('', '', 0)
check('a\n', 'a\n', 0)
check('', 'a\n', 1)
check('a\n', '', 1)
check('a\nb\nc\n', 'a\nx\nb\nc\ny\n', 2)
check('a\nx\nb\nc\ny\n', 'a\nb\nc\n', 2)
check('x\na\nb\nc\n', 'a\nb\ny\nc\n', 2)
check('x\n\nend\n\nend\ny\n', 'x!\n\nend\n\nend\ny!\n', 2)
check('a\r\nb\r\nc', 'a\nb\r\nc\r\n', 2)
check('😃\nend\né', '😄\nend\nĩ', 2)
check('a\r\n', 'a\n', 1)
check(('x'):rep(8192) .. '1', ('x'):rep(8192) .. '2', 1)
check('1' .. ('x'):rep(8192), '2' .. ('x'):rep(8192), 1)
