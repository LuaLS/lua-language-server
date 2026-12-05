TEST_FRAME([[
--!include print
--!include setmetatable
print('value')
]], function (_, _, scope)
    local declarations = scope.vm:getDeclarations('global:print')
    assert(declarations)
    local locations = declarations[scope.uri / '__test_include.lua']
    lt.assertEquals(#locations, 1)
    local otherDeclarations = assert(scope.vm:getDeclarations('global:setmetatable'))
    lt.assertEquals(#otherDeclarations[scope.uri / '__test_include.lua'], 1)
end)

TEST_FRAME('', function (_, _, scope)
    lt.assertEquals(scope.vm:getDeclarations('global:print'), nil)
    lt.assertEquals(scope.vm:getDeclarations('global:setmetatable'), nil)
end)

do
    local ok, message = pcall(TEST_FRAME, '--!include missing_include', function () end)
    lt.assertEquals(ok, false)
    assert(message:find('Include file not found: missing_include', 1, true))
end

do
    local ok, message = pcall(TEST_FRAME, '--!include print', function ()
        error('include cleanup test')
    end)
    lt.assertEquals(ok, false)
    assert(message:find('include cleanup test', 1, true))
end

TEST_FRAME('', function (_, _, scope)
    lt.assertEquals(scope.vm:getDeclarations('global:print'), nil)
    lt.assertEquals(ls.file.get(scope.uri / '__test_include.lua'), nil)
end)

TEST_HOVER([[
--!include print
<?print?>('value')
]], {
    'global print: function',
    'function print(...: any)',
})

TEST_FRAME('', function (_, _, scope)
    lt.assertEquals(scope.vm:getDeclarations('global:print'), nil)
end)

TEST_HOVER([[
global answer
answer = 42
print(<?answer?>)
]], 'global answer: 42')

TEST_HOVER([[
---@type string | integer
local value
print(<?value?>)
]], 'local value: string | integer')

TEST_HOVER([[
local source = 1
local value = source
print(<?value?>)
]], 'local value: 1')

-- 声明位置
TEST_HOVER([[
local <?x?> = 1
]], 'local x: 1')

TEST_HOVER([[
<?x?> = 1
]], 'global x: 1')

TEST_HOVER([[
local function <?x?>(a, b)
end
]], {
    'local x: function',
    'function x(a: any, b: any)',
})

TEST_HOVER([[
local <?function?> x(a, b)
end
]], 'function x(a: any, b: any)')

TEST_HOVER([[
local function x(a, b)
end
<?x?>(1, 2)
]], {
    'local x: function',
    'function x(a: any, b: any)',
})

TEST_HOVER([[
function <?x?>(a, b)
end
]], {
    'global x: function',
    'function x(a: any, b: any)',
})

TEST_HOVER([[
function M.<?x?>(a, b)
end
]], {
    'global M.x: function',
    'function M.x(a: any, b: any)',
})

TEST_HOVER([[
function M:<?x?>(a, b)
end
]], {
    'global M.x: function',
    'function M:x(a: any, b: any)',
})

-- 字段读取
TEST_HOVER([[
local t = {}
t.<?x?> = 1
]], '(field) t.x: 1')

TEST_HOVER([[
t = {}
t.<?x?> = 1
]], 'global t.x: 1')

TEST_HOVER([[
t = {
    <?x?> = 1,
}
]], '(field) x: 1')

TEST_HOVER([[
---@type any
local x

print(x.<?y?>)
]], '(field) x.y: any')

TEST_HOVER([[
local mt = {}

function mt:add(a, b)
end

local function init()
    return mt
end

local t = init()
t:<?add?>()
]], {
    '(method) t.add: function',
    'function mt:add(a: any, b: any)',
})

-- 形参
TEST_HOVER([[
local function f(<?a?>, b)
end
]], '(parameter) a: any')

-- vararg 形参与 `...` 解构
TEST_HOVER([[
---@param ... boolean
local function f(<?...?>)
end
]], '(parameter) ...: boolean')

TEST_HOVER([[
---@param ... boolean
local function f(...)
    local <?a?> = ...
end
]], 'local a: boolean')

TEST_HOVER([[
---@param ... boolean
local function f(...)
    local value = <?...?>
end
]], '...: boolean')

TEST_HOVER([[
---@param ... boolean
local function f(...)
    local _, <?x?> = ...
end
]], 'local x: boolean')

TEST_HOVER([[
---@vararg boolean
local function f(...)
    local <?t?> = {...}
end
]], 'local t: boolean[]')

TEST_HOVER([[
---@param ... boolean
local function <?f?>(...)
end
]], {
    'local f: function',
    'function f(...: boolean)',
})

TEST_HOVER([[
local <?t?> = - 1000
]], 'local t: -1000')

TEST_HOVER([[
local <?x?> = 1 << 2
]], 'local x: 4')

TEST_HOVER([[
local function x(a, ...)
end
<?x?>(1, 2, 3)
]], {
    'local x: function',
    'function x(a: any, ...: any)',
})

TEST_HOVER([[
local function f()
    return nil
end
local <?x?> = f()
]], 'local x: nil')

TEST_HOVER([[
---@type string[]
local <?x?>
]], 'local x: string[]')

TEST_HOVER([[
---@type string[]
local t
local <?x?> = t[1]
]], 'local x: string')

TEST_HOVER([[
---@return number
local function f()
end

local <?r?> = f()
]], 'local r: number')

TEST_HOVER([[
---@param x number
---@param y boolean
local function <?f?>(x, y)
end
]], {
    'local f: function',
    'function f(x: number, y: boolean)',
})

TEST_HOVER([[
---@generic T
---@param x T
---@return T
local function f(x)
end

local <?r?> = f(1)
]], 'local r: 1')

TEST_HOVER([[
---@type fun():boolean
local f
local <?r?> = f()
]], 'local r: boolean')

TEST_HOVER([[
obj.<?xxx?>()
]], 'global obj.xxx: any')

TEST_HOVER([[
---@class Class
local mt = {}

---@param t Class
function f(<?t?>)
end
]], '(parameter) t: Class')

TEST_HOVER([[
---@class Class
local mt = {}

---@param t Class
function f(t)
    print(<?t?>)
end
]], '(parameter) t: Class')

TEST_HOVER([[
---@param names string[]
local function f(<?names?>)
end
]], '(parameter) names: string[]')

TEST_HOVER([[
local <?x?> <close> = 1
]], 'local x: 1')

TEST_HOVER([[
local x <close> = 1
print(<?x?>)
]], 'local x: 1')

TEST_HOVER([[
---@class A
---@class B
---@class C

---@return A|B
---@return C
local function <?f?>()
end
]], {
    'local f: function',
    'function f()\n  -> A | B\n  2. C',
})

TEST_HOVER([[
---@type string[]|boolean
local <?x?>
]], 'local x: string[] | boolean')

TEST_HOVER([[
---@type fun(x: number, y: number):boolean
local <?f?>
]], 'local f: function')

TEST_HOVER([[
local function f()
    return ...
end
local <?n?> = f()
]], 'local n: any')

TEST_HOVER([[
---@overload fun(y: boolean)
---@param x number
---@param y boolean
---@param z string
function f(x, y, z) end

print(<?f?>)
]], {
    'global f: function',
    'function f(x: number, y: boolean, z: string)',
    'function f(y: boolean)',
})

TEST_HOVER([[
---@return table first, string? second
local function <?f?>(x, y)
end
]], {
    'local f: function',
    'function f(x: any, y: any)\n  -> first: table\n  2. second: string | nil',
})

TEST_HOVER([[
---@param x? number
local function <?f?>(x)
end
]], {
    'local f: function',
    'function f(x?: number)',
})

TEST_HOVER([[
---@generic T
---@param x T
---@return T
local function <?f?>(x)
end
]], {
    'local f: function',
    'function f<T>(x: T)\n  -> T',
})

TEST_HOVER([[
---@class void

---@param f fun():void
function t(<?f?>) end
]], {
    '(parameter) f: function',
    'function ()\n  -> void',
})

TEST_HOVER([[
---@type fun(a:any, b:any)
local f
local t = {f = f}
t:<?f?>()
]], {
    '(method) t.f: function',
    'function (a: any, b: any)',
})

TEST_HOVER([[
local function <?f?>()
    return nil, nil
end
]], {
    'local f: function',
    'function f()\n  -> nil\n  2. nil',
})

TEST_HOVER([[
---@class ClassA
---@class ClassB

---@type [ClassA, ClassB]
local <?x?>
]], 'local x: [ClassA, ClassB]')

TEST_HOVER([[
---@class Class

---@param k Class
for <?k?> in pairs(t) do
end
]], 'local k: Class')

TEST_HOVER([[
---@class Class

---@param v Class
for k, <?v?> in pairs(t) do
end
]], 'local v: Class')

TEST_HOVER([[
local mt = {}

function mt:test(a, b)
    self:<?test?>()
end
]], {
    '(method) self.test: function',
    'function mt:test(a: any, b: any)',
})

TEST_HOVER([[
---@class A

---@type <?A?>
]], '(class) A')

TEST_HOVER([[
---@alias A string | 'enum1' | 'enum2'

---@type <?A?>
]], '(alias) A 展开为 string | "enum1" | "enum2"')

TEST_HOVER([[
---@alias A string | 'enum1' | 'enum2'

---@type A
local <?t?>
]], 'local t: A')

TEST_HOVER([[
---@type string | 'enum1' | 'enum2'
local <?t?>
]], 'local t: string | "enum1" | "enum2"')

TEST_HOVER([[
local <?t?> = {
    'aaa',
    'bbb',
}
]], 'local t: {\n    [1]: "aaa",\n    [2]: "bbb",\n}')

TEST_HOVER([[
---@type { [string]: string }[]
local t

print(<?t?>.foo)
]], { 'local t: { [string]: string }[]' })

TEST_HOVER([[
---@class A
---@field x fun(): string

---@type table<string, A>
local obj

local x = obj[''].<?x?>()
]], {
    "(field) obj[''].x: function",
    'function ()\n  -> string',
})

TEST_HOVER([[
---@class Class
---@field x number
---@field y number
---@field z string
local <?t?>
]], {
    'local t: Class',
    '(class) Class {\n    x: number,\n    y: number,\n    z: string,\n}',
})

TEST_HOVER([[
---@class Class
local <?x?> = {
    b = 1
}
]], {
    'local x: Class',
    '(class) Class {\n    b: 1,\n}',
})

TEST_HOVER([[
---@class Class
---@field a number
local <?x?> = {
    b = 1
}
]], {
    'local x: Class',
    '(class) Class {\n    a: number,\n    b: 1,\n}',
})

TEST_HOVER([[
---@class C
---@field field any

---@type C
local <?c?>
]], {
    'local c: C',
    '(class) C {\n    field: any,\n}',
})

TEST_HOVER([[
---@class Base
---@field id integer

---@class Child: Base
---@field name string

---@type Child
local <?x?>
]], {
    'local x: Child',
    '(class) Child {\n    name: string,\n    id: integer,\n}',
})

TEST_HOVER([[
local <?obj?> = {}
]], 'local obj: {}')

TEST_HOVER([[
local <?t?> = {
    b = 1,
    c = 2,
    d = 3,
}
local e = t.b
]], 'local t: {\n    b: 1,\n    c: 2,\n    d: 3,\n}')

TEST_HOVER([[
local <?t?> = {
    a = true,
}
local t2 = {
    [t.a] = 1,
}
]], 'local t: { a: true }')

TEST_HOVER([[
local <?t?> = {
    3,
    2,
    1,
}
]], 'local t: {\n    [1]: 3,\n    [2]: 2,\n    [3]: 1,\n}')

TEST_HOVER([[
local <?n?> = table.unpack(t)
]], 'local n: any')

TEST_HOVER([[
local <?t?> = {
    b = 1,
    c = 2,
    d = 3,
}
g.e = t.b
]], 'local t: {\n    b: 1,\n    c: 2,\n    d: 3,\n}')

TEST_HOVER([[
---@return any
function <?f?>()
    ---@type integer
    local a
    return a
end
]], {
    'global f: function',
    'function f()\n  -> any',
})

TEST_HOVER([[
---@return any
function f()
    ---@type integer
    local a
    return a
end

local <?x?> = f()
]], 'local x: any')

TEST_HOVER([[
---@param x? number
---@param y? boolean
---@return table?, string?
local function <?f?>(x, y)
end
]], {
    'local f: function',
    'function f(x?: number, y?: boolean)\n  -> table | nil\n  2. string | nil',
})

TEST_HOVER([[
---@async
local function <?f?>() end
]], {
    'local f: function',
    'async function f()',
})

TEST_HOVER([[
---@return nil
local function <?f?>() end
]], {
    'local f: function',
    'function f()\n  -> nil',
})

TEST_HOVER([[
---@type unknown
local <?t?>
t.a = 1
]], 'local t: unknown')

TEST_HOVER([[
---@return number
local function f() end
local <?u?> = f()
print(u.x)
]], 'local u: number')

TEST_HOVER([[
---@type function
local <?f?>
]], 'local f: function')

TEST_HOVER([[
---@alias uri string

---@type uri
local <?uri?>
]], 'local uri: uri')

TEST_HOVER([[
local function x(a, b)
end
<?x?>()
]], {
    'local x: function',
    'function x(a: any, b: any)',
})

TEST_HOVER([[
t = {
    <?x?> = 1
}
]], '(field) x: 1')

TEST_HOVER([[
local function x(a, ...)
end

<?x?>(1, 2, 3, 4, 5, 6, 7)
]], {
    'local x: function',
    'function x(a: any, ...: any)',
})

TEST_HOVER([[
local <?t?> = {
    [-1] = -1,
    [0]  = 0,
    [1]  = 1,
}
]], 'local t: {\n    [-1]: -1,\n    [0]: 0,\n    [1]: 1,\n}')

TEST_HOVER([[
local <?t?> = {
    a = true
}

local t2 = {
    [t.a] = function () end,
}
]], 'local t: { a: true }')

TEST_HOVER([[
---@class C
---@field field any

---@return C
local function f() end

local <?c?> = f()
]], {
    'local c: C',
    '(class) C {\n    field: any,\n}',
})

TEST_HOVER([[
---@param callback fun(x: integer, ...)
local function f(<?callback?>) end
]], {
    '(parameter) callback: function',
    'function (x: integer, ...: any)',
})

TEST_HOVER([[
---@class Object
---@field a string

---@type Object[]
local t

local <?v?> = t[1]

print(v.a)
]], {
    'local v: Object',
    '(class) Object {\n    a: string,\n}',
})

TEST_HOVER([[
---@class Class
local <?x?> = class()
]], 'local x: Class')

TEST_HOVER([[
---@type async fun()
local <?f?>
]], {
    'local f: function',
    'async function ()',
})

TEST_HOVER([[
---@class A
---@overload fun(x: number): boolean
local <?x?>
]], 'local x: A')

TEST_HOVER([[
---@type A
local <?f?>

---@enum A
local t = {
    x = f,
}
]], 'local f: A')

TEST_HOVER([[
---@type fun():x: number
local <?f?>
]], {
    'local f: function',
    'function ()\n  -> x: number',
})

TEST_HOVER([[
local <?x?> = 1 // 2
]], 'local x: 0')

TEST_HOVER([[
---@type fun(x?: boolean):boolean?
local <?f?>
]], {
    'local f: function',
    'function (x?: boolean)\n  -> boolean | nil',
})

TEST_HOVER([[
---@type fun(x: number, y: number):boolean
local f
local <?r?> = f()
]], 'local r: boolean')

TEST_HOVER([[
---@class Class

---@vararg Class
local function f(...)
    local _, <?x?> = ...
end
f(1, 2, 3)
]], 'local x: Class')

TEST_HOVER([[
---@class Class

---@vararg Class
local function f(...)
    local <?t?> = {...}
end
]], 'local t: Class[]')

TEST_HOVER([[
---@class Class

---@vararg Class
local function f(...)
    local t = {...}
    local <?v?> = t[1]
end
]], 'local v: Class')

TEST_HOVER([[
---@class Class

---@vararg Class
local function f(...)
    local <?t?> = {...}
end
f(1, 2, 3)
]], 'local t: Class[]')

TEST_HOVER([[
---@class Class

---@param ... Class
local function f(...)
    local _, <?x?> = ...
end
f(1, 2, 3)
]], 'local x: Class')

TEST_HOVER([[
---@class Class

---@param ... Class
local function f(...)
    local t = {...}
    local <?v?> = t[1]
end
]], 'local v: Class')

TEST_HOVER([[
---@class Class

---@param ... Class
local function f(...)
    local <?t?> = {...}
end
f(1, 2, 3)
]], 'local t: Class[]')

TEST_HOVER([[
local t = nil
t.<?x?>()
]], '(field) t.x: any')

TEST_HOVER([[
--!include select

local <?n?> = select('#', 1, 2, 3)
]], 'local n: integer')

TEST_HOVER([[
--!include tonumber

local <?n?> = tonumber(3)
]], 'local n: 3')

TEST_HOVER([[
--!include tonumber

local <?n?> = tonumber('10', 16)
]], 'local n: number | nil')

TEST_HOVER([[
---@class c
local t = {}

---@overload fun()
function t.<?f?>() end
]], {
    '(field) t.f: function',
    'function t.f()',
})

TEST_HOVER([[
---@class c
t = {}

---@overload fun()
function t.<?f?>() end
]], {
    'global t.f: function',
    'function t.f()',
})

TEST_HOVER([[
---@class C
---@field x string
local t

---@generic T
---@param v T
---@param message any
---@return T
local function assert(v, message) end

local <?v?> = assert(t)
]], {
    'local v: C',
    '(class) C {\n    x: string,\n}',
})

TEST_HOVER([[
---@class A
---@field private x number
---@field y number
local <?t?>
]], {
    'local t: A',
    '(class) A {\n    x: number,\n    y: number,\n}',
})

TEST_HOVER([[
local x = 1
local y = x
print(<?y?>)
]], 'local y: 1')

TEST_HOVER([[
---@type integer|string|nil
local x
print(x<??>)
]], 'local x: integer | string | nil')

TEST_HOVER([[
local <?t?> = {
    a = 1,
    b = 2,
    c = 3,
}
]], 'local t: {\n    a: 1,\n    b: 2,\n    c: 3,\n}')

TEST_HOVER([[
a.<?b?> = 10 * 60
]], 'global a.b: 600')

TEST_HOVER([[
---@type string|integer
local x
print(x<??>)
]], 'local x: string | integer')

TEST_HOVER([[
---@class A
---@field x string

---@class B: A
---@field x integer
---@field y string

---@type B
local <?t?>
]], {
    'local t: B',
    '(class) B {\n    x: integer,\n    y: string,\n}',
})

---@async
---@param script string
---@param expected string
local function expectLua55Hover(script, expected)
    local hover = TEST_FRAME(script, function (catched, uri)
        ---@diagnostic disable-next-line: await-in-sync
        return ls.feature.hover(uri, catched['?'][1][1])
    end, { ['Lua.runtime.version'] = 'Lua 5.5' })
    lt.assertEquals(hover?.items?[1]?.label, expected, script)
end

expectLua55Hover([[
global answer
answer = 42
print(answer<??>)
]], 'global answer: 42')

expectLua55Hover([[
---@overload fun(...)
function new(...)
	local a = ...
	print(<?a?>)
end
]], 'local a: any')

expectLua55Hover([[
function named(...args)
	print(<?args?>)
end
]], 'local args: { [integer]: any, n: integer }')

TEST_HOVER([[
---@generic T: any[]
---@param t T
---@return ...T
local function unpack(t) end
local <?a?>, <?b?> = unpack(t)
]], 'local a: any')

TEST_HOVER([[
---@class A
local M = {}

---@private
M.x = 0

---@private
function M:init()
    self.x = 1
end

---@type A
local <?a?>
]], 'local a: A')

test.require 'test.feature.hover.types'
