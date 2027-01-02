local parse = require 'parser'.parse
local builder = require 'scope.meta-builder'

---@type ('Lua 5.1' | 'Lua 5.2' | 'Lua 5.3' | 'Lua 5.4' | 'Lua 5.5' | 'LuaJIT')[]
local runtimes = { 'Lua 5.1', 'Lua 5.2', 'Lua 5.3', 'Lua 5.4', 'Lua 5.5', 'LuaJIT' }
local libraries = { 'coroutine', 'package', 'string', 'table', 'math', 'bit32', 'bit', 'io', 'os', 'debug', 'utf8', 'jit', 'io.stdout' }

-- 六列依次是 Lua 5.1 到 5.5 及 LuaJIT，星号表示有该成员。
local members = {
    ['******'] = [[
        _G _VERSION assert collectgarbage coroutine coroutine.create coroutine.resume
        coroutine.running coroutine.status coroutine.wrap coroutine.yield debug debug.debug
        debug.gethook debug.getinfo debug.getlocal debug.getmetatable debug.getregistry
        debug.getupvalue debug.sethook debug.setlocal debug.setmetatable debug.setupvalue
        debug.traceback dofile error file:close file:flush file:lines file:read file:seek
        file:setvbuf file:write getmetatable io io.close io.flush io.input io.lines io.open
        io.output io.popen io.read io.stderr io.stdin io.stdout io.tmpfile io.type io.write ipairs
        load loadfile math math.abs math.acos math.asin math.atan math.ceil math.cos math.deg
        math.exp math.floor math.fmod math.huge math.log math.max math.min math.modf math.pi
        math.rad math.random math.randomseed math.sin math.sqrt math.tan next os os.clock os.date
        os.difftime os.execute os.exit os.getenv os.remove os.rename os.setlocale os.time os.tmpname
        package package.config package.cpath package.loaded package.loadlib package.path
        package.preload pairs pcall print rawequal rawget rawset require select setmetatable string
        string.byte string.char string.dump string.find string.format string.gmatch string.gsub
        string.len string.lower string.match string.rep string.reverse string.sub string.upper table
        table.concat table.insert table.remove table.sort tonumber tostring type xpcall
    ]],
    ['**..**'] = [[
        math.frexp math.ldexp
    ]],
    ['**...*'] = [[
        math.atan2 math.cosh math.pow math.sinh math.tanh
    ]],
    ['*....*'] = [[
        debug.getfenv debug.setfenv gcinfo getfenv loadstring math.log10 module newproxy
        package.loaders package.seeall setfenv table.foreach table.foreachi table.getn table.maxn
        unpack
    ]],
    ['*.....'] = [[
        math.mod string.gfind table.setn
    ]],
    ['.*****'] = [[
        debug.upvalueid debug.upvaluejoin package.searchpath
    ]],
    ['.****.'] = [[
        debug.getuservalue debug.setuservalue package.searchers rawlen table.pack table.unpack
    ]],
    ['.*....'] = [[
        bit32 bit32.arshift bit32.band bit32.bnot bit32.bor bit32.btest bit32.bxor bit32.extract
        bit32.lrotate bit32.lshift bit32.replace bit32.rrotate bit32.rshift
    ]],
    ['..****'] = [[
        coroutine.isyieldable table.move
    ]],
    ['..***.'] = [[
        math.maxinteger math.mininteger math.tointeger math.type math.ult string.pack
        string.packsize string.unpack utf8 utf8.char utf8.charpattern utf8.codepoint utf8.codes
        utf8.len utf8.offset
    ]],
    ['...**.'] = [[
        coroutine.close warn
    ]],
    ['...*..'] = [[
        debug.setcstacklimit
    ]],
    ['....*.'] = [[
        table.create
    ]],
    ['.....*'] = [[
        bit bit.arshift bit.band bit.bnot bit.bor bit.bswap bit.bxor bit.lshift bit.rol bit.ror
        bit.rshift bit.tobit bit.tohex jit jit.arch jit.attach jit.flush jit.off jit.on jit.opt
        jit.os jit.prngstate jit.security jit.status jit.version jit.version_num
    ]],
}

---@async
local function checkMembers(vm, version, index)
    local expected, actual = {}, {}
    for mask, names in pairs(members) do
        if mask:sub(index, index) == '*' then
            for name in names:gmatch('%S+') do
                expected[name] = true
            end
        end
    end
    local ast = parse('return ' .. table.concat(libraries, ', '), { version = version })
    vm:publish('members', ast)
    for key, item in pairs(vm:getGlobalCompletionNames()) do
        local name = type(key) == 'string' and key or item
        if name ~= 'arg' then actual[name] = true end
    end
    local node
    for id, kind in ipairs(ast.kind) do
        if kind == 'return' then
            node = ast.first[id]
            break
        end
    end
    for _, lib in ipairs(libraries) do
        local prefix = lib == 'io.stdout' and 'file:' or lib .. '.'
        for field in pairs(vm:getFieldCompletionNames('members', node) or {}) do
            actual[prefix .. field] = true
        end
        node = ast.next[node]
    end
    for name in pairs(expected) do assert(actual[name], version .. ' missing ' .. name) end
    for name in pairs(actual) do assert(expected[name], version .. ' unexpected ' .. name) end
end

---@async
local function checkReturns(vm, version, expression, ...)
    local ast = parse('local a,b,c,d=' .. expression .. ' return a,b,c,d', { version = version, jit = version == 'LuaJIT' })
    vm:publish('sample', ast)
    local slots = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' then
            local current = ast.first[node]
            while current do
                local value, ready = vm:evaluate('sample', current)
                assert(ready, version .. ' ' .. expression)
                slots[#slots+1] = ls.vm.viewValue(value)
                current = ast.next[current]
            end
        end
    end
    local expected = { ... }
    for index = #expected + 1, 4 do expected[index] = 'nil' end
    lt.assertEquals(slots, expected, version .. ' ' .. expression)
end

---@async
local function checkIteration(vm, code, expected)
    local ast = parse(code)
    assert(#ast.errors == 0)
    vm:publish('iteration', ast)
    local graph = assert(vm:getGraph('iteration'))
    local actual = {}
    for id in ipairs(ast.kind) do
        if graph.loopVariables[id] then
            local value, ready = vm:evaluateDeclaration('iteration', id)
            assert(ready, 'iteration slot {} ({})' % { #actual + 1, ast.data[id] })
            actual[#actual+1] = ls.vm.viewValue(value)
        end
    end
    lt.assertEquals(actual, expected)
    local index = #expected
    for id = #ast.kind, 1, -1 do
        if graph.loopVariables[id] then
            local value, ready = vm:evaluateDeclaration('iteration', id)
            assert(ready)
            lt.assertEquals(ls.vm.viewValue(value), expected[index])
            index = index - 1
        end
    end
end

---@async
local function checkPatternReads(vm, text, expected)
    local ast = parse(text)
    lt.assertEquals(ast.errors, {}, text)
    vm:publish('pattern', ast)
    local actual = {}
    for id, kind in ipairs(ast.kind) do
        if kind == 'read' and ast.data[id] ~= 'string' then
            local value, ready = vm:evaluate('pattern', id)
            assert(ready, text)
            actual[#actual+1] = ls.vm.viewValue(value)
        end
    end
    lt.assertEquals(actual, expected, text)
end

---@async
local function checkPatterns(vm, version)
    checkIteration(vm, [[
for digits in string.gmatch('12', '%d+') do end
for label, id in string.gmatch('a:1', '(%a+):(%d)') do end
for mixed in string.gmatch('^12', '^%d+') do end
]], { 'Lua.DigitString', 'string', 'Lua.DigitString', 'string' })
    checkPatternReads(vm, [[
local first, last, digits = string.find('12', '([0-9]+)')
if first then return digits end
]], { 'integer | nil', 'Lua.DigitString' })
    checkPatternReads(vm, [[
string.gsub('12', '(%d+)', function(digits) return digits end)
]], { 'Lua.DigitString' })
    checkIteration(vm, [=[
for line in ('text'):gmatch('[^\n]+') do end
for pos, word, last in string.gmatch('ab', '()(%w+)()') do end
for a, b, c in string.gmatch('ab', '((.)())') do end
for text in string.gmatch('()', '%b()') do end
for i in string.gmatch('()', '%(%)[()]%f[%w]()') do end
]=], { 'string', 'integer', 'string', 'integer', 'string', 'string', 'integer', 'string', 'integer' })
    if version == 'Lua 5.1' then
        checkIteration(vm, "for pos in string.gfind('ab', '()') do end", { 'integer' })
    end
    checkIteration(vm, [=[
---@type string
local pattern
for a, b in string.gmatch('abc', pattern) do end
for a in string.gmatch('abc', '(') do end
for b in string.gmatch('abc', '[abc') do end
for c in string.gmatch('abc', '%b(') do end
]=], { 'string | integer', 'string | integer', 'string | integer', 'string | integer', 'string | integer' })
    checkIteration(vm, "for a in string.gmatch('ab', '" .. ('()'):rep(33) .. "') do end", { 'string | integer' })
    checkIteration(vm, "for a in string.gmatch('ab', '" .. ('a'):rep(4097) .. "') do end", { 'string | integer' })
    checkReturns(vm, version, "string.match('str', '%a+')", 'string | nil')
    checkReturns(vm, version, "string.match('hi', '([%(%)]-)()')", 'string', 'integer')
    checkReturns(vm, version, "string.match('str', '()()()()')", 'integer', 'integer', 'integer', 'integer')
    checkReturns(vm, version, "('hi'):match('^%s*(.-)%s*$')", 'string')
    checkReturns(vm, version, "('hi'):match('([^\\r\\n]*)')", 'string')
    checkReturns(vm, version, "string.match('hi', '[%w_%.%:%s]*$', 1)", 'string')
    checkReturns(vm, version, "string.match('hi', '^%s*$')", 'string | nil')
    checkReturns(vm, version, "string.match('hi', '^%.?%s*$')", 'string | nil')
    checkReturns(vm, version, "string.match('hi', '()%f[%w]')", 'integer | nil')
    checkReturns(vm, version, "string.match('hi', '.*', 9)", 'string | nil')
    checkReturns(vm, version, "string.match('hi', '.*', math.random(10))", 'string | nil')
    checkReturns(vm, version, "string.match('hi', string.lower('abc'))", 'any', 'any', 'any', 'any')
    checkReturns(vm, version, "string.find('abc', '(a)', 1, false)", 'integer | nil', 'integer | nil', 'string | nil')
    checkReturns(vm, version, "string.gsub('a', '(.)', '%1')", 'string', 'integer')
    checkReturns(vm, version, "string.gsub('a', '.', {})", 'string', 'integer')
    checkReturns(vm, version, "('str'):match('()(%a+)')", 'integer | nil', 'string | nil')
    checkReturns(vm, version, "string.find('str', '()(%a+)')",
        'integer | nil', 'integer | nil', 'integer | nil', 'string | nil')
    checkReturns(vm, version, "string.find('str', '()', 1, true)", 'integer | nil', 'integer | nil')
    checkReturns(vm, version, "string.find('str', 'abc')", 'integer | nil', 'integer | nil')
    checkReturns(vm, version, "string.find('str', '()', 1, math.random() > 0.5)", 'integer | nil', 'integer | nil', 'integer | nil')
    checkReturns(vm, version, "string.find('str', string.lower('abc'))", 'integer | nil', 'integer | nil', 'any', 'any')
    checkPatternReads(vm, [[
string.gsub('str', '()(%a+)()', function(i, s, j) return i, s, j end)
]], { 'integer', 'string', 'integer' })
    checkPatternReads(vm, [[
local result = ('str'):gsub('%b()', function(s) return s end)
]], { 'string' })
    checkPatternReads(vm, [[
local word, pos = string.match('str', '(%w+)()')
if word then return pos end
]], { 'string | nil', 'integer' })
    checkPatternReads(vm, [[
local start, finish, word = string.find('str', '(%w+)')
if start then return finish, word end
]], { 'integer | nil', 'integer', 'string' })
    checkPatternReads(vm, [[
local start, finish, word = string.find('str', '(%w+)', 1, true)
if start then return finish, word end
]], { 'integer | nil', 'integer', 'nil' })
    checkPatternReads(vm, [[
---@type boolean
local plain
local start, finish, word = string.find('str', '(%w+)', 1, plain)
if start then return finish, word end
]], { 'boolean', 'integer | nil', 'integer', 'string | nil' })
end

---@async
local function checkSlices(vm, version, unpackName)
    ---@async
    local function check(code, expected, variadic, sizes)
        code = code:gsub('UNPACK', unpackName)
        local ast = parse(code, { version = version, jit = version == 'LuaJIT' })
        lt.assertEquals(ast.errors, {}, code)
        vm:publish('slice', ast)
        local statement = ast.first[ast.root]
        while ast.kind[statement] ~= 'return' do statement = ast.next[statement] end
        local node = ast.first[statement]
        if ast.kind[node] == 'read' then
            local value, ready = vm:evaluate('slice', node)
            assert(ready, code)
            lt.assertEquals({ ls.vm.viewValue(value) }, expected, version .. ' ' .. code)
            return
        end
        local pack, complete = vm:evaluateReturns('slice', node)
        assert(complete and pack, version .. ' ' .. code)
        local actual = {}
        for i = 1, pack.n do actual[i] = ls.vm.viewValue(pack[i]) end
        lt.assertEquals(actual, expected, version .. ' ' .. code)
        lt.assertEquals(not not pack.variadic, not not variadic, version .. ' ' .. code)
        if sizes then
            local counts = {}
            for i, branch in ipairs(pack.alternatives or { pack }) do
                counts[i] = branch.variadic and -1 or branch.n
            end
            lt.assertEquals(counts, sizes, version .. ' ' .. code)
        end
    end
    check([[
---@type any
local source
---@type fun(err: any): string
local handler
local ok, sent, reason = xpcall(function()
    return source()
end, handler)
if not ok then return end
if type(reason) ~= 'table' then return end
return reason
]], { 'table' })
    check([[
---@type any
local value
if type(value) == 'table' then return end
return value
]], { 'any' })
    check([[
---@type any
local value
if type(value) == 'nil' then return end
return value
]], { 'unknown' })
    if version == 'Lua 5.1' or version == 'LuaJIT' then
        check("return assert(loadstring('return 1'))", { 'function' })
        check("return setfenv(1, {})", { 'function' })
        check("return setfenv(function() end, {})", { 'function' })
        check("return setfenv(0, {})", {})
    else
        check("return assert(load('return 1'))", { 'function' })
    end
    check("return debug.getupvalue(print, 1)", { 'string | nil', 'any | nil' }, false, { 2, 0 })
    check("return debug.setupvalue(print, 1, 1)", { 'string | nil' }, false, { 1, 0 })
    check("return io.open('file')", { 'Lua.File | nil', 'nil | string', 'nil | integer' }, false, { 1, 3 })
    check("return coroutine.resume(coroutine.create(print))", { 'true | false', 'any' }, true, { -1, 2 })
    if version == 'Lua 5.4' or version == 'Lua 5.5' then
        check("local hook, mask = debug.gethook() if hook then return end return mask", { 'nil' })
        check("local ok, err = coroutine.close(coroutine.create(print)) if not ok then return end return err", { 'nil' })
    end
    check("return assert(loadfile('unknown.lua'))", { 'function' })
    check("return assert(io.open('file'))", { 'Lua.File' })
    check("return assert(package.loadlib('name', 'init'))", { 'function' })
    if version ~= 'Lua 5.1' then
        check("return assert(package.searchpath('name', 'path'))", { 'string' })
    end
    for _, call in ipairs { "os.remove('file')", "os.rename('a', 'b')" } do
        check('local ok,msg = ' .. call .. ' if not ok then return end return msg', { 'nil' })
        check('local ok,msg = ' .. call .. ' if ok then return end return msg', { 'string' })
    end
    check('local k,v = next({x=1}) if k ~= nil then return end return v', { 'nil' })
    check([[
---@type table<string, integer?>
local values
local k, v = next(values)
if k == nil then return end
return v
]], { 'integer' })
    if version ~= 'Lua 5.1' and version ~= 'LuaJIT' then
        check("local ok,reason = os.execute('cmd') if not ok then return end return reason", { '"exit"' })
        check("local ok,_,code = os.execute('cmd') if not ok then return end return code", { '0' })
        check("local ok,_,code = os.execute('cmd') if ok then return end return code", { 'integer' })
    end
    check('local ok,v,x = coroutine.resume(coroutine.create(print)) if ok then return end return x', { 'nil' })
    check("return select('#', 1, nil, false)", { 'integer' })
    check("return select(2, 1, false, nil, 'last')", { 'false', 'nil', '"last"' })
    check('return select(-2, 1, nil, false)', { 'nil', 'false' })
    check('return select(-1, 1, nil)', { 'nil' })
    check('return select(3, 1, 2)', {})
    check('return select(1)', {})
    check('return select(2, 1, nil)', { 'nil' })
    check('return select(0, 1)', { 'any' }, true)
    check('return select(-3, 1)', { 'any' }, true)
    check([[
---@type fun(): ...string
local read
return select(2, 0, read())
]], { 'string' }, true)
    check([[
---@type fun(): ...string
local read
return select(3, read())
]], { 'string' }, true)
    check([[
---@type integer
local i
return select(i, 1, false)
]], { 'any' }, true)
    check("return UNPACK({1, false, 'end'}, 2)", { 'false', '"end"' })
    check('return UNPACK({1, 2, 3}, 2, 2)', { '2' })
    check('return UNPACK({1, 2}, 2, 1)', {})
    check('return UNPACK({1, 2}, 0, 3)', { 'nil', '1', '2', 'nil' })
    check('return UNPACK({1, 2}, -1, 1)', { 'nil', 'nil', '1' })
    check([[
---@type [integer, nil, boolean]
local t
return UNPACK(t, 2, 3)
]], { 'nil', 'boolean' })
    check([[
---@alias Pair { [1]: integer, [2]: boolean }
---@type Pair
local t = {1, true}
return UNPACK(t)
]], { 'integer', 'boolean' })
    check([[
---@type { [2]: boolean, [1]: integer }
local t
return UNPACK(t, 2)
]], { 'boolean' })
    check([[
---@type { [1]: string }
local t
return UNPACK(t)
]], { 'string' })
    check([[
---@type { [1]: string, [3]: integer }
local t
return UNPACK(t, 1, 3)
]], { 'string', 'nil', 'integer' })
    check([[
---@type string[]
local t
return UNPACK(t)
]], { 'string' }, true)
    check([[
---@type string[]
local t
return UNPACK(t, 3, 4)
]], { 'string', 'string' })
    check([[
---@type { [1]: true, [2]: integer } | { [1]: false, [2]: string }
local t
local ok, result = UNPACK(t)
if not ok then return end
return result
]], { 'integer' })
    check([[
---@type { [1]: integer, [2]: boolean }
local t
---@type integer
local i
return UNPACK(t, i)
]], { 'any' }, true)
    check('return UNPACK({1, 2}, nil, 1)', { '1' })
    check('return UNPACK({1, nil, 3}, 2, 3)', { 'nil', '3' })
    check('return UNPACK({1, 2}, 2, nil)', { '2' })
    check([[
local t = { 1, nil, 3 }
return UNPACK(t, 1, 3)
]], { '1', 'nil', '3' })
    check('return UNPACK({})', {})
    check('return UNPACK({1, 2}, 2147483647, 2147483647)', { 'nil' })
    check('return UNPACK({1}, -9223372036854775807, 9223372036854775807)', { 'any' }, true)
    check('return UNPACK({1, 2}, 1, 2147483647)', { 'any' }, true)
    check([[
---@type integer
local i
return UNPACK({1, 2}, i)
]], { 'any' }, true)
    check([[
---@alias Group [true, integer] | [false, string]
---@type fun(): (...Group)
local read
local ok, data = select(2, 0, read())
if not ok then return end
return data
]], { 'integer' })
    if unpackName == 'table.unpack' then
        check([[
---@alias Group [true, integer] | [false, string]
---@type fun(): (...Group)
local read
local t = table.pack(read())
t[2] = true
local ok, data = table.unpack(t, 1, t.n)
if not ok then return end
return data
]], { 'true' })
        check([[
local t = table.pack(1, 2, 3)
t[2] = true
return table.unpack(t, 2, 2)
]], { 'true' })
        check([[
local t = table.pack(1, nil, false, nil)
return table.unpack(t, 2, t.n)
]], { 'nil', 'false', 'nil' })
        check([[
---@type fun(): integer
local read
local t = table.pack(pcall(read))
local ok, data = table.unpack(t, 1, t.n)
if not ok then return end
return data
]], { 'integer' })
    end
end

---@async
local function checkDebugInfo(vm, version, index)
    local options = {
        S = 'source short_src what linedefined lastlinedefined',
        f = 'func',
        n = 'name? namewhat',
        l = 'currentline',
        L = 'activelines?',
        u = index == 1 and 'nups' or 'nups nparams isvararg',
        t = index == 5 and 'istailcall extraargs' or 'istailcall',
        r = 'ftransfer ntransfer',
    }
    local defaults = 'Sfnlu'
    if index >= 2 and index <= 5 then defaults = defaults .. 't' end
    if index == 4 or index == 5 then defaults = defaults .. 'r' end
    ---@async
    local function check(args, flags, nullable, dynamic)
        local code = [[
---@type thread
local co
---@type fun(): integer
local f
---@type integer
local level
---@type string
local what
return debug.getinfo(]] .. args .. ')'
        local ast = parse(code, { version = version, jit = version == 'LuaJIT' })
        lt.assertEquals(ast.errors, {}, code)
        vm:publish('info', ast)
        local label = version .. ' debug.getinfo(' .. args .. ')'
        local value, ready = vm:getMainReturn('info')
        assert(ready, label)
        local record, present, hasNil, complete = ls.vm.splitNil(value)
        assert(complete and present, label)
        lt.assertEquals(hasNil, nullable, label)
        local expected, actual = {}, {}
        for flag in flags:gmatch('.') do
            for name, optional in options[flag]:gmatch('(%w[%w_]*)(%??)') do
                expected[name] = dynamic == true or optional == '?'
            end
        end
        for _, field in ipairs(assert(ls.vm.getNamedRecordFields(vm, record), label)) do
            actual[field.name] = field.optional == true
        end
        lt.assertEquals(actual, expected, label)
    end
    check("f, 'S'", 'S', false)
    check("0, 'lSSl'", 'Sl', false)
    check("1, 'nL'", 'nL', false)
    check("2, 'Sl'", 'Sl', true)
    check("-1, 'f'", 'f', true)
    check("level, 'S'", 'S', true)
    check("co, 0, 'f'", 'f', true)
    check("co, 1, 'S'", 'S', true)
    check("co, f, 'u'", 'u', false)
    check('f', defaults, false)
    check('1', defaults, false)
    check('co, level', defaults, true)
    check('co, f', defaults, false)
    check('0, nil', defaults, false)
    check("1, ''", '', false)
    check('level, what', defaults .. 'L', true, true)
    check('f, what', defaults .. 'L', false, true)
    if index == 5 then check("1, 't'", 't', false) end
end

do
    local vm = ls.vm.create(true)
    local template = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/debug.lua'))
    local tools = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/tools-lua.lua'))
    vm:publish('usage', parse('return debug.getinfo(1)'))
    for _, index in ipairs { 5, 1, 5 } do
        local version = runtimes[index]
        local compiler = New 'MetaBuilder' (version, 'en-us', 'utf-8')
        vm:publish('tools-lua', parse(compiler:compileFile(tools), { version = version }))
        vm:publish('debug', parse(compiler:compileFile(template), { version = version }))
        local value, ready = vm:getMainReturn('usage')
        assert(ready, version)
        local fields = {}
        for _, field in ipairs(assert(ls.vm.getNamedRecordFields(vm, value))) do
            fields[field.name] = true
        end
        assert(fields.source)
        lt.assertEquals(fields.extraargs == true, index == 5, version)
    end
end

do
    local vm = ls.vm.create(true)
    local template = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/string.lua'))
    local compiler = New 'MetaBuilder' ('Lua 5.5', 'en-us', 'utf-8')
    compiler.builtin = { ['string.pack'] = 'disable' }
    local library = compiler:compileFile(template)
    assert(not library:find('function string.pack(', 1, true))
    local tools = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/tools-lua.lua'))
    vm:publish('tools-lua', parse(compiler:compileFile(tools)))
    vm:publish('strings', parse(library))
    checkReturns(vm, 'Lua 5.5', "string.unpack('z', '')", 'string', 'integer')
    for _, fmt in ipairs { ('i'):rep(257), ('x'):rep(4097) } do
        checkReturns(vm, 'Lua 5.5', "string.unpack('" .. fmt .. "', '')", 'any', 'any', 'any', 'any')
    end
end

local gcOptions = {
    'collect stop restart count step setpause setstepmul',
    'collect stop restart count step isrunning incremental generational setmajorinc setpause setstepmul',
    'collect stop restart count step isrunning setpause setstepmul',
    'collect stop restart count step isrunning incremental generational setpause setstepmul',
    'collect stop restart count step isrunning incremental generational param',
    'collect stop restart count step isrunning setpause setstepmul',
}

---@async
---@param vm VM
---@param version string
---@param dir Uri
local function checkLibraryTypes(vm, version, dir)
    local function check(prefix, suffixes, available, source) ---@async
        for suffix in suffixes:gmatch('%S+') do
            local name = 'Lua.' .. prefix .. suffix
            local old = 'Lua.' .. prefix:sub(1, 1) .. prefix:sub(2):lower() .. suffix
            lt.assertEquals(#vm:getTypeDeclarations(source or 'sample', name), available and 1 or 0, version .. ' ' .. name)
            lt.assertEquals(#vm:getTypeDeclarations(source or 'sample', old), 0, version .. ' ' .. old)
        end
    end
    check('IO', 'Lib', true)
    check('OS', 'Lib Date DateParam', true)
    check('GC', 'Options', true)
    check('GC', 'Param', version == 'Lua 5.5')
    check('GC', 'Control', false)
    check('GC', 'Control', true, dir / 'basic.lua')
    check('UTF8', 'Results', true)
    check('UTF8', 'Lib', version == 'Lua 5.3' or version == 'Lua 5.4' or version == 'Lua 5.5')
    check('FFI', 'Lib Namespace CType CDecl CData Type Callback VLA VLS', version == 'LuaJIT')
    check('JIT', 'Lib ProfileLib UtilLib Trace Proto LuaFuncInfo CFuncInfo TraceInfo Snap', version == 'LuaJIT')
end

for index, version in ipairs(runtimes) do
    local vm = ls.vm.create(true)
    local dir = builder.compile(version, 'en-us', 'utf-8')
    for _, uri in ipairs(builder.generated[dir]) do
        local text = assert(ls.fs.read(uri))
        local ast = parse(text, { version = version })
        lt.assertEquals(ast.errors, {}, tostring(uri))
        vm:publish(uri, ast)
    end
    vm:flushPublications()
    checkLibraryTypes(vm, version, dir)
    checkMembers(vm, version, index)
    if index >= 2 and index <= 5 then
        for _, method in ipairs(index == 2 and { '__pairs', '__ipairs' } or { '__pairs' }) do
            local code = [[
---@type Lua.Metatable
local mt
local generate = mt.{}
if generate then
    local step, state, initial = generate(mt)
    local key, value = step(state, initial)
    return step, state, initial, key, value
end
]] % { method }
            local ast = parse(code, { version = version })
            vm:publish('metamethod', ast)
            local node
            for id, kind in ipairs(ast.kind) do
                if kind == 'return' then node = ast.first[id] end
            end
            assert(node)
            local step, ready = vm:evaluate('metamethod', node)
            assert(ready and ls.vm.isFunctionSignature(step))
            local parameters = assert(step.parameters)
            lt.assertEquals(#parameters, 2, method)
            local slots = {}
            node = ast.next[node]
            while node do
                local value, complete = vm:evaluate('metamethod', node)
                assert(complete)
                slots[#slots+1] = ls.vm.viewValue(value)
                node = ast.next[node]
            end
            local expected = method == '__pairs' and { 'any', 'any', 'any', 'any' }
                          or { 'any', 'integer', 'integer | nil', 'any' }
            lt.assertEquals(slots, expected, method)
        end
    end
    for _, call in ipairs {
        'print(1, t)', 'type(t)', 'next(t)', 'rawget(t, "key")', 'pairs(t)', 'ipairs(t)',
        'tostring(t)', 'getmetatable(t)', 'select(1, t)', 'assert(t)', 'assert(true, t)',
        'table.insert({}, t)', 'table.insert({}, 1, t)', 'table.concat(t)', 'rawequal({}, t)',
        'rawset(t, "other", true)', 'rawset({}, t, t)', 'string.format("%s", t)', 'io.type(t)',
    } do
        local source = 'local t = {}\n' .. call .. '\nreturn t.missing'
        vm:publish('readonly', parse(source))
        local value, ready = vm:getMainReturn('readonly')
        lt.assertEquals(ready, true, version .. ' ' .. call)
        lt.assertEquals(value, nil, version .. ' ' .. call)
    end
    vm:publish('readonly', nil)
    checkPatterns(vm, version)
    checkDebugInfo(vm, version, index)
    checkIteration(vm, [[
---@type integer[]
local numbers
for k, v in ipairs(numbers) do end
---@type { [string]: integer }
local byName
for k, v in pairs(byName) do end
]], { 'integer', 'integer', 'string', 'integer' })
    if index >= 3 and index <= 5 then
        checkIteration(vm, [[
---@class IntSequence<T>: userdata
---@field [integer] T?
---@class Ids: IntSequence<integer>
---@type Ids
local ids
for k, v in ipairs(ids) do end
---@type IntSequence<string>
local labels
for k, v in ipairs(labels) do end
---@class MixedIds: userdata
---@field [number] integer
---@field [1] string
---@type MixedIds
local mixed
for k, v in ipairs(mixed) do end
]], { 'integer', 'integer', 'integer', 'string', 'integer', 'integer | string' })
        checkReturns(vm, version, "string.unpack('<!4xXi4I2c3d', '')", 'integer', 'string', 'number', 'integer')
        checkReturns(vm, version, "string.unpack('Xx', '')", 'integer')
        checkReturns(vm, version, "string.unpack('Xc2', '')", 'any', 'any', 'any', 'any')
    end
    checkSlices(vm, version, (index == 1 or index == 6) and 'unpack' or 'table.unpack')
    if version == 'Lua 5.5' then
        checkIteration(vm, [[
---@class IteratorEntry
local Entry = {}
---@class IteratorOwner
local Owner = {}
function Owner:init(register)
    self.entries = {}
    register(function()
        ---@type integer
        local id
        ---@type IteratorEntry
        local entry
        self.entries[id] = entry
    end)
end
function Owner:list()
    local entries = self.entries
    for id, value in pairs(self.entries) do end
    for id, value in pairs(entries) do end
    for id, value in next, entries do end
end
]], { 'integer~', 'IteratorEntry~', 'integer~', 'IteratorEntry~', 'integer~', 'IteratorEntry~' })
        checkIteration(vm, [[
local t = { b = 2, a = 1 }
for k, v in pairs(t) do end
t.a = nil
t.b = true
t.c = false
for k, v in pairs(t) do end
]], { '"a" | "b"', 'integer', '"b" | "c"', 'boolean' })
        checkIteration(vm, [[
local t = { 'a', 'b' }
for k, v in pairs(t) do end
for i, v in ipairs(t) do end
]], { 'integer', '"a" | "b"', 'integer', '"a" | "b"' })
        checkIteration(vm, [[
---@type fun<V>(state: V[], i?: integer): (integer, V)
local step
local list = { 'b', 2, false, 'b', -1, 0.5 }
for i, v in step, list do end
for i, v in ipairs({ false, false }) do end
]], { 'integer', '"b" | 2 | false | -1 | 0.5', 'integer', 'false' })
        checkIteration(vm, [[
---@type string[]
local declared = { 'a', 'b' }
for i, v in ipairs(declared) do end
local first = 'a'
for i, v in ipairs({ first, 'b' }) do end
local list = { 'a', 'b' }
for i, v in ipairs(list) do end
list[1] = 'c'
for i, v in ipairs(list) do end
]], { 'integer', 'string', 'integer', 'string', 'integer', '"a" | "b"', 'integer', 'string' })
        checkIteration(vm, [[
local list = { 'a', 'b' }
for i, v in ipairs(list) do end
table.insert(list, 'c')
for i, v in ipairs(list) do end
]], { 'integer', '"a" | "b"', 'integer', 'string' })
        checkIteration(vm, [[
---@param (readonly) values string[]
local function inspect(values) end
local list = { 'red', 'blue' }
inspect(list)
for i, v in ipairs(list) do end
local alias = list
table.insert(alias, 'green')
for i, v in ipairs(list) do end
]], { 'integer', '"red" | "blue"', 'integer', 'string' })
        checkIteration(vm, [[
local function visit(k)
    local list = { 'a', 'b' }
    for i, v in ipairs(list) do end
    list[k] = 'c'
    for i, v in ipairs(list) do end
end
]], { 'integer', '"a" | "b"', 'integer', 'string' })
        checkIteration(vm, [[
local t = { 'a', 2, flag = true }
for i, v in ipairs(t) do end
]], { 'integer', 'integer | string' })
        checkIteration(vm, [[
---@type table<string, boolean>
local t = { a = true }
for k, v in pairs(t) do end
for k, v in pairs({}) do end
]], { 'string', 'boolean', 'any', 'unknown' })
        checkIteration(vm, [[
---@type fun<K, V>(state: table<K, V>, key?: K): (K, V)
local step
local t = { b = 1, a = 'x' }
for k, v in step, t do end
]], { '"a" | "b"', 'integer | string' })
        checkIteration(vm, [[
local function process()
    local t = { a = 1 }
    t.a = nil
    t.b = false
    for k, v in pairs(t) do end
end
]], { '"b"', 'boolean' })
        checkIteration(vm, [[
local t = { a = 1 }
if flag then t.b = true end
for k, v in pairs(t) do end
]], { 'any', 'unknown' })
        checkIteration(vm, [[
---@class Ability
---@class Unit
---@field skills table<integer, table<integer, Ability>>
local Unit = {}

function Unit:find(id)
    if not id or not self.skills[id] then return nil end
    for _, value in pairs(self.skills[id]) do return value end
    return nil
end

---@type any
local key
return Unit:find(key)
]], { 'integer', 'Ability' })
        local found, ready = vm:getMainReturn('iteration')
        lt.assertEquals(ready, true)
        lt.assertEquals(ls.vm.viewValue(found), 'nil | Ability')
        checkIteration(vm, [[
---@class IterationItem
local item
local t = { a = item, b = item }
for k, v in pairs(t) do end
]], { '"a" | "b"', 'IterationItem' })
        checkIteration(vm, [[
local t = { [false] = 1, [0] = false, a = 'x' }
for k, v in pairs(t) do end
]], { '"a" | boolean | integer', 'boolean | integer | string' })
        local fields = {}
        for i = 1, 1024 do fields[i] = 'k' .. i .. '=1' end
        local names = {}
        for i = 1, 32 do names[i] = '"k' .. i .. '"' end
        table.sort(names)
        checkIteration(vm, 'for k, v in pairs({' .. table.concat(fields, ',', 1, 32) .. '}) do end',
            { table.concat(names, ' | '), 'integer' })
        checkIteration(vm, 'for k, v in pairs({' .. table.concat(fields, ',') .. '}) do end',
            { 'string', 'integer' })
        checkIteration(vm, 'for i, v in ipairs({' .. table.concat(names, ',') .. ',"k1"}) do end',
            { 'integer', table.concat(names, ' | ') })
        checkIteration(vm, 'for i, v in ipairs({' .. table.concat(names, ',') .. ',"k33"}) do end',
            { 'integer', 'string' })
    end
    ---@async
    local function check(expression, ...)
        checkReturns(vm, version, expression, ...)
    end
    local count = index == 2 and 'integer' or 'nil'
    for _, format in ipairs { '*t', '!*t' } do
        for _, field in ipairs { 'year', 'month', 'day', 'hour', 'min', 'sec', 'wday', 'yday' } do
            check("os.date('{}').{}" % { format, field }, 'integer')
        end
    end
    check('os.date()', 'string')
    check("os.date('%Y')", 'string')
    check("type('text')", '"string"')
    check('type(1)', '"number"')
    check('type(io)', '"table"')
    check('type(io.stdout)', '"userdata"')
    if index == 6 then
        check('type(42LL)', '"cdata"')
        check('type(0xffULL)', '"cdata"')
        check('type(-1LL)', '"cdata"')
        check('type(1i)', '"cdata"')
        check('bit.tohex(15)', 'string')
        check('bit.band(1)', 'integer')
        check('bit.bor(1, 4)', '5')
        check('bit.bor(1, 2, 4, 8)', '15')
        check('bit.bor(-2, 1)', '-1')
        check('bit.bor(0x80000000, 1)', '-2147483647')
        check('bit.bor(0xffffffff)', '-1')
        check('bit.bor(1, os.time())', 'integer')
    elseif index == 2 then
        check('bit32.replace(1, 0, 0)', 'integer')
    end
    check("package.loadlib('lib', 'init')", 'function | nil', 'nil | string', 'nil | string')
    if index ~= 3 and index ~= 4 then
        check('math.frexp(8)', 'number', 'integer')
    end
    check("string.len('abc')", '3')
    if index >= 2 and index <= 5 then check("rawlen('abc')", '3') end
    check("tonumber('25')", '25')
    check("tonumber('2b', 16)", '43')
    check("debug.getlocal(1, 1)", 'string | nil', 'any | nil')
    check("debug.getlocal(coroutine.create(print), 1, 1)", 'string | nil', 'any | nil')
    if index ~= 1 then
        check("debug.getlocal(print, 1)", 'string | nil')
        check("debug.getlocal(coroutine.create(print), print, 1)", 'string | nil')
    end
    local localTest = parse([[
local name, value = debug.getlocal(1, 1)
if not name then return end
return value
]])
    vm:publish('localTest', localTest)
    local localValue, ready = vm:getMainReturn('localTest')
    assert(ready, version)
    lt.assertEquals(ls.vm.viewValue(localValue), 'any', version)
    check('debug.traceback()', 'string')
    check('debug.traceback("message")', 'string')
    check('debug.traceback(42, 1)', 'string')
    check('debug.traceback(false)', 'false')
    check('debug.traceback({ data = 42 }).data', '42')
    check('debug.traceback(coroutine.create(print))', 'string')
    check('debug.traceback(coroutine.create(print), false, 0)', 'false')
    local nilMessage = (index == 1 or index == 6) and 'nil' or 'string'
    check('debug.traceback(nil, 1)', nilMessage)
    check('debug.traceback(coroutine.create(print), nil)', nilMessage)
    check('debug.getupvalue(print, 1)', 'string | nil', 'any | nil')
    check("debug.setupvalue(print, 1, 1)", 'string | nil')
    if index == 4 or index == 5 then
        check('debug.getuservalue(io.stdin)', 'any | nil', 'true | nil')
        check('coroutine.close(coroutine.create(print))', 'true | false', 'nil | any')
    end
    check("load(function() end)", 'function | nil', 'nil | string')
    if index == 1 or index == 6 then
        check("loadstring('return 1')", 'function | nil', 'nil | string')
    else
        check("package.loadlib('lib', '*')", 'true | nil', 'nil | string', 'nil | string')
    end
    check('loadfile()', 'function | nil', 'nil | string')
    check("dofile('unknown.lua')", 'any', 'any', 'any', 'any')
    check('collectgarbage()', 'integer')
    check("collectgarbage('count')", 'number', count)
    check("collectgarbage('step', 1)", 'boolean')
    local modes = index == 2 and 'integer' or '"incremental" | "generational"'
    if index == 2 or index == 4 or index == 5 then
        check("collectgarbage('generational')", modes)
        check("collectgarbage('incremental', 160, 144, 11)", modes)
    end
    if index == 5 then
        check("collectgarbage('param', 'pause')", 'integer')
        check("collectgarbage('param', 'pause', 100)", 'integer')
    end
    if index == 2 then check("collectgarbage('setmajorinc', 200)", 'integer') end
    if index == 1 or index == 6 then
        check('coroutine.running()', 'thread | nil')
        check('os.execute()', 'integer')
        check("os.execute('command')", 'integer')
        check("io.write('')", 'true | nil', 'nil | string', 'nil | integer')
    else
        check('coroutine.running()', 'thread', 'boolean')
        check('os.execute()', 'boolean')
        check("os.execute('command')", 'true | nil', '"exit" | string', '0 | integer')
        check("io.write('')", 'Lua.File | nil', 'nil | string', 'nil | integer')
    end
    check("os.setlocale(nil, 'time')", 'string | nil')
    check("os.setlocale('C')", 'string | nil')
    check('io.input()', 'Lua.File')
    check('io.input(io.stdin)', 'Lua.File')
    check('io.output()', 'Lua.File')
    check('io.output(io.stdout)', 'Lua.File')
    check("io.read('*n')", 'number | nil', 'nil | string', 'nil | integer')
    check("io.read('*a')", 'string | nil', 'nil | string', 'nil | integer')
    check("io.stdout:read('*a')", 'string | nil', 'nil | string', 'nil | integer')
    check("io.read('*l')", 'string | nil', 'nil | string', 'nil | integer')
    local lineIterator = index == 1 and 'Lua.LineIterator' or 'Lua.LineIterator<[]>'
    check('io.lines()', lineIterator)
    if index == 4 or index == 5 then
        check('math.randomseed(1)', 'integer', 'integer')
        check("io.lines('a')", lineIterator, 'nil', 'nil', 'Lua.File')
    else
        check('math.randomseed(1)')
        check("io.lines('a')", lineIterator)
    end
    if index >= 3 and index <= 5 then
        check("utf8.offset('ab', 1)", 'integer | nil', index == 5 and 'integer | nil' or 'nil')
    end
end

for index, version in ipairs(runtimes) do
    TEST_FRAME([[
collectgarbage('<??>')
collectgarbage('param', '<??>')
collectgarbage('incremental', 160, 144, 11)
collectgarbage('param')
if type(arg) == '<??>' then end
local info = debug.getinfo(1, '<??>')
---@type thread
local co
local other = debug.getinfo(co, 1, '<??>')
local data = io.read('<??>')
local extra = io.stdin:read('*n','<??>')
---@class Ids: userdata
---@field [integer] integer?
---@class SingleId: userdata
---@field [1] integer
---@class Labels: userdata
---@field [string] string
---@param values { [integer]: string }
local function acceptStrings(values) end
---@param ids Ids
---@param single SingleId
---@param labels Labels
---@param opaque userdata
local function inspect(ids, single, labels, opaque)
    local stamp = os.time(os.date('!*t'))
    local localTime = os.time(os.date('*t', stamp))
    setfenv(1, {})
    setfenv(function() end, {})
    local wrongLevel = 'not a stack level'
    setfenv(wrongLevel, {})
    local wrongDate = 'not a date'
    local invalid = os.time(wrongDate)
    local numericStrings = os.time({ year = '2000', month = '1', day = '1' })
    ipairs(ids)
    ipairs(single)
    ipairs(labels)
    ipairs(opaque)
    ---@type { [string]: integer }
    local byName
    ipairs(byName)
    pairs(byName)
    ipairs({})
    ipairs({ 1, label = 'ok' })
    local mixed = { label = 'ok' }
    mixed[1] = 1
    ipairs(mixed)
    ---@class ArrayRecord
    ---@field label string
    ---@type ArrayRecord
    local named
    ipairs(named)
    ---@class IntValues: integer[]
    ---@type IntValues
    local items
    ipairs(items)
    ---@type [integer, integer]
    local fixed = { 1, 2 }
    table.insert(fixed, 3)
    table.insert(fixed, 2, 3)
    local inferred = { 1, 2 }
    table.insert(inferred, 3)
    local rawIds = ids
    rawget(rawIds, 1)
    local wrongValue = ids
    acceptStrings(wrongValue)
end
]], function (marks, uri, scope)
        scope:buildRoots({})
        local root
        for _, item in ipairs(scope.roots) do
            if item.kind == 'builtin' then root = item break end
        end
        local dir = assert(root).uri
        local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
        local tools <close> = test.openBuiltin(scope, dir / 'tools-lua.lua')
        local tableLib <close> = test.openBuiltin(scope, dir / 'table.lua')
        local debugLib <close> = test.openBuiltin(scope, dir / 'debug.lua')
        local ioLib <close> = test.openBuiltin(scope, dir / 'io.lua')
        local osLib <close> = test.openBuiltin(scope, dir / 'os.lua')
        local file = assert(ls.file.get(uri))
        local serverText = assert(file.serverText)
        ls.file.setClientText(uri, serverText, file.clientVersion + 1)
        assert(scope:awaitSnapshot(uri))
        ---@async
        local function checkOptions(position, options)
            local expected, actual = {}, {}
            for name in options:gmatch('%*?%w+') do
                expected["'" .. name .. "'"] = true
            end
            for _, item in ipairs(ls.feature.completion(uri, marks['?'][position][1])) do
                if item.kind == ls.spec.CompletionItemKind.EnumMember then
                    actual[item.label] = true
                end
            end
            lt.assertEquals(actual, expected, version)
        end
        local flags = 'n S l u f L'
        if index >= 2 and index <= 5 then flags = flags .. ' t' end
        if index == 4 or index == 5 then flags = flags .. ' r' end
        checkOptions(4, flags)
        checkOptions(5, flags)
        local modes = '*n *a *l'
        if index >= 2 then modes = modes .. ' *L' end
        if index >= 3 then modes = modes .. ' n a l L' end
        checkOptions(6, modes)
        checkOptions(7, modes)
        for position = 6, 7 do
            local matches = ls.feature.completion(uri, marks['?'][position][1])
            lt.assertEquals(matches[1].label, index >= 3 and "'l'" or "'*l'", version)
            assert(matches[1].preselect, version)
        end
        checkOptions(1, gcOptions[index])
        local tags = 'nil boolean number string table function thread userdata'
        checkOptions(3, index == 6 and tags .. ' cdata' or tags)
        if index == 5 then checkOptions(2, 'minormul majorminor minormajor pause stepmul stepsize') end
        local issues, mismatches = {}, {}
        local first = assert(serverText:find('local function inspect', 1, true))
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'redundant-parameter' or diag.code == 'missing-parameter' then
                issues[#issues+1] = serverText:sub(diag.start + 1, diag.finish)
            elseif diag.code == 'type-param-mismatch' and diag.start >= first then
                mismatches[#mismatches+1] = serverText:sub(diag.start + 1, diag.finish)
            end
        end
        table.sort(mismatches)
        local expected = { 'byName', 'fixed', 'fixed', 'labels', 'named', 'opaque', 'rawIds', 'single', 'wrongDate', 'wrongValue' }
        if index < 3 or index == 6 then table.insert(expected, 4, 'ids') end
        if index == 1 or index == 6 then table.insert(expected, #expected, 'wrongLevel') end
        lt.assertEquals(mismatches, expected, version)
        if index == 4 or index == 5 then
            table.sort(issues)
            lt.assertEquals(issues, index == 5 and { '11', '144', '160', "collectgarbage('param')" } or {})
        end
        scope.roots = {}
    end, { ['Lua.runtime.version'] = version })
end

do
    local modules = {
        ['ffi'] = 'C abi alignof arch cast cdef copy errno fill gc istype load metatype new offsetof os sizeof string typeinfo typeof',
        ['jit.util'] = 'funcbc funcinfo funck funcuvname ircalladdr traceexitstub traceinfo traceir tracek tracemc tracesnap',
        ['jit.profile'] = 'dumpstack start stop',
        ['jit.opt'] = 'start',
        ['string.buffer'] = 'decode encode new',
        ['table.clear'] = '',
        ['table.new'] = '',
    }
    local scope <close> = ls.scope.create('jit-modules', test.rootUri / 'jit-modules')
    scope.config:set(scope.uri, 'Lua.runtime.version', 'LuaJIT')
    scope:buildRoots({})
    local loaded = {}
    for _, root in ipairs(scope.roots) do
        if root.kind == 'builtin' then
            for _, uri in ipairs(builder.generated[root.uri]) do
                root.uriSet[uri] = true
                loaded[#loaded+1] = test.openBuiltin(scope, uri)
            end
        end
    end
    local vm = scope.vm
    vm:flushPublications()
    local sample = scope.uri / 'sample.lua'
    ---@async
    local function checkJit(code, expected)
        local ast = parse(code, { version = 'LuaJIT', jit = true })
        lt.assertEquals(ast.errors, {}, code)
        vm:publish(sample, ast)
        local actual = {}
        for node, kind in ipairs(ast.kind) do
            if kind == 'return' then
                local value, complete = vm:evaluate(sample, ast.first[node])
                assert(complete, code)
                actual[#actual+1] = ls.vm.viewValue(value)
            end
        end
        lt.assertEquals(actual, expected, code)
    end
    checkJit([[
local ffi = require 'ffi'
---@class NativeLib: Lua.FFINamespace
---@field counter integer
---@field run fun(): string
---@type NativeLib
local lib
local function counter() return lib.counter end
local function call() return lib.run() end
local function variable() return ffi.C.errno end
return ffi.load('test').symbol
]], { 'integer', 'string', 'any', 'any' })
    checkJit([[
local ffi = require 'ffi'
local buffer = require 'string.buffer'
local function namespace() return type(ffi.C) end
local function loaded() return type(ffi.load('test')) end
local function object() return type(buffer.new()) end
return type(buffer)
]], { '"userdata"', '"userdata"', '"userdata"', '"table"' })
    checkJit([[
---@param info Lua.JITLuaFuncInfo
local function prototype(info) return info.proto end
---@param trace Lua.JITTrace
local function traceId(trace) return type(trace) end
---@param obj Lua.StringBuffer | Lua.StringBufferLib
local function inspect(obj)
    if type(obj) == 'userdata' then return obj end
    return obj
end
]], { 'Lua.JITProto', '"number"', 'Lua.StringBuffer', 'Lua.StringBufferLib' })
    checkJit([[
local tag = type
---@param x string|number|userdata|cdata
local function inspect(x)
    if tag(x) == 'string' then return x end
    if tag(x) == 'number' then return x end
    if tag(x) ~= 'cdata' then return x end
    return x
end
]], { 'string', 'number', 'userdata', 'cdata' })
    checkJit([[
---@param x Lua.FFICData|userdata
local function inspect(x)
    if type(x) == 'cdata' then return x end
    return x
end
]], { 'Lua.FFICData', 'userdata' })
    checkJit([[
---@param x imaginary|number
local function inspect(x)
    if type(x) == 'cdata' then return x end
    return x
end
]], { 'imaginary', 'number' })
    checkJit([[
---@param x any
local function inspect(x)
    if type(x) == 'cdata' then return x end
    if type(x) == 'string' then return x end
end
]], { 'cdata', 'string' })
    checkJit([[
---@param data any
local function inspect(data)
    local x = data or false
    if type(x) == 'cdata' then return x end
    if type(x) == 'string' then return x end
end
]], { 'cdata', 'string' })
    checkJit([[
---@param x cdata|userdata
---@param replacement cdata|userdata
local function inspect(x, replacement)
    if type(x) == 'cdata' then
        x = replacement
        return x
    end
end
]], { 'cdata | userdata' })
    checkJit([[
local function type(_) return 'cdata' end
---@param x cdata|userdata
local function inspect(x)
    if type(x) == 'cdata' then return x end
end
]], { '"cdata"', 'cdata | userdata' })
    checkJit([[
local ffi = require 'ffi'
return type(ffi.new('int'))
]], { '"cdata"' })
    checkJit([[
local ffi = require 'ffi'
return type(ffi.new('int', 42))
]], { '"cdata"' })
    checkJit([[
local ffi = require 'ffi'
return type(ffi.typeof('int'))
]], { '"cdata"' })
    checkJit([[
local ffi = require 'ffi'
local util = require 'jit.util'
local function field()
    local ofs, bit, size = ffi.offsetof('test', 'key')
    if not ofs then return bit end
    if bit then return size end
end
local function instruction()
    local ins, mode = util.funcbc(print, 1)
    if ins then return mode end
    return mode
end
]], { 'nil', 'integer', 'integer', 'nil' })
    for name, members in pairs(modules) do
        local targets = scope:searchFiles(name, sample)
        lt.assertEquals(#targets, 1, name)
        local ast = parse("return require('{}')" % { name }, { version = 'LuaJIT' })
        vm:publish(sample, ast)
        local checked = false
        for node, kind in ipairs(ast.kind) do
            if kind == 'call' then
                checked = true
                if members == '' then
                    assert(ls.vm.resolveCallable(vm, vm:evaluate(sample, node)), name)
                else
                    local actual, expected = {}, {}
                    for field in pairs(vm:getFieldCompletionNames(sample, node) or {}) do
                        actual[field] = true
                    end
                    for field in members:gmatch('%w+') do expected[field] = true end
                    lt.assertEquals(actual, expected, name)
                end
            end
        end
        assert(checked, name)
    end
    for _, item in ipairs(loaded) do item:close() end
end
