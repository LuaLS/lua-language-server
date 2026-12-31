local parse = require 'parser'.parse
local vm = test.newIndexVM()
local uri = 'loop-array.lua'
local prefix = [[
---@class Item
---@field key integer
local Item = {}
---@type Item
local entry
---@type Item[]
local input
---@generic T
---@param (readonly) list T[]
---@return T
local function first(list) end
---@generic V
---@param (readonly) list table<integer, V>
---@return V
local function value(list) end
---@param (mutable) list any[]
local function change(list) end
---@param (readonly) list any[]
local function observe(list) end
---@return fun(): (integer, Item)
local function items() end
local list = {}
]]
local fill = 'for i = 1, 4 do list[i] = entry end\n'
local iterator = 'for i, item in items() do list[i] = item end\n'

---@async
local function check(body, expected, result)
    local code = prefix .. body .. '\nreturn ' .. (result or 'first(list)')
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    local value, ready = vm:getMainReturn(uri)
    lt.assertEquals(ready, true, body)
    lt.assertEquals(ls.vm.viewValue(value), expected, body)
end

check(fill, 'Item~')
check(iterator, 'Item~')
check(iterator, 'Item~', 'value(list)')
check('if flag then ' .. fill .. 'end', 'Item~')
check('local before = first(list)\n' .. fill, 'any', 'before')
check(fill .. 'local before = first(list)\nfor i = 1, 2 do list[i] = false end', 'Item~', 'before')
check(fill .. 'for i = 1, 2 do list[i] = false end', 'Item~ | boolean~')
check(fill .. 'observe(list)', 'Item~')
check(fill .. 'local other = list\nobserve(other)', 'Item~')
check(fill, 'Item?~', 'list[1]')
check('for i = 1, 4 do list[i] = { object = entry } end', 'Item~', 'first(list).object')
check('for i = 1, 4 do list[i] = entry end\nlist = {}', 'any')
check('for i = 0, 4 do list[i] = entry end', 'any')
check('for i = 1, 4, -1 do list[i] = entry end', 'any')
check('for i = 1, 4 do local i = name list[i] = entry end', 'any')
check('for i = 1, 4 do list[i] = first(list) end', 'any')
check([[
---@return fun(): (string, Item)
local function keys() end
for k, v in keys() do list[k] = v end
]], 'any')
check([[
---@return fun(): (integer | string, Item)
local function keys() end
for k, v in keys() do list[k] = v end
]], 'any')
for _, other in ipairs {
    'change(list)',
    'unknown(list)',
    'local other = list\nunknown(other)',
    'local other = list\nother[1] = false',
    'list[key] = false',
    'list.name = true',
    'local function replace() list[1] = false end',
    'local function add() list[#list+1] = false end',
} do
    check(fill .. other, 'any')
end
check('---@type string[]\nlocal list = {}\n' .. fill, 'string')

check([[
for i, item in items() do
    i = key
    list[i] = item
end
]], 'any')
check([[
for i = 1, 4 do
    list[i] = first(list) or entry
end
]], 'any')
check([[
local source = {}
for i, item in items() do source[i] = item end
for i = 1, 4 do list[i] = first(source) end
]], 'Item~')
check([[
for i = 1, 4 do list[i] = { id = i, object = entry } end
local prior = first(list)
change(list)
for i = 1, 4 do list[i] = entry end
]], 'integer~', 'prior.id')
check(fill:rep(33), 'any')
check(fill, 'Item~')

local record = 'local row = { rank = 1, other = unknown() }\n'
local append = 'list[#list + 1] = row\n'
check(record .. append, 'integer~', 'first(list).rank')
check(record .. 'local prev = first(list)\n' .. append, 'any', 'prev')
check(record .. 'row = other\n' .. append, 'any')
check(record .. 'row[key] = false\n' .. append, 'any')
check(record .. 'local ref = row\nref.rank = false\n' .. append, 'any')
check(record .. 'local function change() row.rank = false end\n' .. append, 'any')
check(record .. 'local function fill() ' .. append .. 'end\nfill()', 'any')
check('---@type any\n' .. record .. append, 'any')
check('local row = { [key()] = 1, rank = unknown() }\n' .. append, 'any')

check(record .. 'unknown(row)\n' .. append, 'any')
check(record .. 'local alias = row\nunknown(alias)\n' .. append, 'any')
check(record .. 'row.rank = "new"\n' .. append, 'any')
check('local row = { rank = 1, child = first(list) }\n' .. append, 'any')
check(record .. 'change(row)\n' .. append, 'any')
check(record .. 'observe(row)\n' .. append, 'integer~', 'first(list).rank')

check(record .. 'local function edit(t) t.rank = false end\nedit(row)\n' .. append, 'any')
check(record .. '---@param (mutable) t table\nlocal function edit(t) end\nedit(row)\n' .. append, 'any')
check(record .. '---@writes t["rank"]: string\nlocal function edit(t) end\nedit(row)\n' .. append, 'any')
check(record .. '---@param (readonly) t table\nlocal function inspect(t) end\ninspect(row)\n' .. append, 'integer~', 'first(list).rank')

check(record .. append .. 'unknown(row)\n', 'any')
check(record .. 'local function change() unknown(row) end\nchange()\n' .. append, 'any')
check(record .. 'local alias = row\nlocal function change() unknown(alias) end\nchange()\n' .. append, 'any')

check(record .. 'local alias = row\nobserve(alias)\n' .. append, 'integer~', 'first(list).rank')
check(record .. 'local alias = row\n' .. append .. 'alias:edit()\n', 'any')
check(record .. 'local alias\nalias = row\n' .. append .. 'unknown(alias)\n', 'any')
check(record .. 'local alias = row\nlocal other = alias\n' .. append .. 'unknown(other)\n', 'any')

check(record .. [[
---@generic T
---@param array T[]
---@param value T
---@writes array[]: T
---@writes value["rank"]: string
local function push(array, value) end
push(list, row)
]], 'any')
check(record .. [[
---@generic T
---@param array T[]
---@param (mutable) value T
---@writes array[]: T
local function push(array, value) end
push(list, row)
]], 'any')
