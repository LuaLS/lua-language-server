-- Default value signature help tests

-- Basic @param defaults (explicit `?` and omitted `?`)
TEST [[
---@param name string
---@param age? number = 18 User's age
---@param mode? "r"|"w" = "r" # File mode
---@param limit number = math.huge
local function addPerson(name, age, mode, limit) end

addPerson("Ada", <??>)
]]
{
    'function addPerson(name: string, <!age?: number = 18!>, mode?: "r"|"w" = "r", limit?: number = math.huge)',
}

TEST [[
---@param name string
---@param age? number = 18
---@param mode? "r"|"w" = "r"
---@param limit number = math.huge
local function addPerson(name, age, mode, limit) end

addPerson("Ada", 30, "w", <??>)
]]
{
    'function addPerson(name: string, age?: number = 18, mode?: "r"|"w" = "r", <!limit?: number = math.huge!>)',
}

-- @type fun(...) and @overload fun(...) with defaults
TEST [[
---@type fun(x: number, y?: number = 0): number
local fn

fn(1, <??>)
]]
{
    'function fn(x: number, <!y?: number = 0!>)',
}

TEST [[
---@overload fun(name: string)
---@overload fun(name: string, age?: number = 18)
local function addPerson(...) end

addPerson("Ada", <??>)
]]
{
    'function addPerson(name: string, <!age?: number = 18!>)',
}

-- Method call with defaults
TEST [[
---@class Client
---@field request fun(self: self, path: string, retries: integer = 3)

---@type Client
local c

c:request("/api", <??>)
]]
{
    '(method) (path: string, <!retries?: integer = 3!>)',
}

-- Comma inside double-quoted string default must NOT split parameter labels
TEST [[
---@param sep? string = "a, b"
---@param count? integer = 2
local function join(sep, count) end

join(<??>)
]]
{
    'function join(<!sep?: string = "a, b"!>, count?: integer = 2)',
}

TEST [[
---@param sep? string = "a, b"
---@param count? integer = 2
local function join(sep, count) end

join(",", <??>)
]]
{
    'function join(sep?: string = "a, b", <!count?: integer = 2!>)',
}

-- Comma inside single-quoted string default
TEST [[
---@param sep? string = 'a, b, c'
---@param count? integer = 2
local function join(sep, count) end

join(",", <??>)
]]
{
    "function join(sep?: string = 'a, b, c', <!count?: integer = 2!>)",
}

-- Escaped quotes and commas inside string default
TEST [[
---@param sep? string = "a, \"b, c\""
---@param count? integer = 2
local function join(sep, count) end

join(",", <??>)
]]
{
    'function join(sep?: string = "a, \\"b, c\\"", <!count?: integer = 2!>)',
}

-- Long bracket string defaults with commas and parentheses
TEST [==[
---@param raw? string = [[a, b, )]]
---@param alt? string = [[x, y, (]]
---@param count? integer = 1
local function parse(raw, alt, count) end

parse("x", <??>)
]==]
{
    'function parse(raw?: string = [[a, b, )]], <!alt?: string = [[x, y, (]]!>, count?: integer = 1)',
}

TEST [==[
---@param raw? string = [[a, b, )]]
---@param alt? string = [[x, y, (]]
---@param count? integer = 1
local function parse(raw, alt, count) end

parse("x", "y", <??>)
]==]
{
    'function parse(raw?: string = [[a, b, )]], alt?: string = [[x, y, (]], <!count?: integer = 1!>)',
}

-- Backtick code defaults containing commas, braces, and function calls
TEST [[
---@param opts? table = `{ a = 1, b = 2 }`
---@param now? number = `foo(1, 2)`
---@param flag? boolean = true
local function run(opts, now, flag) end

run(<??>)
]]
{
    'function run(<!opts?: table = { a = 1, b = 2 }!>, now?: number = foo(1, 2), flag?: boolean = true)',
}

TEST [[
---@param opts? table = `{ a = 1, b = 2 }`
---@param now? number = `foo(1, 2)`
---@param flag? boolean = true
local function run(opts, now, flag) end

run({}, <??>)
]]
{
    'function run(opts?: table = { a = 1, b = 2 }, <!now?: number = foo(1, 2)!>, flag?: boolean = true)',
}

TEST [[
---@param opts? table = `{ a = 1, b = 2 }`
---@param now? number = `foo(1, 2)`
---@param flag? boolean = true
local function run(opts, now, flag) end

run({}, 0, <??>)
]]
{
    'function run(opts?: table = { a = 1, b = 2 }, now?: number = foo(1, 2), <!flag?: boolean = true!>)',
}

-- Unbalanced parentheses inside string and backtick defaults
TEST [[
---@param face? string = ":)"
---@param open? string = "("
---@param code? string = `")"`
---@param count? integer = 1
local function emo(face, open, code, count) end

emo(":D", "(", ")", <??>)
]]
{
    'function emo(face?: string = ":)", open?: string = "(", code?: string = ")", <!count?: integer = 1!>)',
}

-- Stripped backtick code defaults containing `<`/`>`, bare commas, or unbalanced parens
TEST [[
---@param a? boolean = `x < 1`
---@param b? boolean = `y > 2`
---@param c? any = `1, 2`
---@param d? string = `a ) b`
---@param e? integer = 5
local function tricky(a, b, c, d, e) end

tricky(true, false, 1, "x", <??>)
]]
{
    'function tricky(a?: boolean = x < 1, b?: boolean = y > 2, c?: any = 1, 2, d?: string = a ) b, <!e?: integer = 5!>)',
}

TEST [[
---@param a? boolean = `x < 1`
---@param b? boolean = `y > 2`
---@param c? any = `1, 2`
---@param d? string = `a ) b`
---@param e? integer = 5
local function tricky(a, b, c, d, e) end

tricky(true, false, <??>)
]]
{
    'function tricky(a?: boolean = x < 1, b?: boolean = y > 2, <!c?: any = 1, 2!>, d?: string = a ) b, e?: integer = 5)',
}

-- Return arrow `->` inside string default must NOT be stripped as return annotation
TEST [[
---@param arrow? string = "->"
---@param count? integer = 1
---@return string
local function formatArrow(arrow, count)
    return ""
end

formatArrow("=>", <??>)
]]
{
    'function formatArrow(arrow?: string = "->", <!count?: integer = 1!>)',
}

-- UTF-8 string default with comma preserves exact byte offsets
TEST [[
---@param msg? string = "你好, 世界"
---@param count? integer = 1
local function greet(msg, count) end

greet("hi", <??>)
]]
{
    'function greet(msg?: string = "你好, 世界", <!count?: integer = 1!>)',
}

-- Nested tuple type starting with `[[` (in rendered view) is NOT misparsed as a long string
TEST [=[
---@param a [ [number], string ]
---@param b [ [integer] ]
local function tupleFn(a, b) end

tupleFn({ { 1 }, "x" }, <??>)
]=]
{
    'function tupleFn(a: [[number], string], <!b: [[integer]]!>)',
}

-- Defaulted param combined with trailing vararg
TEST [[
---@param sep? string = "a, b"
---@param ... integer
local function joinNums(sep, ...) end

joinNums(",", 1, 2, <??>)
]]
{
    'function joinNums(sep?: string = "a, b", <!...integer!>)',
}

-- Long-bracket string with `=` signs containing commas, nested `[[...]]`, and `)`
TEST [===[
---@param s? string = [=[a, b, [[c]], )]=]
---@param n integer = 1
local function parseBracket(s, n) end

parseBracket("x", <??>)
]===]
{
    'function parseBracket(s?: string = [=[a, b, [[c]], )]=], <!n?: integer = 1!>)',
}

-- Escaped backslash before closing quote & single-quoted escaped quotes with commas
TEST [==[
---@param sep? string = "a, \\"
---@param q? string = 'a, \'b, c\''
---@param count integer = 2
local function joinEsc(sep, q, count) end

joinEsc("x", "y", <??>)
]==]
{
    'function joinEsc(sep?: string = "a, \\\\", q?: string = \'a, \\\'b, c\\\'\', <!count?: integer = 2!>)',
}

-- Literal union with commas in both type and default
TEST [[
---@param sep? "a, b"|"c, d" = "a, b"
---@param count integer = 2
local function joinUnion(sep, count) end

joinUnion("a, b", <??>)
]]
{
    'function joinUnion(sep?: "a, b"|"c, d" = "a, b", <!count?: integer = 2!>)',
}

-- Negative, float, hex, scientific, hex-float, and leading-dot numeric defaults
TEST [[
---@param a integer = -1
---@param b number = -3.14
---@param c integer = 0xFF
---@param d number = 1.5e-2
---@param e number = 0x1.fp+3
---@param f number = .5
local function nums(a, b, c, d, e, f) end

nums(1, 2, 3, 4, 5, <??>)
]]
{
    'function nums(a?: integer = -1, b?: number = -3.14, c?: integer = 0xFF, d?: number = 1.5e-2, e?: number = 0x1.fp+3, <!f?: number = .5!>)',
}

-- Generic function (`@generic T` and `fun<T>`) with defaulted parameters
TEST [[
---@generic T
---@param x T
---@param fallback T = nil
---@return T
local function getOr(x, fallback) return x or fallback end

getOr("a", <??>)
]]
{
    'function getOr(x: <T>, <!fallback?: <T> = nil!>)',
}

TEST [[
---@type fun<T>(x: T = 0, y: string = "a, b"): T
local fn

fn(1, <??>)
]]
{
    'function fn(x?: <T> = 0, <!y?: string = "a, b"!>)',
}

-- Multiple @overload with defaults and inline table types
TEST [[
---@overload fun(name: string, age: number = 18)
---@overload fun(name: string, opts: { a: number = 1, b: string = "x, y" } = {})
local function configure(...) end

configure("Ada", <??>)
]]
{
    'function configure(name: string, <!age?: number = 18!>)',
    'function configure(name: string, <!opts?: { a: number, b: string } = {}!>)',
}

-- Multiline union `---|>` param alongside sibling defaulted params
TEST [[
---@param mode? string
---|> "r" # read
---|  "w" # write
---@param count integer = 10 # retry count
---@param note string = "a, b" plain tail comment
local function open(mode, count, note) end

open("r", 1, <??>)
]]
{
    'function open(mode?: string|"r"|"w", count?: integer = 10, <!note?: string = "a, b"!>)',
}

-- Inline `{ ... }` and `fun(...)` parameter types with defaults
TEST [[
---@param opts? { timeout?: number = 30, sep: string = "a, b" } = {}
---@param cb? fun(a: string = "x, y", b: integer = 1): boolean = nil
---@param limit number = math.huge
local function run(opts, cb, limit) end

run({}, nil, <??>)
]]
{
    'function run(opts?: { timeout: number, sep: string } = {}, cb?: fun(a?: string, b?: integer):boolean = nil, <!limit?: number = math.huge!>)',
}

-- @param without default inherits default from @overload; explicit @param default overrides
TEST [[
---@overload fun(name: string, age: number = 18)
---@param name string
---@param age? number
local function addPerson(name, age) end

addPerson("Ada", <??>)
]]
{
    'function addPerson(name: string, <!age?: number = 18!>)',
    'function addPerson(name: string, <!age?: number = 18!>)',
}

TEST [[
---@overload fun(name: string, age: number = 18)
---@param name string
---@param age? number = 21
local function addPerson(name, age) end

addPerson("Ada", <??>)
]]
{
    'function addPerson(name: string, <!age?: number = 21!>)',
    'function addPerson(name: string, <!age?: number = 18!>)',
}
