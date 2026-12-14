local files   = require 'files'
local guide   = require 'parser.guide'
local catch   = require 'catch'
local compare = require 'compare'
local vm      = require 'vm'

TEST 'number?' [[
---@param age? number = 18
local function addPerson(<?age?>)
    return age
end
]]

TEST 'number?' [[
---@param age? number = 18
local function addPerson(age)
    return <?age?>
end
]]

TEST 'number?' [[
---@param limit number = math.huge
local function clamp(<?limit?>)
    return limit
end
]]

TEST 'number?' [[
---@param limit number = math.huge
local function clamp(limit)
    return <?limit?>
end
]]

-- Union literal type with default keeps all union variants (no narrowing to "r")
TEST '("r"|"w")?' [[
---@param mode? "r"|"w" = "r"
local function open(<?mode?>)
    return mode
end
]]

TEST '("r"|"w")?' [[
---@param mode "r"|"w" = "r"
local function open(mode)
    return <?mode?>
end
]]

-- Backtick code default, empty table default, negative float, nil, boolean
TEST 'table?' [[
---@param opts table = `{ a = 1, b = 2 }`
local function init(opts)
    return <?opts?>
end
]]

TEST 'table?' [[
---@param opts table = {}
local function init(opts)
    return <?opts?>
end
]]

TEST 'number?' [[
---@param delta number = -3.14
local function shift(delta)
    return <?delta?>
end
]]

TEST 'boolean?' [[
---@param flag boolean = false
local function toggle(flag)
    return <?flag?>
end
]]

TEST 'string?' [[
---@param name string = nil
local function greet(name)
    return <?name?>
end
]]

-- Vararg with invalid default stays non-optional
TEST 'number' [[
---@param ... number = 18
local function f(...)
    local <?x?> = ...
end
]]

TEST 'string?' [[
---@class Config
---@field host? string = "localhost"
---@field port integer = 8080
---@field retries number = 3
---@field [string]? boolean = false

---@type Config
local cfg
local <?h?> = cfg.host
]]

TEST 'integer?' [[
---@class Config
---@field port integer = 8080

---@type Config
local cfg
local <?p?> = cfg.port
]]

TEST 'number?' [[
---@class Config
---@field retries number = 3

---@type Config
local cfg
local <?r?> = cfg.retries
]]

TEST 'boolean?' [[
---@class Config
---@field [string] boolean = false

---@type Config
local cfg
local <?b?> = cfg["debug"]
]]

TEST 'string?' [[
---@class Config
---@field [1] string = "first"

---@type Config
local cfg
local <?v?> = cfg[1]
]]

-- Generic class field with default preserves optionality and resolves generic T
TEST 'string?' [[
---@class Box<T>
---@field val T = nil

---@type Box<string>
local b
local <?v?> = b.val
]]

TEST 'fun(x: number, y?: number):number' [[
---@type fun(x: number, y?: number = 0): number
local <?f?>
]]

TEST 'fun(x: number, y?: number):number' [[
---@type fun(x: number, y: number = 0): number
local <?f?>
]]

TEST 'fun(x: number, y?: any)' [[
---@type fun(x: number, y = 0)
local <?f?>
]]

TEST 'number?' [[
---@type fun(x: number, y: number = 0): number
local function f(x, <?y?>)
    return y or 0
end
]]

TEST 'number?' [[
---@overload fun(name: string, age: number = 18)
local function addPerson(name, <?age?>)
    return age
end
]]

TEST 'number?' [[
---@param cb fun(x: number, y: number = 0)
local function register(cb) end

register(function (x, <?y?>)
    return y
end)
]]

TEST 'integer?' [[
---@class BaseHandler
---@field handle fun(self: BaseHandler, retries: integer = 3)
local BaseHandler = {}

---@class CustomHandler : BaseHandler
local CustomHandler = {}

function CustomHandler:handle(<?retries?>)
    return retries
end
]]

-- Generic function alias with default preserves optionality
TEST 'number?' [[
---@alias DefaultFn<T> fun(x: T = 0): T
---@type DefaultFn<number>
local function fn(<?x?>)
    return x or 0
end
]]

TEST 'number?' [[
---@type { timeout?: number = 30, verbose: boolean = false }
local opts
local <?t?> = opts.timeout
]]

TEST 'boolean?' [[
---@type { timeout?: number = 30, verbose: boolean = false }
local opts
local <?v?> = opts.verbose
]]

TEST 'number?' [[
---@alias OptsBox<T> { val: T = 0 }
---@type OptsBox<number>
local box
local <?v?> = box.val
]]

local function withAst(script, fn)
    files.setText(TESTURI, script)
    local _ <close> = function ()
        files.remove(TESTURI)
    end
    local state = files.getState(TESTURI)
    assert(state and state.ast)
    fn(state.ast)
end

local function TEST_DEFAULT(expectedRaw, expectedKind, targetType)
    return function (script)
        local newScript, catched = catch(script, '?')
        local pos = catched['?'][1][1]
        withAst(newScript, function (ast)
            local src
            guide.eachSourceContain(ast, pos, function (s)
                if s.type == targetType then
                    src = s
                end
            end)
            assert(src, ('no %s node found at marker'):format(targetType))
            local def = vm.getDefault(src)
            if expectedRaw == nil then
                assert(compare.eq(def, nil))
            else
                assert(type(def) == 'table', ('Expected default %q for %s, got nil'):format(expectedRaw, src.type))
                assert(compare.eq({
                    type = def.type,
                    raw  = def.raw,
                    kind = def.kind,
                }, {
                    type = 'doc.default',
                    raw  = expectedRaw,
                    kind = expectedKind,
                }))
            end
        end)
    end
end

-- Direct compileNode optionality checks (without compiling local/getfield first)
withAst([[
---@param a number = 18
---@param b string
local function f(a, b) end

---@class C
---@field x integer = 8080
---@field y string

---@type fun(p: number = 0)
local g

---@type { k: boolean = false }
local t
]], function (ast)
    local checked = {}
    guide.eachSourceType(ast, 'doc.param', function (src)
        local node = vm.compileNode(src)
        if src.param[1] == 'a' then
            assert(node:isOptional() and node:isNullable())
            assert(compare.eq(vm.getInfer(src):view(TESTURI), 'number?'))
            assert(vm.getDefault(src).raw == '18')
            checked.paramA = true
        elseif src.param[1] == 'b' then
            assert(not node:isOptional() and not node:isNullable())
            assert(vm.getDefault(src) == nil)
            checked.paramB = true
        end
    end)
    guide.eachSourceType(ast, 'doc.field', function (src)
        local node = vm.compileNode(src)
        if src.field[1] == 'x' then
            assert(node:isOptional() and node:isNullable())
            assert(vm.getDefault(src).raw == '8080')
            checked.fieldX = true
        elseif src.field[1] == 'y' then
            assert(not node:isOptional())
            assert(vm.getDefault(src) == nil)
            checked.fieldY = true
        end
    end)
    guide.eachSourceType(ast, 'doc.type.arg', function (src)
        local node = vm.compileNode(src)
        assert(node:isOptional() and node:isNullable())
        assert(vm.getDefault(src).raw == '0')
        checked.typeArg = true
    end)
    guide.eachSourceType(ast, 'doc.type.field', function (src)
        local node = vm.compileNode(src)
        assert(node:isOptional() and node:isNullable())
        assert(vm.getDefault(src).raw == 'false')
        checked.typeField = true
    end)
    assert(checked.paramA and checked.paramB and checked.fieldX and checked.fieldY and checked.typeArg and
        checked.typeField)
end)

-- Parameter declaration (local), usage (getlocal), reassignment (setlocal), doc.param.name
TEST_DEFAULT('18', 'integer', 'local') [[
---@param age? number = 18
local function f(<?age?>)
    age = age or 18
    return age
end
]]

TEST_DEFAULT('18', 'integer', 'getlocal') [[
---@param age number = 18
local function f(age)
    return <?age?>
end
]]

TEST_DEFAULT('18', 'integer', 'setlocal') [[
---@param age number = 18
local function f(age)
    <?age?> = 20
    return age
end
]]

TEST_DEFAULT('18', 'integer', 'doc.param.name') [[
---@param <?age?> number = 18
local function f(age) end
]]

-- Non-parameter local variable returns nil
TEST_DEFAULT(nil, nil, 'local') [[
local <?x?> = 18
]]

-- Parameter without default returns nil
TEST_DEFAULT(nil, nil, 'local') [[
---@param name string
local function f(<?name?>) end
]]

-- Vararg with ignored default returns nil
TEST_DEFAULT(nil, nil, '...') [[
---@param ... number = 18
local function f(<?...?>) end
]]

-- Parameter default inherited from @type fun(...), @overload fun(...), callback, and Base method
TEST_DEFAULT('-1.5', 'number', 'local') [[
---@type fun(x: number, y: number = -1.5)
local function f(x, <?y?>) end
]]

TEST_DEFAULT('18', 'integer', 'getlocal') [[
---@overload fun(name: string, age: number = 18)
local function addPerson(name, age)
    return <?age?>
end
]]

TEST_DEFAULT('18', 'integer', 'local') [[
---@overload fun(name: string)
---@overload fun(name: string, age: number = 18)
local function addPerson(name, <?age?>) end
]]

-- Conflicting overload defaults -> returns nil (ambiguous)
TEST_DEFAULT(nil, nil, 'local') [[
---@overload fun(x: number, y: number = 1)
---@overload fun(x: string, y: number = 2)
local function f(x, <?y?>) end
]]

-- Overload where one has default and another at same index does not -> returns nil
TEST_DEFAULT(nil, nil, 'local') [[
---@overload fun(x: number, y: number = 1)
---@overload fun(x: string, y: string)
local function f(x, <?y?>) end
]]

-- Callback argument default
TEST_DEFAULT('`{ a = 1 }`', 'code', 'local') [[
---@param cb fun(x: number, opts: table = `{ a = 1 }`)
local function register(cb) end
register(function (x, <?opts?>) end)
]]

-- Inherited method override default
TEST_DEFAULT('math.huge', 'name', 'local') [[
---@class BaseSvc
---@field run fun(self: BaseSvc, limit: number = math.huge)
local BaseSvc = {}

---@class SubSvc : BaseSvc
local SubSvc = {}
function SubSvc:run(<?limit?>) end
]]

-- @param without doc.default falls through to inherit from @overload / @type / callback / return / base method
TEST_DEFAULT('18', 'integer', 'local') [[
---@overload fun(name: string, age: number = 18)
---@param name string
---@param age? number
local function addPerson(name, <?age?>) end
]]

TEST_DEFAULT('18', 'integer', 'getlocal') [[
---@overload fun(name: string, age: number = 18)
---@param name string
---@param age number
local function addPerson(name, age)
    return <?age?>
end
]]

TEST_DEFAULT('-1.5', 'number', 'local') [[
---@param x number
---@param y? number
---@type fun(x: number, y: number = -1.5)
local function f(x, <?y?>) end
]]

TEST_DEFAULT('0', 'integer', 'local') [[
---@param x number
---@param y? number
---@type fun(x: number, y: number = 0)
function GlobalDefaultFn(x, <?y?>) end
]]

TEST_DEFAULT('0', 'integer', 'local') [[
---@alias DefaultFnWithParam<T> fun(x: T = 0): T
---@param x? number
---@type DefaultFnWithParam<number>
local function fn(<?x?>)
    return x or 0
end
]]

TEST_DEFAULT('30', 'integer', 'local') [[
---@type { run: fun(x: number, timeout: number = 30) }
local svc = {
    ---@param x number
    ---@param timeout? number
    run = function (x, <?timeout?>) end,
}
]]

-- Multi-overload with @param without default: arity-differing, matching, conflicting, partial
TEST_DEFAULT('18', 'integer', 'local') [[
---@overload fun(name: string)
---@overload fun(name: string, age: number = 18)
---@param name string
---@param age? number
local function addPerson(name, <?age?>) end
]]

TEST_DEFAULT('1', 'integer', 'local') [[
---@overload fun(x: number, y: number = 1)
---@overload fun(x: string, y: number = 1)
---@param x number|string
---@param y? number
local function f(x, <?y?>) end
]]

TEST_DEFAULT(nil, nil, 'local') [[
---@overload fun(x: number, y: number = 1)
---@overload fun(x: string, y: number = 2)
---@param x number|string
---@param y? number
local function f(x, <?y?>) end
]]

TEST_DEFAULT(nil, nil, 'local') [[
---@overload fun(x: number, y: number = 1)
---@overload fun(x: string, y: string)
---@param x number|string
---@param y? number|string
local function f(x, <?y?>) end
]]

-- Callback and returned function with @param without default
TEST_DEFAULT('`{ a = 1 }`', 'code', 'local') [[
---@param cb fun(x: number, opts: table = `{ a = 1 }`)
local function register(cb) end
register(
    ---@param x number
    ---@param opts? table
    function (x, <?opts?>) end
)
]]

TEST_DEFAULT('42', 'integer', 'local') [[
---@return fun(x: number, y: number = 42)
local function makeFn()
    ---@param x number
    ---@param y? number
    return function (x, <?y?>) end
end
]]

-- Method on class (@field and inherited Base method) with @param without default
TEST_DEFAULT('math.huge', 'name', 'local') [[
---@class BaseSvcDocParam
---@field run fun(self: BaseSvcDocParam, limit: number = math.huge)
local BaseSvcDocParam = {}

---@class SubSvcDocParam : BaseSvcDocParam
local SubSvcDocParam = {}
---@param limit? number
function SubSvcDocParam:run(<?limit?>) end
]]

TEST_DEFAULT('10', 'integer', 'local') [[
---@class BaseSvcMethod
local BaseSvcMethod = {}
---@param limit? number = 10
function BaseSvcMethod:run(limit) end

---@class SubSvcMethod : BaseSvcMethod
local SubSvcMethod = {}
---@param limit? number
function SubSvcMethod:run(<?limit?>) end
]]

-- Multi-level class inheritance with intermediate @param without default
TEST_DEFAULT('99', 'integer', 'local') [[
---@class GrandBaseSvc
---@field run fun(self: GrandBaseSvc, limit: number = 99)
local GrandBaseSvc = {}

---@class MidBaseSvc : GrandBaseSvc
local MidBaseSvc = {}
---@param limit? number
function MidBaseSvc:run(limit) end

---@class LeafSvc : MidBaseSvc
local LeafSvc = {}
---@param limit? number
function LeafSvc:run(<?limit?>) end
]]

-- Direct overload on subclass takes precedence over base class default
TEST_DEFAULT('200', 'integer', 'local') [[
---@class BaseOverloadPrec
---@field run fun(self: BaseOverloadPrec, limit: number = 10)
local BaseOverloadPrec = {}

---@class SubOverloadPrec : BaseOverloadPrec
local SubOverloadPrec = {}
---@overload fun(self: SubOverloadPrec, limit: number = 200)
---@param limit? number
function SubOverloadPrec:run(<?limit?>) end
]]

-- Mutually referencing functions with @param without default terminate safely
TEST_DEFAULT(nil, nil, 'local') [[
local M = {}
---@param x number
function M.dup(x) end
---@param x number
function M.dup(<?x?>) end
]]

-- Explicit @param default overrides @overload, @type fun(...), conflicting overloads, and base method
TEST_DEFAULT('21', 'integer', 'local') [[
---@overload fun(name: string, age: number = 18)
---@param name string
---@param age? number = 21
local function addPerson(name, <?age?>) end
]]

TEST_DEFAULT('5', 'integer', 'local') [[
---@param x number
---@param y? number = 5
---@type fun(x: number, y: number = 0)
local function f(x, <?y?>) end
]]

TEST_DEFAULT('nil', 'nil', 'local') [[
---@overload fun(name: string, age: number = 18)
---@param name string
---@param age? number = nil
local function addPerson(name, <?age?>) end
]]

TEST_DEFAULT('3', 'integer', 'local') [[
---@overload fun(x: number, y: number = 1)
---@overload fun(x: string, y: number = 2)
---@param x number|string
---@param y? number = 3
local function f(x, <?y?>) end
]]

TEST_DEFAULT('100', 'integer', 'local') [[
---@class BaseSvcOverride
---@field run fun(self: BaseSvcOverride, limit: number = math.huge)
local BaseSvcOverride = {}

---@class SubSvcOverride : BaseSvcOverride
local SubSvcOverride = {}
---@param limit? number = 100
function SubSvcOverride:run(<?limit?>) end
]]

-- Direct doc.param.name stays direct (no default on the doc.param node itself)
TEST_DEFAULT(nil, nil, 'doc.param.name') [[
---@overload fun(name: string, age: number = 18)
---@param name string
---@param <?age?>? number
local function addPerson(name, age) end
]]

-- Class field: doc.field.name, getfield, field, setfield, tablefield
TEST_DEFAULT('"localhost"', 'string', 'doc.field.name') [[
---@class Config
---@field <?host?>? string = "localhost"
]]

TEST_DEFAULT('"localhost"', 'string', 'getfield') [[
---@class Config
---@field host? string = "localhost"
---@type Config
local cfg
local _ = <?cfg.host?>
]]

TEST_DEFAULT('"localhost"', 'string', 'field') [[
---@class Config
---@field host? string = "localhost"
---@type Config
local cfg
local _ = cfg.<?host?>
]]

TEST_DEFAULT('8080', 'integer', 'setfield') [[
---@class Config
---@field port integer = 8080
---@type Config
local cfg
<?cfg.port = 9000?>
]]

TEST_DEFAULT('8080', 'integer', 'tablefield') [[
---@class Config
---@field port integer = 8080
---@type Config
local cfg = {
    <?port = 9000?>,
}
]]

-- Computed index fields: [string], [1], and variable key lookup
TEST_DEFAULT('false', 'boolean', 'getindex') [[
---@class Flags
---@field [string]? boolean = false
---@type Flags
local f
local _ = <?f["verbose"]?>
]]

TEST_DEFAULT('false', 'boolean', 'getindex') [[
---@class Flags
---@field [string]? boolean = false
---@type Flags
local f
---@type string
local k
local _ = <?f[k]?>
]]

TEST_DEFAULT('"first"', 'string', 'getindex') [[
---@class TupleCfg
---@field [1] string = "first"
---@type TupleCfg
local t
local _ = <?t[1]?>
]]

-- Inline table type field defaults + exact key precedence over [string]
TEST_DEFAULT('30', 'integer', 'getfield') [[
---@type { timeout: number = 30, [string]?: boolean = false }
local opts
local _ = <?opts.timeout?>
]]

TEST_DEFAULT('false', 'boolean', 'getfield') [[
---@type { timeout: number = 30, [string]?: boolean = false }
local opts
local _ = <?opts.other?>
]]

TEST_DEFAULT(nil, nil, 'getfield') [[
---@type { timeout: number, [string]?: boolean = false }
local opts
local _ = <?opts.timeout?>
]]

TEST_DEFAULT('false', 'boolean', 'getindex') [[
---@type { [string]?: boolean = false }
local opts
---@type string
local k
local _ = <?opts[k]?>
]]

-- Class inheritance: inherit, override with new default, override with no default
TEST_DEFAULT('"localhost"', 'string', 'getfield') [[
---@class BaseCfg
---@field port integer = 8080
---@field host string = "localhost"
---@field mode string = "dev"

---@class ProdCfg : BaseCfg
---@field port integer = 443
---@field mode string

---@type ProdCfg
local cfg
local _ = <?cfg.host?>
]]

TEST_DEFAULT('443', 'integer', 'getfield') [[
---@class BaseCfg
---@field port integer = 8080
---@class ProdCfg : BaseCfg
---@field port integer = 443
---@type ProdCfg
local cfg
local _ = <?cfg.port?>
]]

TEST_DEFAULT(nil, nil, 'getfield') [[
---@class BaseCfg
---@field mode string = "dev"
---@class ProdCfg : BaseCfg
---@field mode string
---@type ProdCfg
local cfg
local _ = <?cfg.mode?>
]]

-- Union of classes with conflicting defaults -> nil; matching defaults -> default
TEST_DEFAULT(nil, nil, 'getfield') [[
---@class CfgA
---@field port integer = 8080
---@class CfgB
---@field port integer = 9090
---@type CfgA | CfgB
local cfg
local _ = <?cfg.port?>
]]

TEST_DEFAULT('8080', 'integer', 'getfield') [[
---@class CfgA
---@field port integer = 8080
---@class CfgB
---@field port integer = 8080
---@type CfgA | CfgB
local cfg
local _ = <?cfg.port?>
]]

-- Generic class field and generic table alias preserve default
TEST_DEFAULT('{}', 'table', 'getfield') [[
---@class Box<T>
---@field val T = {}
---@type Box<table?>
local b
local _ = <?b.val?>
]]

TEST_DEFAULT('0', 'integer', 'getfield') [[
---@alias OptsBox<T> { val: T = 0 }
---@type OptsBox<number>
local box
local _ = <?box.val?>
]]

TEST_DEFAULT('0', 'integer', 'local') [[
---@alias DefaultFn<T> fun(x: T = 0): T
---@type DefaultFn<number>
local function fn(<?x?>)
    return x or 0
end
]]

-- Multiline union |> default variant must NOT be returned as doc.default
TEST_DEFAULT(nil, nil, 'local') [[
---@param mode? string
---|> "r" # read
---|  "w" # write
local function open(<?mode?>) end
]]

-- Class preview pattern: vm.getFields(source) + vm.getDefault(field)
withAst([[
---@class ServerConfig
---@field host? string = "localhost"
---@field port integer = 8080
---@field required string

---@type ServerConfig
local cfg
]], function (ast)
    local cfgNode
    guide.eachSourceType(ast, 'local', function (src)
        if src[1] == 'cfg' then
            cfgNode = src
        end
    end)
    assert(cfgNode)
    local defaults = {}
    for _, field in ipairs(vm.getFields(cfgNode)) do
        local key = vm.viewKey(field, TESTURI)
        local def = vm.getDefault(field)
        if key and def then
            defaults[key] = def.raw
        end
    end
    assert(compare.eq(defaults, {
        host = '"localhost"',
        port = '8080',
    }))
end)

-- Nil / non-table safety
assert(vm.getDefault(nil) == nil)
---@diagnostic disable-next-line: missing-fields
assert(vm.getDefault({}) == nil)

-- vm.viewDefault: strips backticks for kind == 'code', preserves raw for other kinds
assert(vm.viewDefault(nil) == nil)
withAst([[
---@param a? integer = 0xFF
---@param b? number = 3.14
---@param c? string = "hi"
---@param d? boolean = false
---@param e? string = nil
---@param f? table = {}
---@param g? number = math.huge
---@param h? table = `{ a = 1, b = 2 }`
---@param i? number = `os.clock()`
local function f(a, b, c, d, e, f, g, h, i) end
]], function (ast)
    local views = {}
    for _, doc in ipairs(ast.docs) do
        if doc.type == 'doc.param' then
            views[doc.param[1]] = vm.viewDefault(vm.getDefault(doc))
        end
    end
    assert(compare.eq(views, {
        a = '0xFF',
        b = '3.14',
        c = '"hi"',
        d = 'false',
        e = 'nil',
        f = '{}',
        g = 'math.huge',
        h = '{ a = 1, b = 2 }',
        i = 'os.clock()',
    }))
end)
