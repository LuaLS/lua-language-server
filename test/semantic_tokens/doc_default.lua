local config = require 'config'
local define = require 'proto.define'

local MOD = define.TokenModifiers

TEST [[
---@param a? integer = 18
---@param b? integer = -1
---@param c? integer = 0xFF
---@param d? number = 3.14
---@param e? number = -0.5
---@param f? number = 1e5
local function nums(a, b, c, d, e, f) end
]]
{
    { line = 0, text = '=',    type = 'operator', modifiers = 0 },
    { line = 0, text = '18',   type = 'number',   modifiers = MOD.static },
    { line = 1, text = '=',    type = 'operator', modifiers = 0 },
    { line = 1, text = '-1',   type = 'number',   modifiers = MOD.static },
    { line = 2, text = '=',    type = 'operator', modifiers = 0 },
    { line = 2, text = '0xFF', type = 'number',   modifiers = MOD.static },
    { line = 3, text = '=',    type = 'operator', modifiers = 0 },
    { line = 3, text = '3.14', type = 'number',   modifiers = 0 },
    { line = 4, text = '=',    type = 'operator', modifiers = 0 },
    { line = 4, text = '-0.5', type = 'number',   modifiers = 0 },
    { line = 5, text = '=',    type = 'operator', modifiers = 0 },
    { line = 5, text = '1e5',  type = 'number',   modifiers = 0 },
}

TEST [=[
---@param a? string = "guest"
---@param b? "r"|"w" = 'r'
---@param c? string = [[raw]]
---@param d? string = "a, b"
local function strs(a, b, c, d) end
]=]
{
    { line = 0, text = '=',       type = 'operator', modifiers = 0 },
    { line = 0, text = '"guest"', type = 'string',   modifiers = MOD.static },
    { line = 1, text = '=',       type = 'operator', modifiers = 0 },
    { line = 1, text = "'r'",     type = 'string',   modifiers = MOD.static },
    { line = 2, text = '=',       type = 'operator', modifiers = 0 },
    { line = 2, text = '[[raw]]', type = 'string',   modifiers = MOD.static },
    { line = 3, text = '=',       type = 'operator', modifiers = 0 },
    { line = 3, text = '"a, b"',  type = 'string',   modifiers = MOD.static },
}

TEST [[
---@param a? boolean = true
---@param b? boolean = false
---@param c? nil = nil
local function bools(a, b, c) end
]]
{
    { line = 0, text = '=',     type = 'operator', modifiers = 0 },
    { line = 0, text = 'true',  type = 'keyword',  modifiers = MOD.readonly },
    { line = 1, text = '=',     type = 'operator', modifiers = 0 },
    { line = 1, text = 'false', type = 'keyword',  modifiers = MOD.readonly },
    { line = 2, text = '=',     type = 'operator', modifiers = 0 },
    { line = 2, text = 'nil',   type = 'keyword',  modifiers = MOD.readonly },
}

TEST [[
---@param opts? table = {} Default options
local function tbl(opts) end
]]
{
    { line = 0, text = 'opts',            type = 'parameter', modifiers = 0 },
    { line = 0, text = 'table',           type = 'type',      modifiers = 0 },
    { line = 0, text = '=',               type = 'operator',  modifiers = 0 },
    { line = 0, text = '{}',              type = 'operator',  modifiers = 0 },
    { line = 0, text = 'Default options', type = 'comment',   modifiers = 0 },
}

TEST [[
---@param a? integer = DEFAULT_AGE
---@param b? number = math.huge
---@param c? integer = Mode.Sub.Fast
local function names(a, b, c) end
]]
{
    { line = 0, text = '=',           type = 'operator', modifiers = 0 },
    { line = 0, text = 'DEFAULT_AGE', type = 'variable', modifiers = 0 },
    { line = 1, text = '=',           type = 'operator', modifiers = 0 },
    { line = 1, text = 'math',        type = 'variable', modifiers = 0 },
    { line = 1, text = 'huge',        type = 'property', modifiers = 0 },
    { line = 2, text = '=',           type = 'operator', modifiers = 0 },
    { line = 2, text = 'Mode',        type = 'variable', modifiers = 0 },
    { line = 2, text = 'Sub',         type = 'property', modifiers = 0 },
    { line = 2, text = 'Fast',        type = 'property', modifiers = 0 },
    excludes = {
        { line = 1, text = '.' },
        { line = 2, text = '.' },
    },
}

TEST [[
---@param opts? table = `{ a = 1, b = 2 }` Default options
---@param now? number = `os.clock()`
local function codes(opts, now) end
]]
{
    { line = 0, text = '=',                  type = 'operator', modifiers = 0 },
    { line = 0, text = '`{ a = 1, b = 2 }`', type = 'string',   modifiers = MOD.abstract },
    { line = 0, text = 'Default options',    type = 'comment',  modifiers = 0 },
    { line = 1, text = '=',                  type = 'operator', modifiers = 0 },
    { line = 1, text = '`os.clock()`',       type = 'string',   modifiers = MOD.abstract },
}

TEST [[
---@param mode "r"|"w" = "r" # File mode
local function open(mode) end
]]
{
    { line = 0, text = 'mode',        type = 'parameter', modifiers = 0 },
    { line = 0, text = '"r"',         type = 'string',    modifiers = MOD.static, char = 15 },
    { line = 0, text = '"w"',         type = 'string',    modifiers = MOD.static },
    { line = 0, text = '=',           type = 'operator',  modifiers = 0 },
    { line = 0, text = '"r"',         type = 'string',    modifiers = MOD.static, char = 25 },
    { line = 0, text = '# File mode', type = 'comment',   modifiers = 0 },
}

TEST [[
---@class Config
---@field host? string = "localhost"
---@field public port? integer = 8080 Server port
---@field retries number = 3
---@field [string]? boolean = false
]]
{
    { line = 1, text = 'host',        type = 'property', modifiers = MOD.declaration },
    { line = 1, text = '=',           type = 'operator', modifiers = 0 },
    { line = 1, text = '"localhost"', type = 'string',   modifiers = MOD.static },
    { line = 2, text = 'public',      type = 'keyword',  modifiers = 0 },
    { line = 2, text = 'port',        type = 'property', modifiers = MOD.declaration },
    { line = 2, text = '=',           type = 'operator', modifiers = 0 },
    { line = 2, text = '8080',        type = 'number',   modifiers = MOD.static },
    { line = 2, text = 'Server port', type = 'comment',  modifiers = 0 },
    { line = 3, text = 'retries',     type = 'property', modifiers = MOD.declaration },
    { line = 3, text = '=',           type = 'operator', modifiers = 0 },
    { line = 3, text = '3',           type = 'number',   modifiers = MOD.static },
    { line = 4, text = '=',           type = 'operator', modifiers = 0 },
    { line = 4, text = 'false',       type = 'keyword',  modifiers = MOD.readonly },
}

TEST [[
---@overload fun(name: string, age?: number = 18)
---@type fun(x: number, y?: number = 0, mode: string = "r"): number
local fn
]]
{
    { line = 0, text = 'age',  type = 'parameter', modifiers = MOD.declaration },
    { line = 0, text = '=',    type = 'operator',  modifiers = 0 },
    { line = 0, text = '18',   type = 'number',    modifiers = MOD.static },
    { line = 1, text = 'y',    type = 'parameter', modifiers = MOD.declaration },
    { line = 1, text = '=',    type = 'operator',  modifiers = 0 },
    { line = 1, text = '0',    type = 'number',    modifiers = MOD.static },
    { line = 1, text = 'mode', type = 'parameter', modifiers = MOD.declaration },
    { line = 1, text = '"r"',  type = 'string',    modifiers = MOD.static },
}

TEST [[
---@type { timeout?: number = 30, verbose: boolean = false, tag: string = "v1" }
local opts
]]
{
    { line = 0, text = 'timeout', type = 'property', modifiers = MOD.declaration },
    { line = 0, text = '=',       type = 'operator', modifiers = 0,              char = 28 },
    { line = 0, text = '30',      type = 'number',   modifiers = MOD.static },
    { line = 0, text = 'verbose', type = 'property', modifiers = MOD.declaration },
    { line = 0, text = '=',       type = 'operator', modifiers = 0,              char = 51 },
    { line = 0, text = 'false',   type = 'keyword',  modifiers = MOD.readonly },
    { line = 0, text = 'tag',     type = 'property', modifiers = MOD.declaration },
    { line = 0, text = '=',       type = 'operator', modifiers = 0,              char = 72 },
    { line = 0, text = '"v1"',    type = 'string',   modifiers = MOD.static },
}

TEST [[
---@type {
---    timeout?: number = 30,
---    mode: string = Mode.Fast,
---}
local multiOpts
]]
{
    { line = 1, text = 'timeout', type = 'property', modifiers = MOD.declaration },
    { line = 1, text = '=',       type = 'operator', modifiers = 0 },
    { line = 1, text = '30',      type = 'number',   modifiers = MOD.static },
    { line = 2, text = 'mode',    type = 'property', modifiers = MOD.declaration },
    { line = 2, text = '=',       type = 'operator', modifiers = 0 },
    { line = 2, text = 'Mode',    type = 'variable', modifiers = 0 },
    { line = 2, text = 'Fast',    type = 'property', modifiers = 0 },
}

TEST [[
---@param msg? string = "你好"
---@param val? number = 配置.默认
local function utf8Test(msg, val) end
]]
{
    { line = 0, text = '=', type = 'operator', modifiers = 0, length = 1 },
    { line = 0, text = '"你好"', type = 'string', modifiers = MOD.static, length = 4 },
    { line = 1, text = '=', type = 'operator', modifiers = 0, length = 1 },
    { line = 1, text = '配置', type = 'variable', modifiers = 0, length = 2 },
    { line = 1, text = '默认', type = 'property', modifiers = 0, length = 2 },
}

do
    local script = [[
---@param age? number = 18
local function f(age) end
]]
    do
        local origAnn = config.get(TESTURI, 'Lua.semantic.annotation')
        config.set(TESTURI, 'Lua.semantic.annotation', false)
        local _ <close> = function ()
            config.set(TESTURI, 'Lua.semantic.annotation', origAnn)
        end
        TEST(script) {
            excludes = {
                { line = 0, text = '=' },
                { line = 0, text = '18' },
            },
        }
    end

    do
        local origEnable = config.get(TESTURI, 'Lua.semantic.enable')
        config.set(TESTURI, 'Lua.semantic.enable', false)
        local _ <close> = function ()
            config.set(TESTURI, 'Lua.semantic.enable', origEnable)
        end
        TEST(script)(function (tokens)
            assert(#tokens == 0)
        end)
    end
end

TEST [[
---@param a? integer = 1
<?---@param b? string = "hi"?>
local function f(a, b) end
]]
{
    { line = 1, text = '=',    type = 'operator', modifiers = 0 },
    { line = 1, text = '"hi"', type = 'string',   modifiers = MOD.static },
    excludes = {
        { line = 0, text = '1' },
    },
}

TEST [[
---@param a? number =
---@param ... number = 1
local function bad(a, ...) end
]]
{
    excludes = {
        { line = 0, text = '=' },
        { line = 1, text = '=' },
        { line = 1, text = '1' },
    },
}

TEST [===[
---@generic T
---@param a? string = [=[a, b, )]=] tail = note
---@param b number = -1.5e-2 # hash = note
---@param c integer = -0xFF
---@param d number = 0x1.fp+3
---@param e T = nil
---@param mode? string
---|> "r" # read
---|  "w" # write
local function edge(a, b, c, d, e, mode) end
]===]
{
    { line = 1, text = '=',             type = 'operator', modifiers = 0 },
    { line = 1, text = '[=[a, b, )]=]', type = 'string',   modifiers = MOD.static },
    { line = 1, text = 'tail = note',   type = 'comment',  modifiers = 0 },
    { line = 2, text = '=',             type = 'operator', modifiers = 0 },
    { line = 2, text = '-1.5e-2',       type = 'number',   modifiers = 0 },
    { line = 2, text = '# hash = note', type = 'comment',  modifiers = 0 },
    { line = 3, text = '=',             type = 'operator', modifiers = 0 },
    { line = 3, text = '-0xFF',         type = 'number',   modifiers = MOD.static },
    { line = 4, text = '=',             type = 'operator', modifiers = 0 },
    { line = 4, text = '0x1.fp+3',      type = 'number',   modifiers = 0 },
    { line = 5, text = '=',             type = 'operator', modifiers = 0 },
    { line = 5, text = 'nil',           type = 'keyword',  modifiers = MOD.readonly },
}
