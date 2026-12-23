local parse = require 'parser'.parse
require 'scope.meta-builder'

---@type ('Lua 5.1' | 'Lua 5.2' | 'Lua 5.3' | 'Lua 5.4' | 'Lua 5.5' | 'LuaJIT')[]
local runtimes = { 'Lua 5.1', 'Lua 5.2', 'Lua 5.3', 'Lua 5.4', 'Lua 5.5', 'LuaJIT' }
local long = ('a'):rep(257)
local limit = {}
for i = 1, 256 do limit[i] = '97' end

for index, version in ipairs(runtimes) do
    local vm = ls.vm.create(true)
    local options = { version = version, jit = version == 'LuaJIT' }
    local function publish(name)
        local template = assert(ls.fs.read(ls.env.ROOT_URI / ('meta/template/{}.lua' % { name })))
        local generated = New 'MetaBuilder' (version, 'en-us', 'utf-8'):compileFile(template)
        local library = parse(generated, options)
        lt.assertEquals(library.errors, {}, version .. ' ' .. name)
        vm:publish(name, library)
    end

    ---@async
    local function check(expression, expected, variadic)
        local label = version .. ' ' .. expression
        local ast = parse([[
---@type string
local s
---@type integer
local position
---@type boolean
local lax
---@type number
local num
---@type number?
local opt
---@type integer
local int
---@type float
local float
---@type any
local dynamic
---@type Lua.DigitString
local digits
return ]] .. expression, options)
        lt.assertEquals(ast.errors, {}, label)
        vm:publish('sample', ast)
        local statement = ast.first[ast.root]
        while statement and ast.kind[statement] ~= 'return' do
            statement = ast.next[statement]
        end
        assert(statement, label)
        local pack, complete = vm:evaluateReturns('sample', ast.first[statement])
        assert(complete and pack, label)
        lt.assertEquals(pack.n, #expected, label)
        lt.assertEquals(not not pack.variadic, not not variadic, label)
        for i, value in ipairs(expected) do
            lt.assertEquals(ls.vm.viewValue(pack[i]), value, label)
        end
    end

    publish('tools-lua')
    publish('string')
    check([[string.len('a\0中')]], { '5' })
    check("string.len('')", { '0' })
    check("string.byte('abc')", { '97' })
    check("('abc'):byte(-2)", { '98' })
    check([[string.byte('a\0中', 2, -1)]], { '0', '228', '184', '173' })
    check("string.byte('ab', -5, 5)", { '97', '98' })
    check("string.byte('ab', 2, 1)", {})
    check("string.byte('ab', 3)", {})
    check("string.byte(s)", { 'integer' }, true)
    check("string.byte('abc', position)", { 'integer' }, true)
    check("string.byte('{}', 1, 256)" % { long }, limit)
    check("string.byte('{}', 1, -1)" % { long }, { 'integer' }, true)

    publish('basic')
    local captures = parse([[
---@type string
local text
local raise = error
local sign, whole, frac, exp = text:match('^%s*([+-]?)(%d*)(%.?%d*)([eE]?[+-]?%d*)%s*$')
if not sign then raise('bad') end
return exp
]], options)
    lt.assertEquals(captures.errors, {}, version)
    vm:publish('captures', captures)
    local exponent, complete = vm:getMainReturn('captures')
    lt.assertEquals(complete, true, version)
    lt.assertEquals(ls.vm.viewValue(exponent), 'string', version)

    ---@async
    local function converted(pattern, expected, guarded)
        local source = [[
---@type string
local s
local first, cap = s:match({%q})
{}
return tonumber(cap)
]]
        local ast = parse(source % { pattern, guarded and 'if not first then return end' or '' }, options)
        lt.assertEquals(ast.errors, {}, pattern)
        vm:publish('capture', ast)
        local value, complete = vm:getMainReturn('capture')
        assert(complete, pattern)
        lt.assertEquals(ls.vm.viewValue(value), expected, version .. ' ' .. pattern)
    end
    converted('^(%d+)#(%d+)#(%d+)$', 'number', true)
    converted('^(%d+)#(%d+)#(%d+)$', 'number | nil~', false)
    converted('(%w+)([0-9]+)', 'number', true)
    converted('(%w+)(%d*)', 'number | nil~', true)
    converted('(%w+)(%d?)', 'number | nil~', true)
    converted('(%w+)(%d+.)', 'number | nil~', true)
    converted('(%w+)(%%d+)', 'number | nil~', true)
    check("string.match(s, '%d+')", { 'Lua.DigitString | nil' })
    check("string.match(s, '%d*')", { 'string' })
    check("string.match(s, '^%d+$')", { 'Lua.DigitString | nil' })
    check("string.match(s, '%d+%a')", { 'string | nil' })
    check("string.match(s, '([0-9])')", { 'Lua.DigitString | nil' })
    check("string.match(s, '((%d+))')", { 'string | nil', 'Lua.DigitString | nil' })
    check("string.match(s, '()%d+')", { 'integer | nil' })
    check("type(digits)", { '"string"' })
    check("digits:sub(1)", { 'string' })
    check("tonumber(digits, 2)", { 'integer | nil~' })
    check("tonumber(digits:sub(2))", { 'number | nil~' })
    check("tonumber(s:match('(%d+)'))", { 'number | nil' })
    if index >= 2 and index <= 5 then
        check([[rawlen('a\0中')]], { '5' })
        check('rawlen({1, 2})', { 'integer' })
    end
    if index >= 3 and index <= 5 then
        publish('math')
        check("math.type(1)", { '"integer"' })
        check("math.type(1.5)", { '"float"' })
        check("math.type(s)", { 'nil' })
        check("math.type(num)", { '"integer" | "float"' })
        check("math.type(opt)", { '"integer" | "float" | nil' })
        check("math.type(int)", { '"integer"' })
        check("math.type(float)", { '"float"' })
        check("math.type(dynamic)", { '"integer" | "float" | nil' })
        local guard = parse([[
---@type string
local s
local len = tonumber(s)
if math.type(len) ~= 'integer' or len <= 0 then return end
return len
]], options)
        vm:publish('guard', guard)
        local value, complete = vm:getMainReturn('guard')
        assert(complete, version)
        lt.assertEquals(ls.vm.viewValue(value), 'integer', version)
        publish('utf8')
        check("utf8.len('a中b')", { '3' })
        check("utf8.len('a中b', 2, 2)", { '1' })
        check("utf8.len('中', 2)", { 'nil', '2' })
        check([[utf8.len('a\255')]], { 'nil', '2' })
        check("utf8.len('')", { '0' })
        check("utf8.len('abc', 0)", { 'integer | nil', 'nil | integer' })
        check("utf8.len('abc', position)", { 'integer | nil', 'nil | integer' })
        check("utf8.len('{}')" % { ('a'):rep(4096) }, { '4096' })
        check("utf8.len('{}')" % { ('a'):rep(4097) }, { 'integer | nil', 'nil | integer' })
        check("utf8.len(s)", { 'integer | nil', 'nil | integer' })
        check("utf8.codepoint('中a')", { '20013' })
        check("utf8.codepoint('a中b', 2)", { '20013' })
        check("utf8.codepoint('a中b', -4, -1)", { '20013', '98' })
        check("utf8.codepoint('中a', 4, 3)", {})
        check([[utf8.codepoint('a\255', 1, -1)]], { 'integer' }, true)
        check("utf8.codepoint(s)", { 'integer' }, true)
        check("utf8.codepoint('{}', 1, 256)" % { long }, limit)
        check("utf8.codepoint('{}', 1, -1)" % { long }, { 'integer' }, true)
        if index == 3 then
            check([[utf8.codepoint('\237\160\128')]], { '55296' })
            check([[utf8.len('\244\144\128\128')]], { 'nil', '1' })
        else
            check([[utf8.len('a\255', 1, -1, lax)]], { 'nil', '2' })
            check([[utf8.len('\237\160\128', 1, -1, lax)]], { 'integer | nil', 'nil | integer' })
            check([[utf8.len('\237\160\128')]], { 'nil', '1' })
            check([[utf8.len('\237\160\128', 1, -1, true)]], { '1' })
            check([[utf8.codepoint('\237\160\128')]], { 'integer' }, true)
            check([[utf8.codepoint('\237\160\128', 1, 1, true)]], { '55296' })
        end
    end
    check("tonumber('10', 16)", { '16' })
    check("tonumber(' -123 ')", { '-123' })
    check("tonumber('0b', 12)", { '11' })
    check("tonumber(3)", { '3' })
    check("tonumber(nil)", { 'nil' })
    check("tonumber(false)", { 'nil' })
    check("tonumber(3.125)", { '3.125' })
    check("tonumber('12', 37)", { 'integer | nil' })
    check("tonumber('zz', 36)", { '1295' })
    check("tonumber('ffffff', 16)", { '16777215' })
    check("tonumber('1000000', 16)", { 'integer | nil' })
    check("tonumber('{}1')" % { ('0'):rep(63) }, { '1' })
    check("tonumber('{}1')" % { ('0'):rep(64) }, { 'number | nil' })
    check("tonumber('1.25')", { 'number | nil' })
    check("tonumber('12345678901234567890')", { 'number | nil' })
    check("tonumber(s)", { 'number | nil~' })
    check("tonumber(s, 16)", { 'integer | nil~' })
end
