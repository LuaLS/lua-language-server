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
    lt.assertEquals(complete, expected ~= false, code)
    if not complete then return end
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
check('integer', 'cache[a] = 42; cache.fixed = 3', { '42' })
check('number', 'cache[a] = 42; cache["1"] = 3', { '42' })
check('integer | string', 'cache[a] = 42; cache.fixed = 3', { '3', '42' })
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

do
    local vm = ls.vm.create()
    ---@async
    local function checkRegistry(write, expected, read, declaration, fill)
        checkRead([[
---@class Entry
local Entry = {}
---@class Other
local Other = {}
function Other:put(key)
    self.items[key] = false
end
---@class Registry
]] .. (declaration or '') .. [[
local Registry = {}
function Registry:init()
    self.items = {}
    ]] .. (fill or '') .. [[

end
---@param key integer
---@param entry Entry
---@param other Other
function Registry:put(key, entry, other, register)
    ]] .. write .. [[

end
---@param key integer
function Registry:get(key)
    ]] .. (read or 'return self.items[key]') .. [[

end
]], expected, vm)
    end

    local put = 'self.items[key] = entry'
    local callback = 'register(function(player) self.items[player.id] = entry end)'
    checkRegistry(callback, { 'Entry~', 'nil~' })
    checkRegistry(put, { 'Entry~', 'nil~' })
    local via = 'local items = self.items; items[key] = entry'
    checkRegistry(via, { 'Entry~', 'nil~' })
    checkRegistry(via, { 'Entry~', 'nil~' }, 'local items = self.items; return items[key]')
    checkRegistry('local items = self.items; items[#items + 1] = entry', { 'Entry~', 'nil~' })
    checkRegistry('local items = self["items"]; items[key] = entry', { 'Entry~', 'nil~' })
    checkRegistry('self["items"][key] = entry', { 'Entry~', 'nil~' })
    checkRegistry(via, { 'Other' }, nil, '---@field items { [integer]: Other }\n')
    checkRegistry(via, { '12' }, 'self.items[key] = 12; return self.items[key]')
    checkRegistry('local items = self.items; items = {}; items[key] = entry', { 'any' })
    checkRegistry('local items = other.items; items[key] = entry', { 'any' })
    checkRegistry('local items = self.items; register(function () items[key] = entry end)', { 'any' })
    checkRegistry('local self = {items = {}}; ' .. via, { 'any' })
    checkRegistry('', { 'any' }, 'local items = self.items; local old = items[key]; items[key] = 12; return old')

    local record = 'local obj = { known = 42, extra = missing() }; '
    local stored = 'self.items[key] = obj'
    local known = 'local obj = self.items[key]; if obj then return obj.known end'
    checkRegistry(record .. stored, { '42~' }, known)
    checkRegistry(record .. 'obj.known = 10; ' .. stored, { '10~' }, known)
    checkRegistry(record .. 'obj.known = 8; ' .. 'local items = self.items; items[key] = obj', { '8~' }, known)
    checkRegistry('', { '42', 'nil~' }, nil, nil, 'local items = self.items; items[1] = 42')
    checkRegistry('local items = self.items; self.items = {}; items[key] = entry', { 'any' })
    checkRegistry('local items = self.items; items[1] = entry', { 'any' })
    checkRegistry(record .. 'obj[unknown()] = "bad"; ' .. stored, false, known)
    checkRegistry(record .. 'local function update() obj.known = 4 end; update(); ' .. stored, false, known)
    checkRegistry(record .. 'local tmp = obj; tmp.known = 9; ' .. stored, { '9~' }, known)
    checkRegistry(record .. 'local tmp = obj; local alias = tmp; alias.known = 9; ' .. stored, { '9~' }, known)
    checkRegistry(record .. 'local tmp; tmp = obj; tmp.known = 9; ' .. stored, { '9~' }, known)
    checkRegistry(record .. 'obj = {known = 11}; ' .. stored, { '11~' }, known)
    checkRegistry(record .. 'local function rebind() obj = {} end; ' .. stored, false, known)
    checkRegistry(record .. stored, { 'any' }, 'local obj = self.items[key]; if obj then return obj.extra end')
    checkRegistry('self.items[key] = { known = 42, extra = missing() }', { '42~' }, known)
    checkRegistry(record .. 'local tmp; if cond then tmp = obj; tmp.known = 9 end; ' .. stored, { '42~', '9~' }, known)
    checkRegistry(record .. 'local tmp; if cond then tmp = obj else tmp = other end; tmp.known = 9; ' .. stored, false, known)
    checkRegistry(record .. 'local tmp = other; tmp.known = 7; tmp = obj; ' .. stored, { '42~' }, known)
    checkRegistry(record .. 'local tmp; repeat if flag then tmp = obj; tmp.known = 7; break end until true; ' .. stored, { '42~', '7~' }, known)
    checkRegistry(put .. '; self.items[key] = nil', { 'Entry~', 'nil~' })
    checkRegistry(callback .. '; self.items[key] = other', { 'Entry~', 'Other~', 'nil~' })
    checkRegistry(put, { 'Entry~', 'nil~' }, 'local items = self.items; return items[key]')
    checkRegistry(put, { 'Entry~', 'nil~' }, nil, nil, 'self.items.tag = true')
    checkRegistry(put, { '42', 'nil~' }, nil, nil, 'self.items[1] = 42')
    checkRegistry('self.items[key] = false', { 'false~', 'nil~' })
    checkRegistry('self.items[key] = entry; self.items[key] = entry', { 'Entry~', 'nil~' })
    checkRegistry('self.items[1] = entry', false)
    checkRegistry('self.items[key] = self:get(key)', false)
    checkRegistry(put:rep(17, '; '), false)
    checkRegistry('', false, 'local old = self.items[key]; self.items[key] = 1; return old')
    checkRegistry(put, { 'Other' }, nil, '---@field items { [integer]: Other }\n')
    checkRegistry(put, { '12' }, 'self.items[key] = 12; return self.items[key]')
    checkRegistry(put, { 'nil' }, 'self.items[key] = nil; return self.items[key]')
    checkRegistry(put, { 'nil' }, 'self.items = {}; return self.items[key]')
    checkRegistry(put, { 'any' }, 'local s ---@type string\n    return self.items[s]')
    checkRegistry('local self = { items = {} }; ' .. put, { 'any' })
    checkRegistry('self = other; ' .. put, { 'any' })
    checkRegistry('self.items[key] = nil', { 'any' })
    checkRegistry('', { 'any' })
    checkRegistry(callback, { 'Entry~', 'nil~' })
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

-- 枚举整表时只排除已确定写向其他表的字段，别名和首次未知之后的写入保留原顺序。
do
    local vm = ls.vm.create()
    local uri = 'members.lua'
    local code = [[
local m = { left = {}, right = {} }
local alias = m.left
alias.id = 1
]] .. ('m.left.id = 2\nm.right.id = 3\n'):rep(24) .. [[
alias.name = 'left'
m.right.name = 'right'
return m
]]
    vm:setParseState(uri, 1, 1)
    assert(vm:parseSnapshot({
        awaitRequest = function () return parser.parse(code) end,
    }, uri, { text = code, version = 1, configRevision = 1 }))
    local ast = assert(vm:getCurrentSnapshot(uri))
    ---@type VM.FlowReadWrite[]
    local writes = {}
    for i, write in ipairs(assert(vm:getGraph(uri)).fieldWrites) do
        writes[i] = { write = write }
    end
    local selectWrites = require 'vm.field-write-index'
    local values = {}
    local left, right = {}, {}
    for i = 2, 49 do
        local receiver = assert(ast.first[writes[i].write.target])
        values[receiver] = i % 2 == 0 and left or right
    end
    local missing = assert(ast.first[writes[10].write.target])
    values[missing] = nil
    assert(selectWrites(ast, writes, nil, values, left, false) == writes)
    local subset = selectWrites(ast, writes, nil, values, left, false)
    lt.assertEquals(#subset, #writes - 4)
    assert(subset[1] == writes[1] and subset[2] == writes[2] and subset[6] == writes[10])
    values[missing] = left
    local selected = selectWrites(ast, writes, nil, values, right, false)
    lt.assertEquals(#selected, #writes - 24)
    assert(selected[1] == writes[1] and selected[2] == writes[3] and selected[25] == writes[49])
    assert(selected[26] == writes[50] and selected[27] == writes[51])
    ---@type VM.FieldWritePrefix
    local prefix = { history = writes, limit = 40 }
    local view = require 'vm.flow-write-prefix'
    view.attach(prefix)
    ---@cast prefix VM.FlowReadWrite[]
    local limited = selectWrites(ast, prefix, nil, values, left, false)
    lt.assertEquals(#limited, 21)
    assert(limited[21] == writes[40])
    assert(selectWrites(ast, writes, nil, {}, left, false) == writes)
    assert(selectWrites(ast, writes, nil, nil, left, false) == writes)
    local result, complete = vm:getModuleReturn(uri)
    assert(complete)
    for key, id in pairs { left = 2, right = 3 } do
        local member = ls.vm.evaluateTypeField(vm, result, key)
        lt.assertEquals((ls.vm.evaluateTypeField(vm, member, 'id')), id)
        lt.assertEquals((ls.vm.evaluateTypeField(vm, member, 'name')), key)
    end
end
