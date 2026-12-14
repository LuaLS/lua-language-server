TEST [[
---@param name string
---@param age? number = 18 User's age
---@param mode? "r"|"w" = "r" # File mode
---@param limit number = math.huge Implicitly optional via default
local function <?addPerson?>(name, age, mode, limit)
end
]]
[[
function addPerson(name: string, age?: number = 18, mode?: "r"|"w" = "r", limit?: number = math.huge)
]]

-- All 4 default value tiers: numbers, strings, booleans, nil, {}, dotted names, backtick code
TEST [=[
---@param a? integer = -1
---@param b? number = 3.14
---@param c? integer = 0xFF
---@param d? number = 1e5
---@param e? string = 'guest'
---@param f? string = [[raw]]
---@param g? boolean = false
---@param h? string = nil
---@param i? table = {}
---@param j? string = Mode.Fast
---@param k? table = `{ a = 1, b = 2 }`
---@param l? number = `os.clock()`
local function <?allTiers?>(a, b, c, d, e, f, g, h, i, j, k, l)
end
]=]
[=[
function allTiers(a?: integer = -1, b?: number = 3.14, c?: integer = 0xFF, d?: number = 1e5, e?: string = 'guest', f?: string = [[raw]], g?: boolean = false, h?: string = nil, i?: table = {}, j?: string = Mode.Fast, k?: table = { a = 1, b = 2 }, l?: number = os.clock())
]=]

-- `?` placed on type instead of param name does not duplicate `?`
TEST [[
---@param age number? = 18
---@param flag boolean = true
local function <?f?>(age, flag)
end
]]
[[
function f(age?: number = 18, flag?: boolean = true)
]]

-- `any` and `nil` param types with defaults
TEST [[
---@param a any = 1
---@param b nil = nil
local function <?f?>(a, b)
end
]]
[[
function f(a?: any = 1, b?: nil = nil)
]]

-- Method hover (: and . forms)
TEST [[
---@class Client
local Client = {}

---@param host? string = "localhost"
---@param port integer = 8080
function Client:connect(host, port)
end

Client:<?connect?>()
]]
[[
(method) Client:connect(host?: string = "localhost", port?: integer = 8080)
]]

TEST [[
---@class Client
local Client = {}

---@param host? string = "localhost"
---@param port integer = 8080
function Client:connect(host, port)
end

Client.<?connect?>(Client)
]]
[[
(method) Client:connect(host?: string = "localhost", port?: integer = 8080)
]]

-- Vararg with invalid default does not render a default
TEST [[
---@param ... number = 18
local function <?f?>(...)
end
]]
[[
function f(...number)
]]

-- Multiline union |> default variant is NOT rendered as `= "r"` in signature
TEST [[
---@param mode? string
---|> "r" # read
---|  "w" # write
local function <?open?>(mode)
end
]]
[[
function open(mode?: string|"r"|"w")
]]

-- Function inheriting param defaults from @type fun(...) and @overload
TEST [[
---@type fun(x: number, y: number = 0): number
local function <?f?>(x, y)
    return x + (y or 0)
end
]] {
    'local f: fun(x: number, y?: number):number',
    [[
function f(x: number, y?: number = 0)
  -> number]],
}

TEST [[
---@type fun(x: number, y: number = 0): number
local <?function?> f(x, y)
    return x + (y or 0)
end
]]
[[
function f(x: number, y?: number = 0)
  -> number
]]

TEST [[
---@overload fun(name: string, age: number = 18)
local function <?addPerson?>(name, age)
end
]]
[[
function addPerson(name: string, age?: number = 18)
]]

-- @param without default inherits default from @overload / @type fun(...) instead of shadowing
TEST [[
---@overload fun(name: string, age: number = 18)
---@param name string
---@param age? number
local function <?addPerson?>(name, age)
end
]]
[[
function addPerson(name: string, age?: number = 18)
]]

TEST [[
---@param x number
---@param y? number
---@type fun(x: number, y: number = 0): number
local <?function?> f(x, y)
    return x + (y or 0)
end
]]
[[
function f(x: number, y?: number = 0)
  -> number
]]

-- @param WITH default explicitly overrides @overload default
TEST [[
---@overload fun(name: string, age: number = 18)
---@param name string
---@param age? number = 21
local function <?addPerson?>(name, age)
end
]]
[[
function addPerson(name: string, age?: number = 21)
]]

-- Conflicting overload defaults -> omit ambiguous default on function hover
TEST [[
---@overload fun(x: number, y: number = 1)
---@overload fun(x: string, y: number = 2)
local function <?f?>(x, y)
end
]]
[[
function f(x: string|number, y?: number)
]]

-- Generic function with default
TEST [[
---@generic T
---@param val T = {}
---@return T
local function <?wrap?>(val)
    return val
end
]]
[[
function wrap(val?: <T> = {})
  -> <T>
]]

TEST [[
---@type fun(x: number, y?: number = 0, z: string = "ok"): number
local <?fn?>
]] {
    'local fn: fun(x: number, y?: number, z?: string):number',
    [[
function fn(x: number, y?: number = 0, z?: string = "ok")
  -> number]],
}

-- `?` on type in fun(...) does not produce double `??`
TEST [[
---@type fun(a: number? = 1, b = 2, c: nil = nil)
local <?fn?>
]] {
    'local fn: fun(a?: number, b?: any, c?: unknown)',
    'function fn(a?: number = 1, b?: any = 2, c?: nil = nil)',
}

-- Vararg function with @overload renders doc.type.function defaults
TEST [[
---@overload fun(name: string)
---@overload fun(name: string, age?: number = 18)
local function <?addPerson?>(...)
end
]] {
    'function addPerson(name: string)',
    'function addPerson(name: string, age?: number = 18)',
}

-- Generic function alias with default
TEST [[
---@alias DefaultFn<T> fun(x: T = 0): T
---@type DefaultFn<number>
local <?fn?>
]] {
    'local fn: DefaultFn<number>',
    [[
function (x?: number = 0)
  -> number]],
}

TEST [[
---@param age? number = 18
local function addPerson(age)
    return <?age?>
end
]]
[[
(parameter) age?: number = 18
]]

TEST [[
---@param limit number = math.huge
local function clamp(<?limit?>)
    return limit
end
]]
[[
(parameter) limit?: number = math.huge
]]

TEST [[
---@param mode? "r"|"w" = "r"
local function open(mode)
    return <?mode?>
end
]]
[[
(parameter) mode?: "r"|"w" = "r"
]]

TEST [[
---@param opts? table = `{ a = 1, b = 2 }`
local function init(opts)
    return <?opts?>
end
]]
[[
(parameter) opts?: table = { a = 1, b = 2 }
]]

-- Parameter with table default AND fields assigned in body keeps `table` type before `= {}`
TEST [[
---@param opts? table = {}
local function init(opts)
    opts.x = 1
    return <?opts?>
end
]]
[[
(parameter) opts?: table = {} {
    x: integer = 1,
}
]]

-- Narrowed parameter inside `if` drops `?` while retaining `= default`
TEST [[
---@param age? number = 18
local function addPerson(age)
    if age then
        return <?age?>
    end
end
]]
[[
(parameter) age: number = 18
]]

-- Reassigned parameter with concrete literal keeps literal (does not duplicate `=`)
TEST [[
---@param age? number = 18
local function addPerson(age)
    age = 20
    return <?age?>
end
]]
[[
(parameter) age: number = 20
]]

-- Parameter captured inside nested closure
TEST [[
---@param age? number = 18
local function makeGetter(age)
    return function ()
        return <?age?>
    end
end
]]
[[
(parameter) age?: number = 18
]]

-- Callback parameter inherits default from fun(...)
TEST [[
---@param cb fun(x: number, y: number = 0)
local function register(cb) end

register(function (x, y)
    return <?y?>
end)
]]
[[
(parameter) y?: number = 0
]]

-- Inherited method override parameter default
TEST [[
---@class BaseSvc
---@field run fun(self: BaseSvc, limit: number = math.huge)
local BaseSvc = {}

---@class SubSvc : BaseSvc
local SubSvc = {}

function SubSvc:run(limit)
    return <?limit?>
end
]]
[[
(parameter) limit?: number = math.huge
]]

-- Parameter with @param (no default) inherits default from @overload and @type fun(...)
TEST [[
---@overload fun(name: string, age: number = 18)
---@param name string
---@param age? number
local function addPerson(name, age)
    return <?age?>
end
]]
[[
(parameter) age?: number = 18
]]

TEST [[
---@param x number
---@param y? number
---@type fun(x: number, y: number = 0): number
local function f(x, y)
    return <?y?>
end
]]
[[
(parameter) y?: number = 0
]]

TEST [[
---@overload fun(name: string, age: number = 18)
---@param name string
---@param age? number = 21
local function addPerson(name, age)
    return <?age?>
end
]]
[[
(parameter) age?: number = 21
]]

-- Multiline union |> does not render `= "r"` on parameter hover
TEST [[
---@param mode? string
---|> "r" # read
---|  "w" # write
local function open(mode)
    return <?mode?>
end
]]
[[
(parameter) mode: (string|"r"|"w")?
]]

TEST [[
---@class Config
---@field host? string = "localhost"
---@field port? integer = 8080 Server port
---@field retries number = 3
---@field [string]? boolean = false

---@type Config
local cfg
local _ = cfg.<?port?>
]]
[[
(field) Config.port?: integer = 8080
]]

TEST [[
---@class Config
---@field retries number = 3

---@type Config
local cfg
local _ = cfg.<?retries?>
]]
[[
(field) Config.retries?: number = 3
]]

TEST [[
---@class Config
---@field [string]? boolean = false

---@type Config
local cfg
local _ = cfg.<?verbose?>
]]
[[
(field) Config.verbose?: boolean = false
]]

-- Inline table type field hover
TEST [[
---@type { timeout?: number = 30, verbose: boolean = false }
local opts
local _ = opts.<?timeout?>
]]
[[
(field) opts.timeout?: number = 30
]]

TEST [[
---@type { timeout?: number = 30, verbose: boolean = false }
local opts
local _ = opts.<?verbose?>
]]
[[
(field) opts.verbose?: boolean = false
]]

-- Field assignment hover shows declared class field default; tablefield literal is NOT clobbered
TEST [[
---@class Config
---@field port integer = 8080

---@type Config
local cfg = {}
cfg.<?port?> = 9000
]]
[[
(field) Config.port?: integer = 8080
]]

TEST [[
---@class Config
---@field port integer = 8080

---@type Config
local cfg = {
    <?port?> = 9000,
}
]]
[[
(field) port?: integer = 8080
]]

-- Global typed with class shows field default
TEST [[
---@class Config
---@field port integer = 8080

---@type Config
GlobalCfg = {}
local _ = GlobalCfg.<?port?>
]]
[[
(global) GlobalCfg.port?: integer = 8080
]]

-- Class inheritance: inherit, override default, override without default
TEST [[
---@class BaseCfg
---@field host string = "localhost"
---@field port integer = 8080
---@field mode string = "dev"

---@class ProdCfg : BaseCfg
---@field port integer = 443
---@field mode string

---@type ProdCfg
local cfg
local _ = cfg.<?host?>
]]
[[
(field) ProdCfg.host?: string = "localhost"
]]

TEST [[
---@class BaseCfg
---@field port integer = 8080

---@class ProdCfg : BaseCfg
---@field port integer = 443

---@type ProdCfg
local cfg
local _ = cfg.<?port?>
]]
[[
(field) ProdCfg.port?: integer = 443
]]

TEST [[
---@class BaseCfg
---@field mode string = "dev"

---@class ProdCfg : BaseCfg
---@field mode string

---@type ProdCfg
local cfg
local _ = cfg.<?mode?>
]]
[[
(field) ProdCfg.mode: string
]]

-- Union of classes: conflicting defaults omit default, matching defaults keep it
TEST [[
---@class CfgA
---@field port integer = 8080
---@class CfgB
---@field port integer = 9090

---@type CfgA | CfgB
local cfg
local _ = cfg.<?port?>
]]
[[
(field) CfgA|CfgB.port: integer?
]]

TEST [[
---@class CfgA
---@field port integer = 8080
---@class CfgB
---@field port integer = 8080

---@type CfgA | CfgB
local cfg
local _ = cfg.<?port?>
]]
[[
(field) CfgA|CfgB.port?: integer = 8080
]]

-- asDocFieldName via @see
TEST [[
---@class Config
---@field port? integer = 8080

---@see <?Config.port?>
]]
[[
(field) Config.port?: integer = 8080
]]

TEST [[
---@class Config
---@field retries number = 3

---@see <?Config.retries?>
]]
[[
(field) Config.retries?: number = 3
]]

TEST [[
---@class Config
---@field port integer? = 8080

---@see <?Config.port?>
]]
[[
(field) Config.port?: integer = 8080
]]

TEST [[
---@class Config
---@field opts? table = `{ a = 1, b = 2 }`

---@see <?Config.opts?>
]]
[[
(field) Config.opts?: table = { a = 1, b = 2 }
]]

TEST [[
---@class Config
---@field host? string = "localhost"
---@field port? integer = 8080 Server port
---@field retries number = 3
---@field required string
---@field [string]? boolean = false

---@type Config
local <?cfg?>
]]
[[
local cfg: Config {
    host?: string = "localhost",
    port?: integer = 8080,
    required: string,
    retries?: number = 3,
    [string]?: boolean = false,
}
]]

-- Inline table type preview with defaults
TEST [[
---@type { timeout?: number = 30, verbose: boolean = false }
local <?opts?>
]]
[[
local opts: { timeout: number, verbose: boolean } {
    timeout?: number = 30,
    verbose?: boolean = false,
}
]]

-- Class with all-numeric defaults stays in hash order (does NOT sort as numeric enum)
TEST [[
---@class Limits
---@field alpha integer = 100
---@field beta integer = 1

---@type Limits
local <?lim?>
]]
[[
local lim: Limits {
    alpha?: integer = 100,
    beta?: integer = 1,
}
]]

-- Runtime literal fields coexist with doc defaults in class table preview without clobbering
TEST [[
---@class Config
---@field host? string = "localhost"
local <?cfg?> = {
    port = 9000,
}
]]
[[
local cfg: Config {
    host?: string = "localhost",
    port: integer = 9000,
}
]]

-- Existing numeric constant/enum table preview keeps numeric sorting (not clobbered)
TEST [[
---@enum Status
local <?Status?> = {
    TIMEOUT = 3,
    OK = 1,
    ERROR = 2,
}
]]
[[
local Status: enum Status {
    OK: integer = 1,
    ERROR: integer = 2,
    TIMEOUT: integer = 3,
}
]]

-- Class inheritance preview: inherit, override default, override without default
TEST [[
---@class BaseCfg
---@field host string = "localhost"
---@field port integer = 8080
---@field mode string = "dev"

---@class ProdCfg : BaseCfg
---@field port integer = 443
---@field mode string

---@type ProdCfg
local <?cfg?>
]]
[[
local cfg: ProdCfg {
    host?: string = "localhost",
    mode: string,
    port?: integer = 443,
}
]]

-- Union of classes preview: matching default kept, conflicting default omitted
TEST [[
---@class CfgA
---@field host string = "localhost"
---@field port integer = 8080

---@class CfgB
---@field host string = "localhost"
---@field port integer = 9090

---@type CfgA | CfgB
local <?cfg?>
]]
[[
local cfg: CfgA|CfgB {
    host?: string = "localhost",
    port?: integer,
}
]]

-- Generic class field hover preserves default
TEST [[
---@class Box<T>
---@field val T = {}

---@type Box<table?>
local b
local _ = b.<?val?>
]]
[[
(field) b.val?: table = {}
]]

-- Long-bracket string `[=[...]=]` default in function hover
TEST [===[
---@param s? string = [=[a, b, [[c]], )]=]
---@param flag boolean = false
---@param empty string = nil
local function <?f?>(s, flag, empty) end
]===]
[===[
function f(s?: string = [=[a, b, [[c]], )]=], flag?: boolean = false, empty?: string = nil)
]===]

-- Class-typed parameter with `= {}` default displays both default and class preview
TEST [[
---@class Cfg
---@field host? string = "localhost"
---@field port integer = 8080

---@param cfg Cfg = {}
local function start(cfg)
    return <?cfg?>
end
]]
[[
(parameter) cfg?: Cfg = {} {
    host?: string = "localhost",
    port?: integer = 8080,
}
]]

-- Function-typed parameter with `= nil` default preserves inner fun(...) defaults
TEST [[
---@param cb? fun(x: number = 0): number = nil
local function run(cb)
    return <?cb?>
end
]] {
    '(parameter) cb?: fun(x?: number):number = nil',
    [[
function (x?: number = 0)
  -> number]],
}

-- Multiline union `---|>` on @field alongside sibling defaulted @field
TEST [[
---@class MultiCfg
---@field mode? string
---|> "r" # read
---|  "w" # write
---@field retries integer = 3

---@type MultiCfg
local <?m?>
]]
[[
local m: MultiCfg {
    mode?: string|"r"|"w",
    retries?: integer = 3,
}
]]

-- Multiline union `---|>` on @param alongside sibling defaulted @param
TEST [[
---@param mode? string
---|> "r" # read
---|  "w" # write
---@param count integer = 10 # retry count
---@param note string = "a, b" plain tail comment
local function <?open?>(mode, count, note) end
]]
[[
function open(mode?: string|"r"|"w", count?: integer = 10, note?: string = "a, b")
]]

-- Inline table type with semicolons, quoted keys, backtick expression, and nested inline table
TEST [[
---@type { timeout?: number = 30; verbose: boolean = false; ['max-retries']: integer = 5; opts?: table = `{ a = 1, b = 2 }`; inner?: { x: number = 1 } = {} }
local <?opts?>
]]
[[
local opts: { timeout: number, verbose: boolean, ['max-retries']: integer, opts: table, inner: { x: number } } {
    inner?: { x: number } = {},
    opts?: table = { a = 1, b = 2 },
    timeout?: number = 30,
    verbose?: boolean = false,
    ['max-retries']?: integer = 5,
}
]]

-- @overload with inline table + backtick default + dotted constant
TEST [[
---@overload fun(opts: { timeout: number = 30 } = `{ timeout = 10 }`, limit: number = math.huge): boolean
local function <?run?>(...) end
]]
[[
function run(opts?: { timeout: number } = { timeout = 10 }, limit?: number = math.huge)
  -> boolean
]]

-- Tail comments with and without `#` (including `=` in comment) render in hover description
do
    local compare = require 'compare'
    local function expectHover(expectedLabel, expectedDesc)
        local expected = ('```lua\n%s\n```\n\n---\n\n%s'):format(expectedLabel, expectedDesc)
        return function (value)
            assert(compare.eq(value, expected))
        end
    end

    TEST [[
---@param age number = 18 User's age (default = 18)
local function f(age)
    return <?age?>
end
]](expectHover('(parameter) age?: number = 18', "User's age (default = 18)"))

    TEST [[
---@param age number = 18 # User's age (a = b)
local function f(age)
    return <?age?>
end
]](expectHover('(parameter) age?: number = 18', "User's age (a = b)"))

    TEST [[
---@class C
---@field port integer = 8080 Server port
---@type C
local c
local _ = c.<?port?>
]](expectHover('(field) C.port?: integer = 8080', 'Server port'))

    TEST [[
---@class C
---@field port integer = 8080 # Server port
---@type C
local c
local _ = c.<?port?>
]](expectHover('(field) C.port?: integer = 8080', 'Server port'))
end
