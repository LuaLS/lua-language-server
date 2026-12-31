local parse = require 'parser'.parse

local enabled = { version = 'Lua 5.1', jit = true, enableLuaJITExtensions = true }
local disabled = { version = 'Lua 5.1', jit = true }
local other = { version = 'Lua 5.4', enableLuaJITExtensions = true }

local function check(code, options, valid)
    local ast = parse(code, options)
    lt.assertEquals(#ast.errors == 0, valid, code)
end

for _, case in ipairs {
    { '?.', 'return obj?.name' },
    { '?.:', 'return obj?.:method()' },
    { '?.(', 'return f?.()' },
    { '?.(', 'return f?.{ x = 42 }' },
    { '?.(', 'return f?."value"' },
    { '?.(', 'return f?.[[value]]' },
    { '?.(', 'return obj:method?.()' },
    { '?.[', 'return obj?.[1]' },
    { '??', 'return a ?? b' },
    { 'ternary', 'return a ? (obj:method()) : b ? 1 : 2' },
    { '~>>', 'return value ~>> 2' },
    { '~>>=', 'value ~>>= 2' },
    { '..=', 'value ..= "!"' },
    { '~=', 'value ~= 2' },
    { 'const', 'const a, b = 1, 2' },
    { 'const', 'const function f() return 1 end' },
    { '->', 'return x -> x + 1' },
    { '->', 'return |x,y| -> x + y' },
    { '->', 'return || -> do return 1 end' },
    { '->', 'return |...| -> ...' },
    { 'number_underscore', 'return 1_000, 1_2.3_4e+1_0, 0xFF_FF' },
    { 'continue', 'while true do continue end' },
    { '!', 'return !x' },
    { '!=', 'return a != b' },
    { '&&', 'return a && b' },
    { '||', 'return a || b' },
} do
    local symbol, code = case[1], case[2]
    check(code, enabled, true)
    check(code, { nonestandardSymbols = { symbol } }, true)
    check(code, disabled, false)
    check(code, other, false)
end

for _, op in ipairs { '+=', '-=', '*=', '/=', '//=', '%=', '^=', '|=', '&=', '<<=', '>>=' } do
    check('x ' .. op .. ' 1', enabled, true)
end

do
    local unpacking = { nonstandardSymbols = { 'in' } }
    for _, code in ipairs { 'local x, y in point', 'x in get().value', 'x, t.y in point', 'local x <const> in point' } do
        check(code, unpacking, true)
        local ast = parse(code)
        lt.assertEquals(#ast.errors, 1, code)
        lt.assertEquals(ast.errors[1].code, 'nonstandard-symbol', code)
        check(code, enabled, false)
    end
    check('for x, y in pairs(t) do end', unpacking, true)
    check('for x, y in pairs(t) do end', nil, true)
    check('local x, y in get().position', unpacking, true)
    check('x, t[1], t["y"] in value', unpacking, true)
    check('local text = "x in y" -- a, b in f()', nil, true)
    check('t[k] in point', unpacking, false)
    check('local x in', unpacking, false)
    check('local x in a, b', unpacking, false)
    check('local x in { x = 2 }', unpacking, false)
    local ast = parse('local a, b, c in get()', unpacking)
    local calls = 0
    for _, kind in ipairs(ast.kind) do
        if kind == 'call' then calls = calls + 1 end
    end
    lt.assertEquals(calls, 1)
end

check('return a ~= b', enabled, true)
check('return a ~= b', disabled, true)
check('return a << 1, a >> 1', disabled, true)
check('return a // 2', enabled, false)
check('return |x| x', { nonestandardSymbols = { '|lambda|' } }, true)
check('return |x| -> x', { nonestandardSymbols = { '|lambda|' } }, true)
check('return |x| x', disabled, false)
check('return f?(), a?.b', {
    version = 'Lua 5.1', jit = true, enableLuaJITExtensions = true, nonestandardSymbols = { '?(' },
}, true)
check('local const, continue = 1, 2; continue = const; return continue', enabled, true)
check('continue()', enabled, true)
check('continue', enabled, false)
check('while true do local f = || -> do continue end end', enabled, false)
check('return t?.a?.[1]?.(1) ?? false', enabled, true)
check('return x -> y -> x + y', enabled, true)
check('return f?.()', { nonestandardSymbols = { '?.' } }, false)
check('return a?.[1]', { nonestandardSymbols = { '?.' } }, false)
check('return a?.x', { nonestandardSymbols = { '?.[' } }, false)
check('return a?.:method()', { nonstandardSymbols = { '?.' } }, false)
check('return a?.x', { nonstandardSymbols = { '?.:' } }, false)
check('return a?:method()', { nonstandardSymbols = { '?.:' } }, false)
check('return a?.:method()', { nonstandardSymbols = { '?:' } }, false)
check('return a ?? b', { nonestandardSymbols = { 'ternary' } }, false)
check('return a ? b : c', { nonestandardSymbols = { '??' } }, false)

for _, code in ipairs {
    'return f?()', 'return t?[1]', 'return t?:method()', 'return `name`',
    '// comment', '/* comment */', 'return a ? b', 'return a ? : c',
    'return |x| x', 'return |x -> x', 'return || ->', 'return v ??',
} do
    check(code, enabled, false)
end
