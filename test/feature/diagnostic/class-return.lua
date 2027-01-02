TEST_FRAME([[
---@class Sandbox
local Sandbox = {}
function Sandbox:setup()
    local env = {}
    self.env = env
    env.print = function (text) end
    env.math = {}
    env.math.abs = function (n) return n end
end

---@type Sandbox
local box
local external = box.env.RESULTS
local known = box.env.print
local nested = box.env.math.abs
local typo = box.<?enw?>
]], function (marks, uri, scope)
    local source = assert(scope:getDocument(uri)).text
    local found = {}
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        if d.code == 'type-undefined-field' then found[#found+1] = { d.start, d.finish } end
    end
    lt.assertEquals(found, { marks['?'][1] })
    local hover = assert(ls.feature.hover(uri, assert(source:find('RESULTS', 1, true))))
    assert(hover.value:find('RESULTS: any', 1, true), hover.value)
    ---@async
    local function checkMembers(prefix, expected)
        local offset = assert(source:find(prefix, 1, true)) + #prefix - 1
        for _, item in ipairs(ls.feature.completion(uri, offset)) do
            expected[item.label:match('^[%w_]+') or item.label] = nil
        end
        lt.assertEquals(expected, {})
    end
    checkMembers('box.env.', { math = true, print = true })
    checkMembers('box.env.math.', { abs = true })
end)

---@async
local function checkMode(text, expected, settings)
    TEST_FRAME(text, function (_, uri, scope)
        scope:buildRoots({})
        local dir = scope.roots[2].uri
        local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
        local tools <close> = test.openBuiltin(scope, dir / 'tools-lua.lua')
        local found = {}
        local source = assert(scope:getDocument(uri)).text
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code == 'type-return-mismatch' or d.code == 'type-assign-mismatch' or d.code == 'type-param-mismatch' then
                found[#found+1] = d.code .. '/' .. source:sub(d.start+1, d.finish)
            end
        end
        table.sort(found)
        table.sort(expected)
        scope.roots = {}
        lt.assertEquals(found, expected, text)
    end, settings)
end

---@async
local function check(text, expected, strictExpected)
    checkMode(text, expected)
    if strictExpected then
        checkMode(text, strictExpected, { ['Lua.type.strictClassCheck'] = true })
    end
end

check([[
---@generic T
---@param f T
---@return T
local function wrap(f) return f end
local m = {}
---@param name string
---@return integer
m.size = wrap(function (name)
    return 'bad'
end)
m.size(42)
]], { "type-return-mismatch/'bad'", 'type-param-mismatch/42' })

check([[
---@class Item
---@field count integer
---@return Item[]
local function create()
    local items = {}
    items[#items+1] = { count = 1 }
    ---@type Item
    local notConstructing = items[1]
    return items
end
---@return Item[]
local function invalid()
    local bad = {}
    bad[#bad+1] = { count = 'invalid' }
    return bad
end
---@param value string | integer
---@return string[]
local function collect(value)
    local result = {}
    result[#result+1] = value
    return result
end
---@return string[]
local function mixed()
    local list = {}
    list[#list+1] = 's'
    list[#list+1] = 2
    return list
end
]], { 'type-return-mismatch/bad', 'type-return-mismatch/list' }, {
    'type-assign-mismatch/items[1]', 'type-return-mismatch/bad', 'type-return-mismatch/list',
})

check([[
---@class Parent
local Parent = {}
---@param name? string
---@return Parent
local function create(name) end
---@class Child: Parent
local Child = create()
function Child:iter() end
Child.__pairs = Child.iter
---@type Child
local wrong = create('instance')
]], { "type-assign-mismatch/create('instance')" }, { "type-assign-mismatch/create('instance')" })

check([[
---@class Parent
local Parent = {}
---@param name string
---@return Parent
function Parent:extend(name) end
---@class Child: Parent
---@overload fun(): Child
local Child = Parent:extend('Child')
---@class GlobalChild: Parent
---@overload fun(): GlobalChild
GlobalChild = Parent:extend('GlobalChild')
Child = Parent:extend('again')
---@class Other: Parent
local Other = Parent
local parent = Parent:extend('parent')
---@class Derived: Parent
local Derived = parent
]], {
    "type-assign-mismatch/Parent:extend('again')",
    'type-assign-mismatch/Parent', 'type-assign-mismatch/parent',
})

check([[
---@class Parent<T>
---@field value T
---@param name string
---@return Parent<integer>
local function create(name) end
---@return Parent<integer>?
local function maybe() end
---@class Good: Parent<integer>
local Good = create('Good')
---@class Bad: Parent<string>
local Bad = create('Bad')
---@class Missing: Parent<integer>
local Missing = maybe()
---@class Unrelated
local Unrelated = create('Unrelated')
]], {
    "type-assign-mismatch/create('Bad')", 'type-assign-mismatch/maybe()',
    "type-assign-mismatch/create('Unrelated')",
})

check([[
---@meta _
---@class Native: userdata
local Native = {}
function Native:close() end
---@type Native
local wrong = { }
Native = {  }
]], { 'type-assign-mismatch/{ }', 'type-assign-mismatch/{  }' })

check([[
---@class Parent
local Parent = {}
---@generic T: Parent
---@param self T
---@return T
function Parent:identity()
    return self
end
---@generic T: Parent
---@param self T
---@return T
function Parent:wrong()
    return 42
end
---@param value Parent
local function accept(value) end
---@generic T: Parent
---@param self T
function Parent:check()
    accept(self)
end
]], { 'type-return-mismatch/42' })

check([[
---@meta
---@class Handle: userdata
local Handle = {}
setmetatable(Handle, Handle)
---@param value table
local function use(value) end
use(Handle)
---@alias MaybeTable table|nil
---@param value MaybeTable
local function optional(value) end
optional(Handle)
---@param value { id: integer }
local function record(value) end
record(Handle)
function Handle:run()
    use(self)
end
---@type Handle
local instance
use(instance)
---@param value Handle
local function native(value) end
native({})
native(instance)
]], {
    'type-param-mismatch/Handle', 'type-param-mismatch/self',
    'type-param-mismatch/instance', 'type-param-mismatch/{}',
})

check([[
---@class Handle: userdata
---@class Object: Handle
---@class Stream: Handle
---@class Plain
---@param obj Object
local function use(obj) end
---@param raw userdata
---@param value any
---@param other Stream
local function read(raw, value, other)
    ---@type Object
    local obj = raw
    use(raw)
    if type(value) == 'userdata' then
        use(value)
    end
    use(other)
    local alias = raw
    ---@type Plain
    local plain = alias
end
]], { 'type-assign-mismatch/alias', 'type-param-mismatch/other' })

check([[
---@class Handle: userdata
---@alias handle* Handle
---@param f handle*
local function use(f) end
---@param handle Handle
local function read(handle)
    use(handle)
    use({})
end
]], { 'type-param-mismatch/{}' })

check([[
---@class Pair: table
---@field [1] number
---@field [2] integer
---@class Child: Pair
---@class Handle: userdata
---@param pair Pair
local function accept(pair) end
---@param n number
---@param i integer
---@param t table
---@return Child
local function build(n, i, t)
    accept(t)
    accept({ n, i })
    local p = {}
    p[1] = n
    p[2] = i
    ---@type Child
    local child = p
    ---@type Handle
    local handle = t
    return setmetatable({ n, i }, {})
end
]], { 'type-assign-mismatch/t' })

check([[
---@class Player
---@field id integer
---@class (shape) HasId
---@field id integer
---@class Item
---@field id integer

---@param player Player
local function take(player) end
---@param view HasId
---@param item Item
---@param t table
---@return Player, Player, Player?, Player, Player, Player
local function create(view, item, t)
    local obj = {}
    obj.id = 1
    local bad = { id = false }
    take(obj)
    take(view)
    ---@type Player
    local a = obj
    ---@type Player
    local b = view
    return obj, view, obj, item, bad, t
end
]], { 'type-return-mismatch/item', 'type-return-mismatch/bad' }, {
    'type-param-mismatch/obj', 'type-param-mismatch/view',
    'type-assign-mismatch/view',
    'type-return-mismatch/item', 'type-return-mismatch/bad',
})

check([[
---@class Base
---@field name string
---@field parent Base
---@type table<string, Base>
local classes = {}
---@param name string
local function declare(name)
    local class = {}
    class.name = name
    function class:run() end
    setmetatable(class, { __call = function () end })
    classes[name] = class
    class.parent = classes[name]
    classes.other = class
end
local bad = {}
bad.name = 42
classes.bad = bad
local fixed = { name = false }
fixed.name = 'ok'
classes.fixed = fixed
local changed = { name = 'ok' }
changed.name = false
classes.changed = changed
changed.name = 'later'
local unrelated = {}
unrelated.other = 1
classes.unknown = unrelated
local repeated = {}
repeated.name = 'ok'
repeated.name = 43
classes.repeated = repeated
local empty = {}
classes.empty = empty
]], {
    'type-assign-mismatch/42', 'type-assign-mismatch/false',
    'type-assign-mismatch/unrelated', 'type-assign-mismatch/43',
}, {
    'type-assign-mismatch/class', 'type-assign-mismatch/42',
    'type-assign-mismatch/false', 'type-assign-mismatch/unrelated', 'type-assign-mismatch/43',
})

check([[
---@class Player
---@field id integer
---@class Item
---@field id integer
---@type Player[]
local list = {}
local outer = { id = 1 }
local function register()
    list[1] = outer
end
local replaced = {}
replaced = { id = 1 }
list[2] = replaced
---@type Item
local item = { id = 1 }
list[3] = item
local alias = outer
list[4] = alias
local p = {}
p.id = 1
---@type Player?
local first = (p)
list[5] = p
---@type Player
local nextPlayer
local q = {}
q.id = 2
nextPlayer = q
]], { 'type-assign-mismatch/item' }, {
    'type-assign-mismatch/outer', 'type-assign-mismatch/replaced',
    'type-assign-mismatch/item', 'type-assign-mismatch/alias', 'type-assign-mismatch/p',
})

check([[
---@class Pair
---@field [1] string
---@field [2] integer
---@type Pair[]
local list = {}
local good = {}
good[1] = 'first'
list[1] = good
local bad = {}
bad[2] = 'wrong'
list[2] = bad
]], { "type-assign-mismatch/'wrong'" })

check([[
---@class Player
---@field id integer
---@field name string
---@class (shape) HasId
---@field id integer
---@class (shape) WrongId
---@field id string
---@type Player[]
local list = {}
---@type HasId
local data = { id = 1 }
list[1] = (data)
list[2] = data
---@type WrongId
local wrong = { id = '1' }
list[3] = wrong
---@class Token<K>
---@class (shape) PlayerToken: Token<'player'>
---@type PlayerToken
local token = {}
---@type Token<'item'>
local item = token
]], {
    'type-assign-mismatch/data', 'type-assign-mismatch/wrong', 'type-assign-mismatch/token',
})

check([[
---@class Player
---@field id integer
---@class Item
---@field id integer
---@class Id: integer
---@param value Player
local function take(value) end
---@type Player
local player
local function untyped(x)
    player = x
    if type(x) == 'table' then
        player = x
        take(x)
    end
end
---@param value table
---@param open any
---@param known Item | string
---@param record { id: integer }
---@param tuple [integer]
---@param dict table<integer, string>
local function assign(value, open, known, record, tuple, dict)
    player = value
    take(value)
    if type(open) == 'table' then player = open end
    if type(known) == 'table' then player = known end
    player = record
    player = tuple
    player = dict
    ---@type Id
    local id = value
end
]], {
    'type-assign-mismatch/known', 'type-assign-mismatch/tuple',
    'type-assign-mismatch/value', 'type-assign-mismatch/dict',
}, {
    'type-assign-mismatch/known', 'type-assign-mismatch/record',
    'type-assign-mismatch/tuple', 'type-assign-mismatch/value', 'type-assign-mismatch/dict',
})

check([[
---@class Child
---@field id integer
---@class Parent
---@field child Child
---@class Id: integer
---@param child { id: integer }
---@return Parent, Id
local function wrap(child)
    local nested = { child = child }
    return nested, {}
end
]], { 'type-return-mismatch/{}' }, { 'type-return-mismatch/nested', 'type-return-mismatch/{}' })

check([[
---@class Pair
---@field [1] number
---@field [2] integer
---@class API
local M = {}
---@param n number
---@param i integer
---@param s string
---@return Pair, Pair, Pair, Pair, Pair, Pair
local function create(n, i, s)
    local good = { n, i }
    local bad = { n, s }
    return setmetatable({ n, i }, M), good, { n, s }, bad, { n }, setmetatable({ n, s }, M)
end
]], {
    'type-return-mismatch/s', 'type-return-mismatch/bad',
    'type-return-mismatch/{ n }', 'type-return-mismatch/setmetatable({ n, s }, M)',
})

check([[
---@class (shape) Pair<T>
---@field [1] number
---@field [2] T
---@field [3]? boolean
---@class (shape) Named: Pair<integer>
---@field label string
---@param pair Pair<integer>
local function take(pair) end
---@type Pair<integer>
local direct = { 1, 'wrong' }
local wrong = { 1, false }
take(wrong)
take({ 1, 2, 'extra' })
take({ 1, 2 })
---@type Named
local mixed = { [2] = 1, [1] = false, label = 'ok' }
---@type Named
local wrongName = { 1, 2, label = false }
]], {
    "type-assign-mismatch/'wrong'", 'type-param-mismatch/wrong',
    "type-param-mismatch/'extra'", 'type-assign-mismatch/false', 'type-assign-mismatch/false',
})

check([[
---@class Pair
---@field [1] number
---@field [2] integer
---@param n number
---@param i integer
---@param s string
---@return Pair, Pair, Pair, Pair
local function create(n, i, s)
    local mt = { __index = { description = 'Pair' } }
    local good = setmetatable({ n, i }, mt)
    local bad = setmetatable({ n, s }, mt)
    return good, bad, { [1] = n, ['2'] = i }, { n, false }
end
]], {
    'type-return-mismatch/bad', "type-return-mismatch/{ [1] = n, ['2'] = i }",
    'type-return-mismatch/false',
})

check([[
---@class Player
---@field id integer
---@class (shape) Data
---@field id string
---@class Item
---@field id integer
---@param opt { id: integer }?
---@param mixed { id: integer }|Item
---@param invalid Data
---@return Player?, Player, Player, Player
local function create(opt, mixed, invalid)
    return opt, mixed, invalid, opt
end
]], {
    'type-return-mismatch/mixed', 'type-return-mismatch/invalid', 'type-return-mismatch/opt',
})

check([[
---@class Pair
---@field [1] number
---@field [2] integer
---@type Pair
local partial = { 1 }
partial[2] = 2
---@return Pair
local function missing() return {} end
---@return Pair
local function filled() return partial end
]], { 'type-return-mismatch/{}' })

check([[
---@class Token<K>
---@class (shape) PlayerToken: Token<'player'>
---@param token PlayerToken
---@return Token<'item'>
local function wrong(token) return token end
]], { 'type-return-mismatch/token' })

check([[
---@class (shape) Numeric
---@field [1] number
---@field [2] integer
---@field [3]? boolean
---@param obj Numeric
local function copy(obj)
    ---@type [number, integer]
    local ok = (obj)
    ---@type [number, string]
    local wrong = obj
    ---@type [number, integer, boolean]
    local missing = obj
end
]], { 'type-assign-mismatch/obj', 'type-assign-mismatch/obj' })

TEST_FRAME([[
---@class Request
---@field id integer
---@field path string
---@class (shape) Payload
---@field id integer
---@field path string
---@param req Request
local function send(req) end
---@param payload Payload
local function log(payload) end
local data = {}
data.id = 1
send(<?data?>)
log(<?data?>)
data.path = 'ok'
send(<!data!>)
log(data)
data.path = false
send(<?data?>)
log(<?data?>)
---@param entries table<integer, string>
local function checkKeys(entries)
    log(<?entries?>)
end
]], function (marks, uri, scope)
    for _, strict in ipairs { false, true, false } do
        scope.config:set(scope.uri, 'Lua.type.strictClassCheck', strict)
        local found = {}
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code == 'type-param-mismatch' then found[#found+1] = { d.start, d.finish } end
        end
        local expected = { table.unpack(marks['?']) }
        if strict then table.insert(expected, 3, marks['!'][1]) end
        lt.assertEquals(found, expected)
    end
end, { ['Lua.type.strictClassCheck'] = false })

check([[
---@class (shape) Signal
---@field id integer
---@class Event
---@field id integer
---@class Other
---@field id integer
---@class Native: userdata
---@field id integer
---@param signal Signal
local function receive(signal) end
---@param event Event
local function emit(event) end
---@param native Native
local function attach(native) end
local data = {}
data.id = 1
receive(data)
attach(data)
---@type Other
local other = { id = 1 }
receive(other)
emit(other)
emit({ id = 1 })
]], { 'type-param-mismatch/data', 'type-param-mismatch/other' }, {
    'type-param-mismatch/data', 'type-param-mismatch/other',
})

check([[
---@class Map<K, V>: { [K]: V }
local Map = {}
---@generic K, V
---@param self Map<K, V>
---@param k K
---@return V
function Map:get(k) end
---@generic K, V
---@param self Map<K, V>
---@param k K
---@param v V
function Map:set(k, v) end

---@type Map<integer, string>
local m
m:set(1, 'ok')
m.set(m, 2, 'ok')
m:get(false)
m:set(1, false)
m.set(m, false, 'ok')
---@type string
local value = m:get(1)
---@type integer
local wrong = m:get(2)

---@class Child: Map<integer, string>
local Child = {}
---@type Child
local child
child:set(1, 'ok')
child:get(true)
child.set(child, 1, 42)
---@type string
local inherited = child:get(1)
---@type integer
local invalid = child:get(2)
]], {
    'type-param-mismatch/false', 'type-param-mismatch/false', 'type-param-mismatch/false',
    'type-assign-mismatch/m:get(2)',
    'type-param-mismatch/true', 'type-param-mismatch/42',
    'type-assign-mismatch/child:get(2)',
})

check([[
---@class List<Item>
local List = {}
---@generic T
---@param self List<T>
---@param x T
---@return T
function List.take(self, x) end
---@type List<integer>
local nums
---@type List<string>
local texts
---@type integer
local first = nums:take(1)
---@type string
local nextValue = texts.take(texts, 'ok')
nums:take('wrong')
texts.take(texts, 2)
---@type integer
local last = nums.take(nums, 3)
]], { "type-param-mismatch/'wrong'", 'type-param-mismatch/2' })

TEST_FRAME([[
---@class List<T>
local List
---@class Parent
---@field id integer
Parent = {}
---@return Parent
function Parent:derive() return self end
---@class Child: Parent
---@field extra List
Child = Parent:derive()
---@param key integer
function Child:run(key) end
---@type Child
local child
---@type Parent
local assigned = child
---@type Child
local wrong = Parent:derive()
Child:run(false)
]], function (_, uri, scope)
    local source = assert(scope:getDocument(uri)).text
    local found = {}
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        if d.code == 'cats-type-argument-count' or d.code:find('^type%-') then
            found[#found+1] = d.code .. '/' .. source:sub(d.start+1, d.finish)
        end
    end
    table.sort(found)
    lt.assertEquals(found, {
        'cats-type-argument-count/List',
        'type-assign-mismatch/Parent:derive()',
        'type-param-mismatch/false',
    })
end)

check([[
---@class Factory
---@overload fun(id: integer): string
local Factory = setmetatable({}, { __call = function () end })
local alias = Factory
---@param f function
local function accept(f) end
---@param f fun(id: integer): string
local function match(f) end
---@param f fun(id: string): string
local function wrongParam(f) end
---@param f fun(id: integer): boolean
local function wrongReturn(f) end
---@alias FactoryCallback fun(id: integer): string
---@param callback FactoryCallback
local function named(callback) end
accept(Factory)
match(Factory)
match(alias)
named(Factory)
wrongParam(Factory)
wrongReturn(alias)
Factory(false)
]], { 'type-param-mismatch/Factory', 'type-param-mismatch/alias', 'type-param-mismatch/false' })

check([[
local mt = {}
---@param msg 'hello'|'world'
---@return integer
function mt:__call(msg) return 1 end
local vim = {}
vim.cmd = setmetatable({}, mt)
pcall(vim.cmd, 'hello')
pcall(vim.cmd, 'bad')
vim.cmd('world')
vim.cmd('other')
local plain = {}
setmetatable(plain, mt)
pcall(plain, 'hello')
pcall(plain, 'wrong')
]], { "type-param-mismatch/'bad'", "type-param-mismatch/'other'", "type-param-mismatch/'wrong'" })

TEST_FRAME([[
---@class Test
local Test = { someval = 404 }
---@param mode 'read'|'write'
---@return Test
function Test:__call(mode) return self end
local before = Test('read')
setmetatable(Test, Test)
local result = Test('write')
local field = result.someval
setmetatable(Test, nil)
local after = Test('read')
]], function (_, uri, scope)
    scope:buildRoots({})
    local dir = scope.roots[2].uri
    local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
    local tools <close> = test.openBuiltin(scope, dir / 'tools-lua.lua')
    local doc = assert(scope:getDocument(uri))
    local text = doc.text
    local pos = assert(text:find("Test('write')", 1, true))
    local hover = assert(ls.feature.hover(uri, pos))
    assert(hover.value:find('function (mode:', 1, true), hover.value)
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), text, pos + 4))
    lt.assertEquals(#help.signatures[1].parameters, 1)
    assert(help.signatures[1].label:find('mode:', 1, true), help.signatures[1].label)
    ---@async
    ---@param offset integer
    ---@return table<string, boolean>
    local function labels(offset)
        local found = {}
        for _, item in ipairs(ls.feature.completion(uri, offset)) do
            found[item.label] = true
        end
        return found
    end
    local modes = labels(pos + 5)
    assert(modes["'read'"] and modes["'write'"])
    local _, dot = text:find('result.', 1, true)
    assert(labels(assert(dot)).someval)
    local calls = {}
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        if diagnostic.code == 'type-not-callable' then
            calls[#calls+1] = diagnostic.start + 1
        end
    end
    table.sort(calls)
    lt.assertEquals(calls, { text:find("Test('read')", 1, true), (text:find("Test('read')", pos, true)) })
    scope.roots = {}
end)

checkMode([[
---@class Base
---@field label string
local Base = {}
---@class Bag<T>: Base
---@field item T
local Bag = {}
---@class Numbers: Bag<number>
local Numbers = {}
---@class Strings: Bag<string>
local Strings = {}
---@class Other
---@field label string
local Other = {}
---@type Base
local parent = Bag
---@type Base[]
local list = { Base, Bag, Numbers }
---@type { nested: Base }
local named = { nested = Numbers }
---@type { [string]: Base }
local dictionary = { entry = Numbers }
---@type Bag<number>[]
local valid = { Numbers }
---@type Bag<number>[]
local wrong = { Strings }
---@type Base[]
local unrelated = { Numbers, Other }
---@param items Base[]
local function consume(items) end
consume({Base, Bag, Numbers})
consume({Other})
---@return Base[]
local function make() return { Numbers, Bag, Base } end
---@return Base[]
local function fail() return { Other } end
]], {
    'type-assign-mismatch/Strings',
    'type-assign-mismatch/Other',
    'type-param-mismatch/Other',
    'type-return-mismatch/Other',
})

TEST_FRAME([[
---@type Parent[]
local classes = { Child, NotChild }
]], function (_, uri, scope)
    local declarations = uri .. '.classes.lua'
    local source <close> = ls.file.setServerText(declarations, [[
---@class Parent
---@field value integer
Parent = {}
---@class Child: Parent
Child = {}
---@class NotChild
NotChild = {}
]])
    assert(scope:awaitSnapshot(declarations))
    local found = {}
    local text = assert(scope:getDocument(uri)).text
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-assign-mismatch' then
            found[#found+1] = text:sub(diag.start + 1, diag.finish)
        end
    end
    lt.assertEquals(found, { 'NotChild' })
    scope.vm:publish(declarations, nil)
    scope.vm:flushPublications()
end)
