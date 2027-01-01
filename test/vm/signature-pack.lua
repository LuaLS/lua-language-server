local parse = require 'parser'.parse
local vm = test.newIndexVM()

---@async
local function expect(code, expected)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('main', ast)
    local node
    for id, kind in ipairs(ast.kind) do
        if kind == 'read' then node = id end
    end
    local value, complete = vm:evaluate('main', node)
    lt.assertEquals(complete, true, code)
    lt.assertEquals(ls.vm.viewValue(value), expected, code)
end

expect([[
---@type table<string, fun(data: any): boolean, string>
local handlers
local _, message = handlers['register'](1)
return message
]], 'string')

expect([[
---@return fun(): string, integer
local function iterator() end
local _, score = iterator()()
return score
]], 'integer')

local trailingDots = [[
---@return integer, string ... # remaining values
local function unpackData() end
local first, _, third = unpackData()
]]
expect(trailingDots .. 'return first', 'integer')
expect(trailingDots .. 'return third', 'string')

expect([[
---@return [1, 2] ...
local function repeated() end
local _, second = repeated()
return second
]], '[1, 2]')

local arity = [[
---@overload fun(): boolean
---@overload fun(x: any): number
---@param x any
---@param y any
---@return string
local function f(x, y) end
local function empty() return end
local function one() return nil end
]]
expect(arity .. 'local v = f(empty()); return v', 'boolean')
expect(arity .. 'local v = f(1, empty()); return v', 'number')
expect(arity .. 'local v = f((empty())); return v', 'number')
expect(arity .. 'local v = f(one()); return v', 'number')
expect(arity .. 'local v = f(empty(), 1); return v', 'string')

expect([[
---@generic T
---@param value T
---@return { data: T } result
local function wrap(value) end
local data = wrap(42).data
return data
]], '42')

local pair = [[
---@alias Pair [integer, nil, string]
---@type fun(...Pair): (...Pair, boolean)
local f
local a,b,c,d = f(1,nil,'a')
]]
expect(pair .. 'return a', 'integer')
expect(pair .. 'return b', 'nil')
expect(pair .. 'return c', 'string')
expect(pair .. 'return d', 'boolean')

local result = [[
---@alias Result [true, integer] | [false, string]
---@type fun(): (...Result)
local read
local ok, value = read()
]]
expect(result .. 'if ok then return value end', 'integer')
expect(result .. 'if ok then return end return value', 'string')

local shorthand = [[
---@type fun(): ...[true, integer] | ...[false, string]
local read
local ok, value = read()
]]
expect(shorthand .. 'if ok then return value end', 'integer')
expect(shorthand .. 'if ok then return end return value', 'string')

expect([[
---@alias Failure [false, string]
---@return ...[true, integer] | Failure
local function parse() end
local ok, value = parse()
if not ok then return value end
]], 'string')

expect([[
---@alias Failure [false, string]
---@return ...([true, integer] | [Failure])
local function parse() end
local result, value = parse()
if result ~= true then return value end
]], 'nil')

expect([[
---@return ...[true, integer] | string[]
local function parse() end
local result = parse()
if result ~= true then return result end
]], 'string[]')

expect([[
---@return ...: [number, number] | nil
local function repeated() end
local _, _, third = repeated()
return third
]], '[number, number] | nil')

expect([[
---@generic T
---@param input T
---@return ...[true, T] | ...[false, string]
local function get(input) end
local ok, value = get(12)
if ok then return value end
]], '12')

expect([[
---@return integer, ...[false, string] | ...[true, integer], boolean
local function read() end
local _, _, _, last = read()
return last
]], 'boolean')

local readers = [[
---@alias Reader (fun(): (true, string)) | (fun(): (false, integer))
---@type Reader
local read
local ok, value = read()
]]
expect(readers .. 'return value', 'string | integer')
expect(readers .. 'if ok then return value end', 'string')
expect(readers .. 'if ok then return end return value', 'integer')

local status = [[
---@alias Status ['ok', integer] | ['error', string]
---@type fun(): (...Status)
local read
local status, value = read()
]]
expect(status .. "if status == 'ok' then return value end", 'integer')
expect(status .. "if 'ok' ~= status then return value end", 'string')
expect(status .. "if status ~= 'ok' then return end return value", 'integer')
local falsy = [[
---@alias Result [false, integer] | [nil, string]
---@type fun(): (...Result)
local read
local flag, value = read()
]]
expect(falsy .. 'if flag == false then return value end', 'integer')
expect(falsy .. 'if flag == nil then return value end', 'string')
expect(falsy .. 'if not flag then return value end', 'integer | string')
expect([[
local function f(x)
    if x then return 'ok', 42 end
    return 'error', 'missing'
end
local status, value = f()
if status == 'ok' then return value end
]], '42')
expect([[
---@alias Event ['login', integer] | ['chat', string]
---@type fun(...Event)
local function send(event, data)
    if event == 'login' then return data end
end
]], 'integer')

local invoke = [[
---@type fun<...P, ...R>(f: fun(...P): (...R), ...P): (...R)
local invoke
]]
expect(invoke .. [[
---@type fun<T>(v: T): T
local id
local x = invoke(id, 42)
return x
]], '42')
expect(invoke .. [[
---@overload fun(key: 'id'): integer
---@overload fun(key: 'name'): string
local function find(key) end
local x = invoke(find, 'id')
return x
]], 'integer')
expect(invoke .. [[
local function handle(data) return data.id end
local x = invoke(handle, {id = 1})
return x
]], '1')
local protect = [[
---@overload fun<...P, ...R>(f: fun(...P): (...R), ...P): (true, ...R)
---@overload fun<...P>(f: fun(...P), ...P): (false, any)
local function protect(...) end
---@type fun(id: integer): (integer, string)
local f
local ok, value, name = protect(f, 1)
]]
expect(protect .. 'if ok then return value end', 'integer')
expect(protect .. 'if not ok then return value end', 'any')
expect(protect .. 'if ok then return name end', 'string')
expect(protect .. 'if not ok then return name end', 'nil')

local handleError = [[
---@overload fun<...P, ...R>(f: fun(...P): (...R), h: function, ...P): (true, ...R)
---@overload fun<...P, H>(f: fun(...P), h: fun(err: any): H, ...P): (false, H)
local function protect(...) end
---@type fun(id: integer): (integer, string)
local f
---@type fun(err: any): (boolean, integer)
local h
local ok, value, name = protect(f, h, 1)
]]
expect(handleError .. 'if not ok then return value end', 'boolean')
expect(handleError .. 'if not ok then return name end', 'nil')
expect(handleError .. 'if ok then return value end', 'integer')

expect(status .. [[
local function again()
    return status, value
end
local code, data = again()
if code == 'error' then return data end
]], 'string')
expect([[
---@alias Event ['login', integer] | ['chat', string]
---@type fun(...Event)
local function pass(event, data)
    return event, data
end
local event, data = pass('login', 1)
if event == 'chat' then return data end
]], 'string')
local pack = [[
---@param ...T any
---@return T & { n: integer }
local function pack(...) end
---@generic T: any[]
---@param list T
---@param i? integer
---@param j? integer
---@return ...T
local function unpack(list, i, j) end
]]
expect(pack .. result .. [[
local saved = pack(read())
local flag, data = unpack(saved, 1, saved.n)
if flag then return data end
]], 'integer')
expect(pack .. result .. [[
local saved = pack(ok, value)
local flag, data = unpack(saved, 1, saved.n)
if not flag then return data end
]], 'string')
expect([[
---@alias Names string[]
---@type fun(id: integer, ...Names): (boolean, ...Names)
local f
local _, _, name = f(1)
return name
]], 'string')

expect([[
---@class Cache
local Cache = {}
function Cache:init()
    self.sources = setmetatable({}, {}) ---@type table<string, integer>
end
function Cache:reset()
    self.sources = setmetatable({}, {})
end
---@type Cache
local cache
local source = cache.sources
return source
]], '{ [string]: integer }')

expect(pack .. result .. [[
local saved = pack(read())
saved[2] = true
local flag, data = unpack(saved, 1, saved.n)
if flag then return data end
]], 'true')

expect(status .. "status = 'ok' if status == 'ok' then return value end", 'integer | string')
expect(status .. "local code = read() if code == 'ok' then return value end", 'integer | string')
expect(status .. "local function change() status = 'ok' end if status == 'ok' then return value end", 'integer | string')
expect([[
---@alias Response [string, 0] | [nil, 1]
---@type fun(): (...Response)
local receive
local data, code = receive()
if code ~= 0 then return end
return data
]], 'string')
expect([[
---@alias Response ['ok', integer] | [string, string?]
---@type fun(): (...Response)
local receive
local code, data = receive()
if data == nil then return end
if code == 'ok' then return data end
]], 'integer | string')
expect([[
---@alias Event [integer, true] | [string, false]
---@type fun(...Event)
local function receive(data, ok)
    if not ok then return end
    return data
end
]], 'integer')
expect([[
---@type fun(event: 'login'|'chat', data: integer|string)
local function receive(event, data)
    if event == 'login' then return data end
end
]], 'integer | string')
local protectedAssert = [[
---@overload fun<...P, ...R>(f: fun(...P): (...R), ...P): (true, ...R)
---@overload fun<...P>(f: fun(...P), ...P): (false, any)
local function protect(...) end
---@overload fun<T: truly, ...R>(v: T, ...R): (T, ...R)
---@overload fun(v: falsy, msg?: any, ...): never
---@narrow v
local function check(v, ...) end
---@type string?
local arg
local ok, result = protect(check, arg)
]]
expect(protectedAssert .. 'if ok then return arg end', 'string | nil')
expect(protectedAssert .. 'if ok then return result end', 'string')

local indexed = [[
---@class Sources
local Sources = {}
function Sources:init()
    self.items = {} ---@type table<table, integer>
end
---@type Sources
local sources
]]
for _, case in ipairs { { 'any', 'integer' }, { 'table', 'integer' }, { 'string', 'nil' } } do
    expect(indexed .. ('---@type {}\nlocal key\nlocal item = sources.items[key]\nreturn item' % {case[1]}), case[2])
end

expect(indexed .. [[
---@class Key
---@type Key
local key
local item = sources.items[key]
return item
]], 'integer')
expect(indexed .. [[
---@alias Value table|string|integer|boolean
---@type Value?
local key
local item = sources.items[key]
return item
]], 'integer | nil')

do
    vm:publish('main', parse(indexed .. [[
local key = unknown()
local item = sources.items[key]
return item
]]))
    local _, complete = vm:getMainReturn('main')
    lt.assertEquals(complete, false)
    for id, kind in ipairs(vm.files.main.kind) do
        if kind == 'name' and vm.files.main.data[id] == 'item' then
            lt.assertEquals(ls.vm.viewValue(vm:getIndexReadPreview('main', id)), 'integer | nil')
        end
    end
    local _, stillIncomplete = vm:getMainReturn('main')
    lt.assertEquals(stillIncomplete, false)
end

do
    local clock = require 'luals.native'
    for _, count in ipairs { 1, 3, 7, 12 } do
        local code = [[
---@alias Pair ['a', integer] | ['b', string]
---@type fun(]] .. ('...Pair'):rep(count, ', ') .. [[)
local send
return send
]]
        local ast = parse(code)
        lt.assertEquals(#ast.errors, 0)
        vm:publish('stress', ast)
        local before = collectgarbage('count')
        local start = clock.wall()
        local value, ready = vm:getMainReturn('stress')
        local elapsed = clock.wall() - start
        local delta = collectgarbage('count') - before
        lt.assertEquals(ready, true)
        lt.assertEquals(#value.parameters, count * 2)
        lt.assertEquals(#value.parameterAlternatives, math.min(2 ^ count, 128))
        print(test.message('Tuple union: {} groups, {} candidates, {} μs to evaluate, Lua heap change {%.1f} KiB') % {
            count, #value.parameterAlternatives, elapsed, delta,
        })
    end
end

expect(status .. [[
---@cast status string
if status == 'ok' then return value end
]], 'integer | string')
expect(handleError:gsub('boolean, integer', '{ message: string }, integer') .. [[
if not ok then
    local message = value.message
    return message
end
]], 'string')
expect(result .. [[
local function swapped()
    return value, ok
end
local data, flag = swapped()
if flag then return data end
]], 'integer')

for _, invalid in ipairs { 'fun(...Names, id: integer)', 'fun(): (...Names, integer)' } do
    vm:publish('main', parse('---@alias Names string[]\n---@type ' .. invalid .. '\nlocal f\nreturn f'))
    local _, complete = vm:getMainReturn('main')
    lt.assertEquals(complete, false, invalid)
end

do
    local code = invoke .. [[
---@overload fun(key: 'id'): integer
---@overload fun(key: 'name'): string
local function get(key) end
local first = invoke(get, 'id')
local second = invoke(get, 'name')
return first, second
]]
    local ast = parse(code)
    local reads = {}
    for id, kind in ipairs(ast.kind) do
        if kind == 'read' then reads[ast.data[id]] = id end
    end
    local expected = { first = 'integer', second = 'string' }
    for _, order in ipairs { { 'first', 'second' }, { 'second', 'first' } } do
        local fresh = ls.vm.create()
        fresh:publish('order', ast)
        for _, key in ipairs(order) do
            local result, ready = fresh:evaluate('order', reads[key])
            lt.assertEquals(ready, true)
            lt.assertEquals(ls.vm.viewValue(result), expected[key])
        end
    end
end

do
    ---@async
    local function parameter(declaration, expected)
        local ast = parse('---@type ' .. declaration .. '\nlocal fn\nreturn fn')
        lt.assertEquals(#ast.errors, 0)
        vm:publish('main', ast)
        local fn, complete = vm:getMainReturn('main')
        assert(complete and ls.vm.isSignature(fn))
        lt.assertEquals(#fn.parameters, 1, declaration)
        local entry = assert(ls.vm.signatureParameterAt(fn, 3))
        lt.assertEquals(ls.vm.viewValue(entry.value), expected, declaration)
    end
    parameter('fun(...: integer[])', 'integer[]')
    parameter('fun(...: integer[][])', 'integer[][]')
    parameter('fun(...: [integer, string])', '[integer, string]')
    parameter('fun(...integer[][])', 'integer[]')
    parameter('fun(...([integer, string][]))', '[integer, string]')
end

expect([[
---@alias Action<T> fun(...Action<T>): T
---@type fun<T>(...Action<T>): integer
local invoke
local result = invoke()
return result
]], 'integer')

expect([[
---@alias Action fun(...Action): boolean
---@type fun(...Action): integer
local invoke
local result = invoke()
return result
]], 'integer')

expect([[
---@alias Action fun(): ...Action
---@type fun(): ...Action
local invoke
local result = invoke()
return result
]], 'Action')

do
    vm:publish('main', parse([[
---@alias Cycle<T> Cycle<T>
---@type fun<T>(...Cycle<T>): integer
local invoke
return invoke
]]))
    local _, complete = vm:getMainReturn('main')
    lt.assertEquals(complete, false)
end
