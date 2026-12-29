local parse = require 'parser'.parse

---@async
local function expect(code, expected)
    local vm = ls.vm.create()
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('main', ast)
    local value, ready = vm:getMainReturn('main')
    lt.assertEquals(ready, true, code)
    lt.assertEquals(ls.vm.viewValue(value), expected, code)
end

local getter = [[
---@generic K
---@param key K
---@reads t[K]
local function get(t, key) end
]]
local reader = getter .. [[
local t = { id = 1, name = 'Lua' }
]]
expect(reader .. [[
local id = get(t, 'id')
return get(t, 'name')
]], '"Lua"')
expect(reader .. [[
---@type 'name' | 'id'
local key
return get(t, key)
]], '"Lua" | 1')
expect(reader .. [[
---@alias key 'name'
---@reads t[key]
local function fixed(t, key) end
return fixed(t, 'id')
]], '"Lua"')
expect(reader .. [[
---@reads t[key]
local function legacy(t, key) end
return legacy(t, 'id')
]], 'any')
expect(reader .. [[
---@type any
local key
return get(t, key)
]], 'any')
expect(reader .. [[
---@generic K
---@param input { key: K }
---@reads t[K]
local function nested(t, input) end
return nested(t, { key = 'name' })
]], '"Lua"')
expect([[
---@reads t[false]
local function get(t) end
return get({ [false] = 7 })
]], '7')
expect([[
---@reads t[2]
local function get(t) end
return get({ 11, 22 })
]], '22')
for _, write in ipairs { 't[K]: V', 't: { [K]: V }' } do
    local setter = [[
---@generic K, V
---@param key K
---@param value V
---@writes ]] .. write .. [[

local function set(t, key, value) end
local t = {}
]]
    expect(getter .. setter .. [[
set(t, 'name', 'Lua')
return get(t, 'name')
]], '"Lua"')
    expect(setter .. [[
---@type 'x' | 'y'
local key
set(t, key, 7)
return t.x
]], '7 | nil')
end
expect([[
---@writes t['name']: string
---@writes t['id']: integer
local function fill(t) end
local t = {}
fill(t)
return t.id
]], 'integer')
