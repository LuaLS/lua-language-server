---@async
local function check(text, expected, runtime)
    TEST_FRAME(text, function (marks, uri, scope)
        local dir
        if runtime then
            scope.config:set(scope.uri, 'Lua.runtime.version', runtime)
            scope:buildRoots({})
            for _, root in ipairs(scope.roots) do
                if root.kind == 'builtin' then dir = root.uri break end
            end
            assert(dir)
        end
        local basic <close> = dir and test.openBuiltin(scope, dir / 'basic.lua')
        local coroutineLib <close> = dir and test.openBuiltin(scope, dir / 'coroutine.lua')
        local source = assert(scope:getDocument(uri)).text
        if dir then
            local ast = assert(scope:awaitSnapshot(uri))
            for _, range in ipairs(marks['?'] or {}) do
                local help = assert(ls.feature.calls.help(scope, uri, ast, source, range[1]))
                local selected = help.signatures[help.activeSignature+1]
                lt.assertEquals(selected.parameters[help.activeParameter+1].label, 'name', runtime)
            end
        end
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
    local text = assert(scope:getDocument(uri)).text
    ---@async
    local function active(index)
        local help = assert(ls.feature.calls.help(scope, uri, ast, text, marks['?'][index][1]))
        return help.signatures[help.activeSignature+1]
    end
    local first = active(1)
    lt.assertEquals(first.parameters[2].label, 'id')
    assert(first.label:find('id: integer', 1, true), first.label)
    assert(first.label:find('name?: string', 1, true), first.label)
    lt.assertEquals(active(2).parameters[2].label, 'string')
end)

check([[
---@param color integer
---@return integer, integer, integer
---@overload fun(red: integer, green: integer, blue: integer): integer
local function rgb(color) end
rgb(1)
rgb(1, 2, 3)
rgb(1, 2)
rgb(1, 'wrong', 3)
rgb(1, 2, false)
rgb(1, 2, 3, 4)
]], { "'wrong'", '4', 'false', 'rgb(1, 2)' })

check([[
---@overload fun(readable: boolean): table
---@return table
local function formats() end
formats()
formats(false)
formats(42)
]], { '42' })

check([[
---@param id integer
---@param name string
---@overload fun(id: integer, x: number, y: number)
local function seat(id, name) end
seat(1, 'ok')
seat(1, 2, 3)
seat(1, 2)
seat(1, 'wrong', 3)
]], { "'wrong'", '2' })

check([[
---@class Canvas
local canvas = {}
---@overload fun(self: Canvas, w: integer, h: integer)
---@return integer, integer
function canvas:size() end
canvas:size()
canvas:size(1, 2)
canvas:size(1)
canvas:size(1, false)
canvas.size(canvas, 2)
canvas.size(canvas, 'bad', 2)
]], { "'bad'", 'canvas.size(canvas, 2)', 'canvas:size(1)', 'false' })

check([[
---@overload fun(x: integer, y?: integer)
---@overload fun(x: integer, y: integer, z: integer, ...: string)
local function put(...) end
put(1)
put(1, 2)
put(1, 2, 3, 'ok')
put(1, 2, 3, false)
]], { 'false' })

check([[
---@param x integer
---@overload fun(x: integer, y: integer, z: integer)
local function consume(x) end
---@return integer, integer
local function pair() return 1, 2 end
local function none() end
consume(1, none())
consume(1, 2, 3, none())
consume(1, 2, none())
consume(1, (none()))
consume(pair())
consume(1, pair())
consume((pair()))
local function forward(...)
    consume(1, 2, ...)
    consume(1, (...))
end
]], { 'consume(1, (...))', 'consume(1, (none()))', 'consume(1, 2, none())', 'consume(pair())' })

check([[
---@param flag boolean
---@overload fun(x: integer, y: integer)
local function pick(flag) end
---@type boolean
local flag
---@type 1 | 2
local id
pick(flag)
pick(id, 1)
pick(flag, 1)
pick(id)
]], { 'flag', 'id' })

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
---@alias Action 'stop' | 'set'
---@type Action
local action
run(action)
run(action, 42)
run(action, false)
]], { 'false' })

TEST_FRAME([[
---@overload fun(opt: 'stop')
---@overload fun(opt: 'set', key: string)
---@overload fun(opt: string, value: integer)
local function run(...) end
run('set'<??>)
run('stop', <??>123)
]], function (marks, uri, scope)
    local ast = assert(scope:awaitSnapshot(uri))
    local text = assert(scope:getDocument(uri)).text
    for index, name in ipairs { 'key', 'value' } do
        local help = assert(ls.feature.calls.help(scope, uri, ast, text, marks['?'][index][1]))
        local active = help.signatures[help.activeSignature+1]
        lt.assertEquals(active.parameters[2]?.label, name)
    end
end)

check([[
---@generic T
---@param first fun(a: T, b: T): T
---@param second fun(a: T, b: T): T
---@param rows T[][]
---@return T
local function combine(first, second, rows) end
---@type integer[][]
local rows
combine(function(a, b) return a end, function(a, b) return b end, rows)
combine(function(a, b) return a end, function(a, b) return 'bad' end, rows)
]], { "function(a, b) return 'bad' end" })

check([[
---@overload fun<T, U>(fn: fun(a: U, b: T): U, values: T[], init: U): U
---@generic T
---@param fn fun(a: T, b: T): T
---@param values T[]
---@return T
local function fold(fn, values) end
---@type integer[]
local numbers
fold(function(a, b) return a end, numbers)
fold(function(a, b) return 'bad' end, numbers)
fold(function(a, b) return 'text' end, numbers, 'text')
]], { "function(a, b) return 'bad' end" })

check([[
---@overload fun<T, U>(fn: fun(a: U, b: T): U, values: T[], init: U): U
---@generic T
---@param fn fun(a: T, b: T): T
---@param values T[]
---@return T
local function fold(fn, values) end
---@type integer[]
local numbers
fold(function(a, b) return a + b end, numbers, 0)
fold(function(a, b) return a + b end, { 1, 2 })
fold(function(a, b) return 'bad' end, numbers, 0)
]], { "function(a, b) return 'bad' end" })

check([[
---@generic T: 0
---@param fn fun(value: T): T
---@param init T
local function step(fn, init) end
step(function(a) return 1 end, 0)
]], { 'function(a) return 1 end' })

check([[
---@class Palette
---@overload fun(red: number): Palette
Palette = {}
Palette.red = Palette(1)
function Palette:draw() end
Palette(0.7)
Palette(false)
]], { 'false' })

TEST_FRAME([[
---@class Builder
---@overload fun(name: string): Builder
---@overload fun(name: string, id: integer): Builder
local create = {}
local alias = create
create = {}
alias('key', 1<??>)
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, marks['?'][1][1]))
    lt.assertEquals(#help.signatures, 2)
    lt.assertEquals(help.activeSignature, 1)
    lt.assertEquals(help.activeParameter, 1)
end)

TEST_FRAME([[
---@class Callable
---@operator call(string): integer
local Callable = {}
---@type Callable
local fn
fn(<??>'text')
]], function (marks, uri, scope)
    local ast = assert(scope:awaitSnapshot(uri))
    local text = assert(scope:getDocument(uri)).text
    local help = assert(ls.feature.calls.helpWithLabels(scope, uri, ast, text, marks['?'][1][1],
        function (_, parts) return parts end))
    local active = help.signatures[help.activeSignature+1]
    lt.assertEquals(active.parameters[1].label, 'string')
    assert(active.label:find('function (string)', 1, true), active.label)
end)

TEST_FRAME([[
---@alias All "*"
---@alias Mode All
---@overload fun(mode: "*", options?: integer): integer
---@overload fun(mode: string): string
local function query(...) end
---@type Mode
local mode
query(mode<??>)
]], function (marks, uri, scope)
    local ast = assert(scope:awaitSnapshot(uri))
    local text = assert(scope:getDocument(uri)).text
    local help = assert(ls.feature.calls.help(scope, uri, ast, text, marks['?'][1][1]))
    local active = help.signatures[help.activeSignature+1]
    lt.assertEquals(active.parameters[2]?.label, 'options')
end)

check([[
---@overload fun<T, U>(fn: fun(a: U, b: T): U, values: T[], init: U): U
---@generic T
---@param fn fun(a: T, b: T): T
---@param values T[]
---@return T
local function fold(fn, values) end
---@type integer[]
local numbers
---@type fun(a: 0, b: integer): 0
local fixed
---@type fun(a: 1, b: integer): 1
local other
fold(fixed, numbers, 0)
fold(other, numbers, 0)
]], { 'other' })

check([[
---@alias Source string
---@type fun<...P, ...R>(cb: Source | (fun(...P): (...R)), ...P): (...R)
local run
---@param id integer
---@param name string
local function process(id, name) end
run(process, 1, 'ok')
run(process, 'other', 2)
run('source', 1, 'ok')
run(false, 1, 'ok')
]], { "'other'", '2', 'false' })

check([[
local box = {}
---@generic ...P, ...R
---@param cb (fun(...P): (...R))?
---@param ...P
---@return ...R
function box:run(cb, ...) end
---@type fun(id: integer, name?: string): boolean
local load
box:run(nil)
box:run(load, 1)
box.run(box, load, 1, 'valid')
box:run(load, 'bad')
box.run(box, load, 2, false)
]], { "'bad'", 'false' })

check([[
---@type fun<...P: number>(cb: fun(...P), ...P)
local send
---@type fun<...P: number>(cb: (fun(...P)) | string, ...P)
local schedule
---@type fun(s: string)
local textOnly
---@type fun(x: integer, ...: number)
local numbers
send(textOnly, 'outside')
send(numbers, 1, 2)
send(numbers, false, 2)
send(function(value) print(value) end, 'wrong')
schedule(textOnly, 'off')
schedule('job', 1)
schedule('job', 'extra')
]], { "'extra'", "'off'", "'outside'", "'wrong'", 'false' })

check([[
---@type fun<...P>(cb: fun(...P): boolean, ...P)
local check
---@type fun<...P, R: number>(cb: fun(...P): R, ...P): R
local value
---@type fun<...P, ...R: number>(cb: fun(...P): (...R), ...P): (...R)
local values
---@type fun(i: integer): string
local text
---@type fun(i: integer): boolean
local pred
---@type fun(i: integer): integer, string
local mixed
---@type fun(i: integer): integer, number
local pair
check(pred, 1)
check(text, 1)
value(pair, 2)
value(text, 2)
values(pair, 3)
values(mixed, 3)
]], { 'mixed', 'text', 'text' })

check([[
---@type fun<...P, ...R: number[]>(cb: fun(...P): (...R), ...P): (...R)
local arrays
---@type fun(i: integer): integer[], number[]
local pair
---@type fun(i: integer): number[], string
local mixed
---@type fun(i: integer): integer
local single
---@overload fun(i: 1): number[]
---@overload fun(i: 2): string
local function selectByKey(i) end
arrays(pair, 1)
arrays(mixed, 1)
arrays(single, 1)
arrays(selectByKey, 1)
arrays(selectByKey, 2)
]], { 'mixed', 'selectByKey', 'single' })

check([[
---@type fun<...P>(...P): fun(...P)
local bind
---@type fun<...P>(cb: fun(...P): P[1], ...P): P[1]
local same
---@type fun<...P, T>(value: T | (fun(...P): T), ...P): T
local make
---@type integer
local count
---@type string
local text
---@type fun(id: integer, name: string): string
local convert
local bound = bind(count, text)
bound(count, text)
bound(text, count)
same(convert, count, text)
same(function(x, y) return x end, count, text)
make(convert, count, text)
make(convert, text, count)
make(text)
]], { 'convert', 'count', 'text' })

check([[
---@type fun<...P, ...R>(cb: fun(...P): (...R)): fun(...P): (...R)
local wrap
---@type fun(id: integer, name?: string): boolean
local read
---@param id integer
---@param ... string
local function log(id, ...) end
local call = wrap(read)
call(1)
call(2, 'valid')
call('id')
call(3, false)
local emit = wrap(log)
emit(4)
emit(5, 'a', 'b')
emit(6, 'a', 7)
local empty = wrap(function() end)
empty()
empty(8)
]], { "'id'", '7', '8', 'false' })

for _, version in ipairs { 'Lua 5.1', 'Lua 5.2', 'Lua 5.3', 'Lua 5.4', 'Lua 5.5', 'LuaJIT' } do
    local code = [[
---@type fun(id: integer, name?: string): boolean
local read
pcall(read, 1)
pcall(read, 2, <??>'ok')
pcall(read, 'bad')
pcall(read, 3, 4)
local call = coroutine.wrap(read)
call(5)
call(6, <??>'ok')
call('wrong')
call(7, false)
]]
    check([[
---@type fun<T: number>(name: T): T
local numeric
---@overload fun(name: 1): string
---@overload fun(name: 2): integer
local function lookup(name) end
local numberCall = coroutine.wrap(numeric)
local lookupCall = coroutine.wrap(lookup)
numberCall(<??>1)
numberCall('bad')
lookupCall(<??>2)
lookupCall(3)
]], { "'bad'", '3' }, version)
    if version == 'Lua 5.1' then
        check(code, { "'bad'", "'wrong'", '4', 'false' }, version)
    else
        check(code .. [[
local function handler(err) return err end
xpcall(read, handler, 8)
xpcall(read, handler, 9, <??>'ok')
xpcall(read, handler, 'bad id')
xpcall(read, handler, 10, 11)
]], { "'bad id'", "'bad'", "'wrong'", '11', '4', 'false' }, version)
    end
end

check([[
---@overload fun<...P>(tag: 'run', cb: fun(...P), ...P)
---@param tag string
---@param cb function
---@param ... any
local function dispatch(tag, cb, ...) end
---@type fun(id: integer)
local load
dispatch('other', load, 'allowed')
dispatch('run', load, 'error')
]], { "'error'" })

check([[
---@overload fun<...P>(cb: fun(...P), ...P)
---@param cb function
---@param ... number
local function typedInput(cb, ...) end
---@overload fun<...P>(cb: fun(...P), ...P)
---@param cb fun(...: any): string
---@param ... any
local function typedOutput(cb, ...) end
---@type fun(id: integer, name: string): string
local load
typedInput(load, 1, 2)
typedOutput(load, 1, 2)
typedInput(load, 1, 'name')
typedOutput(load, 1, 'name')
]], {})

check([[
---@type fun<...P, ...R>(fn: fun(prefix: boolean, ...P): (...R)): fun(...P): (...R)
local bind
---@type fun(active: boolean, id: integer, ...: string): boolean
local task
local run = bind(task)
run(1)
run(2, 'name')
run('wrong')
run(3, 'text', false)
]], { "'wrong'", 'false' })

check([[
local function same(x) return x end
---@type string
local text
---@type integer
local count
---@type fun<T>(fn: fun(x: T): string, value: T)
local toString
---@type fun(fn: fun(x: integer): string)
local accept
---@type fun<T>(fn: fun(x: T): string)
local missing
toString(same, text)
toString(same, count)
accept(same)
missing(same)
]], { 'same', 'same' })

check([[
---@type fun<T>(value: T): T
local identity
---@type fun<T: number>(value: T): T
local numeric
---@alias Identity fun<T>(value: T): T
---@type Identity
local alias
---@type integer
local count
---@type string
local text
---@type fun<T, U>(fn: fun(value: T): U, value: T): U
local apply
---@type fun<T, U>(fn: (fun(value: T): U) | nil, value?: T): U
local optional
---@type fun<T>(fn: fun(value: T): string, value: T)
local toString
---@type fun(cb: fun(x: integer): string)
local accept
apply(numeric, count)
apply(numeric, text)
optional(nil, count)
optional(numeric)
optional(numeric, count)
optional(numeric, text)
toString(alias, text)
toString(alias, count)
toString(identity, text)
accept(identity)
]], { 'alias', 'identity', 'numeric', 'numeric' })

check([[
---@type fun<T>(value: T): T[]
local array
---@type fun<T: number>(value: T): T
local numeric
---@type fun<T, U, R>(f: fun(x: T): U, g: fun(y: U): R, value: T): R
local compose
---@overload fun(value: integer): boolean
---@overload fun(value: string): number
local function convert(value) end
---@type integer
local count
compose(numeric, convert, count)
compose(array, numeric, count)
]], { 'numeric' })

check([[
---@type fun<T>(value: T): T
local identity
---@type fun<T: number>(value: T): T
local numberOnly
---@type fun<R>(cb: fun(value?: integer): R): R
local maybe
---@type fun<T, U>(fn: fun(x: T): U, value: T): U
local apply
---@overload fun<T: number>(x: T): T
---@overload fun<T: string>(x: T): T[]
local function transform(x) end
maybe(identity)
maybe(numberOnly)
apply(transform, 1)
apply(transform, 'text')
apply(transform, false)
]], { 'numberOnly', 'transform' })

check([[
---@type fun<...P, ...R>(f: fun(...P): (...R)): fun(...P): (...R)
local wrap
---@type fun<T: number>(value: T): T
local numeric
---@overload fun(value: 1): string
---@overload fun(value: 2): integer
local function lookup(value) end
local run = wrap(numeric)
local choose = wrap(lookup)
run(1)
run('bad')
choose(1)
choose(2)
choose(3)
]], { "'bad'", '3' })

check([[
---@type fun<...P, ...R>(f: fun(...P): (...R)): fun(...P): (...R)
local wrap
---@class Worker
local worker = {}
---@generic T
---@param value T
---@return T
function worker:echo(value) return value end
---@overload fun(key: 1): string
---@overload fun(key: 2): integer
function worker:lookup(key) end
local run = wrap(worker.echo)
local choose = wrap(worker.lookup)
run(worker, 'text')
run(false, 'text')
choose(worker, 1)
choose(true, 2)
]], { 'false', 'true' })

check([[
---@class Token<T>
---@class Collection<T>
---@class List<T>: Collection<T>
local List = {}
---@param value T
function List:add(value) end
---@return T
function List:get() end
---@class Other<T>
---@type fun<T>(token: Token<T>): List<T>
local create
---@type fun<T>(list: Collection<T>): List<T>
local copy
---@type Token<string>
local token
---@type Other<string>
local other
---@param value string
local function expectText(value) end
---@param value number
local function expectNumber(value) end
local list = copy(create(token))
list:add('ok')
list:add(false)
expectText(list:get())
expectNumber(list:get())
copy(other)
]], { 'false', 'list:get()', 'other' })

check([[
---@class PartialList<T>: MissingCollection<T>
local List = {}
---@return T
function List:get() end
---@param value T
function List:add(value) end
---@type PartialList<string>
local list
---@param value integer
local function expectInteger(value) end
list:add('ok')
list:add(false)
expectInteger(list:get())
list:unresolved()
]], { 'false', 'list:get()' })

check([[
---@class Other
local other = {}
---@class Host
local host = {}
---@param self Other
---@param name string
function host:run(name) end
---@param self any
---@param id integer
function host:loose(id) end
---@generic T
---@param self Other
---@param item T
---@return T
function host:identity(item) end
---@generic M: Other
---@param self M
---@return M
function host:bounded() end
---@param self Other
---@param value string
---@overload fun(value: integer)
---@overload fun(self: boolean, value: boolean)
function host:choose(value) end
---@type fun<...P, ...R>(fn: fun(...P): (...R)): fun(...P): (...R)
local wrap
local saved = host.run
local wrapped = wrap(host.run)
local loose = wrap(host.loose)
local identity = wrap(host.identity)
host.run(other, 'ok')
saved(other, 'ok')
wrapped(other, 'ok')
host.run(false, 'x')
saved(1, 'x')
wrapped(2, 'x')
saved(other, 3)
host:run(4)
host.loose(false, 1)
loose(false, 2)
host.identity(other, 1)
host.identity(5, 'x')
identity(other, 1)
identity(6, 'x')
host.bounded(other)
host.bounded(7)
host.choose(other, 1)
host.choose(false, true)
host.choose(8, 1)
]], { '1', '2', '3', '4', '5', '6', '7', '8', 'false' })

check([[
---@class Device
local device = {}
---@alias Numeric fun<T: number>(key: T): T[]
---@generic T: Device
---@param self T
---@param key boolean
---@overload Numeric
---@overload fun<T: number>(key: T): T
---@overload fun(key: string): T
function device:lookup(key) end
device.lookup(device, 2)
device.lookup(false, 3)
device.lookup(device, 'ok')
device.lookup(4, 'ok')
]], { '4', 'false' })

check([[
---@class Indexed<T>
---@field [string] any
local Indexed = {}
---@param value T
---@return T
function Indexed:read(value) end
---@param code string
function Indexed.run(code) end
---@type Indexed<integer>
local entries
---@param text string
local function receive(text) end
entries:read(1)
entries:read(false)
entries['read'](entries, true)
entries.run(2)
receive(entries:read(3))
receive(entries.missing)
]], { '2', 'entries:read(3)', 'false', 'true' })

check([[
---@class Grid<T>
local grid = {}
---@generic T
---@overload fun(self: Grid<T>, item: T)
---@overload fun(self: Grid<T>, item: T, x: integer, y: integer)
---@param self Grid<T>
---@param item T
---@param x integer
---@param y integer
function grid:remove(item, x, y) end
---@type fun<T>(self: Grid<T>, item: T): T
function grid:set(item) end
---@type fun<...P, ...R>(fn: fun(...P): (...R)): fun(...P): (...R)
local wrap
---@type Grid<string>
local names
---@type Grid<integer>
local numbers
local remove = names.remove
local wrapped = wrap(remove)
names:remove('a')
remove(numbers, 1, 2, 3)
wrapped(names, 'b')
names:remove(4)
names.remove(names, 5, 1, 2)
remove(numbers, false)
wrapped(numbers, true, 1, 2)
names:set(6)
]], { '4', '5', '6', 'false', 'true' })

check([[
---@class Compare<T>
---@class IntCompare: Compare<integer>
---@alias Test<T> Compare<T>
---@type fun<T>(item: T, cmp: Compare<T>): T
local find
---@type fun<T>(cmp: Test<T>, item: T): T
local reversed
---@type fun<T>(items: T[], cmp: Compare<T>?)
local many
---@type fun<T=string>(cmp: Compare<T>, item?: T)
local fallback
---@type Compare<integer>
local ints
---@type IntCompare
local inherited
---@type Compare<unknown>
local unknowns
---@type Compare<integer | unknown>
local partlyUnknown
---@type Compare<integer | string>
local either
---@type Compare<integer> | Compare<string>
local mixed
---@type string | boolean
local item
---@type any
local dynamic
---@type string[]
local words
find('a', ints)
reversed(inherited, 'a')
many(words, ints)
find(nil, ints)
find(false, ints)
find(1, ints)
find(1, inherited)
find(nil, unknowns)
find(nil, partlyUnknown)
find(item, either)
find('a', mixed)
find(dynamic, ints)
many(words, nil)
fallback(ints)
]], { 'inherited', 'ints', 'ints', 'ints', 'ints' })

check([[
---@class Pair<A, B>
---@type Pair<integer, string>
local pair
---@type fun<T, U>(item: T, data: Pair<T, U>)
local partial
---@type fun<T>(item: T, left: Pair<T, string>, right: Pair<T, string>)
local compare
---@type Pair<string, string>
local texts
---@overload fun(item: string, data: Pair<integer, string>)
---@generic T
---@param item T
---@param data Pair<T, string>
local function overloaded(item, data) end
---@type Pair<integer, string> | Pair<string, integer>
local alternatives
---@type fun<T>(item: T, data: Pair<T, T>)
local same
partial('a', pair)
partial(1, pair)
compare('a', pair, texts)
overloaded('a', pair)
same(1, alternatives)
]], { 'alternatives', 'pair', 'pair' })
