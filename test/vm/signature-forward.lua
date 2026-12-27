local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'
local vm = test.newIndexVM()
local uri = 'forward.lua'

---@async
local function check(code, expected, inputs)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    if expected then
        local values, complete = vm:evaluateReturns(uri, returnRead(ast))
        assert(complete and values, code)
        lt.assertEquals(values.n, #expected, code)
        for index, view in ipairs(expected) do
            lt.assertEquals(ls.vm.viewValue(values[index]), view, code)
        end
    end
    if not inputs then return end
    local count = 0
    for node, kind in ipairs(ast.kind) do
        local name = ast.data[node]
        if inputs[name] and (kind == 'param' or kind == 'read') then
            local value, ready
            if kind == 'param' then
                value, ready = vm:evaluateDeclaration(uri, node)
            else
                value, ready = vm:evaluate(uri, node)
            end
            lt.assertEquals(ready, true, code)
            lt.assertEquals(ls.vm.viewValue(value), inputs[name], code)
            count = count + 1
        end
    end
    lt.assertEquals(count, 4, code)
end

local source = [[
---@alias Source string
---@type integer
local count
---@type string
local text
---@return integer, string
local function pair() end
---@overload fun(): integer, string
---@overload fun(): integer, boolean
local function mixed() end
]]
local fn = '(fun(...P): (...R))'
local inputs = { x = 'integer', y = 'string' }
local callback = 'function(x, y) return y, x end'
local expected = { 'string', 'integer' }

for _, target in ipairs {
    fn, fn .. '?', fn .. ' | nil', fn .. ' | string', 'string | ' .. fn,
    'Source | ' .. fn, 'false | ' .. fn .. ' | Source',
} do
    local declared = source .. [[
---@generic ...P, ...R
---@param callback ]] .. target .. [[ # task
---@param ...P
---@return ...R
local function run(callback, ...) end
]]
    local asType = source .. '---@type fun<...P, ...R>(callback: ' .. target .. ', ...P): (...R)\nlocal run\n'
    for _, api in ipairs { declared, asType } do
        check(api .. 'return run(' .. callback .. ', count, text)', expected, inputs)
        check(api .. 'local convert = ' .. callback .. '\nreturn run(convert, pair())', expected, inputs)
    end
end

local method = source .. [[
local box = {}
---@generic ...P, ...R
---@param callback (fun(...P): (...R)) | string
---@param ...P
---@return ...R
function box:run(callback, ...) end
]]
for _, call in ipairs { 'box:run(', 'box.run(box, ' } do
    check(method .. 'return ' .. call .. callback .. ', count, text)', expected, inputs)
    check(method .. 'return ' .. call .. callback .. ', pair())', expected, inputs)
    check(method .. 'return ' .. call .. callback .. ', mixed())',
        { 'string | boolean', 'integer' }, { x = 'integer', y = 'string | boolean' })
end

for _, other in ipairs { 'function', 'any', '(fun(x: integer): (...R))' } do
    local header = '---@type fun<...P, ...R>(cb: ' .. fn .. ' | ' .. other .. ', ...P): (...R)\nlocal run\n'
    check(source .. header .. 'return run(' .. callback .. ', count, text)', { 'any' }, { x = 'any', y = 'any' })
end

local wrap = source .. [[
---@type fun<...P, ...R>(cb: fun(...P): (...R), ...P): (...R)
local run
---@return nil, false
local function nothing() end
]]
for _, args in ipairs { 'nil, false', 'nothing()' } do
    check(wrap .. 'return run(' .. callback .. ', ' .. args .. ')',
        { 'false', 'nil' }, { x = 'nil', y = 'false' })
end
check(wrap .. 'return run(' .. callback .. ', (pair()))',
    { 'nil', 'integer' }, { x = 'integer', y = 'any' })
check(source .. 'local read = ' .. callback .. '\nreturn read(pair())', expected, inputs)
check(source .. 'local read = ' .. callback .. '\nreturn read(false, nil)',
    { 'nil', 'false' }, { x = 'false', y = 'nil' })

local function apply(generics, response, result, argument)
    return source .. [[
---@type fun<]] .. generics .. [[>(callback: fun(...P): ]] .. response .. [[, ...P): ]] .. result .. '\n' .. [[
local call
---@param a integer
---@param b string
---@return string, integer
local function convert(a, b) return b, a end
return call(]] .. (argument or 'convert') .. ', count, text)'
end
check(apply('...P, R', 'R', 'R'), { 'string' })
check(apply('...P, R', 'R', 'R[]', callback), { 'string[]' }, inputs)
check(apply('...P, K, V', '(K, V)', '(V, K)'), { 'integer', 'string' })
check(apply('...P, ...R', '(...R)', '(P, R)'), { '[integer, string]', '[string, integer]' })
check(apply('...P, ...R', '(...R)', '(P[1], R[1])'), { 'integer', 'string' })
check(apply('...P, ...R', '(...R)', '(...P)'), { 'integer', 'string' })
check(apply('...P, ...R', '(...R)', '(...R)'), expected)
check(apply('...P, ...R', '(string, ...R)', '(...R)'), { 'integer' })
check(apply('...P, ...R', '(...R)', '(R[2], ...R)'), { 'integer', 'string', 'integer' })

local receive = [[
---@type fun(cb: fun(x: nil, y: false))
local receive
]]
for _, use in ipairs {
    'receive(' .. callback .. ')',
    'local convert = ' .. callback .. '\nreceive(convert)',
} do
    check(receive .. use, nil, { x = 'nil', y = 'false' })
end

local overloads = source .. [[
---@overload fun<...P>(key: 'direct', cb: fun(...P), ...P)
---@overload fun<...P>(key: 'skip', cb: fun(...P), n: integer, ...P)
---@overload fun(key: 'fixed', cb: fun(x: boolean, y: number), n: integer, s: string)
local function apply(key, cb, ...) end
]]
for key, types in pairs {
    direct = inputs,
    skip = { x = 'string', y = 'any' },
    fixed = { x = 'boolean', y = 'number' },
} do
    check(overloads .. 'apply("' .. key .. '", ' .. callback .. ', count, text)', nil, types)
end
check(overloads .. [[
---@type 'direct'|'skip'
local key
apply(key, function(x, y) return y, x end, count, text)
]], nil, { x = 'any', y = 'any' })

check(wrap .. [[
---@overload fun(id: integer, name: string)
---@overload fun(id: integer, name: boolean)
local function apply(...)
    run(function(x, y) return y, x end, ...)
end
]], nil, { x = 'integer', y = 'string | boolean' })

for _, target in ipairs {
    '(fun(...P): T) | T', 'T | (fun(...P): T)', 'T? | (fun(...P): T)',
    '(fun(...P): T) | T[]', 'table<string, T> | (fun(...P): T)',
} do
    local api = source .. '---@type fun<...P, T>(value: ' .. target .. ', ...P): T\nlocal make\n'
    check(api .. 'return make(' .. callback .. ', count, text)', { 'string' }, inputs)
end

local make = source .. [[
---@type fun<...P, T>(value: (fun(...P): T) | T, ...P): T
local make
---@type fun(id: integer, name: string): boolean
local predicate
]]
check(make .. 'return make(count)', { 'integer' })
check(make .. 'return make(predicate, count, text)', { 'boolean' })
check(make .. 'return make(predicate, text, count)(count, text)', { 'boolean' })
check(make .. 'return make(' .. callback .. ', false, nil)', { 'nil' }, { x = 'false', y = 'nil' })

check(source .. [[
---@type fun<...P>(...P): fun(...P): (P[1], P[2])
local bind
return bind(count, text)(count, text)
]], { 'integer', 'string' })
check(source .. [[
---@type fun<...P>(...P): fun<...P>(...P): (...P)
local shadow
return shadow(count, text)(text, count)
]], { 'string', 'integer' })

check(source .. [[
---@overload async[f] fun<...P, ...R>(f: async fun(...P): (...R), ...P): (true, ...R)
---@overload async[f] fun<...P>(f: async fun(...P), ...P): (false, any)
---@param f async fun(...):...
---@param arg? any
---@param ... any
---@return boolean, any
local function attempt(f, arg, ...) end
attempt(function(x, y) return y, x end, pair())
]], nil, inputs)

local create = source .. [[
---@type fun<...P, ...R>(callback: fun(...P): (...R)): fun(...P): (...R)
local wrap
---@type fun<...P>(callback: fun(...P)): (...P)
local parameters
---@type fun(id: integer, name?: string): string, integer
local format
---@param id integer
---@param ... string
---@return false, nil
local function variadic(id, ...) end
]]
check(create .. 'return parameters(format)', { 'integer', 'string | nil' })
check(create .. 'return parameters(function() end)', {})
check(create .. 'return wrap(format)(count)', { 'string', 'integer' })
check(create .. 'return wrap(variadic)(count, text, text)', { 'false', 'nil' })
check(create .. [[
---@class Worker
local worker = {}
---@param id integer
function worker:run(id) end
return parameters(worker.run)
]], { 'Worker', 'integer' })

local factory = create .. [[
---@type fun<T>(value: T): T
local identity
---@type fun<T>(value: T): T[]
local box
---@type fun<T>(items: T[], position: integer): T
local at
---@type string[]
local words
---@overload fun(choice: 1): string
---@overload fun(choice: 2): number
local function choose(choice) end
---@overload fun<T: number>(value: T): T
---@overload fun<T: string>(value: T): T[]
local function convert(value) end
local function echo(value) return value end
local function reverse(left, right) return right, left end
]]
check(factory .. 'return wrap(identity)(count)', { 'integer' })
check(factory .. 'return wrap(identity)(false)', { 'false' })
check(factory .. 'return wrap(identity)(nil)', { 'nil' })
check(factory .. 'return wrap(box)(text)', { 'string[]' })
check(factory .. 'return wrap(at)(words, count)', { 'string' })
check(factory .. 'return wrap(choose)(1)', { 'string' })
check(factory .. 'return wrap(choose)(2)', { 'number' })
check(factory .. 'return wrap(convert)(count)', { 'integer' })
check(factory .. 'return wrap(convert)(text)', { 'string[]' })
check(factory .. 'return wrap(echo)(count)', { 'integer' })
check(factory .. 'return wrap(reverse)(count, text)', { 'string', 'integer' })
check(factory .. 'return wrap(wrap(box))(text)', { 'string[]' })

check(factory .. [[
---@type fun<...P, ...R>(id: integer, cb: fun(...P): (...R)): fun(...P): (...R)
local named
---@alias Identity fun<T>(value: T): T
---@type Identity
local id
return named(count, id)(text)
]], { 'string' })

check(factory .. [[
---@class Worker
local worker = {}
---@generic T
---@param value T
---@return T
function worker:echo(value) return value end
local call = wrap(worker.echo)
return call(worker, text)
]], { 'string' })

check(factory .. [[
---@type fun<...P, ...R>(f: fun(...P): (...R)): fun(...P): boolean
local checkResult
return checkResult(identity)(text)
]], { 'boolean' })

check(factory .. [[
---@type fun<...P, ...R>(f: fun(...P): (...R)): fun<...P>(...P): (...R)
local shadow
return shadow(identity)(text)
]], { 'any' })

check(factory .. [[
---@type fun<...P, ...R>(f: fun(...P): (...R), g: fun(...P): (...R)): fun(...P): (...R)
local either
return either(identity, box)(text)
]], { 'any' })

check(factory .. [[
---@type fun<...P, ...R>(f: fun(...P): (...R)): fun(...R): (...P)
local swap
return swap(identity)(text)
]], { 'any' })

check(factory .. [[
---@type fun<...P, ...R>(callback: fun(...P): (...R), ...P): (...R)
local run
return wrap(run)(box, text)
]], { 'string[]' })

check(factory .. [[
---@type fun<...P: number[], ...R>(f: fun(...P): (...R)): fun(...P): (...R)
local limited
return limited(identity)(count)
]], { 'any' })

vm:publish('method-types.lua', parse([[
---@alias ReadKey fun(key: string): integer
---@alias TransformKey fun<T: number>(key: T): T[]
---@alias WithReceiver fun(self: boolean, key: string): string
]]))

local methods = factory .. [[
---@class Reader
local reader = {}
---@class ChildReader: Reader
local child = {}
---@generic T: Reader
---@param self T
---@param key boolean
---@overload ReadKey
---@overload TransformKey
---@return T
function reader:read(key) end
---@generic T: Reader
---@param self T
---@param key boolean
---@overload fun<T: number>(key: T): T[]
---@overload fun(key: string): T
---@return T
function reader:change(key) end
---@overload WithReceiver
function reader:call(key) end
]]
check(methods .. 'return reader.read(child, "key")', { 'integer' })
check(methods .. 'return reader:read(12)', { '12[]' })
check(methods .. 'return wrap(reader.read)(child, 12)', { '12[]' })
check(methods .. 'return reader.change(child, 12)', { '12[]' })
check(methods .. 'return reader.change(child, "key")', { 'ChildReader' })
check(methods .. 'return reader.call(false, "key")', { 'string' })

local dictionary = factory .. [[
---@class Dictionary<K, V>
local methods = {}
---@generic K, V
---@param self Dictionary<K, V>
---@param key K
---@return V
---@overload fun(): V
---@overload fun(raw: boolean): K
function methods:get(key) end
---@type Dictionary<integer, string>
local words
---@type Dictionary<string, integer>
local counts
]]
check(dictionary .. 'return words:get()', { 'string' })
check(dictionary .. 'return counts:get()', { 'integer' })
check(dictionary .. 'return words.get(words, true)', { 'integer' })
check(dictionary .. 'return counts.get(counts, true)', { 'string' })
check(dictionary .. 'return wrap(words.get)(words)', { 'string' })
check(dictionary .. 'return wrap(counts.get)(counts, true)', { 'string' })

vm:publish('typed-method.lua', parse([[
---@alias PutItem fun<T>(self: Bucket<T>, item: T): T
]]))
local buckets = create .. [[
---@class Bucket<T>
local bucket = {}
---@class Words: Bucket<string>
local words = {}
---@generic T
---@overload fun(self: Bucket<T>, item: T): T
---@overload fun(self: Bucket<T>, item: T, count: integer): T[]
function bucket:put(...) end
---@type fun<T>(self: Bucket<T>, item: T): T
function bucket:save(item) end
---@overload PutItem
function bucket:send(item) end
---@type Words
local texts
---@type Bucket<integer>
local numbers
---@type fun<T>(self: Bucket<T>, item: T): T
local plain
local put = texts.put
]]
check(buckets .. 'return texts:put(false)', { 'string' })
check(buckets .. 'return numbers.put(numbers, true, 2)', { 'integer[]' })
check(buckets .. 'return put(numbers, false)', { 'integer' })
check(buckets .. 'return wrap(put)(texts, 1, 3)', { 'string[]' })
check(buckets .. 'return numbers:save(false)', { 'integer' })
check(buckets .. 'return numbers:send(false)', { 'integer' })
check(buckets .. 'return wrap(texts.send)(texts, 2)', { 'string' })
check(buckets .. 'return plain(numbers, false)', { 'any' })

local events = create .. [[
---@class EventSource
---@field on fun(self: EventSource, name: 'item', fn: fun(a: string, b: boolean)): string
---@field on fun(self: EventSource, name: string, fn: fun(a: boolean, b: boolean)): boolean
---@class EventSink: EventSource
---@field on fun(self: EventSink, name: 'item', fn: fun(a: integer, b: string)): integer
---@type EventSink
local sink
]]
for _, head in ipairs {
    'sink:on(',
    'wrap(sink.on)(sink, ',
    'wrap(wrap(sink.on))(sink, ',
} do
    check(events .. 'return ' .. head .. "'item', function(x, y) return x, y end)", { 'integer' }, inputs)
    check(events .. 'return ' .. head .. "'other', function(x, y) return x, y end)", { 'boolean' }, {
        x = 'boolean', y = 'boolean',
    })
end

local dispatch = events .. [[
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local dispatch
---@type fun<...P, ...R>(id: integer, fn: fun(...P): (...R), ...P): (...R)
local invoke
---@type fun<T, U>(fn: fun(a: T, b: U), a: T, b: U)
local byPack
---@overload fun(name: 'first', cb: fun(a: integer, b: string))
---@overload fun(name: 'second', cb: fun(a: string, b: integer))
local function pick(name, cb) end
]]
for _, head in ipairs { 'dispatch(', 'invoke(1, ', 'dispatch(dispatch, ' } do
    check(dispatch .. head .. "sink.on, sink, 'item', " .. callback .. ')', nil, inputs)
    check(dispatch .. head .. "pick, 'first', " .. callback .. ')', nil, inputs)
    check(dispatch .. head .. "pick, 'second', " .. callback .. ')', nil, { x = 'string', y = 'integer' })
    check(dispatch .. head .. 'byPack, ' .. callback .. ', pair())', nil, inputs)
end
