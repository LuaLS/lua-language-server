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
