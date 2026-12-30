local parse = require 'parser'.parse
local vm = ls.vm.create()

---@async
local function check(source, expected, options)
    local ast = parse(source, options)
    lt.assertEquals(ast.errors, {}, source)
    vm:publish('hint', ast)
    local target
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' and ast.first[node] then target = ast.first[node] end
    end
    local value, complete = vm:evaluate('hint', assert(target))
    if expected == false then
        lt.assertEquals(complete, false, source)
        return
    end
    lt.assertEquals(complete, true, source)
    lt.assertEquals(ls.vm.viewValue(value), expected, source)
    return value
end

---@async
local function annotated(text, expected)
    return check('---@type ' .. text .. '\nlocal value\nreturn value', expected)
end

local maybeNil = annotated('nil~', 'nil~')
lt.assertEquals(ls.vm.valueType(maybeNil), 'nil')
assert(rawequal(maybeNil, ls.vm.speculate(nil)))
local node = ls.vm.wrapCustomNode(nil)
assert(rawequal(maybeNil, ls.vm.unwrapCustomNode(node:maybe())))
lt.assertEquals(ls.vm.unwrapCustomNode(node), nil)

local number = ls.vm.typeValue('integer')
local text = ls.vm.typeValue('string')
local soft = annotated('integer | nil~', 'integer?~')
assert(ls.vm.canCast(soft, number))
lt.assertEquals(ls.vm.canCast(soft, text), false)
lt.assertEquals(ls.vm.canCast(soft, text, { weakUnion = true }), false)
local nonNil, present, missing = ls.vm.splitNil(soft)
assert(present and missing)
lt.assertEquals(ls.vm.viewValue(nonNil), 'integer')
local known = annotated('string?~', 'string?~')
assert(ls.vm.canCast(known, text))
lt.assertEquals(ls.vm.canCast(known, number), false)
lt.assertEquals(ls.vm.viewBoundValue(known), 'string | nil~')
annotated('string?~ | nil', 'string | nil')
annotated('string?~[]', 'string?~[]')
annotated('string[]?~', 'string[]?~')
annotated('(string | integer)?~', '(string | integer)?~')
annotated('string? ~', '(string?)~')
local all = annotated('(string?)~', '(string?)~')
assert(ls.vm.canCast(all, number))
local optional = annotated('string~?', 'string~ | nil')
lt.assertEquals(ls.vm.canCast(optional, number), false)
annotated('string~ | string', 'string')
annotated('string | string~', 'string')
annotated('integer | nil~ | nil', 'integer | nil')
annotated('nil | nil~', 'nil')
annotated('(string | false)~', 'string~ | false~')
annotated('string~[]', 'string~[]')
annotated('string[]~', 'string[]~')
annotated('1~ | 2~ | 1', '1 | 2~')
annotated('false~ | false', 'false')
check([[
---@type (fun(): integer) | nil~
local f
return f()
]], 'integer')

check([[
---@alias MaybeValue<T> T?~
---@type MaybeValue<integer>
local x
return x
]], 'MaybeValue<integer>')
check([[
---@alias(transparent) MaybeValue<T> T?~
---@type MaybeValue<integer>
local x
return x
]], 'integer?~')
check([[
---@alias unit-id integer
---@type unit-id?~
local id
return id
]], 'unit-id?~')

local filled = [[
local rows = {}
for i = 1, 10000 do
    rows[i] = 42
end
]]
check(filled .. 'return rows[9000]', '42?~')
check(filled .. '---@type integer\nlocal key\nreturn rows[key]', '42?~')
check(filled .. 'local value = rows[3]\nif value == nil then return value end', 'nil')
check(filled .. 'local value = rows[3]\nif not value then return end\nreturn value', '42')
check(filled .. 'if clear then rows[3] = nil end\nreturn rows[3]', '42 | nil')
check(filled .. 'rows[3] = nil\nreturn rows[3]', '42 | nil')
check('local rows = {}\nrows[3] = 42\nrows[3] = nil\nreturn rows[3]', 'nil')
check('local rows = {}\nif flag then rows[1] = 42 end\nreturn rows[1]', '42?~')
check('local rows = {}\nrows[1] = 42\nreturn rows[1]', '42')
check('local rows = {}\nreturn rows[1]', 'nil')
check('local rows = { nil }\nif flag then rows[1] = 42 end\nreturn rows[1]', '42 | nil')
check([[
---@type integer
local key
local rows = { 42 }
for i = 1, 10 do rows[i] = 42 end
return rows[key]
]], '42')
check([[
---@type integer
local key
local rows = {}
if flag then rows[1] = 42 end
return rows[key]
]], '42?~')
check('---@type integer\nlocal i\nlocal rows = {}\nrows[i] = 42\nreturn rows[i]', '42')
check('---@type integer[]\nlocal rows\nreturn rows[1]', 'integer')
check('---@type integer?[]\nlocal rows\nreturn rows[1]', 'integer | nil')
for _, key in ipairs { '0', '-1', '1.5', '"name"' } do
    check('local t = {}\nif flag then t[' .. key .. '] = 42 end\nreturn t[' .. key .. ']', '42 | nil')
end

local large = ls.vm.createUnion()
large:add(maybeNil)
for i = 1, 64 do large:add(ls.vm.speculate(i)) end
for i = 64, 1, -1 do
    large:add(i)
    large:add(ls.vm.speculate(i))
    lt.assertEquals(large[i+1], i)
end
lt.assertEquals(large.n, 65)
check([[
---@type integer | nil~
local n
if n == nil then return n end
]], 'nil')
check([[
---@type integer | nil~
local n
if not n then return end
return n
]], 'integer')
check([[
---@type string | false~
local v
if v then return end
return v
]], 'false')
check([[
---@type string~
local v
return v and 1
]], '(false~ | 1)?~')
check([[
---@type (string?)~
local v
return v and 1
]], '1?~')
check([[
---@type string~ | false
local v
return v and 1
]], 'false | 1')
check([[
---@type string~ | nil
local v
return v and 1
]], 'nil | 1')
check([[
---@alias Result integer | nil
---@type Result~
local n
if n == nil then return end
return n
]], 'integer~')
check([[
---@generic T
---@param x T
---@return T~
local function hint(x) end
return hint(1)
]], '1~')

local methods = [[
---@class string
---@field repeatText fun(self: string, count: integer): string
---@field visit fun(self: string, fn: fun(piece: string)): integer
]]
check(methods .. [[
---@type string | nil~
local v
return v:repeatText(2)
]], 'string')
check(methods .. [[
local function f(s)
    s:repeatText(1)
    return s
end
]], 'string~')
check(methods .. [[
local function f(s)
    return s:repeatText(1):repeatText(2)
end
]], 'string~')
check(methods .. [[
local function f(s)
    s:visit(function(piece) return piece end)
end
]], 'string~')
check(methods .. [[
---@param s any
local function f(s)
    s:repeatText(1)
    return s
end
]], 'any')
check(methods .. [[
---@class number
---@field repeatText fun(self: number, count: integer): number
local function f(s)
    s:repeatText(1)
    return s
end
]], 'any')
check(methods .. [[
local function f(s)
    s:repeatText(1)
    return s
end
f(1)
]], '1')
check(methods .. [[
local function f(s)
    s:repeatText(1)
    s:visit(function() end)
    return s
end
f(item.text)
f('ab')
]], 'string~')
check(methods .. [[
local function f(s)
    s:repeatText(1)
    return s
end
f(1)
f(2)
]], 'integer')
check(methods .. [[
---@type any
local arg
local function f(s)
    s:repeatText(1)
    return s
end
f(arg)
]], 'string~')
local reader = parse([[
local function f(s)
    s:repeatText(1)
    return s
end
]])
vm:publish('hint', reader)
---@async
local function readReceiver()
    for node, kind in ipairs(reader.kind) do
        if kind == 'return' then
            local value, complete = vm:evaluate('hint', reader.first[node])
            assert(complete)
            return ls.vm.viewValue(value)
        end
    end
end
lt.assertEquals(readReceiver(), 'any')
vm:publish('methods', parse(methods))
lt.assertEquals(readReceiver(), 'string~')
vm:publish('methods', nil)
lt.assertEquals(readReceiver(), 'any')

local changes = [[
---@param (mutable) a integer[]
local function clear(a) end
---@type integer[]
local a
clear(a)
]]
check(changes .. 'return a[1]', 'integer?~')
check(changes .. 'if #a > 0 then return a[1] end', 'integer')
check(changes .. 'if #a > 0 then return a[2] end', 'integer?~')
check(changes .. '---@type integer\nlocal i\nif #a > 0 then return a[i] end', 'integer?~')
check(changes .. 'if a[1] then return a[1] end', 'integer')
check(changes .. 'return a', 'integer[]')
check([[
---@type fun((mutable) list: integer?[])
local clear
---@type integer?[]
local a
clear(a)
if #a > 0 then return a[1] end
]], 'integer | nil')

local function fieldAfter(action)
    return [[
---@param (mutable) value table
local function change(value) end
---@param (readonly) value table
local function observe(value) end
---@type { item?: string }
local t
if not t.item then return end
]] .. action .. '\nreturn t.item'
end
check(fieldAfter('unknown(t)'), 'string')
check(fieldAfter('observe(t)'), 'string')
check(fieldAfter('change(t)'), 'string | nil')
check(fieldAfter('local other = t; change(other)'), 'string | nil')
check(fieldAfter('if enabled then change(t) end'), 'string | nil')
check(fieldAfter('change(t); if not t.item then return end'), 'string')
check(fieldAfter('local other = {}; change(other)'), 'string')

check(fieldAfter([[
---@overload fun(t: table, key: 'one')
---@overload fun((mutable) t: table, key: 'two')
local function apply(t, key) end
apply(t, 'two')
]]), 'string | nil')
check(fieldAfter([[
---@param (mutable) ... table
local function apply(...) end
apply({}, t)
]]), 'string | nil')
check(fieldAfter([[
---@param (mutable) t table
---@writes t: { other: true }
local function apply(t) end
apply(t)
]]), 'string')

check(fieldAfter([[
local lib = {}
---@param (mutable) v table
function lib:modify(v) end
lib:modify(t)
]]), 'string | nil')
check(fieldAfter([[
---@type fun((mutable) t: table)
local perform
perform(t)
]]), 'string | nil')
check(fieldAfter([[
---@type fun((mutable) t: table)
local perform
perform(t)
t.item = 'ok'
]]), 'string')
check(fieldAfter([[
---@param v any
---@narrow v
local function ensure(v) end
change(t)
ensure(t.item)
]]), 'string')

check(fieldAfter([[
---@param v any
---@narrow v
local function ensure(v) end
ensure(t.item)
change(t)
]]), 'string | nil')

local client = [[
---@type { item?: string }
local t
if not t.item then return end
update(t)
return t.item
]]
for _, attr in ipairs { '(readonly) ', '(mutable) ', '' } do
    vm:publish('lib', parse('---@param ' .. attr .. 't table\nfunction update(t) end'))
    check(client, attr == '(mutable) ' and 'string | nil' or 'string')
end
vm:publish('lib', parse([[
---@param v any
---@narrow v
function ensure(v) end
]]))
check(fieldAfter('change(t); ensure(t.item)'), 'string')
check(fieldAfter('ensure(t.item); change(t)'), 'string | nil')
check(fieldAfter('change(t); ensure(t.item); change(t)'), 'string | nil')

check([[
---@class Owner
---@field item? string
local Owner = {}
---@param (mutable) self Owner
function Owner:clear() end
---@param t Owner
local function read(t)
    if not t.item then return end
    t:clear()
    return t.item
end
]], 'string | nil')

local function flagAfter(action)
    return [[
---@type { flag?: boolean }
local t
if not t.flag then return end
]] .. action .. '\nreturn t.flag'
end
check(flagAfter('unknown(t)'), 'true')
check(flagAfter('---@type fun((readonly) t: table)\nlocal observe\nobserve(t)'), 'true')
check(flagAfter('---@type fun((mutable) t: table)\nlocal change\nchange(t)'), 'boolean | nil')

check([[
---@type { active: true, value: string } | { active: false, value: integer }
local t
---@param (mutable) t table
local function reset(t) end
if not t.active then return end
reset(t)
return t.value
]], 'string | integer')

check([[
---@type { state: 'on', value: string } | { state: 'off', value: integer }
local t
---@param (mutable) t table
local function reset(t) end
if t.state ~= 'on' then return end
reset(t)
return t.value
]], 'string | integer')

check([[
---@type { state: 'on', value: string } | { state: 'off', value: integer }
local t
---@param (mutable) t table
local function reset(t) end
if t.state ~= 'on' then return end
reset(t)
if t.state == 'off' then return t.value end
]], 'integer')

do
    local children = [[
---@class Widget
local Widget = {}
---@param name string
---@return Widget
function Widget:child(name) end
---@class Panel
local Panel = {}
---@param name? string
---@return Widget?
function Panel:child(name) end
]]
    local read = [[
local function lookup(root)
    local child = root:child('title')
    return child
end
]]
    check(children .. read, '(Widget?)~')
    check(children .. read:gsub('return child', 'return root'), 'any')
    check(children .. read:gsub("'title'", '123'), false)
    check(children .. read:gsub("'title'", ''), false)
    check(children .. read:gsub("'title'", "'title', false"), false)
    check(children .. read:gsub('root:child', 'root?:child'), false, { nonstandardSymbols = { '?:' } })
    check(children .. read:gsub("'title'", 'missing()'), false)
    check(children .. read:gsub('root:child', 'missing:child'), false)
    check(children .. read:gsub('root:child', 'lookup(root):child'), false)
    check(children:gsub('Widget%?', 'Widget | false') .. read, false)
    check(children:gsub('Widget%?', 'Widget, ...string') .. read, false)
    check(children:gsub('Widget%?', 'Panel') .. read, false)
    check(children:gsub('Widget%?', 'string') .. read, false)
    check(children:gsub('Widget%?', 'any') .. read, false)
    check(children:gsub('Widget%?', 'Widget, string') .. read, false)
    check(children:gsub('Widget%?', 'Widget') .. read, 'Widget~')
    check(children:gsub('return Widget%?', 'generic T\n---@return T') .. read, false)
    check(children:gsub('return Widget%?', 'overload fun(name: integer): Panel\n---@return Widget?') .. read, false)
    check(children:gsub('%-%-%-@return Widget%?\n', '') .. read, false)
    check(children .. 'local other = {}\nfunction other:child(s) end\n' .. read, false)
    check(children .. '---@param root unknown\n' .. read, false)
    check(children .. read:gsub('root:child', 'root.child'), false)
    local crowd = children
    for i = 1, 31 do
        crowd = crowd .. ([[
---@class ViewINDEX
local ViewINDEX = {}
---@param name string
---@return Widget
function ViewINDEX:child(name) end
]]):gsub('INDEX', tostring(i))
    end
    check(crowd .. read, false)
    local fallback = [[
---@param default Widget
local function lookup(input, default)
    local root = input or default
    local child = root:child('title')
    return child
end
]]
    check(children .. fallback, '(Widget?)~')
    check(children .. fallback:gsub('return child', 'return root'), 'truly | Widget')
    check(children .. fallback:gsub('default Widget', 'default number'), false)
    check(children .. '---@class Unrelated\nlocal Unrelated = {}\n' .. fallback:gsub('default Widget', 'default Unrelated'), false)
    check(children .. '---@param input unknown\n' .. fallback, false)
    check(children .. fallback:gsub("'title'", 'false'), false)
    check(children .. '---@param root Widget\n' .. read, 'Widget')
    check(children .. '---@param root Panel\n' .. read, 'Widget | nil')
end

local target = [[
---@type { kind: 'point', handle: integer } | { kind: 'unit', handle: string }
local t
---@param (mutable) t table
local function reset(t) end
if t.kind ~= 'point' then return end
]]
check(target .. 'local h = height(10)\nreturn t.handle', 'integer')
check(target .. 'local h, id = height(10), t.handle\nreturn id', 'integer')
check(target .. 'local h, id = reset(t), t.handle\nreturn id', 'integer | string')
