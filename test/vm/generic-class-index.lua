local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'
local vm = test.newIndexVM()
local uri = 'generic-class-index.lua'

---@async
local function publish(declarations, name)
    local code = declarations .. [[

---@generic K, V
---@param source { [K]: V }
---@return K, V
local function read(source) end
---@type ]] .. name .. [[

local source
return read(source)
]]
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return returnRead(ast)
end

---@async
local function check(node, key, value)
    local result, ready = vm:evaluateReturns(uri, node)
    assert(ready and result)
    lt.assertEquals(result.n, 2)
    lt.assertEquals(ls.vm.viewValue(result[1]), key)
    lt.assertEquals(ls.vm.viewValue(result[2]), value)
end

for _, parents in ipairs {
    '{ [K]: V }',
    'Base, { [K]: V }',
    '{ [K]: V }, Base',
} do
    check(publish([[
---@class Base
---@field name string
---@class Dict<K, V>: ]] .. parents, 'Dict<string, integer>'), 'string', 'integer')
end

check(publish([[
---@class Base
---@class Dict<K, V>: Base
---@field [K] V
---@class Flipped<A, B>: Dict<B, A>
]], 'Flipped<boolean, integer>'), 'integer', 'boolean')

check(publish([[
---@class Base
---@alias Entries<T> { [string]: T }
---@class Dict<T>: Base, Entries<T>
]], 'Dict<number>'), 'string', 'number')

check(publish([[
---@class Dict<K, V>
---@field [K] V?
]], 'Dict<string, integer>'), 'string', 'integer | nil')

check(publish([[
---@class Dict<K, V>
---@field [K]? V
]], 'Dict<string, boolean>'), 'string', 'boolean | nil')

check(publish([[
---@class Dict
---@field [number] false
]], 'Dict'), 'number', 'false')

local diamond = [[
---@class Root<T>
---@field [string] T
---@class Left: Root<integer>
---@class Right<T>: Root<T>
---@class Dict<T>: Left, Right<T>
]]
check(publish(diamond, 'Dict<integer>'), 'string', 'integer')
check(publish(diamond, 'Dict<boolean>'), 'any', 'any')

for _, declarations in ipairs {
    [[
---@class Dict: Missing, { [string]: integer }
]],
    [[
---@class Base
---@field [integer] boolean
---@class Dict: Base, { [string]: integer }
]],
    [[
---@class Dict: { [string]: integer }
---@field [string] boolean
]],
    [[
---@class Dict
---@field [string] integer
---@field [integer] boolean
]],
    [[
---@class Dict: { [string]: integer, [integer]: boolean }
]],
    [[
---@class Base: Dict
---@class Dict: Base
---@field [string] integer
]],
    [[
---@class Dict
---@field private [string] integer
]],
    [[
---@class Dict: integer[]
---@field [string] boolean
]],
} do
    check(publish(declarations, 'Dict'), 'any', 'any')
end

local parent = 'generic-class-index-base.lua'
local node = publish([[
---@class Dict: Parent<string>
]], 'Dict')
check(node, 'any', 'any')
vm:publish(parent, parse([[
---@class Parent<K>
---@field [K] integer
]]))
check(node, 'string', 'integer')
vm:publish(parent, parse([[
---@class Parent<K>
---@field [K] boolean
]]))
check(node, 'string', 'boolean')
vm:publish(parent, parse(''))
check(node, 'any', 'any')
