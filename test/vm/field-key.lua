local parser = require 'parser'

---@async
local function checkRead(code, expected, vm)
    local ast = parser.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm = vm or ls.vm.create()
    vm:publish('key', ast)
    local result
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' then result = ast.first[node] end
    end
    local value, complete = vm:evaluate('key', assert(result))
    lt.assertEquals(complete, true, code)
    local values = ls.vm.asUnion(value) or { value, n = 1 }
    local views = {}
    for i = 1, values.n do views[i] = ls.vm.viewValue(values[i]) end
    table.sort(views)
    lt.assertEquals(views, expected, code)
end

---@async
local function check(typ, body, expected)
    local code = [[
---@class Object
---@param a ]] .. typ .. '\n---@param b ' .. typ .. [[

local function read(a, b, condition)
    local cache = {}
]] .. body .. [[

    return cache[a]
end
]]
    checkRead(code, expected)
end

for _, typ in ipairs { 'fun()', 'fun(value: integer)', 'Object', 'function', 'table', 'string', 'integer', 'truly' } do
    check(typ, 'cache[a] = 42', { '42' })
    check(typ, 'cache[a] = 42; cache[a] = 3', { '3' })
    check(typ, 'cache[a] = 42; cache[a] = nil', { 'nil' })
    check(typ, 'cache[a] = 42; cache[b] = 3', { '3', '42' })
    check(typ, 'cache[b] = 42; cache[a] = 3', { '3' })
    check(typ, 'cache[a] = 42; if condition then cache[a] = 3 end', { '3', '42' })
    check(typ, 'cache[a] = 42; do local a = b; cache[a] = 3 end', { '3', '42' })
    check(typ, 'cache[a] = 42; a = b; cache[a] = 3', { '3', '42' })
    check(typ, 'cache[a] = 42; local function swap() a = b end; cache[a] = 3', { '3', '42' })
end

check('string', 'cache[a] = 42; cache.fixed = 3', { '3', '42' })
check('string', 'cache.fixed = 42; cache[a] = 3', { '3' })
check('integer', 'cache[1] = 42; cache[a] = 3', { '3' })
check('string', 'cache[a] = 42; cache = {}; cache[a] = 3', { '3' })

checkRead([[
---@param map { [integer]: string }
local function get(map, key)
    if not key then return nil end
    return map[key]
end
]], { 'string' })

checkRead([[
local function update(key)
    if not key then return end
    local map = { [1] = 1 }
    map[key] = 2
    return map[1]
end
]], { '1', '2' })

checkRead([[
local function update(key)
    if not key then return end
    local map = { [false] = 1 }
    map[key] = 2
    return map[false]
end
]], { '1' })

local capturedVM = ls.vm.create()

---@async
local function checkCapture(body, expected)
    checkRead([[
---@class Entry
local Entry = {}
---@param key integer
---@param other integer
---@param entry Entry
---@param maybe Entry?
local function run(key, other, entry, maybe, flag)
    local cache = {}
    local function take(k)
        return cache[k]
    end
    ]] .. body .. [[

end
]], expected, capturedVM)
end

checkCapture('cache[key] = entry; take(key)', { 'Entry', 'nil~' })
checkCapture('if flag then cache[key] = entry end; take(key)', { 'Entry', 'nil~' })
checkCapture('cache[key] = false; take(key)', { 'false', 'nil~' })
checkCapture('cache[key] = maybe; take(key)', { 'Entry', 'nil' })
checkCapture('cache[key] = entry; take(other)', { 'nil' })
checkCapture('cache[key] = entry; take(key)', { 'Entry', 'nil~' })
checkCapture('cache[key] = entry; cache[other] = 1; take(key)', { 'nil' })
checkCapture('take(key); cache[key] = entry', { 'nil' })
checkCapture('cache[key] = entry; key = other; take(key)', { 'nil' })
checkCapture('cache[key] = entry; take(key); take(key)', { 'nil' })
checkCapture('cache[key] = entry; consume(take, key)', { 'nil' })
checkCapture('cache[key] = entry; cache[key] = nil; take(key)', { 'nil' })
checkCapture('cache[key] = entry; local alias = cache; alias[key] = nil; take(key)', { 'nil' })
checkCapture('if false then cache[key] = entry end; take(key)', { 'nil' })

do
    local vm = ls.vm.create()
    ---@async
    local function checkItem(body, expected, read, keyType)
        checkRead([[
---@class Entry
local Entry = {}
---@class Store
local Store = {}
---@param key ]] .. (keyType or 'integer') .. [[

---@param value Entry
---@param maybe Entry?
function Store:fill(key, value, maybe)
    self.items = {}
    ]] .. body .. [[

end
---@param index integer
---@param optional integer?
function Store:get(index, optional)
    ]] .. (read or 'return self.items[1]') .. [[

end
]], expected, vm)
    end

    local fill = 'self.items[key] = value'
    checkItem(fill, { 'Entry', 'nil~' })
    checkItem(fill, { 'Entry', 'nil~' }, 'return self.items[index]')
    checkItem(fill, { 'Entry', 'nil~' }, 'return self.items[optional]')
    checkItem('self.items[key] = maybe', { 'Entry', 'nil' }, 'return self.items[optional]')
    checkItem(fill, { 'Entry', 'nil~' }, 'local items = self.items; return items[index]')
    checkItem('for i = 1, 8 do self.items[i] = { id = 42 } end', { '42' },
        'local item = self.items[1]; if item then return item.id end')
    checkItem('self.items[key] = { id = 42, other = missing() }', { '42' },
        'local item = self.items[1]; if item then return item.id end')
    checkItem('self.items[key] = { id = 42, other = missing() }', { 'any' },
        'local item = self.items[1]; if item then return item.other end')
    checkItem('self.items[key] = false', { 'false', 'nil~' })
    checkItem('self.items[key] = maybe', { 'Entry', 'nil' })
    checkItem('self.items[key] = 1; self.items[key] = 2', { '1', '2', 'nil~' })
    checkItem(fill, { 'any' }, nil, 'string')
    checkItem(fill, { 'Entry', 'nil~' }, "return self.items['slot']", 'string')
    checkItem(fill, { 'any' }, "return self.items['slot']")
    checkItem('self.items[key] = missing()', { 'any' })
    checkItem('self.items[2] = value', { 'any' })
    checkItem('self.items[key] = nil', { 'any' })
    checkItem(fill, { 'nil' }, 'self.items[1] = nil; return self.items[1]')
    checkItem(fill, { 'nil' }, 'self.items = {}; return self.items[1]')
    checkItem(fill, { '12' }, 'self.items[1] = 12; return self.items[1]')
    checkItem('', { 'any' })
    checkItem('', { 'any' }, 'local old = self.items[1]; self.items[index] = 1; return old')
    checkItem(fill, { 'Entry', 'nil~' })
end

---@async
local function checkReceiver(write, expected)
    checkRead([[
local target = { id = 1 }
---@param key string
local function read(other, key, flag)
    ]] .. write .. [[

    return target.id
end
]], expected)
end

checkReceiver('target.id = 2', { '2' })
checkReceiver('local alias = target; alias.id = 2', { '2' })
checkReceiver('local alias = target; alias[key] = 2', { '1', '2' })
checkReceiver('local alias = {}; if flag then alias = target end; alias.id = 2', { '1', '2' })
checkReceiver('local alias = other; if flag then alias = target end; alias.id = 2', { '1', '2' })
checkReceiver('other.id = 2', { '1' })
checkReceiver('other[key] = 2', { '1' })
checkReceiver('local alias = target; alias = other; alias.id = 2', { '1' })

-- 复杂键的显示文本必须在可让出的 Lua 上下文中计算。
do
    local view = ls.vm.viewBoundValue
    local restore <close> = ls.gc.node(function ()
        rawset(ls.vm, 'viewBoundValue', view)
    end)
    local calls = 0
    rawset(ls.vm, 'viewBoundValue', function (value) ---@async
        assert(coroutine.isyieldable())
        calls = calls + 1
        return view(value)
    end)
    checkRead([[
---@param key table
local function read(key)
    local left, right = {}, {}
    local values = { [left] = 1, [right] = 2 }
    return values[key]
end
]], { '1', '2' })
    assert(calls >= 2)
end
