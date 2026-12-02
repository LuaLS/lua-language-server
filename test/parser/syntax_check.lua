local parser = require 'parser'
local catch  = require 'test.catch'

---@class Test.SyntaxExpect
---@field code? string
---@field optional? LuaParser.CompileOptions

--- 用例源码里的 `<!...!>` 只作人工标记；新解析器按词法记号报范围，不比对位置。
---@param script string
---@return fun(expect: Test.SyntaxExpect|nil)
local function TEST(script)
    return function (expect)
        local plain = catch(script, '!')
        local errors = parser.parse(plain, expect and expect.optional).errors
        if not expect or not expect.code then
            assert(#errors == 0, script)
            return
        end
        assert(#errors >= 1, script)
        lt.assertEquals(errors[1].code, expect.code, script)
    end
end

TEST[[
local<!!>
]]
{
    code = 'expected-local-name',
}

TEST[[
local <!？？？!>
]]
{
    code = 'unicode-name',
}

TEST[[
n = 1<!a!>
]]
{
    code = 'malformed-number',
}

TEST[[
s = 'a<!!>
]]
{
    code = 'unfinished-string',
}

TEST[======[
s = [[a<!!>]======]
{
    code = 'unfinished-string',
}

TEST[[
s = '\x<!!>zzzzz'
]]
{
    code = 'invalid-string-escape',
}

TEST[[
s = '\u<!!>'
]]
{
    code = 'invalid-string-escape',
}

TEST[[
s = '\u{<!!>}'
]]
{
    code = 'invalid-string-escape',
}

TEST[[
s = '\u{<!111111111!>}'
]]
{
    code = 'invalid-string-escape',
}

TEST[[
s = '\u{aaa<!!>'
]]
{
    code = 'invalid-string-escape',
}

TEST[[
s = '\u{<!abcz!>}'
]]
{
    code = 'invalid-string-escape',
}

TEST[[
s = '<!\c!>'
]]
{
    code = 'invalid-string-escape',
}

TEST[[
s = '<!\ !>'
]]
{
    code = 'invalid-string-escape',
}

TEST[[
s = '\<!555!>'
]]
{
    code = 'invalid-string-escape',
}

TEST[[
n = 0x<!!>
]]
{
    code = 'malformed-number',
}

TEST[[
n = 0x<!!>zzzz
]]
{
    code = 'malformed-number',
}

TEST[[
t = {<!!>
]]
{
    code = 'expected-close-brace',
}

TEST[[
t = {1<!!>
]]
{
    code = 'expected-close-brace',
}

TEST[[
t = {name =<!!>}
]]
{
    code = 'expected-expression',
}

TEST[[
t = {1 2<!!>}
]]
{
    code = 'expected-table-separator',
}

for _, case in ipairs {
    { [[t = {['name'] =<!!>}]], 'expected-expression' },
    { [[t = {['name']<!!>}]], 'expected-equals' },
    { [[t = {[<!!>]=1}]], 'expected-expression' },
    { [[t = {<!!>,}]], 'expected-expression' },

    { [[f(<!!>]], 'expected-expression' },
    { [[f(<!,!>1)]], 'expected-expression' },
    { [[f(1,<!!>)]], 'expected-expression' },
    { [[f(1<!!> 1)]], 'expected-close-paren' },
    { [[(<!!>).x()]], 'expected-expression' },
    { [[print(x<!!>]], 'expected-close-paren' },
    { [[x.<!!>()]], 'expected-field-name' },
    { [[x:<!!>()]], 'expected-field-name' },
    { [[x[<!!>] = 1]], 'expected-expression' },
    { [[y = x[1<!!>]], 'expected-close-bracket' },
    { [[x:m<!!>]], 'expected-call-arguments' },

    { [[x = 1 and<!!>]], 'expected-expression' },
    { [[x = #<!!>]], 'expected-expression' },
    { [[local x = 1,<!!>]], 'expected-expression' },
    { [[local x,<!!> = 1, 2]], 'expected-local-name' },

    { [[::<!!>]], 'expected-label-name' },
    { [[::LABEL<!!>]], 'expected-label-end' },

    { [[for<!!> in next do
end]], 'expected-for-name' },
    { [[for k, v<!!> do
end]], 'expected-for-operator' },
    { [[for k, v in<!!> do
end]], 'expected-expression' },
    { [[for k, v in next<!!>
end]], 'expected-do' },
    { [[for k, v in next do<!!>]], 'expected-end' },
    { [[for i =<!!>, 2 do
end]], 'expected-expression' },
    { [[for<!!> = 1, 2 do
end]], 'expected-for-name' },
    { [[for i = 1<!!> do
end]], 'invalid-numeric-for-range' },
    { [[for i = 1,<!!> do
end]], 'expected-expression' },
    { [[for i =<!!> do
end]], 'expected-expression' },
    { [[for i = 1, 2,<!!> do
end]], 'expected-expression' },
} do
    TEST(case[1]) { code = case[2] }
end

for _, case in ipairs {
    { [[for i = 1, 2<!!> 3 do
end]], 'expected-do' },
    { [[for i = 1, 2<!!>
end]], 'expected-do' },
    { [[while<!!> do
end]], 'expected-expression' },
    { [[while true<!!>
end]], 'expected-do' },
    { [[repeat
until<!!>]], 'expected-expression' },
    { [[repeat<!!>]], 'expected-until' },
    { [[if<!!> then
end]], 'expected-expression' },
    { [[if true<!!>
end]], 'expected-then' },
    { [[if true then<!!>]], 'expected-end' },
    { [[if true then
else<!!>]], 'expected-end' },
    { [[if true then
elseif<!!>
end]], 'expected-expression' },
    { [[if true then
elseif true<!!>
end]], 'expected-then' },
    { [[<!1 == 2!>]], 'unsupported-statement' },
    { [[<!a!>]], 'unsupported-statement' },
    { [[<!a.b!>]], 'unsupported-statement' },
    { [[<!a.b[1]!>]], 'unsupported-statement' },
    { [[if true then
else
<!elseif!> true then
end]], 'branch-after-else' },
    { [[<!//!>xxxx]], 'nonstandard-symbol' },
    { [[<!/*!>
adadasd
*/]], 'nonstandard-symbol' },
    { [[return a <!=!> b]], 'statement-after-return' },
    { [[return a <!!=!> b]], 'nonstandard-symbol' },
    { [[if a <!do!> end]], 'expected-then' },
    { [[while true <!then!> end]], 'expected-do' },
    { [[f = 9e<!!>]], 'malformed-number' },
    { [[f = 5.e<!!>]], 'malformed-number' },
    { [[f = .9e-<!!>]], 'malformed-number' },
    { [[f = 5.9e+<!!>]], 'malformed-number' },
    { [[hex = 0x<!!>G]], 'malformed-number' },
} do
    TEST(case[1]) { code = case[2] }
end

for _, case in ipairs {
    { [====[--[==[
testing long string3 begin
]==]

ls3 = [===[
testing
unfinised
long string
]==]
<!!>]====], 'unfinished-string' },
    { [[ss6 = "testing unfinished string<!!>]], 'unfinished-string' },
    { [[ss7 = 'testing \\<!!>
unfinished \\
string']], 'unfinished-string' },
    { [[--[[ testing
unfinished
comment
<!!>]], 'unfinished-comment' },
    { [[--[=[xxx]==]
<!!>]], 'unfinished-comment' },
    { [[a = function (a,b,<!!>) end]], 'expected-parameter' },
    { [[a = function (...,<!a!>) end]], 'parameter-after-varargs' },
    { [[local a = function (<!1!>) end]], 'expected-parameter' },
    { [[local test = function ( a , b , c , ... )<!!>]], 'expected-end' },
    { [[for k<!!>;v in pairs(t) do end]], 'expected-for-operator' },
    { [[for k,v in pairs(t:any<!!>) do end]], 'expected-call-arguments' },
    { [[for i=1,10,<!!> do end]], 'expected-expression' },
    { [[for i=1,n:number<!!> do end]], 'expected-call-arguments' },
    { [[function func(a,b,c,<!!>) end]], 'expected-parameter' },
    { [[function func(...,<!a!>) end]], 'parameter-after-varargs' },
    { [[function a.b:c<!!>:d () end]], 'expected-open-paren' },
    { [[if a then<!!>]], 'expected-end' },
    { [[if a then else<!!>]], 'expected-end' },
    { [[if a then
    return a
elseif b then
    return b
elseif<!!>]], 'expected-expression' },
    { [[if a:any<!!> then else end]], 'expected-call-arguments' },
    { [[:: blah ::
:: <!not!> ::]], 'expected-label-name' },
    { [[local log
log.<!in!> = 1]], 'keyword-field-name' },
    { [[local function a<!.b!>()]], 'expected-open-paren' },
    { [[f() <!=!> 1]], 'invalid-assignment-target' },
} do
    TEST(case[1]) { code = case[2] }
end

for _, case in ipairs {
    { [[<!::xx::!>]], { version = 'Lua 5.1' }, 'unsupported-version-symbol' },
    { [[local goto = 1]], { version = 'Lua 5.1' }, nil },
    { [[local x = '<!\u{1000}!>']], { version = 'Lua 5.1' }, 'unsupported-version-symbol' },
    { [[local x = '<!\xff!>']], { version = 'Lua 5.1' }, 'unsupported-version-symbol' },
    { [[local x = 1 <!//!> 2]], { version = 'Lua 5.2' }, 'unsupported-version-symbol' },
    { [[local x = 1 <!>>!> 2]], { version = 'Lua 5.2' }, 'unsupported-version-symbol' },
    { [[local x = '<!\u{1000}!>']], { version = 'Lua 5.2' }, 'unsupported-version-symbol' },
    { [[local x <!<close>!> = 1]], { version = 'Lua 5.2' }, 'unsupported-version-symbol' },
    { [[local x <<!close!>> = 1]], nil, nil },
    { [[s = '\u{1FFFFF}']], nil, nil },
    { [[s = '\u{7FFFFFFF}']], nil, nil },
    { [[s = '\u{80000000}']], nil, 'invalid-string-escape' },
    { [[s = '\u{110000}']], { version = 'Lua 5.3' }, 'unsupported-version-symbol' },
    { [[s = '\u{7FFFFFFF}']], { version = 'Lua 5.3' }, 'unsupported-version-symbol' },
    { [[s = '\u{<!111111111!>}']], nil, 'invalid-string-escape' },
    { [[x = 42<!LL!>]], nil, 'unsupported-version-symbol' },
    { [[x = <!0b11011!>]], nil, 'unsupported-version-symbol' },
    { [[x = 12.5<!i!>]], nil, 'unsupported-version-symbol' },
    { [[x = 1.23<!LL!>]], nil, 'malformed-number' },
    { [[x = 42LL
x = 42ULl
x = 0x2aLL
x = 0x2All
x = 12.5i
x = 1I
x = 18446744073709551615ULL
x = 0b11011]], { jit = true }, nil },
    { [[x = 1.23<!LL!>]], { jit = true }, 'malformed-number' },
    { [[x = 0b1<!2!>]], { jit = true }, 'malformed-number' },
    { [[local <!true!> = 1]], nil, 'expected-local-name' },
    { [[local function f(<!true!>)
end]], nil, 'expected-parameter' },
    { [[function f()
    return <!...!>
end]], nil, 'varargs-outside-function' },
    { [[function f(...)
    return function ()
        return <!...!>
    end
end]], nil, 'varargs-outside-function' },
    { [[function f(...)
    return ...
end]], nil, nil },
    { [[for i = 1, 10 do
    break
end]], nil, nil },
    { [[for k, v in pairs(t) do
    break
end]], nil, nil },
    { [[while true do
    break
end]], nil, nil },
    { [[repeat
    break
until true]], nil, nil },
    { [[<!break!>]], nil, 'break-outside-loop' },
    { [[function f (x)
    if 1 then <!break!> end
end]], nil, 'break-outside-loop' },
    { [[while 1 do
end
<!break!>]], nil, 'break-outside-loop' },
    { [[while 1 do
    local function f()
        <!break!>
    end
end]], nil, 'break-outside-loop' },
} do
    TEST(case[1]) { code = case[3], optional = case[2] }
end

for _, case in ipairs {
    { [[local x <const<!>=!> 1]], nil, 'expected-close-angle' },
    { [[function mt<!['']!>() end]], nil, 'expected-open-paren' },
    { [[function mt<![]!>() end]], nil, 'expected-open-paren' },
    { [[goto<!!> = 1]], nil, 'expected-label-name' },
    { [[goto = 1]], { version = 'Lua 5.1' }, nil },
    { [[return {
    function () end
}]], { version = 'Lua 5.1' }, nil },
    { [[<!return 1!>
print(1)]], { version = 'Lua 5.1' }, 'statement-after-return' },
    { [[<!return 1!>
return 1]], { version = 'Lua 5.1' }, 'statement-after-return' },
    { [[f
<!()!>]], { version = 'Lua 5.1' }, 'ambiguous-call' },
    { [[f:xx
<!()!>]], { version = 'Lua 5.1' }, 'ambiguous-call' },
    { [[f
<!()!>.x = 1]], { version = 'Lua 5.1' }, 'ambiguous-call' },
    { [===[print [[
<![[!>
]]
]===], { version = 'Lua 5.1' }, 'nested-long-string' },
    { [===[print [=[
[=[
]=]
]===], { version = 'Lua 5.1' }, nil },
    { [===[print [[]]
print [[]]
]===], { version = 'Lua 5.1' }, nil },
    { [===[print [[
[[
]]
]===], { version = 'Lua 5.1' }, 'nested-long-string' },
    { [[f
'']], nil, nil },
    { [[f
{}]], nil, nil },
    { '\v\f', nil, nil },
    { [=[print(<![[]]!>:gsub())]=], nil, 'expected-close-paren' },
    { [=[print(<!''!>:gsub())]=], nil, 'expected-close-paren' },
    { [=[print(<!{}!>:gsub())]=], nil, 'expected-close-paren' },
    { [[local t = ''
(function () end)()]], nil, nil },
    { [[local t = {}
(function () end)()]], nil, nil },
    { [[f(1, goto, 2)]], { version = 'Lua 5.1' }, nil },
    { [[local function f(x, goto, y) end]], { version = 'Lua 5.1' }, nil },
} do
    TEST(case[1]) { code = case[3], optional = case[2] }
end
