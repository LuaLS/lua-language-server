local parser = require 'parser'

---@param expression string
---@param kind? string
---@return Feature.SourceNode
---@return any
local function source(expression, kind)
    local text = 'local _ = ' .. expression
    local ast = parser.parse(text)
    for id, name in ipairs(ast.kind) do
        if name == (kind or 'string') then
            local node = ls.feature.sourceNode(ast, text, id)
            lt.assertEquals(node:source(), expression)
            lt.assertEquals(node:range(), { #'local _ = ', #text })
            return node, ast.data[id]
        end
    end
    error('Missing test node: ' .. expression)
end

---@param literal string
---@param value string
---@param needle string
---@param expected string
local function check(literal, value, needle, expected)
    local node, decoded = source(literal)
    lt.assertEquals(decoded, value)
    local first, last = decoded:find(needle, 1, true)
    local range = assert(node:stringRange(assert(first), assert(last)))
    lt.assertEquals(node:source(range), expected)
    local text = 'local _ = ' .. literal
    lt.assertEquals(text:sub(range[1] + 1, range[2]), expected)
end

check([['姓名：%s，年龄：%d']], '姓名：%s，年龄：%d', '%d', '%d')
check([["\x25s\n\037d"]], '%s\n%d', '%s', [[\x25s]])
check([["\x25s\n\037d"]], '%s\n%d', '%d', [[\037d]])
check([['\u{1F600} %d']], '😀 %d', '%d', '%d')
check([['\u{1F600} %d']], '😀 %d', '😀', [[\u{1F600}]])
check([['\u{25}s']], '%s', '%s', [[\u{25}s]])
check([['%\z  s']], '%s', '%s', [[%\z  s]])
check("'\\z \r\n  %s\\z  '", '%s', '%s', '%s')
check("'abc\\\r\n%d'", 'abc\n%d', '\n', '\\\r\n')
check('[=[\r\nA\r\n%s\r%d]=]', 'A\n%s\n%d', '%s', '%s')
check('[=[\r\nA\r\n%s\r%d]=]', 'A\n%s\n%d', '\n', '\r\n')
check('[[\n%s]]', '%s', '%s', '%s')
check([['\\\x25d']], '\\%d', '%d', [[\x25d]])
check([['\q%s']], '%s', '%s', '%s')
check('[==[\r%d]==]', '%d', '%d', '%d')
check("'partial %s", 'partial %s', '%s', '%s')
check('[==[unfinished %s', 'unfinished %s', '%s', '%s')

do
    local node = source([['\x25s\z \x25d']])
    lt.assertEquals(node:source(node:stringRange(3, 4)), [[\x25d]])
    lt.assertEquals(node:source(node:stringRange(1, 2)), [[\x25s]])
    lt.assertEquals(node:source(node:stringRange(1, 4)), [[\x25s\z \x25d]])
    lt.assertEquals(node:stringRange(0, 1), nil)
    lt.assertEquals(node:stringRange(3, 2), nil)
    lt.assertEquals(node:stringRange(4, 5), nil)
    lt.assertEquals(node:source({ 0, 100 }), nil)
    lt.assertEquals(source("''"):stringRange(1, 1), nil)
    local unicode = source([['\u{1F600}']])
    lt.assertEquals(unicode:source(unicode:stringRange(2, 3)), [[\u{1F600}]])
    local escaped = source([['a\z \z  b']])
    lt.assertEquals(escaped:source(escaped:stringRange(1, 1)), 'a')
    lt.assertEquals(escaped:source(escaped:stringRange(2, 2)), 'b')
    local whole = escaped:range()
    lt.assertEquals(escaped:source({ whole[1] - 1, whole[2] }), nil)
    lt.assertEquals(escaped:source({ whole[1], whole[2] + 1 }), nil)
    lt.assertEquals(escaped:source({ whole[2], whole[1] }), nil)
    local indirect = source('fmt', 'read')
    lt.assertEquals(indirect:stringRange(5, 6), indirect:range())
    lt.assertEquals(indirect:source(), 'fmt')
end

-- 沙盒里保留解码值，同时能取得原始引号和转义文本。
---@async
TEST_FRAME([=[
--[[@@@ alias(local) Format string
@hover
local first, last = lua.text:find('%%s')
return { label = 'Format', description = lua.node:source(lua.node:stringRange(first, last)) }
@completion
return { { label = 'placeholder', detail = lua.node:source() } }
]]
---@param fmt Format
local function log(fmt) end
log('\x25s')
]=], function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local offset = assert(text:find([[\x25s]], 1, true)) - 1
    local hover = assert(ls.feature.hover(uri, offset))
    lt.assertEquals(hover.items[#hover.items], { label = 'Format', description = [[\x25s]] })
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        if item.label == 'placeholder' then
            lt.assertEquals(item.detail, [['\x25s']])
            return
        end
    end
    error('Missing custom completion')
end)

-- 解码值只用于搜索，LSP 坐标必须包含原文中的转义和多字节字符。
---@async
TEST_FRAME([[return '中😀\n\x25s']], function (_, uri, scope)
    local document = assert(scope:getDocument(uri))
    local ast = assert(document.ast)
    local id = assert(document:findSnapshotNode(9, 'string'))
    local node = ls.feature.sourceNode(ast, document.text, id)
    local first, last = ast.data[id]:find('%%s')
    local range = assert(node:stringRange(first, last))
    ---@type Feature.Diagnostic[]
    local diagnostics = {{
        code = 'invalid-format',
        level = ls.spec.DiagnosticSeverity.Warning,
        message = 'missing argument',
        start = range[1],
        finish = range[2],
    }}
    local converter = require 'feature.diagnostic.converter'
    local utf8Range = converter.convert(document, diagnostics, 'utf-8')[1].range
    local utf16Range = converter.convert(document, diagnostics, 'utf-16')[1].range
    lt.assertEquals(utf8Range.start.character, 17)
    lt.assertEquals(utf8Range['end'].character, 22)
    lt.assertEquals(utf16Range.start.character, 13)
    lt.assertEquals(utf16Range['end'].character, 18)
end)
