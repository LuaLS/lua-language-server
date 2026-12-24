local snapshot = require 'parser'
local vm = ls.vm.create(true)
local uri = 'defaults.lua'

---@async
local function evaluate(code)
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    local value, ready = vm:getMainReturn(uri)
    if not ready then
        return nil, false
    end
    return ls.vm.expandAliases(value)
end

---@async
local function check(code, expected)
    local value, ready = evaluate(code)
    assert(ready, code)
    lt.assertEquals(ls.vm.viewValue(value), expected, code)
end

local function typed(name, declarations)
    return declarations .. '\n---@type ' .. name .. '\nlocal item\nreturn item'
end

for _, declarations in ipairs {
    [[
---@alias Map { [any]: any }
---@alias Map<K> { [K]: any }
---@alias Map<K, V> { [K]: V }
]],
    [[
---@alias Map<K = any, V = any> { [K]: V }
]],
} do
    for _, case in ipairs {
        { 'Map', 'any', 'any' },
        { 'Map<string>', 'string', 'any' },
        { 'Map<string, boolean>', 'string', 'boolean' },
    } do
        local value, ready = evaluate(typed(case[1], declarations))
        assert(ready, case[1])
        local indexer = assert(value?.indexer)
        lt.assertEquals(ls.vm.viewValue(indexer[1]), case[2])
        lt.assertEquals(ls.vm.viewValue(indexer[2]), case[3])
    end
end

check(typed('Pair<string>', '---@alias Pair<A, B = A> B'), 'string')
check(typed('Pair<string, false>', '---@alias Pair<A, B = A> B'), 'false')
check(typed('Empty', '---@alias Empty<T = never> T'), 'never')
check(typed('Box', [=[
--[[@@@ alias Box<A = false, B = A>
return lua.args.B
]]
]=]), 'false')
check(typed('Box', [=[
---@class Box<A = integer, B = A>
---@field payload B
]=]) .. '.payload', 'integer')
check(typed('Box<string>', [[
---@class Box<A, B = A>
---@field payload B
]]) .. '.payload', 'string')
check([[
---@generic A = integer, B = A
---@param x? A
---@return B
local function choose(x) end
return choose()
]], 'integer')
check([[
---@generic A = integer, B = A
---@param x? A
---@return B
local function choose(x) end
return choose(false)
]], 'false')
check([[
---@type fun<T = string>(): T
local get
return get()
]], 'string')

for _, declarations in ipairs {
    [[
---@alias Result<T> T
---@alias Result<T> false
---@alias Result<T, U = string> U
]],
    [[
---@alias Result<T, U = string> U
---@alias Result<T> T
---@alias Result<T> false
]],
} do
    local value, ready = evaluate(typed('Result<integer>', declarations))
    assert(ready)
    local view = ls.vm.viewValue(value)
    assert(view == 'integer | false' or view == 'false | integer', view)
end

check(typed('Result<integer>', [[
---@alias Result<T, U = string, V = boolean> V
---@alias Result<T, U = string> U
]]), 'string')
check(typed('Result<integer, string>', [[
---@alias Result<T, U = string> true
---@alias Result<T, U> false
]]), 'true | false')
local ordinary = '---@alias Choice<T, U = string> U\n'
local custom = [=[
--[[@@@ alias Choice<T, U = false>
return lua.args.U
]]
]=]
for _, declarations in ipairs { ordinary .. custom, custom .. ordinary } do
    local value, ready = evaluate(typed('Choice<integer>', declarations))
    assert(ready)
    local view = ls.vm.viewValue(value)
    assert(view == 'string | false' or view == 'false | string', view)
end

for _, name in ipairs { 'Pair', 'Pair<string>', 'Pair<string, string, string, string>' } do
    lt.assertEquals(select(2, evaluate(typed(name, '---@alias Pair<A, B, C = any> C'))), false, name)
end

for _, declaration in ipairs {
    '---@class Map<K, V = K>\n---@field [K] V',
    '---@alias Map<K, V = K> { [K]: V }',
} do
    check(declaration .. [[

---@type fun<A>(value: Map<A>): A
local infer
---@type { [integer]: integer }
local source
return infer(source)
]], 'integer')
end

check([[
---@generic T = string
---@overload fun(): T
local function get(...) end
return get()
]], 'string')

check([[
---@generic T: number = integer
---@return T
local function get() end
return get()
]], 'integer')

local merged = [[
---@class Merged<T = integer>
---@field first T
---@class Merged<U = string>
---@field second U
]]
check(typed('Merged', merged) .. '.first', 'integer')
check(typed('Merged', merged) .. '.second', 'string')
check(typed('Merged<boolean>', merged) .. '.second', 'boolean')

vm:publish('other.lua', snapshot.parse([[
---@alias(local) DefaultValue integer
---@alias External<T = DefaultValue> T
]]))
check(typed('External', '---@alias(local) DefaultValue string'), 'integer')
check(typed('External<DefaultValue>', '---@alias(local) DefaultValue string'), 'string')

local _, complete = evaluate(typed('Recursive', '---@class Recursive<T = Recursive>'))
lt.assertEquals(complete, false)

local typeFunction = '---@alias Resolve fun<T = integer, U = T>(a?: T): U'
check(typed('Resolved', typeFunction .. '\n---@alias Resolved Resolve()'), 'integer')
check(typed('Resolved', typeFunction .. '\n---@alias Resolved Resolve(string)'), 'string')
check(typed('Resolve()', typeFunction), 'integer')
check(typed('Resolve(string)', typeFunction), 'string')
check(typeFunction .. [[

---@generic T
---@param arg T
---@return Resolve(T)
local function pass(arg) end
return pass(false)
]], 'false')

check([[
---@generic C = boolean
---@param name `C`
---@return C
local function lookup(name) end
return lookup 'Undeclared'
]], 'boolean')

check([[
---@generic C
---@param name `C`
---@return C
local function lookup(name) end
return lookup 'Undeclared'
]], 'Undeclared')

check([[
---@class Existing
---@generic C = boolean
---@param name `C`
---@return C
local function lookup(name) end
return lookup 'Existing'
]], 'Existing')

check([[
---@generic C = boolean
---@param name `C`
---@return C
local function lookup(name) end
return lookup 'integer'
]], 'integer')
