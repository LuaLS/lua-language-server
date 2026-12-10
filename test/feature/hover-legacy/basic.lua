local config = test.scope.config

-- [MIGRATED] 共享环境函数字段、未初始化局部参数和全局调用的字面量返回见 hover.lua。

-- [MIGRATED] 未知尾调用的返回槽不展示，见 hover.lua。

if false then
    TEST_HOVER [[
function F(a)
end
function F(b)
end
function F(a)
end
<?F?>()
]] {
        'global F: function',
        'function F(a: any)',
    }
end

-- [MIGRATED] self 方法、连续 return 的声明签名、三元素表与浮点重写见 hover.lua。
-- [MIGRATED] 全局及表字段类绑定、显式表类型、联合和别名、全局类接收者及行尾注解见 hover.lua。

-- [MIGRATED] 行尾类型注解不影响下一条声明；未初始化局部现在展示 nil。

-- [MIGRATED] 共享环境无声明的下标读取注解数组时保留元素类，见 hover.lua。

-- [MIGRATED] 注释紧贴局部声明、未初始化局部调用及字符串拼接见 hover.lua。

-- TEST_HOVER [[
-- ---@enum <?A?>
-- local m = {
--     x = 1,
-- }
-- ]]

TEST_HOVER [[
---@class A
---@field private x number
---@field y number

---@type <?A?>
]] {
    '(class) A',
    [[
(class) A {
    y: number,
}
    ]]
}

-- [MIGRATED] 显式类型绑定的局部和全局变量均隐藏私有字段，见 hover.lua。

TEST_HOVER [[
---@class A
---@field private x number
---@field y number
<?t?> = {}
]] {
    'global t: A',
    [[
(class) A {
    x: number,
    y: number,
}
    ]],
}

TEST_HOVER [[
---@class A
---@field private x number
---@field protected y number
---@field z number

---@type A
local <?t?>
]] {
    'local t: A',
    [[
(class) A {
    z: number,
}
    ]]
}

TEST_HOVER [[
---@class A
local mt = {}

---@private
function mt:init()
end

---@protected
function mt:update()
end

function mt:get()
end

print(<?mt?>)
]] {
    'local mt: A',
    [[
(class) A {
    get: function,
    init: function,
    update: function,
}
    ]],
}

TEST_HOVER [[
---@class A
local mt = {}

---@private
function mt:init()
end

---@protected
function mt:update()
end

function mt:get()
end

---@type A
local <?obj?>
]] {
    'local obj: A',
    [[
(class) A {
    get: function,
}
    ]],
}

TEST_HOVER [[
---@class A
local mt = {}

---@private
function mt:init()
end

---@protected
function mt:update()
end

function mt:get()
end

---@class B: A
local <?obj?>
]] {
    'local obj: B',
    [[
(class) B {
    get: function,
    update: function,
}
    ]],
}

TEST_HOVER [[
---@class A
local mt = {}

---@private
function mt:init()
end

---@protected
function mt:update()
end

function mt:get()
end

---@class B: A

---@type B
local <?obj?>
]] {
    'local obj: B',
    [[
(class) B {
    get: function,
}
    ]],
}

TEST_HOVER [[
---@class A
local mt = {}

---@private
function mt:init()
end

---@protected
function mt:update()
end

function mt:get()
end

---@class B: A
---@field private x number
local <?obj?>
]] {
    'local obj: B',
    [[
(class) B {
    get: function,
    update: function,
    x: number,
}
    ]],
}

TEST_HOVER [[
---@class A
---@field x number

---@see <?A.x?>
]] [[
(field) A.x: number
]]

-- [MIGRATED] 读点的字符串键、常量表达式键见 hover.lua。

TEST_HOVER [[
---@param a number
---@param b string
---@param ... boolean
function <?f?>(a, b, ...args)
end
]] {
    'global f: function',
    'function f(a: number, b: string, ...args: boolean)',
}

-- [MIGRATED] 局部子类声明保留自身字段，隐藏继承的私有字段，见 hover.lua。

-- @class A ... @class B: A @field private a @type B local t (private hidden)
TEST_HOVER [[
---@class A
---@field private x number
---@field protected y number
---@field z number

---@class B: A
---@field private a number

---@type B
local <?t?>
]] {
    'local t: B',
    [[
(class) B {
    z: number,
}
    ]],
}

if false then
    TEST_HOVER [[
local y
if X then
    y = true
else
    y = false
end

local bool = y

bool = bool and y

if bool then
end

print(<?bool?>)
]] [[
local bool: false | boolean
]]
end

-- @type 'a' local s hover
TEST_HOVER [[
---@type 'a'
local <?s?>
]] [[
local s: 'a'
]]

-- @class A / mt.x=1 mt.y=true / @type A local t hover
TEST_HOVER [[
---@class A
local mt

---@type integer
mt.x = 1

mt.y = true

---@type A
local <?t?>
]] {
    'local t: A',
    [[
(class) A {
    x: integer,
    y: true,
}
    ]],
}

-- [MIGRATED] 变参参数后的固定返回前缀见 hover.lua。

TEST_HOVER [[
---@param ... boolean
---@return ...
local function <?f?>(...) end
]] {
    'local f: function',
    [[
function f(...: boolean)
  -> ...: unknown
]],
}

TEST_HOVER [[
---@generic T: any[]
---@param ...T any
---@return T & { n: integer }
local function <?pack?>(...) end
]] {
    'local pack: function',
    [[
function pack<T:any[]>(...T: any)
  -> { n: integer } & T
]],
}

TEST_HOVER [[
---@generic T: any[]
---@param ...T any
---@return T & { n: integer }
local function pack(...) end
local <?t?> = pack(1, 'a')
]] {
    [[
local t: {
    [1]: 1,
    [2]: 'a',
    n: integer,
}
]],
}

TEST_HOVER [[
---@param ...T any
---@return T & { n: integer }
local function <?pack?>(...) end
]] {
    'local pack: function',
    [[
function pack(...T: any)
  -> { n: integer } & T
]],
}

TEST_HOVER [[
---@param ...T any
---@return T & { n: integer }
local function pack(...) end
local <?t?> = pack(1, 'a')
]] {
    [[
local t: {
    [1]: 1,
    [2]: 'a',
    n: integer,
}
]],
}

TEST_HOVER [[
---@generic T: any[]
---@param t T
---@return ...T
local function <?unpack?>(t) end
]] {
    'local unpack: function',
    [[
function unpack<T:any[]>(t: T)
  -> ...T
]],
}

TEST_HOVER [[
---@param ... boolean
---@return ... number
local function <?f?>(...) end
]] {
    'local f: function',
    [[
function f(...: boolean)
  -> ...: number
]],
}

TEST_HOVER [[
---@return ... any
local function <?f?>() end
]] {
    'local f: function',
    [[
function f()
  -> ...: any
]],
}

TEST_HOVER [[
---@generic T: any[]
---@param t T
---@return ...T
local function unpack(t) end
local a, b = unpack({ 1, 'a' })
print(a<??>)
]] 'local a: 1'

TEST_HOVER [[
--!include tablepack

local <?t?> = table.pack(1, 2, 3)
]] {
    [[
local t: {
    [1]: 1,
    [2]: 2,
    [3]: 3,
    n: integer,
}
]],
}

-- [MIGRATED] 表解包返回槽、真值重载和变参返回槽见 hover.lua。

if false then
    TEST_HOVER [[
---@overload fun<T: truly, R: any[]>(v: T, ...R): T, ...R
---@overload fun(v: falsy, msg: any, ...): never
---@narrow v
local function assert_(v, ...) end

---@type integer|string|nil
local v
assert_(v)
print(v<??>)
]] 'local v: integer | string'
end

TEST_HOVER [[
--!include select

local x, y = select(2, 'a', 'b')
print(y<??>)
]] 'local y: \'b\''

TEST_HOVER [[
--!include tableremove

local <?v?> = table.remove({ 1, 2, 3 })
]] 'local v: 1 | 2 | 3'

TEST_HOVER [[
--!include tablemove

local t = { a = 1 }
local <?r?> = table.move(t, 1, 2, 1)
]] 'local r: { a: 1 }'

TEST_HOVER [[
--!include mathmaxmin

local <?m?> = math.max(1, 2, 3)
]] 'local m: 1'

TEST_HOVER [[
--!include mathmaxmin

local <?m?> = math.max(1.5, 2)
]] 'local m: 1.5'

TEST_HOVER [[
--!include pcall

local function f()
    return 1, 'a'
end
local ok, a, b = pcall(f)
print(ok<??>)
]] 'local ok: boolean'

TEST_HOVER [[
--!include pcall

local function f()
    return 1, 'a'
end
local ok, a, b = pcall(f)
print(a<??>)
]] 'local a: 1 | string'

TEST_HOVER [[
--!include pcall

local function f()
    return 1, 'a'
end
local ok, a, b = pcall(f)
print(b<??>)
]] 'local b: \'a\' | nil'

TEST_HOVER [[
--!include pcall

local function f()
    return 1, 'a'
end
local function msgh(err) end
local ok, a, b = xpcall(f, msgh)
print(a<??>)
]] 'local a: 1 | string'

TEST_HOVER [[
--!include cowrap

local function f()
    return 1, 'a'
end
local co = coroutine.wrap(f)
local x, y = co()
print(x<??>)
]] 'local x: 1'

TEST_HOVER [[
--!include osdate

local <?d?> = os.date("*t")
]] 'local d: osdate'

TEST_HOVER [[
--!include osdate

local <?d?> = os.date("%Y")
]] 'local d: string | nil'

TEST_HOVER [[
---@type fun(...: boolean):...: number
local <?f?>
]] {
    'local f: function',
    [[
function (...: boolean)
  -> ...: number
    ]],
}

-- [MIGRATED] 两个具名返回槽及零、一、两个实参处的重载签名见 hover.lua。

TEST_HOVER [[
---@class MyClass
local MyClass = {
    a = 1
}

function MyClass:Test()
    <?self?>
end
]] {
    '(self) self: MyClass',
    [[
(class) MyClass {
    Test: function,
    a: 1,
}
    ]],
}

-- [MIGRATED] 已知尾调用的三个字面量返回槽见 hover.lua。

-- [MIGRATED] 多行函数声明按主人确认的 number 参数类型验证，见 hover.lua。

TEST_HOVER [[
---@class A
---@field x string

---@class B: A
---@field y string

---@type B
local <?t?>
]] {
    'local t: B',
    [[
(class) B {
    x: string,
    y: string,
}
    ]],
}

TEST_HOVER [[
local <?x?>
local function f()
    x
end
]] 'local x: any'

TEST_HOVER [[
local x
local function f()
    <?x?>
end
]] [[
(upvalue) x: any
]]


TEST_HOVER [[
--!include unary

local t = {
    x   = 1,
    [1] = 'x',
}

local <?x?> = t[#t]
]] [[
local x: 'x'
]]

-- [MIGRATED] 嵌套表中读取含数字和字符串键的局部表见 hover.lua。

-- [MIGRATED] 具名表字段按已确认的名称顺序展示，见 hover.lua。

TEST_HOVER [[
---@async
x({}, <?function?> () end)
]] [[
async function ()
]]

TEST_HOVER [[
local <?t?> = {}
t.a = 1
t.a = true
]] [[
local t: { a: 1 | true }
]]

TEST_HOVER [[
local <?t?> = {
    a = 1,
    [1] = 1,
    [true] = 1,
    [5.5] = 1,
    [{}] = 1,
    [function () end] = 1,
    ["b"] = 1,
    ["012"] = 1,
}
]] [[
local t: {
    [1]: 1,
    [5.5]: 1,
    ["012"]: 1,
    a: 1,
    ["b"]: 1,
    [true]: 1,
    [function]: 1,
    [table]: 1,
}
]]

TEST_HOVER [[
local mt = {}
mt.__index = {}

function mt:test(a, b)
    self:<?test?>()
end
]] {
    '(method) mt.test: function',
    'function mt:test(a: any, b: any)',
}

TEST_HOVER [[
local <?t?> = {
    b = 1,
    c = 2,
    d = 3,
    a = 4,
    s = 5,
    y = 6,
    z = 7,
    q = 8,
    g = 9,
    p = 10,
    l = 11,
}
]] [[
local t: {
    b: 1,
    c: 2,
    d: 3,
    a: 4,
    s: 5,
    y: 6,
    z: 7,
    q: 8,
    g: 9,
    p: 10,
    l: 11,
}
]]

TEST_HOVER [[
local s = <?'abc中文'?>
]] [[9 个字节，5 个字符]]

TEST_HOVER [[
local n = <?0xff?>
]] '255'

TEST_HOVER [[
local <?x?> = '\a'
]] [[local x: '\007']]

TEST_HOVER [[
---@generic K, V
---@param t table<K, V>
---@return K
---@return V
local function next(t) end

---@type table<string, boolean>
local t
local k, v = next(<?t?>)
]] [[
local t: table<string, boolean>
]]

TEST_HOVER [[
---@class A
---@class B: A
---@class C: B
---@class D: C
---@class E: D
local m

function m:f()
    return <?self?>
end
]] {
    '(self) self: E',
    [[
(class) E {
    f: function,
}
    ]],
}

-- [MIGRATED] 三字段显式记录的悬浮见 hover.lua。

TEST_HOVER [[
function f1.f2.<?f3?>() end
]] {
    'global f1.f2.f3: function',
    'function f1.f2.f3()',
}

-- [MIGRATED] 列表项、显式数字键覆盖和字符串键混合的表形状见 hover.lua。

TEST_HOVER [[
local type
w2l:get_default()[<?type?>]
]] 'local type: any'

TEST_HOVER [[
<?a?>.b = 10 * 60
]] [[
global a: { b: 600 }
]]

TEST_HOVER [[
a.<?b?>.c = 1 * 1
]] [[
global a.b: { c: 1 }
]]

-- [MIGRATED] 三字段元表对象的悬浮见 hover.lua。

TEST_HOVER [[
--!include setmetatable
local mt = {}
mt.__index = mt
mt.__name = 'obj'

function mt:remove()
end

local <?self?> = setmetatable({
    id = 1,
}, mt)
]] [[
local self: {
    id: 1,
    remove: function,
    __index: { ... },
    __name: 'obj',
}]]

TEST_HOVER [[
--!include setmetatable
local mt = {}
mt.__index = mt

function mt:init(a, b, c)
    return
end

local obj = setmetatable({}, mt)

obj:<?init?>(1, '测试')
]] {
    '(method) obj.init: function',
    'function mt:init(a: any, b: any, c: any)',
}

TEST_HOVER [[
--!include setmetatable
local mt = {}
mt.__index = mt

function mt:init(a, b, c)
    return {}
end

local obj = setmetatable({}, mt)

obj:<?init?>(1, '测试')
]] {
    '(method) obj.init: function',
[[
function mt:init(a: any, b: any, c: any)
  -> {}
]]
    }

TEST_HOVER [[
--!include setmetatable
local mt = {}
mt.__index = mt

function mt:init(a, b, c)
    return {}
end

local obj = setmetatable({}, mt)

obj:init(1, '测试')
obj.<?init?>(obj, 1, '测试')
]] {
    '(field) obj.init: function',
[[
function mt:init(a: any, b: any, c: any)
  -> {}
]]
    }
