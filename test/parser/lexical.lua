local snapshot = require 'parser.snapshot'
local guide = require 'parser.guide'

local function expectRange(ast, node, source, start, finish)
    local left, right = guide.getRange(ast, node)
    lt.assertEquals(left, start, source)
    lt.assertEquals(right, finish, source)
end

local function expectResult(source, kind, value, options, problem, suffix)
    local prefix = 'return '
    local ast = snapshot.parse(prefix .. source, options)
    local node = assert(ast.first[ast.first[ast.root]])
    local _, skipped = source:find('^%s*')
    local finish = #source
    if problem == 'unfinished-string' then
        finish = (source:find('\n', 1, true) or #source + 1) - 1
    end
    lt.assertEquals(ast.kind[node], kind, source)
    lt.assertEquals(ast.data[node], value, source)
    lt.assertEquals(ast.numberSuffixes[node], suffix, source)
    expectRange(ast, node, source, #prefix + skipped, #prefix + finish)
    lt.assertEquals(#ast.errors, problem and 1 or 0, source)
    if problem then
        lt.assertEquals(ast.errors[1].code, problem, source)
    end
    return ast, node
end

expectResult('nil', 'nil')
expectResult('   nil', 'nil')
expectResult('true', 'boolean', true)
expectResult('false', 'boolean', false)

for _, case in ipairs {
    { [['123']], '123' },
    { [['123\'']], "123'" },
    { [['123\z
    345']], '123345' },
    { [['123\
345']], '123\n345' },
    { [=[[[123]]]=], '123' },
    { [=[[[123
345]]]=], '123\n345' },
    { [['alo\n123"']], 'alo\n123"' },
    { [['\97lo\10\04923"']], 'alo\n123"' },
    { [['\xff']], '\xff' },
    { [['\x1A']], '\26' },
    { [['\32']], ' ' },
    { [['\123']], '{' },
    { [['\0123']], '\0123' },
    { [['\492']], '', 'invalid-string-escape' },
    { [['\u{3b1}']], 'α' },
    { [['\u{0}']], '\0' },
    { [['\u{ffffff}']], '\u{ffffff}' },
    { [=[[[
abcdef]]]=], 'abcdef' },
    { [['aaa]], 'aaa', 'unfinished-string' },
    { [['aaa
]], 'aaa', 'unfinished-string' },
} do
    expectResult(case[1], 'string', case[2], nil, case[3])
end
expectResult('`12345`', 'string', '12345', { nonestandardSymbols = { '`' } })

for _, case in ipairs {
    { '345', 'integer', 345 },
    { '345.0', 'float', 345.0 },
    { '0xff', 'integer', 255 },
    { '314.16e-2', 'float', 3.1416 },
    { '0.31416E1', 'float', 0x1.921ff2e48e8a7p+1 },
    { '.31416E1', 'float', 0x1.921ff2e48e8a7p+1 },
    { '34e1', 'float', 340.0 },
    { '0x0.1E', 'float', 0x1.ep-4 },
    { '0xA23p-4', 'float', 162.1875 },
    { '0X1.921FB54442D18P+1', 'float', 0x1.921fb54442d18p+1 },
} do
    expectResult(case[1], case[2], case[3])
end

do
    local ast, minus = expectResult('-345', 'unary', '-')
    local number = assert(ast.first[minus])
    lt.assertEquals(ast.kind[number], 'integer')
    lt.assertEquals(ast.data[number], 345)
    expectRange(ast, number, '-345', 8, 11)
end

for _, case in ipairs {
    { '0b110110', 'integer', 54 },
    { '123ll', 'integer', 123, 'll' },
    { '123ull', 'integer', 123, 'ull' },
    { '123llu', 'integer', 123, 'llu' },
    { '123i', 'imaginary', 123, 'i' },
    { '123.45i', 'imaginary', 123.45, 'i' },
} do
    expectResult(case[1], case[2], case[3], { jit = true }, nil, case[4])
end

for _, case in ipairs {
    { '--AAA', 'line' },
    { '//AAA', 'line', '//' },
    { [=[--[[
1234
]]]=], 'long' },
    { [[/*
1234
*/]], 'long', '/**/' },
} do
    local source, kind, symbol = case[1], case[2], case[3]
    local ast = snapshot.parse(source, symbol and { nonestandardSymbols = { symbol } })
    lt.assertEquals(#ast.errors, 0, source)
    lt.assertEquals(#ast.comments, 1, source)
    lt.assertEquals(ast.first[ast.root], nil, source)
    local node = ast.comments[1]
    lt.assertEquals(ast.kind[node], 'comment', source)
    lt.assertEquals(ast.data[node], kind, source)
    expectRange(ast, node, source, 0, #source)
end
