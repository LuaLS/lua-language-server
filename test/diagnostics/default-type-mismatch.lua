local config = require 'config'
local lang   = require 'language'

TEST [[
---@param a number = <!"not a number"!>
---@param b string = <!42!>
---@param c boolean = <!1!>
---@param d integer = <!"x"!>
---@param e integer = <!1.5!>
---@param f integer = 1.0
---@param g number = 18
---@param h boolean = false
---@param i string = "ok"
---@param j string = 'ok'
---@param k string = [=[ok]=]
local function f(a, b, c, d, e, f, g, h, i, j, k) end
]]

TEST [[
---@param a nil = <!1!>
---@param b nil = nil
---@param c number = nil
---@param d? number = nil
---@param e string? = nil
local function f(a, b, c, d, e) end
]]

TEST [[
---@param a any = "anything"
---@param b unknown = 123
---@param c any = {}
local function f(a, b, c) end
]]

TEST [[
---@param mode "r"|"w" = <!"x"!>
---@param modeOk "r"|"w" = "r"
---@param level 1|2 = <!3!>
---@param levelOk 1|2 = 2
---@param flag true = <!false!>
---@param flagOk true = true
---@param mixed string|number = <!true!>
---@param mixedOk1 string|number = "ok"
---@param mixedOk2 string|number = 1
local function f(mode, modeOk, level, levelOk, flag, flagOk, mixed, mixedOk1, mixedOk2) end
]]

TEST [[
---@alias DefaultTestPort integer
---@alias DefaultTestMode "r" | "w"

---@param port DefaultTestPort = <!"8080"!>
---@param portOk DefaultTestPort = 8080
---@param mode DefaultTestMode = <!"z"!>
---@param modeOk DefaultTestMode = "w"
local function f(port, portOk, mode, modeOk) end
]]

TEST [[
---@enum DefaultTestStatus
local Status = {
    OK  = 200,
    ERR = 500,
}

---@param s1 DefaultTestStatus = <!404!>
---@param s2 DefaultTestStatus = <!"200"!>
---@param s3 DefaultTestStatus = <!{}!>
---@param s4 DefaultTestStatus = 200
local function f(s1, s2, s3, s4) end
]]

TEST [[
---@class DefaultTestUserId : integer
---@class DefaultTestCfg
---@field name string
---@field port integer = 8080

---@param t1 table = <!42!>
---@param t2 table = {}
---@param a1 string[] = <!"bad"!>
---@param a2 string[] = {}
---@param m1 table<string, integer> = <!false!>
---@param m2 table<string, integer> = {}
---@param n1 number = <!{}!>
---@param s1 string = <!{}!>
---@param fn1 fun() = <!{}!>
---@param id1 DefaultTestUserId = <!"bad"!>
---@param id2 DefaultTestUserId = 0
---@param c1 DefaultTestCfg = <!123!>
---@param c2 DefaultTestCfg = {}
local function f(t1, t2, a1, a2, m1, m2, n1, s1, fn1, id1, id2, c1, c2) end
]]

TEST [[
---@generic T
---@param x T = 0
local function unconstrained(x) end

---@generic T : number
---@param x T = <!"bad"!>
---@param y T = 0
local function constrained(x, y) end

---@class DefaultTestBox<T>
---@field value T = 0
local Box = {}

---@param val T = "ok"
function Box:set(val) end

---@param x DefaultTestUndefinedType = 0
local function undef(x) end
]]

TEST [[
---@param a number = math.huge
---@param b string = DEFAULT_NAME
---@param c number = `compute()`
---@param d table = `{ a = 1 }`
---@param e integer = `not_an_int()`
local function f(a, b, c, d, e) end
]]

TEST [[
---@class DefaultTestServer
---@field port integer = <!"bad"!>
---@field host string = <!123!>
---@field retries? integer = 3
---@field ['max-retries'] integer = <!false!>
---@field mode "http"|"https" = "https"
]]

TEST [[
---@type fun(x: number = <!"bad"!>, y: string = "ok", z = 1)
local cb

---@overload fun(name: string, age: integer = <!1.5!>)
---@overload fun(name: string, age: integer = 18)
local function greet(...) end
]]

TEST [[
---@type { port: integer = <!"8080"!>, host: string = "localhost" }
local cfg

---@param opts { mode: "r"|"w" = <!"z"!>, nested: { flag: boolean = <!1!> } } = {}
---@return { ok: boolean = <!"yes"!> }
local function run(opts) end
]]

do
    config.set(nil, 'Lua.type.castNumberToInteger', true)
    local _ <close> = function ()
        config.set(nil, 'Lua.type.castNumberToInteger', false)
    end
    TEST [[
---@param n integer = 1.5
local function f(n) end
]]
end

do
    config.set(nil, 'Lua.type.checkTableShape', true)
    local _ <close> = function ()
        config.set(nil, 'Lua.type.checkTableShape', false)
    end
    TEST [[
---@class DefaultShapeRequired
---@field name string

---@class DefaultShapeOptional
---@field port integer = 8080

---@param a DefaultShapeRequired = <!{}!>
---@param b DefaultShapeOptional = {}
local function f(a, b) end
]]
end

TEST [[
---@diagnostic disable-next-line: default-type-mismatch
---@param age number = "not a number"
local function f(age) end
]]

TEST [[
---@enum(key) DefaultTestKeyEnum
local KeyMap = {
    foo = 1,
    bar = 2,
}

---@class DefaultTestBaseStr : string
---@class DefaultTestChildStr : DefaultTestBaseStr

---@class DefaultTestIndexed
---@field [integer] string = <!123!>

---@type { [string]: integer = <!"bad"!> }
local dict

---@generic T : DefaultTestUndefinedBase
---@param g T = 0
---@param n1 integer = -1
---@param n2 integer = <!-1.5!>
---@param n3 integer = 0xff
---@param n4 -1|0|1 = <!-2!>
---@param n5 -1|0|1 = -1
---@param f1 function = <!"bad"!>
---@param f2 fun() = <!123!>
---@param b1 false = <!true!>
---@param k1 DefaultTestKeyEnum = <!"baz"!>
---@param k2 DefaultTestKeyEnum = "foo"
---@param cs1 DefaultTestChildStr = "ok"
---@param cs2 DefaultTestChildStr = <!123!>
---@param u1 (string|number)? = <!true!>
---@param u2 number? = <!"bad"!>
---@param u3 number? = 42
local function extra(g, n1, n2, n3, n4, n5, f1, f2, b1, k1, k2, cs1, cs2, u1, u2, u3) end
]]

do
    local originLang = lang.id
    local _ <close> = function ()
        lang(originLang)
    end
    for _, localeId in ipairs { 'en-us', 'zh-cn' } do
        lang(localeId)
        TEST [[
---@param age number = <!"not a number"!>
local function f(age) end
]](function (results)
            assert(#results == 1)
            assert(results[1].message:find('Cannot assign default value `string` to `number`.', 1, true),
                results[1].message)
        end)
    end
end
