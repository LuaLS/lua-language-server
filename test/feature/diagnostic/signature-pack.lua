---@async
local function check(text, expected)
    TEST_FRAME(text, function (_, uri, scope)
        local source = scope:getDocument(uri).text
        local errors = {}
        for _, issue in ipairs(ls.feature.diagnostic(uri)) do
            if issue.code == 'type-param-mismatch' or issue.code == 'missing-parameter'
            or issue.code == 'redundant-parameter' then
                errors[#errors+1] = source:sub(issue.start+1, issue.finish)
            end
        end
        table.sort(errors)
        lt.assertEquals(errors, expected)
    end, {
        ['Lua.diagnostics.neededFileStatus'] = {
            ['type-param-mismatch'] = 'Any',
            ['missing-parameter'] = 'Any',
            ['redundant-parameter'] = 'Any',
        },
    })
end

check([[
local function build(depth)
    if depth == 0 then return 1 end
    return {}
end
---@param t table
local function create(t) end
local root = build(5)
local leaf = build(0)
create(root)
create(leaf)
]], { 'leaf' })

check([[
---@param x integer
---@return integer
---@overload fun(x: string): string
local function size(x) return x end
size(1)
size('ok')
size(false)
]], { 'false' })

check([[
---@param x integer
---@param y string
---@overload fun(x: string, y: integer)
local function pair(x, y) end
pair('a', 1)
pair(1, 'a')
pair('a', 'b')
pair(1, 2)
]], { "'b'", '2' })

check([[
---@overload fun(a: string, b: number): boolean
---@overload fun(a: number, b: string): integer
local function swap(x, y) end
swap('a', 1)
swap(1, 'a')
swap('a', 'b')
swap(1, 2)
swap('a', 3)
---@type string | number
local either
swap(either, 1)
]], { "'b'", '2' })

check([[
---@alias Event ['login', integer] | ['chat', string]
---@type fun(...Event)
local send
---@type fun(): (...Event)
local read
send('login', 1)
send('chat', 'text')
send('login', 'oops')
send('chat', 42)
send(read())
local name, data = read()
send(name, data)
]], { "'oops'", '42' })

check([[
--!include pcall
---@type fun(id: integer, name?: string): boolean
local load
pcall(load, 1)
pcall(load, 2, 'Joe')
pcall(load, 'oops')
---@type fun<...P, ...R>(f: fun(...P): (...R), ...P): (...R)
local invoke
invoke(load, 'other')
]], { "'oops'", "'other'" })

check([[
---@alias Names string[]
---@type fun(id: integer, ...Names)
local add
add(1)
add(1, 'a', 'b')
add(1, 'a', 42)
]], { '42' })

check([[
---@alias Pair [integer, string]
---@param ...Pair
local function pair(...) end
pair(1, 'ok')
pair(1, false)
]], { 'false' })

---@async
TEST_FRAME([[
--!include pcall
---@type fun(id: integer, name?: string): string
local load
pcall(load, <??>1)
---@alias Event ['login', integer] | ['chat', string]
---@type fun(...Event)
local send
send('chat', <??>'x')
]], function (marks, uri, scope)
    local ast = assert(scope:awaitSnapshot(uri))
    ---@async
    local function active(index)
        local help = assert(ls.feature.calls.help(scope, uri, ast, scope:getDocument(uri).text, marks['?'][index][1]))
        return help.signatures[help.activeSignature+1]
    end
    local first = active(1)
    lt.assertEquals(first.parameters[2].label, 'id')
    assert(first.label:find('id: integer', 1, true), first.label)
    assert(first.label:find('name?: string', 1, true), first.label)
    lt.assertEquals(active(2).parameters[2].label, 'string')
end)

check([[
---@alias Mode 'start' | 'stop'
---@overload fun(opt: Mode): boolean
---@overload fun(opt: 'set', name: 'pause' | 'step', n?: integer): integer
---@overload fun(opt: 'size', n?: integer): integer
local function run(...) end
run('stop')
run('set', 'step', 1)
run('start', 160, 144, 11)
run('set')
run('set', 'other')
run('size', 'step')
]], { "'other'", "'step'", '11', '144', '160', "run('set')" })

check([[
---@overload fun(opt: 'stop'): boolean
---@overload fun(opt: string, n: integer): integer
local function run(...) end
run('stop', 123)
]], {})

check([[
local obj = {}
---@overload fun(opt: 'stop'): boolean
---@overload fun(opt: 'set', value: integer): integer
function obj:run(...) end
obj:run('stop', 123)
obj:run('set')
]], { '123', "obj:run('set')" })

check([[
---@overload fun(opt: 'stop')
---@overload fun(opt: 'set', name: string, value: integer)
local function run(...) end
local function forward(...)
    run('stop', ...)
    run('set', ...)
    run('stop', 42, ...)
    run('stop', (...))
    run('set', (...))
end
]], { '(...)', '42', "run('set', (...))" })

check([[
---@overload fun(opt: 'test', flag: false)
---@overload fun(opt: 'other', flag: true)
local function run(...) end
run('test', false)
run('test', true)
run('test')
]], { "run('test')", 'true' })

check([[
---@overload fun(opt: 'stop')
---@overload fun(opt: 'set', value: integer)
local function run(...) end
---@type 'stop' | 'set'
local mode
run(mode)
run(mode, 42)
]], {})

TEST_FRAME([[
---@overload fun(opt: 'stop')
---@overload fun(opt: 'set', key: string)
---@overload fun(opt: string, value: integer)
local function run(...) end
run('set'<??>)
run('stop', <??>123)
]], function (marks, uri, scope)
    local ast = assert(scope:awaitSnapshot(uri))
    local text = scope:getDocument(uri).text
    for index, name in ipairs { 'key', 'value' } do
        local help = assert(ls.feature.calls.help(scope, uri, ast, text, marks['?'][index][1]))
        local active = help.signatures[help.activeSignature+1]
        lt.assertEquals(active.parameters[2]?.label, name)
    end
end)
