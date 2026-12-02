local snapshot = require 'parser'

---@param code string
---@param options? LuaParser.CompileOptions
local function expectSyntax(code, options)
    local errors = snapshot.parse(code, options).errors
    if #errors > 0 then
        error(('语法应接受\n{}\n首个错误: {}'):format(code, errors[1].code), 2)
    end
end

---@param snippet string
---@param options? LuaParser.CompileOptions
local function expectExpression(snippet, options)
    expectSyntax('local function check(...)\n    return ' .. snippet .. '\nend', options)
end

local comments = {
    '--',
    '--123',
    '--123123',
    [===[--[[123]]]===],
    [===[--[=[123]=]]===],
    [===[--[=[123]==]]=]]===],
    [===[--[[123
123
123]]]===],
    [===[-- [[Abc]]a]===],
}

for _, code in ipairs(comments) do
    expectSyntax(code)
end

for _, code in ipairs { 'nil', 'true', 'false' } do
    expectExpression(code)
end

local strings = {
    [['']],
    [[""]],
    [['123']],
    [['123\'']],
    [['123\\']],
    [['123\
']],
    [['123\z
    345']],
    [===[[[123]]]===],
    [===[[[123
345]]]===],

    [['alo\n123"']],
    [["alo\n123\""]],
    [['\97lo\10\04923"']],
    [=[[[alo
123"]]]=],
    [=[[==[alo
123"]==]]=],

    [['\xff']],
    [['\x1A']],

    [['\192']],
    [['\0']],
    [['\049']],
    [['\0492']],

    [['\u{3b1}']],
    [['\u{3B2}']],
    [['\u{0}']],
    [['\u{10ffff}']],
    [['\u{0010ffff}']],
}

for _, code in ipairs(strings) do
    expectExpression(code)
end

local numbers = {
    '3',
    '345',
    '03',
    '00000003',
    '0xff',
    '0xBEBADA',
    '3.0',
    '3.1416',
    '314.16e-2',
    '0.31416E1',
    '34e1',
    '34e01',
    '34e0',
    '0x0.1E',
    '0xA23p-4',
    '0xA23p01',
    '0x.1',
    '0X1.921FB54442D18P+1',
    '.9',
    '9.',
}

for _, code in ipairs(numbers) do
    expectExpression(code)
end

for _, code in ipairs { '_', 'And', 'AND', '_VERSION', '_1' } do
    expectExpression(code)
end

local expressions = {
    'nil',
    'true',
    'false',
    '"123"',
    '123',
    'a.b.c',
    'func()',
    'a.b.c()',
    '1 or 2',
    '1 and 2',
    '1 < 2',
    '1 > 2',
    '1 <= 2',
    '1 >= 2',
    '1 ~= 2',
    '1 == 2',
    '1 | 2',
    '1 ~ 2',
    '1 & 2',
    '1 << 2',
    '1 >> 2',
    '1 .. 2',
    '1 + 2',
    '1 - 2',
    '1 * 2',
    '1 / 2',
    '1 // 2',
    '1 % 2',
    'not 1',
    '- 1',
    '~ 1',
    '1 ^ 2',
    '1 ^ -2',
    '...',
    '1 + 2 + 3',
    '1 + 2 * 3',
    '- 1 + 2 * 3',
    'a + a * -b',

    '(1)',
    '(1 + 2)',

    'func()',
    'func(1)',
    'func(1, 2)',
    'func(...)',
    'func(1, ...)',

    'table.concat',
    'table[1]',
    'x.y.z',
    'get_point().x',
    'obj:remove()',
    '(...)[1]',

    'function () end',
    'function (...) end',
    'function (a) end',
    'function (a, b) end',
    'function (a, ...) end',

    '{}',
    '{...}',
    '{1, 2, 3}',
    '{x = 1, y = 2}',
    '{["x"] = 1, ["y"] = 2}',
    '{[x] = 1, [y] = 2}',
    '{{}}',
    '{ a = { b = { c = {} } } }',
    '{{}, {}, {{}, {}}}',
    '{1, 2, 3,}',
}

for _, code in ipairs(expressions) do
    expectExpression(code)
end

local states = {
    'x = 1',
    'x, y, z = 1, 2, 3',
    'local x = 1',
    'local x, y, z = 1, 2, 3',
    'x = function () end',
    'x.y = function () end',

    'func()',
    'func(1, 2)',
    'func.x()',
    'func.x(1, 2)',
    'func:x()',
    'func:x(1, 2)',
    '("%s"):format(1)',
    'func:x "a"',
    "func:x 'a'",
    'func:x {a}',
    'func:x [[a]]',
    'func:x [=[a]=]',

    'do x = 1 end',

    'return',
    'return 1',
    'return 1, 2',

    '::CONTINUE::',

    [[if 1 then
end]],
    [[if 1 then
    x = 1
end]],
    [[if 1 then
    x = 1
else
    x = 1
end]],
    [[if 1 then
    x = 1
elseif 1 then
    x = 1
end]],
    [[if 1 then
    x = 1
elseif 1 then
    x = 1
else
    x = 1
end]],
    [[
if 1 then
elseif 1 then
elseif 1 then
elseif 1 then
end]],

    [[for i = 1, 10 do
    x = 1
end]],
    [[for i = 1, 10, 1 do
    x = 1
end]],
    [[for k, v in pairs(t) do
    x = 1
end]],
    [[for k, v in next, t, nil do
    x = 1
end]],

    [[while 1 do
    x = 1
end]],

    [[repeat
    x = 1
until 1]],

    'local a',
    'local a, b, c',
    'local function test() end',
    'function test() end',
    'function a.b:c() end',

    [[while true do
    break
end]],
}

for _, code in ipairs(states) do
    expectSyntax(code)
end

local mains = {
    '',
    [[
]],
    [[return function ()
end]],
    '#',
    '#abcd',
    [[
#
print(1)
]],
    [[
return 1;
]],
    [=[
local t = {
    [ [[A]] ] = '',
}
]=],
    [[
return {
    a = 1,
    ---@type a
    b = 2,
}
]],
    [[
local x = ...
]],
    [[
return not true
]],
    [[
for _ in _ do
    do return end
end
]],
    [[
if true then
    print(...)
end
]],
}

for _, code in ipairs(mains) do
    expectSyntax(code)
end
