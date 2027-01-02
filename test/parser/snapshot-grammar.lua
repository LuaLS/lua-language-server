local parser = require 'parser'
local guide = require 'parser.guide'

do
    local ast = parser.parse('local value =')
    local statement = assert(ast.first[ast.root])
    assert(ast.kind[statement] == 'local')
    assert(ast.kind[ast.first[statement]] == 'name')
    local start, finish = guide.getRange(ast, statement)
    lt.assertEquals(start, 0)
    lt.assertEquals(finish, 13)
    assert(#ast.errors > 0)
end

do
    local ast = parser.parse('local value = { choice = }')
    local statement = assert(ast.first[ast.root])
    local name = assert(ast.first[statement])
    local constructor = assert(ast.next[name])
    local field = assert(ast.first[constructor])
    lt.assertEquals(ast.kind[field], 'table-name')
    lt.assertEquals(ast.data[field], 'choice')
    lt.assertEquals(ast.first[field], nil)
    assert(#ast.errors > 0)
end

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

---@param ast LuaParser.Ast
---@param index integer
---@param code string
---@param prefix string
---@param token string
local function expectError(ast, index, code, prefix, token)
    local diagnostic = assert(ast.errors[index], code)
    assert(diagnostic.code == code, diagnostic.code)
    assert(diagnostic.start == #prefix and diagnostic.finish == #prefix + #token, code)
end

for _, case in ipairs {
    { '', 'function-declaration' },
    { 'local ', 'local-function' },
} do
    local prefix, kind = table.unpack(case)
    local code = prefix .. 'function'
    local ast = parser.parse(code)
    local statement = assert(ast.first[ast.root], code)
    lt.assertEquals(ast.kind[statement], kind, code)
    local value = assert(ast.first[statement], code)
    lt.assertEquals(ast.kind[value], 'function', code)
    local start, finish = guide.getRange(ast, value)
    lt.assertEquals({ start, finish }, { #prefix, #code }, code)
    expectError(ast, 1, 'expected-function-name', code, '')
end

for _, example in ipairs {
    { '', 'global', ' value', 'global' },
    { '', 'global', ' *', 'global' },
    { '', 'global', ' function f() end', 'global-function' },
    { 'local ', '<', 'const> value', 'local' },
    { 'function named(...', 'args', ') return args[1], args.n, ... end', 'function-declaration' },
} do
    local prefix, token, suffix, kind = table.unpack(example)
    local code = prefix .. token .. suffix
    local current = parser.parse(code, { version = 'Lua 5.5' })
    local previous = parser.parse(code, { version = 'Lua 5.4' })
    assert(#current.errors == 0, code)
    assert(#previous.errors == 1, code)
    expectError(previous, 1, 'unsupported-version-symbol', prefix, token)
    assert(current.kind[assert(current.first[current.root])] == kind, code)
    assert(previous.kind[assert(previous.first[previous.root])] == kind, code)
end

for _, example in ipairs {
    { 'while not done ', 'then', 'do' },
    { 'for i = 1, 10 ', 'then', 'do' },
    { 'for k, v in iter() ', 'then', 'do' },
    { 'if ok ', 'do', 'then' },
    { 'if ok then f() elseif retry ', 'do', 'then' },
} do
    local prefix, wrong, expected = table.unpack(example)
    local suffix = '\n    local x = 1\n    use(x)\nend\nreturn done'
    local recovered = parser.parse(prefix .. wrong .. suffix)
    local valid = parser.parse(prefix .. expected .. suffix)
    lt.assertEquals(valid.errors, {})
    lt.assertEquals(#recovered.errors, 1, prefix)
    expectError(recovered, 1, 'expected-' .. expected, prefix, wrong)
    for _, key in ipairs { 'kind', 'first', 'next', 'data' } do
        lt.assertEquals(recovered[key], valid[key], prefix .. key)
    end
end

for _, example in ipairs {
    { 'local ', '中文', '', 'unicode-name' },
    { [[s = ']], [[\c]], [[']], 'invalid-string-escape' },
    { 't = {1 ', '2', '}', 'expected-table-separator' },
    { 'function f(..., ', 'a', ') end', 'parameter-after-varargs' },
    { 'if true then else ', 'elseif', ' true then end', 'branch-after-else' },
    { 'if a ', 'do', ' end', 'expected-then' },
    { 'while true ', 'then', ' end', 'expected-do' },
    { 'return 1\n', 'print', '(1)', 'statement-after-return' },
    { 'n = ', '1a', '', 'malformed-number' },
    { [[s = ']], [[\x]], [[zzzzz']], 'invalid-string-escape' },
    { [[s = ']], [[\555]], [[']], 'invalid-string-escape' },
    { '--[[unterminated', '', '', 'unfinished-comment' },
    { '', '/*', ' comment */', 'nonstandard-symbol' },
    { 'for i ', '=', ' 1 do end', 'invalid-numeric-for-range' },
    { 'local function f(', 'true', ') end', 'expected-parameter' },
    { '::label', '', '', 'expected-label-end' },
} do
    local prefix, token, suffix, expected = table.unpack(example)
    local ast = parser.parse(prefix .. token .. suffix)
    expectError(ast, 1, expected, prefix, token)
end

for _, example in ipairs {
    { 'if true ', 'do', ' end' },
    { 'if true then elseif false ', 'do', ' end' },
} do
    local prefix, token, suffix = table.unpack(example)
    local ast = parser.parse(prefix .. token .. suffix)
    assert(#ast.errors == 1, prefix .. token .. suffix)
    expectError(ast, 1, 'expected-then', prefix, token)
end

for _, example in ipairs {
    { '', '::', 'label::', 'Lua 5.1' },
    { 'local x = 1 ', '//', ' 2', 'Lua 5.2' },
    { 'local x = 1 ', '>>', ' 2', 'Lua 5.2' },
    { 'local x ', '<', 'close> = 1', 'Lua 5.2' },
    { 'x = 42', 'LL', '', 'Lua 5.4' },
    { 'x = ', '0b11011', '', 'Lua 5.4' },
    { 'x = 12.5', 'i', '', 'Lua 5.4' },
    { [[s = ']], [[\u{ffffff}]], [[']], 'Lua 5.3' },
} do
    local prefix, token, suffix, version = table.unpack(example)
    local ast = parser.parse(prefix .. token .. suffix, { version = version })
    assert(#ast.errors == 1, prefix .. token .. suffix)
    expectError(ast, 1, 'unsupported-version-symbol', prefix, token)
end

for _, literal in ipairs { "''", '""', '[[text]]', '{}' } do
    local invalid = 'print(' .. literal .. ':gsub())'
    local valid = 'print((' .. literal .. '):gsub())'
    assert(#parser.parse(invalid).errors > 0, invalid)
    assert(#parser.parse(valid).errors == 0, valid)
end

do
    local ast = parser.parse([[
local function collect(
    ---@custom heading
    key, ---@type string
    count ---@type integer
    , ... ---@custom rest
)
    return key, count, ...
end
]])
    lt.assertEquals(#ast.errors, 0)
    lt.assertEquals(#ast.comments, 4)
    local statement = assert(ast.first[ast.root])
    local fn = assert(ast.next[ast.first[statement]])
    lt.assertEquals(ast.kind[fn], 'function')
    local params = ast.first[fn]
    local key = ast.first[params]
    local count = ast.next[key]
    lt.assertEquals(ast.data[key], 'key')
    lt.assertEquals(ast.data[count], 'count')
    lt.assertEquals(ast.kind[ast.next[count]], 'vararg-param')
    lt.assertEquals(ast.kind[ast.first[ast.next[params]]], 'return')
end

do
    local ast = parser.parse([=[
local function collect(
    ---@type string
    --[[ ) ]]
    ---@custom rest
    ...args
)
    return args
end
]=], { version = 'Lua 5.5' })
    lt.assertEquals(#ast.errors, 0)
    lt.assertEquals(#ast.comments, 3)
    local fn = ast.next[ast.first[ast.first[ast.root]]]
    local parameter = ast.first[ast.first[fn]]
    lt.assertEquals(ast.kind[parameter], 'vararg-param')
    lt.assertEquals(ast.data[ast.first[parameter]], 'args')
end

do
    local ast = parser.parse([[
local function open(x
---@type string
local nextVar = 1
]])
    lt.assertEquals(ast.errors[1].code, 'expected-close-paren')
    local first = assert(ast.first[ast.root])
    local annotation = assert(ast.next[first])
    lt.assertEquals(ast.kind[annotation], 'cat-type')
    lt.assertEquals(ast.kind[ast.next[annotation]], 'local')
end
