local parser = require 'parser'
local guide = require 'parser.guide'

for _, code in ipairs {
    'local _, And, AND, _VERSION, _1',
    'return function (...) return (...)[1] end',
    'return get_point().x',
    'return {1, 2, 3,}',
    'obj:remove "a"',
    "obj:remove 'a'",
    'obj:remove {a}',
    'obj:remove [[a]]',
    'obj:remove [=[a]=]',
    'for _ in _ do do return end end',
} do
    local ast = parser.parse(code)
    assert(#ast.errors == 0, code)
end

for _, code in ipairs {
    'f',
    'f(',
    'f(a,',
    'f(,1)',
    'f(1,)',
    'f(,)',
    'local f = function (,)',
    'local f = function (,a)',
    'local f = function (a,)',
    't = { a = }',
    't = { a = 1 b = 2 }',
    'for',
    'for i',
    'for i = a',
    'for i = a, b',
    'for i = a, b do',
    'for i,',
    'for i, v in',
    'for i, v in a',
    'for i, v in a do',
    't = {',
    't = {a',
    't = {a =',
    't = {a = 1,',
    's = "',
    's = "123',
    'if true then elseif end',
    't[',
    't[]',
    't[#',
    't[#]',
    '<root>',
    'table.02X',
    [[
return {
    a
    ---@param
    b
}
]],
} do
    local ast = parser.parse(code)
    assert(ast.kind[ast.root] == 'chunk', code)
    assert(#ast.errors > 0, code)
end

do
    local ast = parser.parse('-- 中文\r\nreturn 1')
    local statement = assert(ast.first[ast.root])
    local start, finish = guide.getRange(ast, statement)
    assert(start == #'-- 中文\r\n' and finish == #'-- 中文\r\nreturn 1')
end
