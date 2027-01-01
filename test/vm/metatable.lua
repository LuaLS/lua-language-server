local snapshot = require 'parser'
require 'scope.meta-builder'

local vm = test.newIndexVM(true)
local builder = New 'MetaBuilder' ('Lua 5.5', 'auto', 'utf-8')
for _, name in ipairs { 'tools-lua', 'basic', 'debug' } do
    local text = assert(ls.fs.read(ls.env.ROOT_URI / ('meta/template/{}.lua' % { name })))
    vm:publish(name, snapshot.parse((builder:compileFile(text))))
end

---@async
local function query(setup, expression, expected)
    local code = setup .. '\nreturn ' .. expression
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('use', ast)
    local value, complete = vm:getMainReturn('use')
    local actual = complete and ls.vm.viewValue(value) or '<unknown>'
    lt.assertEquals(actual, expected, code)
end

local protected = [[
local base = { x = 111 }
local mt = { __index = base, __metatable = base, k = 123 }
local obj = setmetatable({ y = 2 }, mt)
]]
query(protected, 'getmetatable(obj).x', '111')
query(protected, 'debug.getmetatable(obj).k', '123')
query(protected, 'obj.x', '111')
query(protected, 'obj.y', '2')
query(protected, 'obj.k', 'nil')
query(protected, "rawget(obj, 'x')", 'nil')
query([[local obj = setmetatable({}, { __metatable = false })]], 'getmetatable(obj)', 'false')
query([[local obj = setmetatable({}, { __metatable = 'locked' })]], 'getmetatable(obj)', '"locked"')

local plain = [[
local mt = { __index = { id = 1 }, k = 11 }
local obj = setmetatable({}, mt)
local alias = obj
]]
query(plain, 'getmetatable(obj).k', '11')
query(plain, 'getmetatable(alias).k', '11')
query(plain, 'getmetatable(setmetatable(obj, {__index={q=2}, k=4})).k', '4')
query(plain, 'getmetatable(setmetatable(alias, { k=4 })).k', '4')
query('---@type table\nlocal t', 'getmetatable(t)', 'table | nil')
query('local t = {}', 'getmetatable(t)', 'table | nil')
query(plain, 'getmetatable(alias).__index.id', '1')
query(plain, 'getmetatable(setmetatable({}, { k = 2 })).k', '2')
query(plain, 'setmetatable(obj, { k = 2 })', '{}')
query(plain, 'getmetatable(setmetatable({x=1}, nil))', 'nil')
query(plain, 'getmetatable(setmetatable(obj, nil))', 'nil')
query(plain, 'setmetatable(obj, nil).id', 'nil')

local arithmetic = [[
local mt = {}
function mt.__add(a, b)
    return a[1] + b[1]
end
local a = setmetatable({ 1 }, mt)
local b = setmetatable({ 2 }, mt)
]]
query(arithmetic, 'a + b', '3')
query(arithmetic, 'a.__add', 'nil')
query(arithmetic, 'a[1]', '1')
query(arithmetic, 'getmetatable(a).__add', 'function')

local left = [[
local a = setmetatable({}, { __sub = function(x, y) return 'left' end })
local b = setmetatable({}, { __sub = function(x, y) return 'right' end })
]]
query(left, 'a - b', '"left"')
query(left, 'b - a', '"right"')
query([[local obj = setmetatable({}, { __sub = function(a, b) return a end })]], '42 - obj', '42')
query([[local obj = setmetatable({}, { __unm = function(a) return 7 end })]], '-obj', '7')
query([[local obj = setmetatable({}, { __len = function() return 12 end })]], '#obj', '12')

local indexer = [[
local obj = setmetatable({}, {
    k = 12,
    __index = function() return 2 end,
})
]]
query(indexer, 'obj.offset', '2')
query(indexer, 'getmetatable(obj).k', '12')
local classMeta = [[
---@class Adder
---@operator add(Adder): integer
local Adder = {}
local a = setmetatable({}, Adder)
local b = setmetatable({}, Adder)
]]
query(classMeta, 'a + b', 'integer')
local alternate = [[
local mt = { __add = function(a, b) return a[1] + b[1] end }
local a = setmetatable({ 1 }, mt)
local b = setmetatable({ 3 }, mt)
local x = a + b
local y = b + b
]]
query(alternate, 'x + y', '10')
query(plain .. 'obj.id = 3', 'getmetatable(obj).k', '11')
query([[
local mt = { __mode = 'k' }
local obj = setmetatable({}, mt)
mt.__mode = 'v'
]], 'getmetatable(obj).__mode', '"v"')
query([[
local mt = setmetatable({ id = 2 }, { __index = { __metatable = 'hidden' } })
local obj = setmetatable({}, mt)
]], 'getmetatable(obj).id', '2')
query([[
local mt = { __add = function(a,b) return a + b end }
local x = setmetatable({}, mt)
]], 'x + x', 'any')

local named = [[
local mt = { __add = function(a, b) return a.value + b.value end }
local a = setmetatable({ value = 1 }, mt)
local b = setmetatable({ value = 2 }, mt)
]]
query(named, 'a + b', '3')
query([[local obj = debug.setmetatable({}, { k = 13, __metatable = false })]], 'debug.getmetatable(obj).k', '13')
query([[local obj = debug.setmetatable({}, { k = 13, __metatable = false })]], 'getmetatable(obj)', 'false')
query([[
local mt = { __index = function(_, name) return 4 end, k = 9 }
local obj = setmetatable({}, mt)
]], 'getmetatable(obj).k', '9')
query([[
local mt = { __index = { k = 1 } }
local obj = setmetatable({}, mt)
mt.__index = { k = 2 }
]], 'obj.k', '2')
query([[
local mt = { __add = function() return 3 end }
local obj = setmetatable({}, mt)
mt.__add = function() return 7 end
]], 'obj + obj', '7')
query([[
local mt = { __metatable = false, __index = { x = 1 } }
local obj = setmetatable({}, mt)
mt.__metatable = 'closed'
]], 'getmetatable(obj)', '"closed"')
query([[
---@class MetaOnly
---@operator add(MetaOnly): integer
local mt = { __add = function() return 'fallback' end, hidden = true }
local a = setmetatable({}, mt)
]], 'a + a', 'integer')
query([[
---@class MetaOnly
---@operator add(MetaOnly): integer
local mt = { hidden = true }
local a = setmetatable({}, mt)
]], 'a.hidden', 'nil')
query([[
local obj = setmetatable({}, { __index = function(t,k) return 7 end, other = true })
]], 'getmetatable(obj).other', 'true')
local check = require 'vm.operation-check'
---@async
local function invalid(setup, expression, expected)
    local ast = snapshot.parse(setup .. '\nreturn ' .. expression)
    lt.assertEquals(#ast.errors, 0)
    vm:publish('use', ast)
    local statement = ast.first[ast.root]
    while ast.next[statement] do statement = ast.next[statement] end
    local node = assert(ast.first[statement])
    lt.assertEquals(ast.kind[node], 'binary')
    local bad = vm:withEvaluation(check.invalidOperator, 'use', ast, node)
    lt.assertEquals(bad, expected, expression)
end

invalid(arithmetic, 'a + b', false)
invalid(arithmetic, 'a - b', true)
invalid(left, '0 - b', false)
invalid(classMeta, 'a + b', false)
invalid([[
local mt = setmetatable({}, { __index = { __add = function() return 1 end } })
local obj = setmetatable({}, mt)
]], 'obj + obj', true)
invalid([[
local obj = setmetatable({}, { __index = { __add = function() return 1 end } })
]], 'obj + obj', true)
invalid([[
local obj = setmetatable({}, { __add = false })
]], 'obj + obj', true)

query([[
---@type table
local mt
local t = setmetatable({}, mt)
]], 't', 'table')
query([[
---@type table
local mt
local t = setmetatable({ id = 1 }, mt)
]], 't.id', '1')
query([[
---@type any
local mt
local t = setmetatable({}, mt)
]], 't', 'table')
query([[
local dirs = {}
---@param key string
local function make(key)
    return setmetatable({}, dirs[key])
end
]], "make('x')", '{}')
query([[local t = setmetatable({}, {})]], 't', '{}')
query([[local t = setmetatable({}, {})]], 'getmetatable(t)', '{}')

query([[
---@type table
local mt
local t = setmetatable({}, mt)
]], 'debug.getmetatable(t)', 'table')
query([[
local dirs = {}
---@param key string
local function make(key)
    return setmetatable({}, dirs[key])
end
dirs.x = { __index = function(t,k) return k end }
]], "debug.getmetatable(make('x'))", 'table | nil')
query([[
local dirs = {}
---@param key string
local function make(key)
    return dirs[key]
end
dirs.x = { __index = function(t,k) return k end }
]], "make('x')", 'table | nil')
query([[
---@type table
local mt
local t = setmetatable({}, mt)
]], 't.foo', 'any')
query([[
---@type table
local mt
local t = setmetatable({}, mt)
]], "rawget(t, 'foo')", 'nil')
query([[
---@type table | nil
local mt
local t = setmetatable({}, mt)
]], 't', 'table')
query([[
local dirs = {}
---@param key string
local function make(key)
    return setmetatable({}, dirs[key])
end
dirs.a = { __index = function() return 1 end }
dirs.b = { __index = function() return 2 end }
]], "make('x')", 'table')

local distinct = [[
---@class Methods
local Methods = {}
function Methods:visible() end
---@class Operators
---@operator add(Operators): integer
local Operators = { __index = Methods }
function Operators:hidden() end
local obj = setmetatable({}, Operators)
]]
query(distinct, 'obj + obj', 'integer')
query(distinct, 'obj.visible', 'function')
query(distinct, 'obj.hidden', 'nil')
query(distinct, 'obj', 'Methods')
local obj = vm:getMainReturn('use')
lt.assertEquals(ls.vm.canCast(obj, (ls.vm.evaluateNamedType(vm, 'use', 'Operators'))), false)
lt.assertEquals(ls.vm.canCast(obj, (ls.vm.evaluateNamedType(vm, 'use', 'Methods'))), true)

local custom = [[
---@generic T, M, K, V
---@param obj T
---@param meta { __index: fun(t: T, k: K): V } & M
---@return Lua.WithMetatable<T, M, { [K]: V }>
local function wrap(obj, meta) end
---@generic T
---@param obj T
---@return Lua.MetatableOf<T, true>
local function inspect(obj) end
local value = wrap({}, { __index = function() return 5 end, info = 'ok' })
]]
query(custom, 'inspect(value).info', '"ok"')
query(custom, 'value.id', '5')
query([[local function getmetatable(t) return 42 end]], 'getmetatable({})', '42')

local callable = [[
local meta = {}
---@generic T
---@param value T
---@return T
function meta:__call(value) return value end
local object = setmetatable({ field = true }, meta)
]]
query(callable, "object('ok')", '"ok"')
query(callable, 'object(42)', '42')
query(callable, 'object.field', 'true')
query(callable, 'rawget(object, "field")', 'true')
query([[local object = setmetatable({}, { __call = function(_, x) return x end })]], 'object(7)', '7')

local written = [[
local meta = { __call = function() return 'first' end }
local raw = {}
local alias = raw
setmetatable(raw, meta)
]]
query(written, 'alias()', '"first"')
query(written .. [[meta.__call = function() return 2 end]], 'raw()', '2')
query(written .. [[setmetatable(alias, { __call = function() return 3 end })]], 'raw()', '3')
query([[
---@generic M: table
---@param meta M
---@writes object: Lua.WithMetatable<{}, M>
local function attach(object, meta) end
local t = {}
attach(t, { __call = function() return 4 end })
]], 't()', '4')

local explicit = [[
---@class Factory
---@overload fun(id: integer): string
local Factory = setmetatable({ tag = true }, { __call = function() return false end })
local saved = Factory
]]
query(explicit, 'Factory(1)', 'string')
query(explicit .. 'Factory = {}', 'saved(1)', 'string')
query(explicit, 'saved.tag', 'true')

local indexedCall = [[
local mt = {
    __call = function() return 11 end,
    __index = function(_, key) return 1 end,
}
local obj = {}
setmetatable(obj, mt)
]]
query(indexedCall, 'obj()', '11')
query([[
---@generic M: table
---@overload fun(other: table, meta: M, flag: boolean)
---@param t table
---@param meta M
---@writes t: Lua.WithMetatable<{}, M>
local function attach(t, meta) end
local obj = {}
attach(obj, { __call = function() return 1 end }, true)
]], 'obj()', '<unknown>')

query([[
local mt = setmetatable({}, { __index = { __call = function() return 1 end } })
local obj = setmetatable({}, mt)
]], 'obj()', '<unknown>')
query([[local obj = { __call = function() return 1 end }]], 'obj()', '<unknown>')
query([[
local function setmetatable(t, mt) end
local obj = {}
setmetatable(obj, { __call = function() return 1 end })
]], 'obj()', '<unknown>')
query(written .. 'if change then setmetatable(raw, nil) end', 'raw()', '<unknown>')
query(written .. 'raw = {}', 'raw()', '<unknown>')
query(written .. 'setmetatable(raw, nil)', 'raw()', '<unknown>')
query(written .. 'meta.__call = nil', 'raw()', '<unknown>')

local identity = [[
local mt = {
    __index = function(_, key) return key end,
    __call = function() return 11 end,
}
local obj = setmetatable({ enabled = false }, mt)
]]
query(identity, 'obj()', '11')
query(identity, 'getmetatable(obj).__call', 'function')
query(identity, 'obj.enabled', 'false')
query(identity, 'obj.name', '"name"')
query(identity, 'obj[9]', '9')
query(identity, 'obj[false]', 'false')
query(identity, "rawget(obj, 'name')", 'nil')
query(identity .. 'mt.__index = function() return 7 end', 'obj.name', '7')
query([[
local mt = {}
---@generic K
---@param name K
---@return K
function mt:__index(name) return name end
local obj = setmetatable({}, mt)
]], 'obj.username', '"username"')
query([[
local mt = {}
---@param key string
---@return string
function mt.__index(_, key) return key end
local obj = setmetatable({}, mt)
]], 'obj.name', 'string')
