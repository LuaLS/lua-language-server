local snapshot = require 'parser'
local returnRead = require 'test.vm.return-read'

local functions = [[
---@reads t['label']
local function readLabel(t) end
---@generic K
---@param key K
---@reads t[K]
local function readKey(t, key) end
---@generic T
---@param t T
---@return T['label']
local function field(t) end
---@generic T, K
---@param t T
---@param key K
---@return T[K]
local function read(t, key) end
---@generic T
---@param t T
---@return T['label'], T['status']
local function pair(t) end
---@generic T
---@param t T
---@return { value: T, name: T['label'] }
local function wrap(t) end
---@generic T
---@param t T
---@return T['child']['n']
local function nested(t) end
---@generic T, M, V
---@overload fun(t: T, mt: { event: fun(): V }): 11
---@param t T
---@param mt M
---@return M['event']['label']
local function attach(t, mt) end
---@generic V
---@param t { event: fun(): V }
---@return V
local function invoke(t) end
---@overload fun(t: { event: fun() }): 1
---@overload fun(t: { event: table }): 2
local function pick(t) end
---@overload fun(t: { event: table }): 2
---@overload fun(t: { event: fun() }): 1
local function reverse(t) end
---@overload fun(t: { left: boolean }): 1
---@overload fun(t: { right: string }): 2
local function alternative(t) end
---@type integer
local i
---@type boolean
local b
---@type string
local s
---@type any
local key
local item = { label = 'kept', status = false, child = { n = 1 } }
]]

---@async
local function check(setup, expression, expected, unresolved)
    local code = functions .. setup .. '\nreturn ' .. expression
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    local vm = ls.vm.create()
    vm:publish('use', ast)
    local value, ready = vm:evaluate('use', returnRead(ast))
    lt.assertEquals(ready, not unresolved, code)
    lt.assertEquals(value, expected, code)
end

for _, setup in ipairs {
    '',
    'item[1] = 10',
    'item[-1] = 10',
    'item[1.5] = 10',
    'item[false] = 10',
    'item[50000000] = 10',
    'item[i] = 10',
    'item[b] = 10',
    'local other = item\nother[i] = 10',
    'if b then item[i] = 10 end',
    'for j = 1, 3 do item[j] = 10 end',
    '---@type integer | boolean\nlocal k\nitem[k] = 10',
    'item[i] = 10\nitem[b] = 20',
} do
    check(setup, 'field(item)', 'kept')
    check(setup, 'readLabel(item)', 'kept')
    check(setup, "readKey(item, 'label')", 'kept')
    check(setup, "read(item, 'label')", 'kept')
    check(setup, 'nested(item)', 1)
    check(setup .. '\nlocal a, z = pair(item)', 'z', false)
end

check('item[i] = 2\nitem.label = 4', 'field(item)', 4)
check('item[i] = 2\nitem.label = nil', 'field(item)', nil)
check('item[i] = 2\nitem.child.n = 4', 'nested(item)', 4)
check('item[false] = 10', 'read(item, false)', 10)
check('item[false] = 10', 'readKey(item, false)', 10)
check('item[-1] = 10', 'readKey(item, -1)', 10)
check('item[50000000] = 10', 'readKey(item, 50000000)', 10)
check('item[-1] = 10', 'read(item, -1)', 10)
check('item[50000000] = 10', 'read(item, 50000000)', 10)
check('item[i] = 2', "read(item, 'absent')", nil)
check('item[i] = 2\nlocal before = field(item)\nitem.label = 4', 'before', 'kept')
check('item[i] = 2\nlocal before = field(item)\nitem.label = 4', 'field(item)', 4)

for _, setup in ipairs {
    'item[s] = 10',
    'item[key] = 10',
    '---@type integer | string\nlocal k\nitem[k] = 10',
    'item[i] = 10\nitem[s] = 20',
    'if b then item.label = 10 end',
    'local function set() item.label = 10 end\nset()\nitem[i] = 20',
    'local alias = item\nlocal function set() alias.label = 10 end\nset()\nitem[i] = 20',
} do
    check(setup, 'field(item)', nil, true)
end
check('item[i] = 2', 'read(item, 2)', nil, true)
check('item[b] = 2', 'read(item, false)', nil, true)
check('item[i] = 2', 'read(item, s)', nil, true)
check('item[i] = 2', 'wrap(item).name', nil, true)
check('item[i] = 2', 'wrap(item).value.status', nil, true)

for _, setup in ipairs {
    'item[-1] = 10',
    'item[i] = 10',
    'local other = item\nother[b] = 10',
} do
    local record = "item.event = { label = 3 }\n" .. setup
    local callback = 'item.event = function () return 4 end\n' .. setup
    check(record, 'attach({}, item)', 3)
    check(record, 'pick(item)', 2)
    check(record, 'reverse(item)', 2)
    check(callback, 'pick(item)', 1)
    check(callback, 'reverse(item)', 1)
    check(callback, 'invoke(item)', 4)
    check('item.right = "x"\n' .. setup, 'alternative(item)', 2)
end

check([[
item[i] = 1
---@generic T, U
---@param x T
---@param y U
---@return T['label'], U['status']
local function both(x, y) end
local a, z = both(item, item)
]], 'z', false)
check('item.ref = item\nitem[i] = 2', "read(item, 'ref')", nil, true)
check('item[false] = 10\nitem[i] = 2', 'read(item, false)', 10)
