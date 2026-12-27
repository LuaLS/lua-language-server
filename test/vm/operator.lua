local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'
local vm = ls.vm.create()

local function publish(uri, code)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

---@async
local function check(code, expected)
    local ast = publish('use.lua', code)
    local value, complete = vm:evaluate('use.lua', returnRead(ast))
    lt.assertEquals(complete, expected ~= nil, code)
    if expected then
        lt.assertEquals(ls.vm.viewValue(value), expected, code)
    end
end

local callable = [[
---@class Swatch
---@field red integer
---@overload fun(r: integer): Swatch
local Palette = {}
Palette.first = Palette(1)
function Palette:show() end
Palette.second = Palette(2)
return Palette.second.red
]]
check(callable, 'integer')
local globalPalette = callable:gsub('local Palette', 'Palette')
check(globalPalette, 'integer')
check('Registry = {}\n' .. globalPalette:gsub('Palette', 'Registry.Palette'), 'integer')
check([[
---@class Parent
---@overload fun(key: string): boolean
local parent = {}
---@class Child: Parent
local child = {}
local alias = child
return alias('ok')
]], 'boolean')
check([[
local create
---@class Creator
---@overload fun(): string
create = {}
return create()
]], 'string')
check([[
---@class GlobalCallable
---@operator call(number): string
GlobalCallable = {}
return GlobalCallable(1)
]], 'string')
check(callable, 'integer')
check([[
---@class Replaced
---@overload fun(): integer
local current = {}
local original = current
current = {}
return original()
]], 'integer')
check([[
---@class Replaced
---@overload fun(): integer
local current = {}
current = {}
return current()
]])
check([[
---@class Replaced
---@overload fun(): integer
Current = {}
Current = {}
return Current()
]])
check([[
---@class Shadow
---@overload fun(): integer
---@type fun(): boolean
local create = {}
return create()
]], 'boolean')

local vector = [[
---@class Vector
---@operator unm: Vector
---@operator len: string
---@operator shl: boolean
---@operator div(number): integer
---@operator call(): string

---@operator mul(Vector, number): Vector
---@operator bnot(string): string
]]
local use = [[
---@type Vector
local v
return ]]
publish('op.lua', vector)
check(use .. 'v * 2', 'Vector')
check(use .. '2 * v', 'Vector')
check(use .. 'v * false')
check(use .. 'v / 2', 'integer')
check(use .. 'v << false', 'boolean')
check(use .. '-v', 'Vector')
check(use .. '#v', 'string')
check(use .. 'v()', 'string')
check("return ~'x'", 'string')
publish('op.lua', vector .. [[
---@operator mul(number, Vector): string
]])
check(use .. '2 * v', 'string')
publish('op.lua', vector)
check(use .. '2 * v', 'Vector')
check([[
---@class Box<T>
---@operator add(number): T
---@operator call: T
---@type Box<string>
local b
return b + 1
]], 'string')
local box = [[
---@class Box<T>
---@operator add(Box): T
local box
---@type Box<string>
local a
---@type Box<integer>
local b
]]
check(box .. 'return a + a', 'string')
check(box .. 'return b + b', 'integer')
check(box .. 'return a + b')
check(box .. [[
---@class TextBox: Box<string>
---@type TextBox
local child
return child + a
]], 'string')
check([[
---@class Box<Box>
---@operator add(Box): Box
---@type Box<string>
local a
return a + 'x'
]], 'string')
check([[
---@class Pair<K, V>
---@operator add(other: Pair): V
---@type Pair<integer, string>
local a
return a + a
]], 'string')
check([[
---@class Box<T = integer>
---@operator add(Box): T
---@type Box<string>
local a
---@type Box<integer>
local b
return a + b
]], 'string')
check([[
---@class Box<T>
---@operator add(Box<integer>): T
---@type Box<string>
local a
---@type Box<integer>
local b
return a + b
]], 'string')
check([[
---@class Parent
---@class Child: Parent
---@operator add(Parent, any): boolean
---@operator add(Child, number): string
---@type Child
local c
return c + 2
]], 'string')

check([[
---@operator add(integer, integer): string
return 1 + 2
]], '3')
check([[
---@operator le(Vector, number): string
---@type Vector
local v
return v <= 2
]], 'boolean')
check([[
---@operator add(any, Vector): boolean
---@operator add(Vector, integer): string
---@type Vector
local v
return 2 + v
]], 'boolean')
check([[
---@class A
---@operator add(Vector, integer): string
---@type Vector
local v
return 2 + v
]], 'string')
check([[
---@class Box<T>
---@operator call: T
---@type Box<integer>
local b
return b()
]], 'integer')
check([[
---@class string
---@operator div(string): string
---@operator mod(table): string
return 'file' / 'name'
]], 'string')
check([[
---@class Path
---@operator div(string|integer|Path): Path
---@type Path
local p
return p / 'name'
]], 'Path')
check([[
---@class Child: Vector
---@operator sub(Vector, any): string
---@operator sub(Child, any): boolean
---@type Child
local c
return c - 3
]], 'boolean')
check([[
---@operator add(Vector, any): boolean
---@operator add(Vector, integer): string
---@type Vector
local v
---@type integer
local n
return v + n
]], 'string')

check([[
---@class Unrelated
---@type Unrelated
local x
return x * 3
]])
check([[
---@class Empty
---@operator add: Empty
---@type any
local n
return n + 1
]])
check([[
---@class Empty
---@operator add: Empty
local instance = {}
return instance + 1
]], 'Empty')
check([[
---@class Path
---@operator concat(string): Path
---@type any
local x
return x .. 'x'
]], 'string')

check([[
---@class Config
---@operator call(string): boolean
local config = {}
return config('flag')
]], 'boolean')
check([[
---@type Vector|integer
local v
return v * 2
]], 'Vector | integer')
check([[
---@operator concat(number, string): boolean
return 3 .. 'x'
]], 'string')
check([[
---@class VectorChild: Vector
---@type VectorChild
local child
return child / 2
]], 'integer')
check([[
---@class Wrap<T>
---@operator add(T): T
---@type Wrap<string>
local w
return w + 1
]])

check([[
---@operator add(number, number): string
---@type number
local a
---@type number
local b
return a + b
]], 'number')
check([[
---@operator unm(number): string
---@type number
local n
return -n
]], 'number')

local numeric = [[
---@operator idiv(number, integer): string
---@operator div(number, integer): string
---@operator band(number, integer): string
---@type number
local n
return ]]
check(numeric .. 'n // 2', 'number')
check(numeric .. 'n / 2', 'float')
check(numeric .. 'n & 2', 'integer')
check(numeric .. 'n + 2.5', 'float')

local abort = [[
---@return never
local function stop() end
return ]]
check('return not missing()', 'boolean')
check('return not not missing()', 'boolean')
check('return not false', 'true')
check('return not 0', 'false')
check(abort .. 'not stop()', 'never')
check('return true and missing()')
check('return false or missing()')
check('return -missing()')
check('return 1 + missing()')
for _, operator in ipairs { '==', '~=', '<', '<=', '>', '>=' } do
    check('return missing() ' .. operator .. ' 1', 'boolean')
    check('return 1 ' .. operator .. ' missing()', 'boolean')
    check('return missing() ' .. operator .. ' other()', 'boolean')
    check(abort .. 'stop() ' .. operator .. ' 1', 'never')
    check(abort .. '1 ' .. operator .. ' stop()', 'never')
    check(abort .. 'missing() ' .. operator .. ' stop()', 'never')
end

do
    local options = { nonstandardSymbols = { '!', '!=' } }
    for _, expression in ipairs { '!missing()', 'missing() != 0', '0 != missing()' } do
        local ast = parse('return ' .. expression, options)
        lt.assertEquals(ast.errors, {})
        vm:publish('use.lua', ast)
        local value, ready = vm:evaluate('use.lua', returnRead(ast))
        assert(ready, expression)
        lt.assertEquals(ls.vm.viewValue(value), 'boolean', expression)
    end
end

for _, expression in ipairs {
    'not', 'not (', 'not missing(  ', 'not (missing()', 'not missing().',
    'missing() ==', 'missing() == (', '1 < missing(1, ', 'not (missing() ~= )',
    'not missing(1 == 2', 'not (true', 'not (1 + )', '1 == (missing()  ',
} do
    local ast = parse('return ' .. expression)
    assert(ast.errors[1], expression)
    vm:publish('use.lua', ast)
    local _, ready = vm:evaluate('use.lua', returnRead(ast))
    lt.assertEquals(ready, false, expression)
end

do
    local ast = parse('local broken = ; return not missing()')
    assert(ast.errors[1])
    vm:publish('use.lua', ast)
    local value, ready = vm:evaluate('use.lua', returnRead(ast))
    assert(ready)
    lt.assertEquals(ls.vm.viewValue(value), 'boolean')
end

do
    local ast = publish('use.lua', 'local ok = not present()\nreturn ok')
    local node = returnRead(ast)
    local function expect(expected) ---@async
        local value, ready = vm:evaluate('use.lua', node)
        assert(ready)
        lt.assertEquals(ls.vm.viewValue(value), expected)
    end
    expect('boolean')
    publish('provider.lua', 'function present() return true end')
    expect('false')
    publish('provider.lua', 'function present() return nil end')
    expect('true')
    vm:publish('provider.lua', nil)
    expect('boolean')
end

do
    local recursive = [[
---@alias A B
---@alias B A
---@type A
local x
return ]]
    for _, expression in ipairs { 'not x', '1 == x', 'x ~= 1', 'not not x', 'not (x == 1)', '(x == 1) ~= false', 'not (x + 1)' } do
        check(recursive .. expression)
    end
    local terminated = [[
---@alias Exit never
---@type Exit
local x
return ]]
    for _, expression in ipairs { 'not x', 'x == 1', '1 > x', 'missing() == x' } do
        check(terminated .. expression, 'never')
    end
end

for _, expression in ipairs { 'not recur()', 'recur() ~= 0', '1 == recur()' } do
    local code = 'local function recur() return ' .. expression .. ' end\nreturn recur()'
    local ast = publish('use.lua', code)
    local call = returnRead(ast)
    for _ = 1, 2 do
        local value, ready = vm:evaluate('use.lua', call)
        assert(not ready or ls.vm.viewValue(value) == 'any', expression)
    end
end
