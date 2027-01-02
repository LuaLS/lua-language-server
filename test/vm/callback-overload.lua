local parse = require 'parser'.parse
local vm = test.newIndexVM()
local uri = 'callback.lua'

---@async
---@param code string
---@param expected string
local function check(code, expected)
    local ast = parse(code)
    lt.assertEquals(ast.errors, {}, code)
    vm:publish(uri, ast)
    local count = 0
    for node, kind in ipairs(ast.kind) do
        if ast.data[node] == 'input' and (kind == 'param' or kind == 'read') then
            local value, complete
            if kind == 'param' then
                value, complete = vm:evaluateDeclaration(uri, node)
            else
                value, complete = vm:evaluate(uri, node)
            end
            lt.assertEquals(complete, true, code)
            lt.assertEquals(ls.vm.viewValue(value), expected, code)
            count = count + 1
        end
    end
    lt.assertEquals(count, 2, code)
end

local list = [[
---@overload fun(items: string[], count?: integer): boolean
---@overload fun(getter: fun(data: any, idx: integer): string?, data: any, count: integer): boolean
---@param items string[]|fun(data: any, idx: integer): string?
---@param data? any
---@param count? integer
---@return boolean
local function list(items, data, count) end
]]
local inline = "list(function(data, input) print(input) return 'item' end, {}, 3)"
local named = "local function get(data, input) print(input) return 'item' end\nlist(get, {}, 3)"
check(list .. inline, 'integer')
check(list .. named, 'integer')
check(list:gsub('idx: integer', 'key: integer', 1) .. inline, 'integer')
check(list:gsub('idx: integer', 'idx: string', 1) .. inline, 'any')
check(list:gsub('idx: integer', 'idx?: integer', 1) .. inline, 'any')
check(list:gsub('idx: integer', 'idx: integer, ...: string', 1) .. inline, 'any')
check(list:gsub('data: any', 'data: string', 1) .. inline, 'any')
check(list:gsub('idx: integer', 'idx: integer | string') .. named, 'integer | string')
check(list:gsub('string%[%]|fun%(data: any, idx: integer%): string%?', 'function') .. inline, 'any')
check(list:gsub('string%[%]|fun%(data: any, idx: integer%): string%?', 'any') .. inline, 'any')

check(list:gsub('string%?', 'number', 1) .. inline, 'integer')
local unions = list:gsub('idx: integer', 'idx: string | integer', 1)
check(unions:gsub('idx: integer', 'idx: integer | string') .. inline, 'string | integer')
local plain = [[
---@overload fun(cb: fun(index: integer), count?: number)
---@overload fun(cb: fun(value: integer), text?: string)
local function visit(...) end
visit(function(input) print(input) end)
]]
check(plain, 'integer')
check(plain:gsub('value: integer', 'value: string'), 'any')

local events = [[
---@class Object
---@field meta { super?: Object, index: table, [string]: function? }
local object = {}
---@class Emitter: Object
---@field on fun(self: Emitter, name: string, callback: fun(...: any))
local emitter = {}
---@class Stream: Emitter
---@field on fun(self: Emitter, name: 'error', callback: fun(code: integer))
---@field on fun(self: Stream, name: 'pipe', callback: fun(source: Stream))
local stream = {}
---@type Stream
local reader
]]
check(events .. "reader:on('error', function(input) print(input) end)", 'integer')
check(events .. "reader.on(reader, 'error', function(input) print(input) end)", 'integer')
check(events .. "reader:on('pipe', function(input) print(input) end)", 'Stream')
check(events .. "reader:on('other', function(input) print(input) end)", 'any')

local dispatch = [[
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local run
---@type fun<T>(item: T, cb: fun(x: T))
local visit
---@type string
local word
---@type integer
local count
---@overload fun(name: 'item', cb: fun(x: integer))
---@overload fun(name: 'item', cb: fun(x: string))
local function ambiguous(name, cb) end
]]
check(dispatch .. 'local function cb(input) print(input) end run(visit, word, cb)', 'string')
check(dispatch .. 'run(visit, count, function(input) print(input) end)', 'integer')
check(dispatch .. "run(ambiguous, 'item', function(input) print(input) end)", 'any')
check(dispatch .. [[
local function cb(input) print(input) end
run(visit, word, cb)
run(visit, count, cb)
]], 'any')

local conditional = dispatch .. [[
---@overload fun<...P, ...R>(mode: 'call', fn: fun(...P): (...R), ...P): (...R)
---@overload fun(mode: 'ignore', fn: any, ...: any)
local function route(mode, fn, ...) end
---@type fun(cb: fun(b: boolean))
local direct
]]
check(conditional .. "route('call', visit, word, function(input) print(input) end)", 'string')
check(conditional .. "route('ignore', visit, word, function(input) print(input) end)", 'any')
check(conditional .. "route('ignore', direct, function(input) print(input) end)", 'any')

local repeated = [[
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local run
---@type fun<...P, ...R>(fn: fun(...P): (...R)): fun(...P): (...R)
local wrap
---@param ... fun(spawn: fun(fn: function))
local function parallel(...) end
---@type fun(...: fun(value: integer))
local each
---@alias Listener<T> fun(value: T)
---@generic T
---@param seed T
---@param ... Listener<T>
local function visit(seed, ...) end
---@overload fun(...: fun(x: integer))
---@overload fun(...: fun(y: string))
local function ambiguous(...) end
---@overload fun(...: fun(x: integer))
---@overload fun(...: fun(y: integer))
local function agreed(...) end
---@type string
local text
local saved = wrap(visit)
]]
for _, code in ipairs {
    'parallel(',
    'parallel(function() end, ',
    'run(run, parallel, function() end, function() end, ',
} do
    check(repeated .. code .. 'function(input) return input end)', 'function')
end
for _, code in ipairs {
    'each(function() end, ',
    'run(agreed, function() end, ',
} do
    check(repeated .. code .. 'function(input) return input end)', 'integer')
end
for _, code in ipairs {
    'visit(text, ',
    'run(visit, text, function() end, ',
    'saved(text, function() end, function() end, ',
} do
    check(repeated .. code .. 'function(input) return input end)', 'string')
end
check(repeated .. [[
ambiguous(function() end, function(input) return input end)
]], 'any')
check(repeated .. [[
local function listener(input) return input end
each(listener, listener)
]], 'any')
check(repeated .. [[
---@param input any
local function listener(input) return input end
each(function() end, listener)
]], 'any')
check([[
---@class Sink
---@field put fun(self: Sink, ...: integer)
local Sink = {}
function Sink:put(a, b, input) return input end
]], 'integer')
check([[
---@class Sink
---@field set fun(...: string)
local Sink = {}
function Sink.set(a, b, input) return input end
]], 'string')

check([[
---@class Handler
---@field receive fun(self: Handler, kind: number, ...: string)
local handler = {}
function handler:receive(kind, a, b, input) return input end
]], 'string')
check([[
---@type fun(kind: number, ...: string)
local function receive(kind, a, b, input) return input end
]], 'string')
check([[
---@type fun(...: integer)
local receive = function (a, b, input) return input end
]], 'integer')
check([[
---@type fun(kind: number, ...: string?)
local function receive(kind, a, b, input) return input end
]], 'string | nil')
check([[
---@type fun(kind: number, text: string)
local function receive(kind, a, b, input) return input end
]], 'nil')
check([[
---@type fun(kind: number, ...: string)
---@param input integer
local function receive(kind, a, b, input) return input end
]], 'integer')

local spreadInputs = [[
---@alias Mapper<T> fun(key: T): string
---@alias MapperList<T> T[]
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local run
---@type integer
local number
]]
for _, element in ipairs { '...Mapper<T>[]', '...MapperList<Mapper<T>>', '...(fun(key: T): string)[]' } do
    local source = spreadInputs .. ('---@type fun<T>(value: T, {})\nlocal apply\n' % { element })
    check(source .. "apply(number, function(input) return input .. '' end)", 'integer')
    check(source .. "run(run, apply, number, function() return '' end, function(input) return input .. '' end)", 'integer')
end
check(spreadInputs .. [[
---@type fun<T>(value: T, ...: Mapper<T>[])
local apply
apply(number, function(input) return input end)
]], 'any')

do
    local ast = parse [[
---@overload fun(cb: fun(x: integer), n: integer)
---@overload fun(cb: fun(x: string), text: string)
local function run(...) end
run(false, 1)
]]
    vm:publish(uri, ast)
    local found
    for node, kind in ipairs(ast.kind) do
        if kind == 'read' and ast.data[node] == 'run' then found = node end
    end
    local callee = assert(found)
    vm:withEvaluation(function (context) ---@async
        local value = vm:evaluate(uri, callee)
        local callable = assert(ls.vm.resolveCallable(vm, value))
        local signatures = assert(callable.signatures)
        local call = assert(ls.vm.evaluateCallArguments(context, uri, ast, callee))
        local matches = assert(ls.vm.selectCallbackOverloads(context, uri, ast, callee, signatures, call, 1))
        lt.assertEquals(#matches, 1)
        local strict = assert(ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, signatures, call, true))
        lt.assertEquals(#strict, 0)
        lt.assertEquals(call.contextArgument, nil)
    end)
end
