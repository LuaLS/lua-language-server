local parse = require 'parser'.parse
require 'scope.meta-builder'

local template = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/io.lua'))
local tools = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/tools-lua.lua'))
---@type ('Lua 5.1' | 'Lua 5.2' | 'Lua 5.3' | 'Lua 5.4' | 'Lua 5.5' | 'LuaJIT')[]
local runtimes = { 'Lua 5.1', 'Lua 5.2', 'Lua 5.3', 'Lua 5.4', 'Lua 5.5', 'LuaJIT' }

do
    local builder = New 'MetaBuilder' ('LuaJIT', 'en-us', 'utf-8')
    builder.builtin = { ['string.buffer'] = 'disable' }
    assert(not builder:compileFile(template):find('Lua.StringBuffer', 1, true))
end

for _, version in ipairs(runtimes) do
    local vm = ls.vm.create(true)
    local options = { version = version, jit = version == 'LuaJIT' }
    local builder = New 'MetaBuilder' (version, 'en-us', 'utf-8')
    vm:publish('tools-lua', parse(builder:compileFile(tools), options))
    local generated = builder:compileFile(template)
    lt.assertEquals(generated:find('Lua.StringBuffer', 1, true) ~= nil, version == 'LuaJIT')
    assert(not generated:find('file*', 1, true))
    local library = parse(generated, options)
    lt.assertEquals(library.errors, {}, version)
    vm:publish('io', library)

    ---@async
    local function check(code, ...)
        local ast = parse(code, options)
        local label = version .. ' ' .. code
        lt.assertEquals(ast.errors, {}, label)
        vm:publish('sample', ast)
        local actual = {}
        for id, kind in ipairs(ast.kind) do
            if kind == 'return' then
                local slot = ast.first[id]
                while slot do
                    local value, ready = vm:evaluate('sample', slot)
                    assert(ready, label)
                    actual[#actual+1] = ls.vm.viewValue(value)
                    slot = ast.next[slot]
                end
            end
        end
        lt.assertEquals(actual, { ... }, label)
    end

    local legacy = version == 'Lua 5.1' or version == 'LuaJIT'
    for _, call in ipairs {
        "io.open('file')", "io.popen('cmd')", 'io.tmpfile()', 'io.flush()', 'io.stdout:flush()',
        "io.write('text')", "io.stdout:write('text')", 'io.stdin:seek()', "io.stdin:seek('set', 1)", "io.stdout:setvbuf('no')",
    } do
        check('local v,msg,code = ' .. call .. ' if v then return msg,code end', 'nil', 'nil')
        check('local v,msg,code = ' .. call .. ' if not v then return msg,code end', 'string', 'integer')
    end
    for _, call in ipairs { 'io.close()', 'io.stdout:close()' } do
        check('local ok,why,code = ' .. call .. ' if not ok then return why end', 'string')
        check('local ok,why,code = ' .. call .. ' if ok then return code end', legacy and 'nil' or 'nil | 0')
    end
    check('local a,b,c,d = io.read() return a,b,c,d', 'string | nil', 'nil | string', 'nil | integer', 'nil')
    check('local a,b,c = io.stdin:read() return a,b,c', 'string | nil', 'nil | string', 'nil | integer')
    check("local a,b,c = io.read('*a') if a ~= nil then return a,b,c end", 'string', 'nil', 'nil')
    check("local a,b,c = io.stdin:read('*a') if a == nil then return b,c end", 'string', 'integer')
    check("local a,b = io.read('*n','*n') return a,b", 'number | nil', 'number | string | nil')
    check("local a,b = io.read('*n','*n') if a ~= nil then return b end", 'number | nil')
    check("local a,b,c = io.stdin:read(8,'*a','*n') if a ~= nil then return b,c end", 'string', 'number | nil')
    check("local a,b,c = io.read('*n','*l','*n') if c ~= nil then return a end", 'number | nil')
    check("local a,b,c = io.read('*n','*l','*n') if a ~= nil and c ~= nil then return b end", 'string')
    check("local a,b,c = io.read('*n','*l','*n') if b == nil then return c end", 'nil')

    check([[
---@type integer
local count
local a,b = io.read(count, '*n')
if a then return a,b end
]], 'string', 'number | nil')
    check([[
local read = io.lines()
local first = read()
return first
]], 'string | nil')
    check([[
---@alias RowResult [integer, string] | [nil, false]
---@type fun(): (...RowResult)
local rows
for i, s in rows do return i, s end
]], 'integer', 'string')
    check('local a,b = io.read(...) return a,b', 'any', 'any')
    check('local a,b = io.read(' .. ("'*n',"):rep(32) .. "1) return a,b", 'any', 'any')
    check([[
---@alias Rows fun(): (integer?, string)
---@type Rows
local rows
for i, s in rows do return i, s end
]], 'integer', 'string')
    check('for a,b in io.lines() do return a,b end', 'string', 'nil')
    check('for a,b in io.stdin:lines() do return a,b end', 'string', 'nil')
    if version ~= 'Lua 5.1' then
        check('for a,b in io.stdin:lines(...) do return a,b end', 'any', 'any')
        local close = (version == 'Lua 5.4' or version == 'Lua 5.5') and 'Lua.File' or 'nil'
        check("local f,s,k,c = io.lines('path','*n','*l') return s,k,c", 'nil', 'nil', close)
        check("local f,s,k,c = io.lines(nil,'*n') return c", 'nil')
        check("for a,b,c in io.lines('path','*n','*L') do return a,b,c end", 'number', 'string | nil', 'nil')
        check("for a,b in io.stdin:lines('*n','*a') do return a,b end", 'number', 'string')
        if version ~= 'Lua 5.2' then
            check("local a,b = io.stdin:read('n','a') if a ~= nil then return a,b end", 'number', 'string')
            check("for a,b in io.lines(nil,'n','L') do return a,b end", 'number', 'string | nil')
        end
    end
end
