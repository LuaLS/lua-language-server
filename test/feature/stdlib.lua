local parse = require 'parser'.parse
local builder = require 'scope.meta-builder'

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

local function checkReturns(vm, version, expression, ...)
    local ast = parse('local a,b,c,d=' .. expression .. ' return a,b,c,d', { version = version })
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

local gcOptions = {
    'collect stop restart count step setpause setstepmul',
    'collect stop restart count step isrunning incremental generational setmajorinc setpause setstepmul',
    'collect stop restart count step isrunning setpause setstepmul',
    'collect stop restart count step isrunning incremental generational setpause setstepmul',
    'collect stop restart count step isrunning incremental generational param',
    'collect stop restart count step isrunning setpause setstepmul',
}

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
    checkMembers(vm, version, index)
    local function check(expression, ...)
        checkReturns(vm, version, expression, ...)
    end
    local count = index == 2 and 'integer' or 'nil'
    if index == 6 then
        check('bit.tohex(15)', 'string')
        check('bit.band(1)', 'integer')
    elseif index == 2 then
        check('bit32.replace(1, 0, 0)', 'integer')
    end
    check("package.loadlib('lib', 'init')", 'function | nil', 'string | nil', 'string | nil')
    if index ~= 3 and index ~= 4 then
        check('math.frexp(8)', 'number', 'integer')
    end
    check('collectgarbage()', 'integer')
    check("collectgarbage('count')", 'number', count)
    check("collectgarbage('step', 1)", 'boolean')
    local modes = index == 2 and 'integer' or '"incremental" | "generational"'
    if index == 2 or index == 4 or index == 5 then
        check("collectgarbage('generational')", modes)
        check("collectgarbage('incremental', 160, 144, 11)", modes)
    end
    if index == 5 then check("collectgarbage('param', 'pause')", 'integer') end
    if index == 2 then check("collectgarbage('setmajorinc', 200)", 'integer') end
    if index == 1 or index == 6 then
        check('coroutine.running()', 'thread | nil')
        check('os.execute()', 'integer')
        check("io.write('')", 'boolean | nil', 'string | nil', 'integer | nil')
    else
        check('coroutine.running()', 'thread', 'boolean')
        check('os.execute()', 'boolean')
        check("io.write('')", 'Lua.File | nil', 'string | nil', 'integer | nil')
    end
    check("io.read('*n')", 'number | nil')
    check("io.read('*a')", 'string')
    check("io.stdout:read('*a')", 'string')
    check("io.read('*l')", 'string | nil')
    check('io.lines()', 'Lua.LineIterator')
    if index == 4 or index == 5 then
        check('math.randomseed(1)', 'integer', 'integer')
        check("io.lines('a')", 'Lua.LineIterator', 'nil', 'nil', 'Lua.File')
    else
        check('math.randomseed(1)')
        check("io.lines('a')", 'Lua.LineIterator')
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
]], function (marks, uri, scope)
        scope:buildRoots({})
        local root
        for _, item in ipairs(scope.roots) do
            if item.kind == 'builtin' then root = item break end
        end
        local basic <close> = test.openBuiltin(scope, assert(root).uri / 'basic.lua')
        local file = assert(ls.file.get(uri))
        ls.file.setClientText(uri, file.serverText, file.clientVersion + 1)
        assert(scope:awaitSnapshot(uri))
        local function checkOptions(position, options)
            local expected, actual = {}, {}
            for name in options:gmatch('%w+') do
                expected["'" .. name .. "'"] = true
            end
            for _, item in ipairs(ls.feature.completion(uri, marks['?'][position][1])) do
                if item.kind == ls.spec.CompletionItemKind.EnumMember then
                    actual[item.label] = true
                end
            end
            lt.assertEquals(actual, expected, version)
        end
        checkOptions(1, gcOptions[index])
        if index == 5 then checkOptions(2, 'minormul majorminor minormajor pause stepmul stepsize') end
        if index == 4 or index == 5 then
            local issues = {}
            for _, diag in ipairs(ls.feature.diagnostic(uri)) do
                if diag.code == 'redundant-parameter' or diag.code == 'missing-parameter' then
                    issues[#issues+1] = file.serverText:sub(diag.start + 1, diag.finish)
                end
            end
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
