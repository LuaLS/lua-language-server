local parse = require 'parser'.parse
local vm = ls.vm.create()

---@async
local function check(source, expected)
    local ast = parse(source)
    lt.assertEquals(ast.errors, {}, source)
    vm:publish('hint', ast)
    local target
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' and ast.first[node] then target = ast.first[node] end
    end
    local value, complete = vm:evaluate('hint', assert(target))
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
local soft = annotated('integer | nil~', 'integer | nil~')
assert(ls.vm.canCast(soft, number))
lt.assertEquals(ls.vm.canCast(soft, text), false)
lt.assertEquals(ls.vm.canCast(soft, text, { weakUnion = true }), false)
local nonNil, present, missing = ls.vm.splitNil(soft)
assert(present and missing)
lt.assertEquals(ls.vm.viewValue(nonNil), 'integer')
local all = annotated('string?~', 'string~ | nil~')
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

local filled = [[
local rows = {}
for i = 1, 10000 do
    rows[i] = 42
end
]]
check(filled .. 'return rows[9000]', '42 | nil~')
check(filled .. '---@type integer\nlocal key\nreturn rows[key]', '42 | nil~')
check(filled .. 'local value = rows[3]\nif value == nil then return value end', 'nil')
check(filled .. 'local value = rows[3]\nif not value then return end\nreturn value', '42')
check(filled .. 'if clear then rows[3] = nil end\nreturn rows[3]', '42 | nil')
check(filled .. 'rows[3] = nil\nreturn rows[3]', '42 | nil')
check('local rows = {}\nrows[3] = 42\nrows[3] = nil\nreturn rows[3]', 'nil')
check('local rows = {}\nif flag then rows[1] = 42 end\nreturn rows[1]', '42 | nil~')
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
]], '42 | nil~')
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
