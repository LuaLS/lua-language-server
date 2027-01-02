local snapshot   = require 'parser'
local guide      = require 'parser.guide'
local returnRead = require 'test.vm.return-read'
local newVM      = test.newIndexVM

---@async
local function expectFieldReturnType(code, expected, options)
    local vm = newVM()
    local ast = snapshot.parse(code, options)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('test.lua', ast)
    local value, complete = vm:evaluate('test.lua', returnRead(ast))
    lt.assertEquals(complete, true, code)
    value, complete = ls.vm.expandAliases(value)
    lt.assertEquals(complete, true, code)
    lt.assertEquals(ls.vm.viewValue(value), expected, code)
end

do
    local prefix = [[
---@class InitialRow
---@field name string
---@type InitialRow?
local row = { name = 'Ada' }
]]
    expectFieldReturnType(prefix .. 'return row', 'InitialRow')
    expectFieldReturnType(prefix .. 'local first = row; row = nil; return first', 'InitialRow')
    expectFieldReturnType(prefix .. 'row = nil; return row', 'nil')
    expectFieldReturnType(prefix .. 'if clear then row = nil end; return row', 'InitialRow | nil')
    expectFieldReturnType(prefix .. 'local function reset() row = nil end; reset(); return row', 'InitialRow | nil')
    expectFieldReturnType(prefix .. '---@cast row InitialRow?\nreturn row', 'InitialRow | nil')
    expectFieldReturnType([[
---@type { name: string }?
local item = ({ name = 'Ada' })
return item.name
]], 'string')
    expectFieldReturnType([[
---@type integer?
local count = 1
return count
]], 'integer')
    expectFieldReturnType([[
---@type string?
local name = 'Ada'
return name
]], 'string')
    expectFieldReturnType([[
---@type boolean?
local flag = false
return flag
]], 'boolean')
    expectFieldReturnType([[
---@type integer?
local count = 'invalid'
return count
]], 'integer | nil')
    expectFieldReturnType([=[
---@type integer?
local count = 1 --[[@as integer?]]
return count
]=], 'integer | nil')
    expectFieldReturnType([[
---@type false?
local flag = false
return flag
]], 'false')
    expectFieldReturnType([[
---@type string | integer | nil
local value = 1
return value
]], 'string | integer')
    expectFieldReturnType([[
---@type { name: string }?
local item = { name = 1 }
return item.name
]], 'string~')
end

do
    local prefix = [[
---@class Pending
---@field value number?
local item = {}
local alias = item
]]
    for _, name in ipairs { 'item', 'alias' } do
        local field = name .. '.value'
        local function check(body, expected) ---@async
            expectFieldReturnType(prefix .. body % { field = field, name = name }, expected)
        end
        check('return {field}', 'number | nil')
        check('{field} = 1; return {field}', 'number | nil')
        check('if not ({name} and {field}) then return end; return {field}', 'number')
        check('if {field} == nil then return end; return {field}', 'number')
        check('if {field} ~= nil then return end; return {field}', 'nil')
        check('if not {field} then return end; {field} = nil; return {field}', 'number | nil')
        check('if {field} then end; return {field}', 'number | nil')
        check('if not {field} then return end; {name}.tag = 1; return {field}', 'number')
        check('if not {field} then return end; {name}[key] = nil; return {field}', 'number | nil')
    end
    expectFieldReturnType(prefix .. 'if not item.value then return end; return alias.value', 'number | nil')
    local flags = [[
---@class Flags
---@field active boolean?
local flags = {}
]]
    expectFieldReturnType(flags .. 'if flags.active == nil then return end; return flags.active', 'boolean')
    expectFieldReturnType(flags .. 'if not flags.active then return end; return flags.active', 'true')
end

do
    local prefix = [[
---@type string?
HostValue = read()
]]
    local guarded = prefix .. 'if not HostValue then return end\n'
    expectFieldReturnType(guarded .. 'return HostValue', 'string')
    expectFieldReturnType(guarded .. 'prepare(); return HostValue', 'string')
    expectFieldReturnType(prefix .. 'if nil == HostValue then return end; return HostValue', 'string')
    expectFieldReturnType(prefix .. 'if HostValue ~= nil then return end; return HostValue', 'nil')
    expectFieldReturnType(prefix .. 'if HostValue then prepare() end; return HostValue', 'string | nil')
    expectFieldReturnType(guarded .. 'HostValue = nil; return HostValue', 'nil')
    expectFieldReturnType(guarded .. '_ENV.HostValue = nil; return HostValue', 'nil')
    expectFieldReturnType(guarded .. 'local env = _ENV; env.HostValue = nil; return HostValue', 'nil')
    expectFieldReturnType(guarded .. 'local HostValue; return HostValue', 'nil')
    expectFieldReturnType(guarded .. 'local _ENV = {}; return HostValue', 'nil')
    expectFieldReturnType(guarded .. '_ENV = {}; return HostValue', 'nil')
    expectFieldReturnType(guarded .. 'local other = {}; other.HostValue = nil; return HostValue', 'string')
    expectFieldReturnType(guarded .. 'if flag then prepare() end; return HostValue', 'string')
    expectFieldReturnType(guarded .. 'if flag then HostValue = nil end; return HostValue', 'string | nil')
    expectFieldReturnType(guarded .. [[
local function unused() HostValue = false end
if flag then HostValue = nil end
return HostValue
]], 'string | nil')
    expectFieldReturnType(guarded .. [[
if flag then
    HostValue = nil
else
    return
end
return HostValue
]], 'nil')
    expectFieldReturnType(guarded .. [[
local function update()
    local other = {}
    other.HostValue = nil
end
update()
return HostValue
]], 'string')
    expectFieldReturnType(guarded .. [[
local function reset()
    ---@type string?
    HostValue = read()
end
reset()
return HostValue
]], 'string | nil')
end

expectFieldReturnType([[
---@type string?
local levels
local changed = different() or levels == nil
if changed then return end
if different() then changed = true end
return levels
]], 'string')

expectFieldReturnType([[
---@type integer?
local value
local missing = nil == value
if not missing then return end
return value
]], 'nil')

expectFieldReturnType([[
---@type string?
local name
local valid = not (name == nil or disabled())
if not valid then return end
return name
]], 'string')

expectFieldReturnType([[
---@type string?
local name
local valid = name ~= nil and enabled()
if not valid then return end
return name
]], 'string')

expectFieldReturnType([[
---@type boolean?
local enabled
local known = enabled ~= nil
if not known then return end
return enabled
]], 'boolean')

expectFieldReturnType([[
---@type string?
local name
local valid = not not name
if not valid then return end
return name
]], 'string')

do
    local vm = newVM()
    ---@async
    local function check(body, expected, condition, branch, typ)
        local code = '---@type ' .. (typ or 'string?') .. '\nlocal x\n'
                  .. 'local ok = ' .. (condition or 'x ~= nil') .. '\n'
                  .. body .. '\nif ' .. (branch or 'not ok') .. ' then return end\nreturn x'
        local ast = snapshot.parse(code)
        lt.assertEquals(ast.errors, {}, code)
        vm:publish('conditional.lua', ast)
        local value, complete = vm:evaluate('conditional.lua', returnRead(ast))
        lt.assertEquals(complete, true, code)
        lt.assertEquals(ls.vm.viewValue(value), expected, code)
    end

    local compare = 'if enabled then if x then ok = distance < limit else ok = false end end'
    check(compare, 'string')
    check(compare:gsub('false', 'true'), 'string | nil')
    check(compare, 'string')
    check(compare, 'string | nil', nil, 'ok')
    check('if enabled then ok = nil end', 'string', 'not (x == nil)')
    check('if enabled then ok = false end', 'string', 'x ~= nil and ready()')
    check('if enabled then ok = true end', 'string', 'x == nil or busy()', 'ok')
    check('if x then ok = test() else ok = true end', 'string', 'x == nil', 'ok')
    check('if x ~= nil then ok = true end', 'boolean', 'x ~= nil', nil, 'boolean?')
    check('if x ~= nil then ok = true end', 'boolean | nil', 'not not x', nil, 'boolean?')
    check('if x or enabled then ok = test() end', 'string | nil')
    check('if x then x = nil; ok = test() end', 'nil')
    check('if x then ok = test(); x = nil end', 'nil')
    check('if x then x, ok = nil, true end', 'nil')
    check('if enabled and x then x = nil; ok = test() end', 'string | nil')
    check('if enabled and x then ok = test(); x = nil end', 'string | nil')
    check('if enabled and x then x, ok = nil, true end', 'string | nil')
    check('if enabled then ok, ok = true, false end', 'string | nil')
    check('if enabled then local x = 1; if x then ok = true end end', 'string | nil')
    check('while enabled do if x then ok = test() else ok = false end end', 'string')
    check('while enabled do ok = true end', 'string | nil')
    check('local ready = x ~= nil; if enabled then ready = true end; if ready then ok = true end', 'string | nil')
    local steps = ('step()\n'):rep(70)
    check('if x then ' .. steps .. 'ok = test() end', 'string')
    check('if x then ' .. steps .. 'ok = test() end\n' .. steps, 'string | nil')
end

expectFieldReturnType([[
---@type string?
local name
local valid = name ~= nil or enabled()
if not valid then return end
return name
]], 'string | nil')

expectFieldReturnType([[
---@type string?
local name
local missing = name == nil and enabled()
if missing then return end
return name
]], 'string | nil')

expectFieldReturnType([[
---@overload fun(value: integer): 'whole'
---@overload fun(value: float): 'real'
---@overload fun(value: nil): nil
local function tag(value) end
---@type number?
local value
if tag(value) ~= 'real' then return end
return value
]], 'float')

expectFieldReturnType([[
---@overload fun(value: integer): 'whole'
---@overload fun(value: nil): nil
local function tag(value) end
---@type number?
local value
if tag(value) ~= 'whole' then return end
return value
]], 'number | nil')

expectFieldReturnType([[
---@type string?
local name
---@type string?
local replacement
if not name then
    if replacement == nil then return end
    name = (replacement)
end
return name
]], 'string')

expectFieldReturnType([[
---@type string?
local name
---@type string?
local replacement
if not name then
    name = replacement
end
return name
]], 'string | nil')

expectFieldReturnType([[
---@type integer?
local flag
---@type boolean
local enabled
if flag == nil then
    flag = enabled and 1 or 0
end
return flag
]], 'integer')

expectFieldReturnType([[
---@type boolean?
local flag
if flag == nil then
    flag = enabled or (other or false)
end
return flag
]], 'boolean')

expectFieldReturnType([[
---@type integer?
local flag
---@type integer?
local other
if flag == nil then
    flag = other ?? 0
end
return flag
]], 'integer', { version = 'Lua 5.1', jit = true, enableLuaJITExtensions = true })

expectFieldReturnType([[
---@type table?
local value
value = (value) or false
return value
]], 'table | nil')

for _, update in ipairs {
    'if flag == nil then flag = enabled and 1 or nil end',
    'if flag == nil then flag = enabled and 1 or other end',
    'if flag == nil and enabled then flag = enabled and 1 or 0 end',
    'if flag == nil then flag = enabled and 1 or 0 end\nflag = other',
} do
    expectFieldReturnType(([[
---@type integer?
local flag
---@type integer?
local other
{}
return flag
]]) % { update }, 'integer | nil')
end

for _, update in ipairs {
    'if enabled then replacement = nil end\nname = replacement',
    'if enabled then name = replacement end',
    'local function clear() replacement = nil end\nclear()\nname = replacement',
} do
    expectFieldReturnType(([[
---@type string?
local name
---@type string?
local replacement
if replacement == nil then return end
{}
return name
]]) % { update }, 'string | nil')
end

---@async
local function expectFieldReads(code, expected, options)
    local vm = newVM()
    local ast = snapshot.parse(code, options)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('test.lua', ast)
    local targets = {}
    for nodeId, kind in ipairs(ast.kind) do
        if kind == 'assign' then
            local target = ast.first[nodeId]
            for _ = 1, ast.data[nodeId] do
                if not target then
                    break
                end
                targets[target] = true
                target = ast.next[target]
            end
        end
    end
    local index = 0
    for nodeId, kind in ipairs(ast.kind) do
        if (kind == 'field' or kind == 'safe-field') and not targets[nodeId] then
            index = index + 1
            local value, complete = vm:evaluate('test.lua', nodeId)
            lt.assertEquals(complete, true, code)
            value, complete = ls.vm.expandAliases(value)
            lt.assertEquals(complete, true, code)
            local actual = ls.vm.viewValue(value)
            lt.assertEquals(actual, expected[index], 'field #{} of {}\n{}' % { index, code })
        end
    end
    lt.assertEquals(index, #expected, code)
end

for _, name in ipairs { 'name?: string', 'name: string?' } do
    for _, condition in ipairs { 'user.name == nil', "not user['name']" } do
        expectFieldReads('---@param user { ' .. name .. [[, id: integer } | { name: string, id: string }
local function read(user)
    if ]] .. condition .. [[ then
        local missing = user.name
        return user.id
    end
end
]], { 'string | nil', 'nil', 'integer' })
    end
end

expectFieldReads([[
---@param item { mode?: 'on', id: integer } | { mode: 'on', id: string }
local function read(item)
    if item.mode ~= 'on' then return item.id end
end
]], { '"on" | nil', 'integer' })

do
    local classify = [[
---@overload fun(x: nil): 'absent'
---@overload fun(x: boolean): 'boolean'
---@overload fun(x: table): 'object'
local function classify(x) end
---@type { part?: table, other?: table }
local data
]]
    expectFieldReads(classify .. [[
if classify(data and data.part) == 'object' then
    local part = data['part']
    local other = data.other
    consume()
    return data.part
end
return data.part
]], { 'table | nil', 'table', 'table | nil', 'table | nil', 'table | nil' })
    expectFieldReads(classify .. [[
if classify(data.part) == 'object' then
    consume(data.part, mutate(), data.part)
end
]], { 'table | nil', 'table', 'table' })
    expectFieldReads(classify .. [[
if classify(data.part) ~= 'object' then return end
local changed = {}
for i = 1, limit do
    local key = keyOf(i) or tostring(i)
    mutate()
    if hasKey(data.part, key) then changed[#changed+1] = key end
end
]], { 'table | nil', 'table' })
    expectFieldReads(classify .. [[
if classify(data.part) == 'object' then
    local function later()
        return data.part
    end
end
]], { 'table | nil', 'table | nil' })
    expectFieldReads(classify .. [[
if classify(data.part) == 'absent' then
    mutate()
    return data.part
end
]], { 'table | nil', 'table | nil' })
    expectFieldReads(classify .. [[
if classify(data.part) == 'absent' then
    return data.part
end
return data.part
]], { 'table | nil', 'nil', 'table' })
    expectFieldReads(classify .. [[
if classify(data.part) == 'object' then
    data.other = nil
    return data.part
end
]], { 'table | nil', 'table' })
end

expectFieldReturnType([[
---@type any
local msg
---@cast msg {shopList: table<integer, {id: integer}>}
return msg.shopList[1].id
]], 'integer')

expectFieldReturnType([[
---@type { state: string }
local msg
---@cast msg.state 'ready'
return msg.state
]], '"ready"')

expectFieldReturnType([[
local object = { value = 1 }
---@cast object.value +?
return object.value
]], '1 | nil')

expectFieldReturnType([[
---@type { value: string? }
local object
---@cast object.value -?
return object.value
]], 'string')

expectFieldReturnType([[
---@type { value: string? }
local object
---@cast object.value -nil
return object.value
]], 'string')

expectFieldReturnType([[
local first = { value = 1 }
local second = { value = 2 }
local alias = first
if condition then
    alias = second
end
---@cast alias.value +?
return alias.value
]], '1 | 2 | nil')

expectFieldReturnType([[
local obj = { alpha = 1, beta = 2 }
---@type string
local key
---@cast obj[key] string
return obj.alpha
]], 'string | 1')

expectFieldReturnType([[
---@type { alpha: integer, beta: integer }
local obj
---@type string
local key
---@cast obj[key] string
return obj.alpha
]], 'string | integer')

expectFieldReturnType([[
local value = 1
---@cast value string
return value
]], 'string')

expectFieldReturnType([[
---@type string[]?
local state
local function reset()
    state = {}
end
if condition then
    reset()
end
---@cast state -nil
return state
]], 'string[]')

expectFieldReturnType([[
local value = 1
return true
    ---@cast value string
    and value
]], 'string')

expectFieldReturnType([[
local value = 1
local ignored = false
    ---@cast value string
    and value
return value
]], '1')

expectFieldReturnType([[
local value = 1
if not (condition == true
    ---@cast value string
    and condition) then
    return
end
return value
]], 'string')

expectFieldReturnType([[
local object = { value = 1 }
return false
    ---@cast object.value string
    or object.value
]], 'string')

expectFieldReturnType([[
local _ENV = { value = 1 }
---@cast value string
value = 2
return value
]], '2')

expectFieldReturnType([[
local _ENV = { value = 1 }
---@cast value string
return value
]], 'string')

expectFieldReturnType([[
GlobalValue = 1
---@cast GlobalValue string
local env = _ENV
env.GlobalValue = 2
return GlobalValue
]], '2')

expectFieldReturnType([[
GlobalValue = 1
---@cast GlobalValue string
_ENV.GlobalValue = 2
return GlobalValue
]], '2')

expectFieldReturnType([[
GlobalValue = 1
local env = _ENV
---@cast env.GlobalValue string
return GlobalValue
]], 'string')

expectFieldReturnType([[
GlobalValue = 1
---@cast _ENV.GlobalValue string
return GlobalValue
]], 'string')

expectFieldReturnType([[
GlobalValue = 1
---@cast GlobalValue string
return _ENV.GlobalValue
]], 'string')

expectFieldReturnType([[
GlobalValue = 1
---@cast GlobalValue string
local _ENV = { GlobalValue = 2 }
return GlobalValue
]], '2')

expectFieldReturnType([[
GlobalValue = 1
---@cast GlobalValue string
---@cast GlobalValue boolean
return GlobalValue
]], 'boolean')

expectFieldReturnType([[
GlobalValue = 1
if condition then
    ---@cast GlobalValue string
else
    ---@cast GlobalValue boolean
end
return GlobalValue
]], 'string | boolean')

expectFieldReturnType([[
GlobalValue = 1
if condition then
    ---@cast GlobalValue string
end
return GlobalValue
]], 'string | 1')

expectFieldReturnType([[
GlobalValue = 1
---@cast GlobalValue string
if condition then
    GlobalValue = 2
end
return GlobalValue
]], '2 | string')

expectFieldReturnType([[
GlobalValue = 1
---@cast GlobalValue string
GlobalValue = 2
return GlobalValue
]], '2')

expectFieldReturnType([[
GlobalValue = 1
---@cast GlobalValue string
return GlobalValue
]], 'string')

expectFieldReturnType([[
---@type { value: integer, other: integer }
local obj
if condition then
    ---@cast obj.value string
else
    ---@cast obj.other boolean
end
return obj.value
]], 'string | integer')

expectFieldReturnType([[
---@type { value: integer }
local obj
while condition do
    ---@cast obj.value string
end
return obj.value
]], 'string | integer')

expectFieldReturnType([[
---@type { value: integer, other: integer }
local obj
if condition then
    ---@cast obj.value string
else
    obj.other = 1
end
return obj.value
]], 'string | integer')

expectFieldReturnType([[
---@type { value: integer }
local obj
if condition then
    ---@cast obj.value string
else
    ---@cast obj.value boolean
end
return obj.value
]], 'string | boolean')

expectFieldReturnType([[
---@type { value: integer }
local obj
---@cast obj.value string
---@cast obj.value boolean
return obj.value
]], 'boolean')

expectFieldReturnType([[
---@type { value: integer }
local obj
---@cast obj.value string
---@cast obj.value +boolean
return obj.value
]], 'string | boolean')

expectFieldReturnType([[
local obj = { nested = { value = 1 } }
---@cast obj.nested.value string
---@cast obj.nested.value +boolean
return obj.nested.value
]], 'string | boolean')

expectFieldReturnType([[
---@type { value: string | integer }
local obj
local key = 'value'
---@cast obj[key] string
return obj.value
]], 'string')

expectFieldReturnType([[
local obj = { value = 1 }
local key = 'value'
---@cast obj[key] string
return obj.value
]], 'string')

expectFieldReturnType([[
---@type { value: string | integer }
local obj
---@cast obj.value -integer
return obj.value
]], 'string')

expectFieldReturnType([[
local obj = { value = 1 }
---@cast obj.value +string
return obj.value
]], '1 | string')

expectFieldReturnType([[
---@type { nested: { value: string | integer } }
local obj
if condition then
    ---@cast obj.nested.value string
end
return obj.nested.value
]], 'string | integer')

expectFieldReturnType([[
---@type { nested: { value: string | integer } }
local obj
---@cast obj.nested.value string
if condition then
    obj.nested.value = 1
end
return obj.nested.value
]], 'string | integer')

expectFieldReturnType([[
local obj = { nested = { value = 1 } }
if condition then
    ---@cast obj.nested.value string
end
return obj.nested.value
]], 'string | 1')

expectFieldReturnType([[
local obj = { nested = { value = 1 } }
---@cast obj.nested.value string
if condition then
    obj.nested.value = false
end
return obj.nested.value
]], 'false | string')

expectFieldReturnType([[
local first = { nested = { value = 1 } }
local second = { nested = { value = 1 } }
---@cast first.nested.value string
return second.nested.value
]], '1')

expectFieldReturnType([[
---@type { nested: { value: string | integer } }
local first
---@type { nested: { value: string | integer } }
local second
---@cast first.nested.value string
return second.nested.value
]], 'string | integer')

expectFieldReturnType([[
local object = { nested = { value = 1 } }
local first = object
local second = first
---@cast second.nested.value string
return object.nested.value
]], 'string')

expectFieldReturnType([[
local object = { nested = { value = 1 } }
local first = object.nested
local second = first
---@cast second.value string
return object.nested.value
]], 'string')

expectFieldReturnType([[
local object = { nested = { value = 1 } }
local first = object.nested
local second = first
---@cast object.nested.value string
return second.value
]], 'string')

expectFieldReturnType([[
local object = { nested = { value = 1 } }
local first = object
local second = first
if condition then
    ---@cast second.nested.value string
end
return object.nested.value
]], 'string | 1')

expectFieldReturnType([[
local object = { nested = { value = 1 } }
local first = object
local second = first
---@cast second.nested.value string
object.nested.value = false
return first.nested.value
]], 'false')

expectFieldReturnType([[
local first = { value = 1 }
local second = { value = 2 }
local alias = first
if condition then
    alias = second
end
---@cast alias.value string
return alias.value
]], 'string')

expectFieldReturnType([[
local first = { value = 1 }
local second = { value = 2 }
local alias = first
if condition then
    alias = second
end
if other then
    ---@cast alias.value string
end
return alias.value
]], 'string | 1 | 2')

expectFieldReturnType([[
local first = { value = 1 }
local second = { value = 2 }
local alias = first
if condition then
    alias = second
end
alias.value = 'text'
return alias.value
]], '"text"')

expectFieldReturnType([[
local first = { value = 1 }
local second = { value = 2 }
local alias = first
if condition then
    alias = second
end
---@cast alias.value string
alias = first
return alias.value
]], 'string | 1')

expectFieldReturnType([[
local first = { value = 1 }
local second = { value = 2 }
local alias = first
if condition then
    alias = second
end
---@cast alias.value string
if other then
    alias = first
end
return alias.value
]], 'string | 1')

expectFieldReturnType([[
local first = { value = 1 }
local second = { value = 2 }
local sameObject = second
local alias = first
if condition then
    alias = second
end
alias.value = 'text'
if other then
    alias = sameObject
end
return alias.value
]], '"text" | 2')

expectFieldReturnType([[
local first = { value = 1 }
local second = { value = 2 }
local alias = first
if condition then
    alias = second
end
alias, alias.value = first, 'text'
return alias.value
]], '"text" | 1')

expectFieldReturnType([[
local first = { value = 1 }
local second = { value = 2 }
local alias = first
if condition then
    alias = second
end
---@cast alias.value string
return first.value
]], 'string | 1')

expectFieldReturnType([[
local first = { value = 1 }
local second = { value = 2 }
local alias = first
if condition then
    alias = second
end
alias.value = 'text'
return first.value
]], '"text" | 1')

expectFieldReturnType([[
local first = { value = 1 }
local second = { value = 2 }
local third = { value = 3 }
local alias = first
if condition then
    alias = second
end
---@cast alias.value string
return third.value
]], '3')

expectFieldReturnType([[
local first = { value = 1 }
local second = { value = 2 }
local alias = first
if condition then
    alias = second
end
---@cast alias.value string
return second.value
]], 'string | 2')

expectFieldReturnType([[
local first = { value = 1 }
local second = { value = 2 }
local alias = first
if condition then
    alias = second
end
---@cast alias.value string
---@cast first.value boolean
return first.value
]], 'boolean')

expectFieldReturnType([[
local object = { nested = { value = 1 } }
local old = object.nested
object.nested = { value = 2 }
---@cast old.value string
return object.nested.value
]], '2')

expectFieldReturnType([[
local obj = { nested = { value = 1 } }
local alias = obj
---@cast obj.nested.value string
return alias.nested.value
]], 'string')

expectFieldReturnType([[
---@type { nested: { value: string | integer } }
local obj
---@cast obj.nested.value string
return obj.nested.value
]], 'string')

expectFieldReturnType([[
---@type { nested: { value: string | integer } }
local obj
---@cast obj.nested.value string
obj.nested.value = 1
return obj.nested.value
]], 'string | integer')

expectFieldReturnType([[
---@type { nested: { value: string | integer } }
local obj
---@cast obj.nested.value string
obj.nested = { value = 1 }
return obj.nested.value
]], 'string | integer')

expectFieldReturnType([[
---@type { nested: { value: string | integer } }
local obj
local alias = obj
---@cast obj.nested.value string
return alias.nested.value
]], 'string')

expectFieldReturnType([[
---@type { nested: { value: string | integer } }
local first
---@type { nested: { value: string | integer } }
local second
local alias = first
alias = second
---@cast first.nested.value string
return alias.nested.value
]], 'string | integer')

expectFieldReturnType([[
---@type { nested: { value: string | integer } }
local obj
local alias = obj
---@cast obj.nested.value string
obj = { nested = { value = 1 } }
return alias.nested.value
]], 'string')

expectFieldReturnType([[
---@type { nested: { value: string | integer } }
local obj
local alias = obj
obj = { nested = { value = 1 } }
---@cast obj.nested.value string
return alias.nested.value
]], 'string | integer')

expectFieldReturnType([[
---@type { nested: { value: string | integer } }
GlobalObject = {}
---@cast GlobalObject.nested.value string
return GlobalObject.nested.value
]], 'string')

expectFieldReturnType([=[
--[[@@@ alias ModName string
@definition
return lua.findModules(lua.text):map(lua.definition)
]]
---@class Box
---@field name ModName?
---@type Box
local box
if not box.name then return end
return box.name
]=], 'string')

do
    local vm = newVM()
    local ast = snapshot.parse([[
local view
view = { value = 1 }
function view:first()
    return function () return self.value end
end
view = { value = 'second' }
function view:second()
    return self.value
end
function view:replace()
    local previous = self.value
    self = { value = 3 }
    return self.value
end
view = nil
]])
    vm:publish('receiver.lua', ast)
    local results = {}
    for node in guide.eachKind(ast, 'field') do
        local value, complete = vm:evaluate('receiver.lua', node)
        lt.assertEquals(complete, true)
        results[#results+1] = value
    end
    lt.assertEquals(results, { 1, 'second', 'second', 3 })
end

do
    local vm = newVM()
    local ast = snapshot.parse([[
local M = {}
function M:check() return self.ready end
M.ready = 42
return M
]])
    vm:publish('later.lua', ast)
    local read, target
    for node in guide.eachKind(ast, 'field') do
        if ast.data[ast.first[node]] == 'self' then
            read = node
        else
            target = ast.next[ast.first[node]]
        end
    end
    assert(read and target)
    lt.assertEquals(vm:getFieldStatus('later.lua', read), 'found')
    lt.assertEquals(vm:evaluate('later.lua', read), 42)
    lt.assertEquals(vm:getFieldDefinitions('later.lua', read), { ['later.lua'] = { target } })
end

local maybeField = [[
---@alias MaybeField string
---@alias MaybeField nil
---@class Box
---@field uri MaybeField
---@type Box
local box
]]

expectFieldReturnType(maybeField .. [[
---@type (fun(value: any))?
local f
if f ~= nil then return end
if not box.uri then return end
f?(mutate())
return box.uri
]], 'string', { nonestandardSymbols = { '?(' } })

expectFieldReturnType(maybeField .. [[
local f = nil
if not box.uri then return end
f?(mutate())
return box.uri
]], 'string', { nonestandardSymbols = { '?(' } })

expectFieldReturnType(maybeField .. [[
local f = nil
if not box.uri then return end
local result = f?[mutate()]
return box.uri
]], 'string', { nonestandardSymbols = { '?[' } })

expectFieldReturnType(maybeField .. [[
local function f(value) end
if not box.uri then return end
f?(mutate())
return box.uri
]], 'string', { nonestandardSymbols = { '?(' } })

expectFieldReturnType(maybeField .. [[
local f = nil
---@cast f fun(value: any)
if not box.uri then return end
f?(mutate())
return box.uri
]], 'string', { nonestandardSymbols = { '?(' } })

do
    local vm = newVM()
    local ast = snapshot.parse(maybeField .. [[
    local function run(f)
        if not box.uri then return end
        f?(mutate())
        return box.uri
    end
    ]], { nonestandardSymbols = { '?(' } })
    lt.assertEquals(#ast.errors, 0)
    vm:publish('test.lua', ast)
    local field
    for node, kind in ipairs(ast.kind) do
        if kind == 'field' then
            field = node
        end
    end
    local value, complete = vm:evaluate('test.lua', assert(field))
    lt.assertEquals(complete, true)
    value, complete = ls.vm.expandAliases(value)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'string')
end

expectFieldReturnType([[
---@type (fun(): (true, string))?
local f
local first, second = f?()
if not first then return end
return second
]], 'string', { nonestandardSymbols = { '?(' } })

expectFieldReturnType(maybeField .. [[
if box.uri == nil then return end
return box['uri']
]], 'string')

expectFieldReturnType([[
---@class BranchAssignOriginal
---@field original boolean
---@class BranchAssignReplacement
---@field replacement boolean
---@type BranchAssignOriginal
local initial
---@type BranchAssignReplacement
local replacement
---@type boolean
local condition
local value = initial
if condition then
    value = replacement
end
return value
]], 'BranchAssignOriginal | BranchAssignReplacement')

expectFieldReturnType([[
---@class BranchAssignGuardOriginal
---@field a integer?
---@class BranchAssignGuardReplacement
---@field b integer
---@type BranchAssignGuardOriginal | BranchAssignGuardReplacement
local initial
local value = initial
---@type BranchAssignGuardReplacement
local replacement
if value.a then
    value = replacement
end
return value
]], 'BranchAssignGuardOriginal | BranchAssignGuardReplacement')

expectFieldReturnType(maybeField .. [[
if box.uri == nil then return end
box = anotherBox
return box.uri
]], 'string | nil')

expectFieldReturnType([[
---@class State
---@field lines integer[]
---@return State?
local function getState() end
local state = getState()
---@type integer
local index
if not state then return end
local lines = state.lines
return lines[index]
]], 'integer')

expectFieldReturnType([[
---@class State
---@field lines integer[]
---@type State?
local state
---@type integer
local index
if not state then return end
return state.lines[index]
]], 'integer')

expectFieldReturnType([[
---@class State
---@field lines integer?[]
---@type State?
local state
---@type integer
local index
if not state then return end
return state.lines[index]
]], 'integer | nil')

expectFieldReturnType(maybeField .. [[
local alias = box
if box.uri == nil then return end
alias['uri'] = nil
return box.uri
]], 'string | nil')

expectFieldReturnType(maybeField .. [[
---@type Box
local _ENV
if _ENV.uri == nil then return end
uri = nil
return _ENV.uri
]], 'string | nil')

do
    local prefix = maybeField .. [[
---@type table
local other
]]
    for _, write in ipairs {
        'other[key] = nil',
        'other.events[key] = nil',
        'other.backup = box; other.events[key] = nil',
        'local out = flag and box or other; other[key] = nil',
    } do
        expectFieldReturnType(prefix .. 'if not box.uri then return end\n' .. write .. '\nreturn box.uri', 'string')
    end
    expectFieldReturnType(prefix .. [[
local alias = box
if not alias.uri then return end
box[key] = nil
return alias.uri
]], 'string | nil')
    expectFieldReturnType(prefix .. [[
other.events = box
local alias = other.events
if not box.uri then return end
alias[key] = nil
return box.uri
]], 'string | nil')
    for _, write in ipairs {
        'local out = box; out[key] = nil',
        'local out = flag and box or other; out[key] = nil',
        'local out = other; if flag then out = box end; out[key] = nil',
        'other.events = box; other.events[key] = nil',
        'local out = { events = box }; out.events[key] = nil',
        'local out = other; out.events = box; other.events[key] = nil',
        'local out = flag and other or {}; out.events = box; other.events[key] = nil',
        'local out = {}; if flag then out = other end; out.events = box; other.events[key] = nil',
        'local out = other; other.events = box; out.events[key] = nil',
        'local out = other; out = box; local copy = out; copy[key] = nil',
    } do
        expectFieldReturnType(prefix .. 'if not box.uri then return end\n' .. write .. '\nreturn box.uri', 'string | nil')
    end
    local chain = { 'local out0 = other' }
    for i = 1, 70 do
        chain[#chain+1] = 'local out{} = out{}' % { i, i - 1 }
    end
    expectFieldReturnType(prefix .. table.concat(chain, '\n') .. [[

if not box.uri then return end
out70[key] = nil
return box.uri
]], 'string | nil')
end

expectFieldReturnType(maybeField .. [[
local function replace(other) box = other end
if not box.uri then return end
return box['uri']
]], 'string')

expectFieldReturnType(maybeField .. [[
local function replace(other) box = other end
if not box.uri then return end
replace(other)
return box.uri
]], 'string | nil')

expectFieldReturnType(maybeField .. [[
local function replace(other) box = other end
if not box.uri then return end
box[key] = nil
return box.uri
]], 'string | nil')

expectFieldReturnType(maybeField .. [[
if box.uri == nil then return end
box[key] = nil
return box.uri
]], 'string | nil')

expectFieldReturnType(maybeField .. [[
if box.uri == nil then return end
box.other = nil
return box.uri
]], 'string')

expectFieldReturnType(maybeField .. [[
if box.uri == nil then return end
mutate()
return box.uri
]], 'string')

expectFieldReturnType(maybeField .. [[
if box.uri == nil then return end
if condition then
    box.uri = nil
    return
end
return box.uri
]], 'string')

expectFieldReturnType(maybeField .. [[
if box.uri == nil then end
return box.uri
]], 'string | nil')

expectFieldReturnType(maybeField .. [[
if not box.uri then return end
return box['uri']
]], 'string')

expectFieldReturnType(maybeField .. [[
if not box.uri then return end
mutate()
return box.uri
]], 'string')

expectFieldReads(maybeField .. [[
if not box.uri then return end
local first = box.uri == mutate()
local second = mutate() == box.uri
return first, second
]], { 'string | nil', 'string', 'string' })

expectFieldReads(maybeField .. [[
local function clear() box.uri = nil end
if not box.uri then return end
consume(box.uri, clear(), box.uri)
]], { 'string | nil', 'string', 'string | nil' })

expectFieldReads(maybeField .. [[
local f = nil
if not box.uri then return end
local first = box.uri == f?()
local second = f?() == box.uri
return first, second
]], { 'string | nil', 'string', 'string' }, { nonestandardSymbols = { '?(' } })

expectFieldReads([[
local t = {}
local function read()
    if t.timer then return t.timer end
end
register(read)
t.timer = 42
return read
]], { 'unknown', 'truly' })

expectFieldReads([[
local box = { item = 1 }
---@type boolean
local flag
if flag then
    box.item = 8
else
    return box.item
end
return box.item
]], { '1', '8' })

expectFieldReads([[
local box = { item = 1 }
---@type boolean
local flag
if flag then
    goto done
end
::done::
box.item = 8
return box.item
]], { '8' })

local anyField = [[
---@class Box
---@field value any
---@type Box
local box
]]

expectFieldReturnType(anyField .. [[
if not box.value then return end
return box.value
]], 'truly')

expectFieldReturnType(anyField .. [[
if box.value then return end
return box.value
]], 'false | nil')

---@async
local function expectReadTypes(code, expected, options, name)
    local vm = newVM()
    local ast = snapshot.parse(code, options)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('test.lua', ast)
    name = name or 'value'
    local index = 0
    for nodeId, kind in ipairs(ast.kind) do
        if kind == 'read' and ast.data[nodeId] == name then
            index = index + 1
            local value, complete = vm:evaluate('test.lua', nodeId)
            lt.assertEquals(complete, true, code)
            value, complete = ls.vm.expandAliases(value)
            lt.assertEquals(complete, true, code)
            local actual = ls.vm.viewValue(value)
            lt.assertEquals(actual, expected[index], 'read #{} of {}\n{}' % { index, name, code })
        end
    end
    lt.assertEquals(index, #expected, code)
end

for _, case in ipairs {
    { 'value + item.score', 'integer | nil' },
    { '1', 'integer' },
} do
    expectReadTypes(([[
---@param value integer?
local function run(value, items)
    return function ()
        if not value then
            value = 0
            for _, item in ipairs(items) do
                value = {}
            end
            value = value // 3
        end
        local after = value
        return after
    end
end
]]) % { case[1] }, { case[2] }, nil, 'after')
end

expectFieldReturnType([[
---@type { score: integer? }
local item
for i = 1, 3 do
    item.score = item.score + i
end
return item.score
]], 'integer | nil')

do
    ---@async
    local function checkSetter(setter, expected)
        expectReadTypes([[
---@type fun()?
local value
local function use(run)
    if not value then return end
    run()
    local after = value
    return after
end
]] .. setter, { expected }, nil, 'after')
    end
    checkSetter([[
---@param f fun()
local function set(f) value = f end
]], 'function')
    checkSetter([[
local function set() value = function() end end
]], 'function')
    for _, setter in ipairs {
        'local function set(f) value = f end',
        '---@param f fun()?\nlocal function set(f) value = f end',
        '---@param f? fun()\nlocal function set(f) value = f end',
        '---@param f any\nlocal function set(f) value = f end',
        '---@overload fun()\n---@param f fun()\nlocal function set(f) value = f end',
        '---@param f fun()\nlocal function set(f) f = nil; value = f end',
        '---@param f fun()\nlocal function set(f) value = f end\nlocal function clear() value = nil end',
        'local function set() value = get() end',
    } do
        checkSetter(setter, 'function')
    end
end

expectReadTypes([[
local map
local function reset() map = nil end
local function build(list)
    if map then return end
    map = {}
    for i, k in ipairs(list()) do
        map[k] = i
    end
    consume(map)
    local after = map
    return after
end
]], { 'table' }, nil, 'after')

expectReadTypes([[
---@type boolean?
local value
local function clear() value = nil end
local function use(run)
    if value then
        consume(run(), value, clear(), value)
    end
end
]], { 'boolean | nil', 'boolean | nil', 'boolean', 'boolean | nil' })

expectReadTypes([[
---@type string?
local value
local function clear() value = nil end
if value then
    run()
    consume(value)
    run(clear)
    consume(value)
end
]], { 'string | nil', 'string | nil', 'string', 'string | nil' })

expectReadTypes([[
---@type boolean?
local value
local function set() value = false end
local function use(run)
    if value then
        print(run(), value)
        return value
    end
end
]], { 'boolean | nil', 'boolean | nil', 'boolean', 'boolean' })

expectReadTypes([[
---@type boolean?
local value
local function set() value = true end
local function use(run)
    if value then
        value = nil
        run()
        return value
    end
end
]], { 'boolean | nil', 'boolean | nil', 'true', 'boolean | nil' })

do
    local options = { version = 'Lua 5.1', jit = true, enableLuaJITExtensions = true }
    local prefix = '---@param value string?\nlocal function f(value)\n'
    expectReadTypes(prefix .. 'return value ? value : value end', { 'string | nil', 'string', 'nil' }, options)
    expectReadTypes(prefix .. 'return value ?? value end', { 'string | nil', 'nil' }, options)
    expectReadTypes(prefix .. 'return !value || value end', { 'string | nil', 'string' }, options)
    expectReadTypes(prefix .. 'return value != nil && value end', { 'string | nil', 'string' }, options)
end

expectReadTypes([[
---@return integer
local function normalize(input) end
local function schedule(value)
    value = normalize(value or 3)
    if condition then value = 2 end
    return function() return value end
end
]], { 'any', 'any', 'integer', 'integer | 2' })

expectReadTypes([[
local function schedule(value)
    if condition then value = 2 end
    return function() return value end
end
schedule('initial')
]], { '"initial"', '"initial" | 2' })

expectReadTypes([[
local function schedule(value)
    queue(function() return value end)
    value = 2
end
schedule('initial')
]], { '"initial" | 2', '"initial"' })

expectReadTypes([[
---@param value boolean?
local function schedule(value)
    local function reset() value = false end
    if value then
        run(function() use(value) end)
    end
end
]], { 'boolean | nil', 'boolean | nil', 'boolean' })

local branchAssignment = [[
---@type any
local input
---@type string
local replacement
]]

expectReadTypes(branchAssignment .. [[
local value = input
if value then
    return
else
    value = replacement
end
use(value)
]], { 'any', 'false | nil', 'string' })

expectReadTypes(branchAssignment .. [[
local value = input
if value then
    goto done
else
    value = replacement
end
use(value)
::done::
]], { 'any', 'false | nil', 'string' })

expectReadTypes(branchAssignment .. [[
while condition do
    local value = input
    if value then
        break
    else
        value = replacement
    end
    use(value)
end
]], { 'any', 'false | nil', 'string' })

expectReadTypes(branchAssignment .. [[
while condition do
    local value = input
    if value then
        continue
    else
        value = replacement
    end
    use(value)
end
]], { 'any', 'false | nil', 'string' }, { nonestandardSymbols = { 'continue' } })

local loopAssignments = [[
---@class LoopOriginal
---@class LoopReplacement
---@class LoopDead
---@type LoopOriginal
local original
---@type LoopReplacement
local replacement
---@type LoopDead
local dead
local value = original
]]

expectFieldReturnType(loopAssignments .. [[
while condition do
    value = replacement
    continue
    value = dead
end
return value
]], 'LoopOriginal | LoopReplacement', { nonestandardSymbols = { 'continue' } })

expectFieldReturnType(loopAssignments .. [[
repeat
    value = replacement
    continue
    value = dead
until condition
return value
]], 'LoopReplacement', { nonestandardSymbols = { 'continue' } })

expectFieldReturnType(loopAssignments .. [[
for _ = 1, 3 do
    value = replacement
    continue
    value = dead
end
return value
]], 'LoopOriginal | LoopReplacement', { nonestandardSymbols = { 'continue' } })

expectFieldReturnType(loopAssignments .. [[
for _ in iterator do
    value = replacement
    continue
    value = dead
end
return value
]], 'LoopOriginal | LoopReplacement', { nonestandardSymbols = { 'continue' } })

expectFieldReturnType(loopAssignments .. [[
while condition do
    while condition do
        continue
    end
    value = replacement
    break
end
return value
]], 'LoopOriginal | LoopReplacement', { nonestandardSymbols = { 'continue' } })

local anyLocal = [[
---@type any
local value
]]

expectReadTypes([[
---@type string
local value
if value == 'ready' then
    use(value)
else
    use(value)
end
use(value)
]], { 'string', '"ready"', 'string', 'string' })

expectReadTypes([[
---@type any
local value
---@cast value string
if value == 'ready' then
    use(value)
end
]], { 'any', 'string', '"ready"' })

expectReadTypes([[
---@type any
local value
if value == 'ready' then
    ---@cast value number
    if value == 4 then
        use(value)
    end
end
]], { 'any', '"ready"', 'number', '4' })

expectReadTypes([[
---@type 'red' | 'blue'
local value
if 'red' ~= value then
    use(value)
else
    use(value)
end
]], { '"red" | "blue"', '"blue"', '"red"' })

expectReadTypes([[
---@type boolean
local value
if value == false then
    use(value)
else
    use(value)
end
]], { 'boolean', 'false', 'true' })

expectReadTypes([[
---@type string
local value
if value == 'red' or value == 'blue' then
    use(value)
end
]], { 'string', 'string', '"red" | "blue"' })

expectReadTypes([[
---@type 'red' | 'blue' | 'green'
local value
if value ~= 'red' and value ~= 'blue' then
    use(value)
end
]], { '"red" | "blue" | "green"', '"blue" | "green"', '"green"' })

-- 分支共享外层比较事实，内层排除不能污染兄弟分支或合流点。
expectReadTypes([[
---@type 'red' | 'blue' | 'green'
local value
if value ~= 'red' then
    if value ~= 'blue' then
        use(value)
    else
        use(value)
    end
    use(value)
end
use(value)
]], { '"red" | "blue" | "green"', '"blue" | "green"', '"green"', '"blue"', '"blue" | "green"', '"red" | "blue" | "green"' })

expectReadTypes([[
---@type 'red' | 'blue'
local value
while value ~= 'red' do
    use(value)
    value = 'red'
end
use(value)
]], { '"red" | "blue"', '"blue"', '"blue"', '"red"' })

expectReadTypes([[
---@type string
local value
---@type string
local other
if value == 'red' or other then
    use(value)
end
]], { 'string', 'string' })

expectReadTypes([[
---@type string
local value
---@type string
local other
if value == other then
    use(value)
end
]], { 'string', 'string' })

expectReadTypes([[
---@type integer
local value
if (-2) == (value) then
    use(value)
else
    use(value)
end
]], { 'integer', '-2', 'integer' })

expectReadTypes([[
---@type string?
local value
if nil == value then
    use(value)
else
    use(value)
end
]], { 'string | nil', 'nil', 'string' })

expectReadTypes([[
---@type string
local value
if value ~= 'ready' then return end
value = 'other'
use(value)
]], { 'string', '"ready"', 'string' })

do
    local vm = newVM()
    local code = [[
    ---@class Box
    ---@field value string
    ---@type Box
    local box
    if box.value ~= 'ready' then return end
    return box.value
    ]]
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('test.lua', ast)
    local value, complete = vm:evaluate('test.lua', returnRead(ast))
    lt.assertEquals(complete, true)
    lt.assertEquals(value, 'ready')
end

expectFieldReturnType([[
---@class Box
---@field value string
---@type Box
local box
if box.value ~= 'ready' then return end
box.value = 'other'
return box.value
]], 'string')

expectFieldReturnType([[
---@class Box
---@field value string
---@type Box
local box
if box.value ~= 'ready' then return end
mutate()
return box.value
]], '"ready"')

expectFieldReturnType([[
---@class Box
---@field value string
---@type Box
local box
---@param (mutable) box Box
local function mutate(box) end
if box.value ~= 'ready' then return end
mutate(box)
return box.value
]], 'string')

expectReadTypes(anyLocal .. [[
if value then
    use(value)
else
    use(value)
end
return value
]], { 'any', 'truly', 'false | nil', 'any' })

expectReadTypes(anyLocal .. [[
if not (value) then
    use(value)
else
    use(value)
end
]], { 'any', 'false | nil', 'truly' })

local negatedOr = [[
---@type any
local first
---@type any
local second
---@type any
local third
if not (first or second or third) then
    return first, second, third
end
]]

expectReadTypes(negatedOr, { 'any', 'false | nil' }, nil, 'first')
expectReadTypes(negatedOr, { 'any', 'false | nil' }, nil, 'second')
expectReadTypes(negatedOr, { 'any', 'false | nil' }, nil, 'third')

expectReadTypes([[
---@alias Maybe string
---@alias Maybe falsy
---@type Maybe
local value
if value then
    use(value)
else
    use(value)
end
]], { 'string | false | nil', 'string', 'false | nil' })

expectReadTypes([[
---@type boolean
local value
if not value then return value end
return value
]], { 'boolean', 'false', 'true' })

expectReadTypes(anyLocal .. [[
if not value then return end
value = nil
return value
]], { 'any', 'truly', 'any' })

expectReadTypes(anyLocal .. [[
if value then return end
if value == nil then return end
return value
]], { 'any', 'false | nil', 'false' })

expectReadTypes(anyLocal .. [[
while not value do
    use(value)
end
return value
]], { 'any', 'false | nil', 'truly' })

expectReadTypes([[
---@alias Maybe string
---@alias Maybe nil
---@type Maybe
local value
use(value)
if value ~= nil then
    use(value)
else
    use(value)
end
return value
]], { 'string | nil', 'string | nil', 'string', 'nil', 'string | nil' })

expectReadTypes([[
---@alias Maybe boolean
---@alias Maybe nil
---@type Maybe
local value
if value ~= nil then
    use(value)
    local function capture()
        return value
    end
    do
        ---@type Maybe
        local value
        value = nil
        use(value)
    end
    use(value)
end
]], { 'boolean | nil', 'boolean', 'boolean', 'boolean | nil', 'boolean | nil', 'boolean' })

expectReadTypes([[
---@alias Maybe string
---@alias Maybe nil
---@type Maybe
local value
if value ~= nil then
    use(value)
    value = value
    use(value)
end
]], { 'string | nil', 'string', 'string', 'string', 'string | nil' })

expectReadTypes([[
local value = 'text'
local function write()
    value = 42
end
local function read()
    return value
end
]], { '"text" | 42', '"text" | 42' })

expectReadTypes([[
local value = 'text'
local function write()
    value = 42
    local function read()
        return value
    end
    return read
end
]], { '"text" | 42', '"text" | 42' })

expectReadTypes([[
---@alias Maybe string
---@alias Maybe nil
---@type Maybe
local value
if value ~= nil then
    if condition then
        value = nil
    else
        use(value)
    end
    use(value)
end
]], { 'string | nil', 'string', 'string', 'string | nil' })

expectReadTypes([[
---@alias Maybe string
---@alias Maybe nil
---@type Maybe
local value
local function clear()
    value = nil
end
if value ~= nil then
    clear()
    use(value)
end
]], { 'string | nil', 'string | nil', 'string | nil' })

local maybeString = [[
---@alias Maybe string
---@alias Maybe nil
---@type Maybe
local value
]]

expectReadTypes(maybeString .. [[
local result = value and use(value)
return value
]], { 'string | nil', 'string', 'string | nil' })

expectReadTypes(maybeString .. [[
return not value or use(value)
]], { 'string | nil', 'string' })

expectReadTypes(maybeString .. [[
return value or use(value)
]], { 'string | nil', 'nil' })

expectReadTypes(maybeString .. [[
return value == nil and use(value)
]], { 'string | nil', 'nil' })

expectReadTypes(maybeString .. [[
if (value and guard) and use(value) then
    use(value)
else
    use(value)
end
]], { 'string | nil', 'string', 'string', 'string | nil' })

expectReadTypes(maybeString .. [[
if value or guard then
    use(value)
else
    use(value)
end
]], { 'string | nil', 'string | nil', 'nil' })

expectReadTypes(maybeString .. [[
if not value then return end
while value or use(value) do
    value = nil
end
]], { 'string | nil', 'string | nil', 'nil', 'string | nil' })

expectFieldReturnType(maybeField .. [[
---@type fun<T>(value: T): T
local function identity(value) end
return box.uri and identity(box['uri'])
]], 'nil | string')

expectFieldReturnType(maybeField .. [[
if not box.uri then return end
local result = box.uri and (box.uri or mutate())
return box.uri
]], 'string')

expectFieldReturnType(maybeField .. [[
if not box.uri then return end
local result = mutate() and box.uri
return box.uri
]], 'string')

expectFieldReturnType(maybeField .. [[
if not box.uri then return end
local result = false and mutate()
return box.uri
]], 'string')

expectFieldReturnType(maybeField .. [[
if not box.uri then return end
local result = condition and mutate()
return box.uri
]], 'string')

do
    local fields = [[
---@type { value: string | false | nil, other: string? }
local box
---@narrow checked
local function check(ignored, checked) end
]]
    local optional = 'string | false | nil'
    expectFieldReturnType(fields .. [[
check(nil, box.value)
return box['value']
]], 'string')
    expectFieldReturnType(fields .. [[
local verify = check
verify(nil, box.value)
return box['value']
]], 'string')
    expectFieldReturnType(fields .. [[
local verify = check
if flag then verify(nil, box['value']) end
return box.value
]], optional)
    expectFieldReturnType(fields .. [[
check(nil, nil ~= box['value'])
return box.value
]], 'string | false')
    expectFieldReturnType(fields .. [[
check(nil, box.value and box.other)
return box.other
]], 'string')
    expectFieldReturnType(fields .. [[
---@narrow old
local function clear(old)
    box.value = nil
end
clear(box.value)
return box.value
]], optional)
    local list = fields .. [[
---@type (string?)[]
local list
local function append(t, item) t[#t+1] = item end
check(nil, list[1])
]]
    expectFieldReturnType(list .. 'return list[1]', 'string')
    expectFieldReturnType(list .. 'append(list, item)\nreturn list[1]', 'string | nil')
    for _, code in ipairs {
        'check(box.value, true)',
        'check(nil, box.value or box.other)',
        'if condition then check(nil, box.value) end',
        'check(nil, box.value) box.value = nil',
        'check(nil, box.value) box = replacement',
        'check(nil, box.value) box[key] = nil',
        'check(nil, box[key])',
    } do
        expectFieldReturnType(fields .. code .. '\nreturn box.value', optional)
    end
end

do
    local declarations = [[
---@type string | false | nil
local value
---@narrow argument
local function witness(argument) end
---@class Guard
---@overload $witness
local guard = {}
]]
    local original = 'string | false | nil'
    expectReadTypes(declarations .. [[
guard(value)
return value
]], { original, 'string' })
    expectReadTypes(declarations .. [[
local verify = guard
verify(value ~= nil)
return value
]], { original, 'string | false' })
    expectReadTypes(declarations .. [[
if enabled then guard(value) end
return value
]], { original, original })
    expectReadTypes(declarations .. [[
guard = function () end
guard(value)
return value
]], { original, original })
    expectReadTypes(declarations .. [[
---@class OtherGuard: Guard
---@overload fun(argument: any)
local other = {}
other(value)
return value
]], { original, original })
    expectFieldReturnType(declarations .. [[
---@type { name?: string }
local user
guard(user.name)
return user.name
]], 'string')
    expectFieldReturnType(declarations .. [[
---@type { name?: string }
local user
guard(user.name)
user.name = nil
return user.name
]], 'string | nil')
end

local maybeTruthy = [[
---@alias Maybe string
---@alias Maybe falsy
---@type Maybe
local value
---@narrow checked
local function check(ignored, checked) end
]]

expectReadTypes(maybeTruthy .. [[
check(nil, value ~= nil)
return value
]], { 'string | false | nil', 'string | false' })

expectReadTypes(maybeTruthy .. [[
check(nil, nil ~= value)
return value
]], { 'string | false | nil', 'string | false' })

expectReadTypes(maybeTruthy .. [[
local verify = check
verify(nil, value)
return value
]], { 'string | false | nil', 'string' })

expectReadTypes(maybeTruthy .. [[
if condition then
    check(nil, value)
elseif value == nil then
    return
end
return value
]], { 'string | false | nil', 'string | false | nil', 'string | false' })

expectReadTypes(maybeTruthy .. [[
check(nil, value)
value = nil
return value
]], { 'string | false | nil', 'string', 'string | false | nil' })

expectReadTypes(maybeTruthy .. [[
if swap then check = function () end end
check(nil, value)
return value
]], { 'string | false | nil', 'string | false | nil' })

do
    local assertion = [[
---@class Unit
---@class Summon: Unit
---@class Pet: Summon
---@class Hero: Unit
---@param checked Unit
---@narrow checked Summon
local function requireSummon(checked) end
]]
    for _, case in ipairs {
        { 'Unit', 'Summon' },
        { 'Summon', 'Summon' },
        { 'any', 'Summon' },
        { 'Pet', 'Pet' },
        { 'Hero | Summon', 'Summon' },
        { 'Hero', 'Hero' },
    } do
        expectReadTypes(assertion .. '---@type ' .. case[1] .. [[

local value
requireSummon(value)
return value
]], { case[1], case[2] })
    end
end


local stringAssertion = [[
---@narrow checked string
local function check(checked) end
]]

expectReadTypes(maybeString .. stringAssertion .. [[
local verify = check
verify(value)
return value
]], { 'string | nil', 'string' })

expectReadTypes([[
---@type any
local value
]] .. stringAssertion .. [[
check(value)
return value
]], { 'any', 'string' })

expectReadTypes([[
---@type number
local value
]] .. stringAssertion .. [[
check(value)
return value
]], { 'number', 'number' })

expectReadTypes([[
---@alias Empty falsy
---@type boolean
local value
---@narrow checked Empty
local function check(checked) end
check(value)
return value
]], { 'boolean', 'false' })

expectReadTypes(maybeString .. stringAssertion .. [[
if condition then
    check(value)
end
return value
]], { 'string | nil', 'string | nil' })

expectReadTypes(maybeString .. stringAssertion .. [[
---@narrow checked string
local function verify(checked) end
if condition then
    check(value)
else
    verify(value)
end
return value
]], { 'string | nil', 'string | nil', 'string' })

expectReadTypes(maybeString .. stringAssertion .. [[
check(value)
value = nil
return value
]], { 'string | nil', 'string', 'string | nil' })

expectReadTypes(maybeString .. stringAssertion .. [[
if swap then check = function () end end
check(value)
return value
]], { 'string | nil', 'string | nil' })

expectReadTypes([[
---@type any
local value
---@narrow checked boolean
local function checkBoolean(checked) end
---@narrow checked
local function checkTruthy(checked) end
checkTruthy(value)
checkBoolean(value)
return value
]], { 'any', 'any', 'true' })

expectReadTypes([[
---@type boolean
local value
---@narrow checked
local function check(checked) end
check(value)
return value
]], { 'boolean', 'true' })

local noReturn = [[
---@return never
local function fail()
    error('缺少值')
end
]]

---@async
local function expectAfterCall(declaration, expected)
    expectReadTypes(maybeString .. declaration .. '\n' .. [[
local function stop() end
if value == nil then stop() end
return value
]], { 'string | nil', expected })
end

expectAfterCall('---@return never # stops here', 'string')
expectAfterCall('---@return string, never', 'string')
expectAfterCall('---@type fun(): never', 'string')
expectAfterCall('---@return never | string', 'string | nil')
expectAfterCall('---@return never?', 'string | nil')
expectAfterCall('---@return ... never', 'string | nil')
expectAfterCall('---@overload fun(): string\n---@return never', 'string | nil')
expectAfterCall('---@return never\n---@overload fun(): string', 'string | nil')

expectReadTypes(maybeString .. noReturn .. [[
local f = fail
if value == nil then f() end
return value
]], { 'string | nil', 'string' })

expectReadTypes(maybeString .. noReturn .. [[
local f = fail
if recover then f = function () end end
if value == nil then f() end
return value
]], { 'string | nil', 'string | nil' })

expectReadTypes(maybeString .. noReturn .. [[
local f = fail
local function replace()
    f = function () end
end
replace()
if value == nil then f() end
return value
]], { 'string | nil', 'string | nil' })

expectReadTypes(maybeString .. [[
local function fail() end
if value == nil then fail() end
return value
]], { 'string | nil', 'string | nil' })

expectReadTypes(maybeString .. noReturn .. [[
if value == nil then fail?() end
return value
]], { 'string | nil', 'string | nil' }, { nonestandardSymbols = { '?(' } })

expectReadTypes(maybeString .. [[
if value == nil then
    do
        return
    end
elseif condition then
    use(value)
end
use(value)
]], { 'string | nil', 'string', 'string' })

expectReadTypes(maybeString .. [[
if value ~= nil then
    use(value)
else
    return
end
use(value)
]], { 'string | nil', 'string', 'string' })

expectReadTypes([[
---@param value boolean?
local function read(value)
    use(value)
    if value == nil then
        value = false
    end
    return value
end
]], { 'boolean | nil', 'boolean | nil', 'nil', 'boolean' })

expectReadTypes([[
---@param value boolean?
---@param fallback boolean?
local function read(value, fallback)
    if value == nil then
        value = false
        value = fallback
    end
    return value
end
]], { 'boolean | nil', 'nil', 'boolean', 'boolean | nil' })

expectReadTypes(maybeString .. [[
if value == nil then
    local function inner()
        return
    end
end
use(value)
]], { 'string | nil', 'string | nil' })

expectReadTypes(maybeString .. [[
if value ~= nil then
    if condition then
        value = nil
        return
    end
    use(value)
end
]], { 'string | nil', 'string', 'string' })

expectReadTypes(maybeString .. [[
if value == nil then
    return
else
    return
end
use(value)
]], { 'string | nil', 'string | nil' })

expectReadTypes(maybeString .. [[
if condition then goto resume end
if value == nil then return end
::resume::
use(value)
]], { 'string | nil', 'string | nil' })

expectReadTypes(maybeString .. [[
while value == nil do
    step()
end
use(value)
]], { 'string | nil', 'string' })

expectReadTypes(maybeString .. [[
while value == nil do
    break
end
use(value)
]], { 'string | nil', 'string | nil' })

expectReadTypes(maybeString .. [[
repeat
    if value == nil then return end
until check(value)
use(value)
]], { 'string | nil', 'string', 'string' })

expectReadTypes(maybeString .. [[
for _ = 1, 3 do
    if value == nil then break end
    use(value)
end
use(value)
]], { 'string | nil', 'string', 'string | nil' })

expectReadTypes(maybeString .. [[
while true do
    while true do
        break
    end
    if value == nil then return end
    break
end
use(value)
]], { 'string | nil', 'string' })

expectReadTypes(maybeString .. [[
if value ~= nil then
    for _ in iterator do
        use(value)
        value = nil
    end
    use(value)
end
]], { 'string | nil', 'string | nil', 'string | nil', 'string | nil' })

expectReadTypes([[
local value = 'text'
if value then
    use(value)
end
]], { '"text"', '"text"' })

local overloadDeclaration = [[
---@overload fun(): true
---@overload fun(): false, string
local function check() end
]]

do
    local vm = newVM()
    ---@async
    local function check(declaration, expected, reversed)
        vm:publish('declaration.lua', snapshot.parse(declaration .. '\nfunction fatal() end'))
        for _, name in ipairs { 'fatal', 'raise', 'reverse' } do
            local uri = name .. '.lua'
            local value, complete = vm:evaluate(uri, returnRead(vm.files[uri]))
            lt.assertEquals(complete, true)
            lt.assertEquals(ls.vm.viewValue(value), name == 'reverse' and reversed or expected, declaration .. ' ' .. name)
        end
    end
    for name, guard in pairs {
        fatal   = 'if not sign then fatal() end',
        raise   = 'if not sign then raise() end',
        reverse = 'if sign then raise() end',
    } do
        local ast = snapshot.parse([[
---@return ...([string, integer] | [nil])
local function parse() end
local raise = fatal
local sign, digits = parse()
]] .. guard .. '\nreturn digits')
        lt.assertEquals(ast.errors, {})
        vm:publish(name .. '.lua', ast)
    end
    check('---@return never', 'integer', 'nil')
    check('---@return string', 'integer | nil', 'integer | nil')
    check('---@overload fun(): string\n---@return never', 'integer | nil', 'integer | nil')
    check('---@return never', 'integer', 'nil')
end

for _, declaration in ipairs {
    '---@return ...[true, table] | ...[false, string]',
    '---@return ...([true, table] | [false, string])',
    '---@return ...[true, table] | [false, string]',
} do
    expectReadTypes(declaration .. [[

local function parse() end
local ok, data = parse()
if ok then return data end
return data
]], { 'table', 'string' }, nil, 'data')
end

expectReadTypes([[
---@return ...[number, number] | nil
local function position() end
local x, y = position()
if x then return y end
return y
]], { 'number', 'nil' }, nil, 'y')

expectReadTypes(overloadDeclaration .. [[
---@return never
local function fail() end
local raise = fail
local ok, err = check()
if not ok then raise() end
return err
]], { 'nil' }, nil, 'err')

expectReadTypes(overloadDeclaration .. [[
---@return never
local function fail() end
local raise = fail
local ok, err = check()
if err then raise() end
return ok
]], { 'true' }, nil, 'ok')

expectReadTypes(overloadDeclaration .. [[
---@return never
local function fail() end
local raise = fail
local ok, err = check()
ok = replacement
if not ok then raise() end
return err
]], { 'nil | string' }, nil, 'err')

local overloadFlow = overloadDeclaration .. [[
local ok, err = check()
if ok then
    use(ok)
    use(err)
else
    use(ok)
    use(err)
end
return ok, err
]]

expectReadTypes(overloadFlow, { 'true | false', 'true', 'false', 'true | false' }, nil, 'ok')
expectReadTypes(overloadFlow, { 'nil', 'string', 'nil | string' }, nil, 'err')

expectReadTypes(overloadDeclaration .. [[
local ok, err = check()
ok = true
if ok then
    use(err)
end
]], { 'nil | string' }, nil, 'err')

expectReadTypes(overloadDeclaration .. [[
local ok, err = check()
local function change()
    ok = false
end
if ok then
    change()
    use(err)
end
]], { 'nil | string' }, nil, 'err')

expectReadTypes(overloadDeclaration .. [[
local ok, err = check()
---@cast ok false
if ok then
    use(err)
end
]], { 'nil | string' }, nil, 'err')

expectReadTypes([[
---@return boolean, string
local function pair()
    return true, 'value'
end
local ok, value = pair()
local box = { ready = true }
if box.ready then
    use(value)
end
]], { 'string' }, nil, 'value')

expectReadTypes(maybeString .. [[
if value == nil then goto done end
use(value)
::done::
use(value)
]], { 'string | nil', 'string', 'string | nil' })

expectReadTypes(maybeString .. [[
do
    if value == nil then goto done end
    do return end
    ::done::
end
if value == nil then return end
::done::
use(value)
]], { 'string | nil', 'nil', 'string' })

expectReadTypes(maybeString .. [[
if value == nil then return end
do
    goto done
    value = nil
end
::done::
use(value)
]], { 'string | nil', 'string | nil', 'string' })

expectReadTypes([[
---@alias Maybe string
---@alias Maybe nil
---@type Maybe
local value
if value ~= nil then
    ::again::
    use(value)
    value = nil
    goto again
end
]], { 'string | nil', 'string | nil', 'string | nil' })

local castTypes = [[
---@class CastBase
---@field id integer
---@class CastDerived: CastBase
---@field name string
---@class CastOther
---@field flag boolean
---@type CastBase | CastDerived
local value
]]

expectFieldReturnType(castTypes .. [[
---@cast value CastDerived
return value
]], 'CastDerived')

expectFieldReturnType(castTypes .. [[
---@cast value CastDerived
return value.name
]], 'string')

expectFieldReturnType(castTypes .. [[
---@cast value -CastBase
return value
]], 'CastDerived')

expectFieldReturnType(castTypes .. [[
---@type CastBase
local value
---@cast value +CastOther
return value
]], 'CastBase | CastOther')

expectFieldReturnType(castTypes .. [[
if condition then
    ---@cast value CastOther
end
return value
]], 'CastBase | CastDerived | CastOther')

expectFieldReturnType(castTypes .. [[
---@cast value CastOther
value = nil
return value
]], 'CastBase | CastDerived')

do
    local vm = newVM()
    ---@async
    local function expectCaptured(body, expected)
        local code = '---@param value string?\nlocal function test(value)\n' .. body .. '\nend'
        local ast = snapshot.parse(code)
        lt.assertEquals(#ast.errors, 0, code)
        vm:publish('cast.lua', ast)
        local count = 0
        for node, kind in ipairs(ast.kind) do
            if kind == 'return' and ast.data[ast.first[node]] == 'value' then
                local result, complete = vm:evaluate('cast.lua', ast.first[node])
                lt.assertEquals(complete, true, code)
                count = count + 1
                lt.assertEquals(ls.vm.viewValue(result), expected[count], code)
            end
        end
        lt.assertEquals(count, #expected, code)
    end
    expectCaptured([[
---@cast value string
return function () return value end
]], { 'string' })
    expectCaptured([[
if value then
    local before = function () return value end
    ---@cast value number?
    local after = function () return value end
    if value then
        return function () return function () return value end end
    end
end
]], { 'string', 'number | nil', 'number' })
    expectCaptured([[
---@cast value string
return function ()
    ---@cast value +?
    local child = function () return value end
    ---@cast value integer
    return value
end
]], { 'string | nil', 'integer' })
    expectCaptured([[
if value then
    return function ()
        ---@cast value string?
        return value
    end
end
]], { 'string | nil' })
    expectCaptured([[
if flag then
    ---@cast value string
end
return function () return value end
]], { 'string | nil' })
    expectCaptured([[
---@cast value string
if value == 'ok' then
    return function () return value end
end
]], { '"ok"' })
    expectCaptured([[
---@overload fun(v: number): 'number'
---@overload fun(v: string): 'string'
local function category(v) end
---@cast value string | number
if category(value) == 'string' then
    local function first() return function () return value end end
    local function second()
        ---@cast value number
        return value
    end
end
]], { 'string', 'number' })
    expectCaptured([[
local function read() return value end
---@cast value string
return read
]], { 'string | nil' })
    expectCaptured([[
---@cast value string
local function read() return value end
---@cast value number
return read
]], { 'string' })
    expectCaptured([[
---@cast value string
return function (value)
    return value
end
]], { 'any' })
    expectCaptured([[
value = other
---@cast value string
return function () return value end
]], { 'string' })
    expectCaptured([[
---@cast value string
local function read() return value end
if flag then value = nil end
return read
]], { 'string | nil' })
    expectCaptured([[
---@cast value string
local function read() return value end
local function reset() value = nil end
return read, reset
]], { 'string | nil' })
end

expectReadTypes([[
---@type table?
local value
---@cast value string?
if value then
    use(value)
end
]], { 'table | nil', 'string | nil', 'string' })

expectReadTypes([[
---@type table?
local value
if value then
    ---@cast value string?
    use(value)
end
]], { 'table | nil', 'table', 'string | nil' })

expectReadTypes([[
---@type string
local value
---@cast value +?
use(value)
]], { 'string', 'string | nil' })

expectReadTypes([[
---@type string
local value
---@cast value ?
use(value)
]], { 'string', 'string | nil' })

expectReadTypes([[
---@type string?
local value
---@cast value -?
use(value)
]], { 'string | nil', 'string' })

expectReadTypes([[
---@type string?
local value
---@cast value -?, +number
use(value)
]], { 'string | nil', 'string | number' })

expectReadTypes([[
---@param value string
local function probe(value)
    if value == nil then
        use(value)
    else
        use(value)
    end
end
]], { 'string', 'never', 'string' })

expectReadTypes([[
---@type string?
local value
if value == nil then
    use(value)
else
    use(value)
end
]], { 'string | nil', 'nil', 'string' })

expectReadTypes(maybeString .. [[
local function f()
    if not value then
        goto SKIP
    end
    use(value)
    ::SKIP::
end
]], { 'string | nil', 'string' })

expectReadTypes(maybeString .. [[
local function f()
    for _ = 1, 3 do
        if not value then
            break
        end
        use(value)
    end
end
]], { 'string | nil', 'string' })

expectReadTypes(maybeString .. [[
local function f()
    for _ = 1, 3 do
        if not value then
            goto CONTINUE
        end
        use(value)
        ::CONTINUE::
    end
end
]], { 'string | nil', 'string' })

expectFieldReads([[
---@class GotoBox
---@field uri? string
---@type GotoBox
local box
if not box.uri then
    goto SKIP
end
local first = box.uri
::SKIP::
]], { 'string | nil', 'string' })

expectReadTypes([[
---@class GotoP
---@field t? string
---@param a GotoP
---@param b GotoP
local function f(a, b)
    if a == b then
        goto SKIP
    end
    use(a)
    ::SKIP::
end
]], { 'GotoP', 'GotoP' }, nil, 'a')

expectFieldReads([[
local t = { x = 1 }
local function f(flag)
    t.x = 1
    if flag then
        t.x = 8
        local a = 1
        local b = 1
        local c = 1
        local d = 1
    end
    local result = t.x
end
]], { '8 | 1' })

expectFieldReads([[
local t = { x = 1 }
local function f(flag)
    t.x = 1
    if flag then
        t.x = 8
    end
    local result = t.x
end
]], { '8 | 1' })

expectFieldReads([[
local k = 'x'
local t = { x = 0 }
t[k] = 8
local result = t.x
]], { '8' })

expectFieldReads([[
local k = 'x'
local t = { x = 0 }
t.x = 1
t[k] = 8
local result = t.x
]], { '8' })

expectFieldReads([[
local t = { x = 0 }
local function f(flag)
    if flag then
        t.x = 8
    else
        local value = t?.x
        return
    end
end
]], { '0' }, { nonestandardSymbols = { '?.', '?[', '?(', '?:' } })

expectReadTypes([[
---@type { a: 1 } | { a: 2 }
local value
if value.a == 1 then
    use(value)
else
    use(value)
end
]], { '{ a: 1 } | { a: 2 }', '{ a: 1 }', '{ a: 2 }' })

expectReadTypes([[
---@type { a: 1 } | { a: 2 }
local value
if value.a ~= 1 then
    use(value)
else
    use(value)
end
]], { '{ a: 1 } | { a: 2 }', '{ a: 2 }', '{ a: 1 }' })

expectReadTypes([[
---@type { a: 1 } | { a: 2, b: 1 }
local value
if value.a == 1 then
    use(value)
end
]], { '{ a: 1 } | { a: 2, b: 1 }', '{ a: 1 }' })

expectReadTypes([[
---@type { a: 1 } | { b: 1 }
local value
if value.a then
    use(value)
else
    use(value)
end
]], { '{ a: 1 } | { b: 1 }', '{ a: 1 }', '{ b: 1 }' })

expectReadTypes([[
---@class ProbeFieldLeft
---@field left integer
---@class ProbeFieldRight
---@field right integer
---@type ProbeFieldLeft | ProbeFieldRight
local value
if value.left then
    use(value)
else
    use(value)
end
]], { 'ProbeFieldLeft | ProbeFieldRight', 'ProbeFieldLeft', 'ProbeFieldRight' })

expectReadTypes([[
---@class ProbeFieldLeft
---@field item 1
---@class ProbeFieldRight
---@field item 2
---@type ProbeFieldLeft | ProbeFieldRight
local value
if value.item == 1 then
    use(value)
else
    use(value)
end
]], { 'ProbeFieldLeft | ProbeFieldRight', 'ProbeFieldLeft', 'ProbeFieldRight' })

-- 全局字段保留 false 与 nil 这类合法假值
expectFieldReads([[
ProbeGlobal.field = false
local result = ProbeGlobal.field
]], { 'false' })

expectFieldReads([[
ProbeGlobal.field = nil
local result = ProbeGlobal.field
]], { 'nil' })

expectFieldReads([[
ProbeGlobal[1] = false
local result = ProbeGlobal[1]
]], { 'false' })

expectFieldReads([[
ProbeGlobal[2] = nil
local result = ProbeGlobal[2]
]], { 'nil' })

-- 全局字段写入不丢弃初始化表已有的字段
expectFieldReads([[
ProbeTable = { a = 1 }
ProbeTable.b = 2
local first = ProbeTable.a
local second = ProbeTable.b
]], { '1', '2' })

expectFieldReads([[
ProbeTable = { a = 1 }
ProbeTable.a = 5
local result = ProbeTable.a
]], { '5' })

expectFieldReads([[
ProbeTable = { a = 1 }
ProbeTable.b = 2
ProbeTable = { c = 3 }
local result = ProbeTable.a
]], { 'nil' })

-- 循环回边的后必经分析必须收敛，且循环内写入仅在循环后可能生效。
expectFieldReads([[
local t = { x = 0 }
while flag do
    t.x = 1
end
local result = t.x
]], { '1 | 0' })

-- 逆向 goto 后的字段覆盖按执行顺序取舍
expectFieldReads([[
local t = { x = 0 }
goto later
::earlier:: t.x = 1; do return t.x end
::later:: t.x = 8; goto earlier
]], { '1' })

-- 逆向 goto 后最后执行的条件写入仍可达读点
expectFieldReads([[
local t = { x = 0 }
goto later
::earlier::
if flag then t.x = 1 end
do return t.x end
::later::
t.x = 8
goto earlier
]], { '1 | 8' })

-- 函数字面量作为字段初值时，字面量体内的读点已能看到该写入
expectFieldReads([[
local t = {}
t.f = function ()
    local result = t.f
end
]], { 'function' })

do
    local prefix = [[
---@param source string?
---@param value string?
local function outer(source, value)
    value = source
    if not value then return end
    local function read() return value end
]]
    expectReadTypes(prefix .. '    return read\nend', { 'string | nil', 'string | nil', 'string' })
    expectReadTypes(prefix .. '    value = nil\n    return read\nend',
        { 'string | nil', 'string | nil', 'string | nil', 'string' })
end

do
    local types = [[
---@class EntityId: integer
---@class PlayerId: EntityId
---@class ItemId: EntityId
---@class ResourceKey: string
---@alias UserId PlayerId
---@return PlayerId?
local function findPlayer() end
---@return ResourceKey?
local function findKey() end
]]
    expectReadTypes(types .. [[
local value = findPlayer() or 0
return value
]], { 'PlayerId' })
    expectReadTypes(types .. [[
local value = findKey() or ''
return value
]], { 'ResourceKey' })
    expectReadTypes(types .. [[
local missing <const> = (-1)
---@param id UserId | false | nil
local function check(id)
    local value = id or (missing)
    return value
end
]], { 'PlayerId' })
    expectReadTypes(types .. [[
---@type string
local fallback <const> = 'gold'
local value = findKey() or fallback
return value
]], { 'ResourceKey' })
    expectReadTypes(types .. [[
---@param id PlayerId | ItemId | nil
local function check(id)
    local value = id or 0
    return value
end
]], { 'PlayerId | ItemId | 0' })
    expectReadTypes(types .. [[
local saved = 0
local value = findPlayer() or saved
return value
]], { 'PlayerId | 0' })
    expectReadTypes(types .. [[
local value = findPlayer() or (1 + 2)
return value
]], { 'PlayerId | 3' })
    expectReadTypes(types .. [[
local value = findPlayer() or 'unknown'
return value
]], { 'PlayerId | "unknown"' })
    expectReadTypes(types .. [[
local value = findKey() or 'g' .. 'old'
return value
]], { 'ResourceKey | "gold"' })
    local options = { version = 'Lua 5.1', jit = true, enableLuaJITExtensions = true }
    expectReadTypes(types .. 'local value = findPlayer() || 0\nreturn value', { 'PlayerId' }, options)
    expectReadTypes(types .. 'local value = findPlayer() ?? 0\nreturn value', { 'PlayerId | 0' }, options)
    expectReadTypes(types .. [[
local value = nil or 0
return value
]], { '0' })
end

expectReadTypes([[
---@class ResourceKey: string
---@class ItemId: integer
---@overload fun(key: ResourceKey): boolean
---@overload fun(key: ItemId): number
local function lookup(key) end
local key <const> = 'gold'
do
    local value = lookup('gold')
    print(value)
end
do
    local value = lookup(key)
    print(value)
end
do
    local value = lookup(nil or '')
    print(value)
end
local value = lookup(1)
return value
]], { 'boolean', 'boolean', 'boolean', 'number' })

expectReadTypes([[
---@class PlayerId: integer

---@overload fun(id: string): string
---@overload fun(id: PlayerId): boolean
local function lookup(id) end
local id <const> = 123
do
    local value = lookup(123)
    print(value)
end
do
    local value = lookup(id)
    print(value)
end
do
    local value = lookup(nil or 0)
    print(value)
end
---@param candidate PlayerId?
local function choose(candidate)
    local value = lookup(candidate or 0)
    return value
end
]], { 'boolean', 'boolean', 'boolean', 'boolean' })

expectReadTypes([[
---@class EntityId: integer
---@class PlayerId: EntityId
---@overload fun(v: number): 'number'
---@overload fun(v: string): 'string'
local function category(v) end
---@type PlayerId | string
local value
if category(value) == 'string' then return end
return value
]], { 'PlayerId | string', 'PlayerId' })

do
    local vm = newVM()
    ---@async
    local function check(source, nullable, assumed)
        local ast = snapshot.parse(source)
        lt.assertEquals(#ast.errors, 0, source)
        vm:publish('forward.lua', ast)
        local count = 0
        for node, kind in ipairs(ast.kind) do
            if kind == 'call' and ast.data[ast.first[node]] == 'later' then
                local callee, complete = vm:evaluate('forward.lua', ast.first[node])
                lt.assertEquals(complete, true, source)
                local signature, present, hasNil, completeNil, nilMember = ls.vm.splitOptional(callee)
                assert(completeNil, source)
                lt.assertEquals(ls.vm.isSpeculative(nilMember), assumed == true, source)
                lt.assertEquals(hasNil, nullable, source)
                assert(present and ls.vm.isSignature(signature), source)
                lt.assertEquals(signature.parameters[1].type, 'integer', source)
                lt.assertEquals(signature.returns[1].type, 'string', source)
                count = count + 1
            end
        end
        lt.assertEquals(count, 1, source)
    end
    local prefix = [[
local later
local function read() return later(1) end
]]
    local definition = [[
---@param value integer
---@return string
function later(value) return read() end
]]
    check(prefix .. definition, false)
    check(prefix .. 'register(read)\n' .. definition, true, true)
    check(prefix .. 'register({}, { lookup = read })\n' .. definition, true, true)
    check(prefix .. 'register { ["lookup"] = (read) }\n' .. definition, true, true)
    check(prefix .. 'register { read }\n' .. definition, true, true)
    check(prefix .. 'register { lookup = read() }\n' .. definition, true)
    check(prefix .. 'register { [read()] = true }\n' .. definition, true)
    check(prefix .. 'local function invoke(t) t.lookup() end\ninvoke { lookup = read }\n' .. definition, true)
    check(prefix .. 'local function invoke(t) t[1]() end\ninvoke { read }\n' .. definition, true)
    check(prefix .. 'register { lookup = read }\nread()\n' .. definition, true)
    check(prefix .. 'register(read)\nread()\n' .. definition, true)
    check(prefix .. 'register(read)\n' .. definition, true, true)
end

do
    local vm = newVM()
    ---@async
    local function check(source, expected, assumed)
        local ast = snapshot.parse(source)
        lt.assertEquals(#ast.errors, 0, source)
        vm:publish('forward.lua', ast)
        local graph = assert(vm:getGraph('forward.lua'))
        local count = 0
        for read, declaration in pairs(graph.definitions) do
            if ast.data[read] == 'item' and not graph.localWriteTargets[read] then
                local value, complete = vm:evaluate('forward.lua', read)
                lt.assertEquals(complete, true, source)
                lt.assertEquals(ls.vm.viewValue(value), expected, source)
                lt.assertEquals(graph.assumedInitializations?[declaration], assumed, source)
                count = count + 1
            end
        end
        lt.assertEquals(count, 1, source)
    end
    local prefix = [[
---@return string
local function create() end
local item
local function read() return item end
]]
    check(prefix .. 'register(read)\nitem = create()', 'string?~', true)
    check(prefix .. 'item = create()\nregister(read)', 'string')
    check(prefix .. 'item = create()', 'string')
    check(prefix .. 'register(read)\nread()\nitem = create()', 'nil | string')
    check(prefix .. 'register(read)\nif flag then item = create() end', 'nil | string')
    check(prefix .. 'register(read)\nitem = create()\nitem = nil', 'nil | string')
    check(prefix .. 'register(read)\nitem = false', 'false?~', true)
    local optional = prefix:gsub('return string', 'return string?')
    check(optional .. 'register(read)\nitem = create()', 'string | nil', true)
    check(prefix .. 'register(read)\nitem = create()', 'string?~', true)
end

do
    local globals = [[
---@class FlowDrag
---@field item? string
---@field other? string
Drag = {}
---@type FlowDrag
Other = {}
]]
    expectFieldReturnType(globals .. [[
if not Drag.item then return end
return Drag['item']
]], 'string')
    expectFieldReturnType(globals .. [[
---@type string
local value = 'new'
Drag['item'] = value
update()
return Drag.item
]], 'string')
    expectFieldReturnType(globals .. [[
if not Drag.item then return end
return Other.item
]], 'string | nil')
    expectFieldReturnType(globals .. [[
if not Drag.item then return end
return Drag.other
]], 'string | nil')
    expectFieldReturnType(globals .. [[
if not Drag.item then return end
local Drag = Other
return Drag.item
]], 'string | nil')
    expectFieldReturnType(globals .. [[
if not Drag.item then return end
Drag = Other
return Drag.item
]], 'string | nil')
    expectFieldReturnType(globals .. [[
if not Drag.item then return end
_ENV.Drag = Other
return Drag.item
]], 'string | nil')
    expectFieldReturnType(globals .. [[
if not Drag.item then return end
local _ENV = { Drag = Other }
return Drag.item
]], 'string | nil')
    expectFieldReturnType(globals .. [[
if not Drag.item then return end
_ENV = { Drag = Other }
return Drag.item
]], 'string | nil')
    expectFieldReturnType(globals .. [[
if not Drag.item then return end
local function replace() Drag = Other end
replace()
return Drag.item
]], 'string | nil')
    expectFieldReturnType(globals .. [[
if not Drag.item then return end
Drag[key] = nil
return Drag.item
]], 'string | nil')
end

do
    local prefix = [[
---@class ReaderState
---@field item? string
State = {}
---@generic K
---@param k K
---@reads t[K]
local function lookup(t, k) end
]]
    expectFieldReturnType(prefix .. [[
if not lookup(State, 'item') then return end
return State.item
]], 'string')
    expectFieldReturnType(prefix .. [[
if lookup(State, 'item') ~= nil then return end
return State.item
]], 'string | nil')
    expectFieldReturnType(prefix .. [[
---@type ReaderState
local other = {}
if not lookup(State, 'item') then return end
State = other
return State.item
]], 'string | nil')
end

do
    local vm = newVM()
    vm:publish('base', snapshot.parse [[
---@class ChoiceBase
---@field choose (fun(self: ChoiceBase): string?)?
local Base = {}
]])
    local declaration = [[
---@class ChoiceChild: ChoiceBase
local Child = {}
]]
    vm:publish('main', snapshot.parse [[
---@type ChoiceChild
local receiver
return receiver.choose
]])
    ---@async
    local function optional(expected)
        local value, ready = vm:getMainReturn('main')
        lt.assertEquals(ready, true)
        lt.assertEquals(select(2, ls.vm.filterNil(value, true)), expected)
    end
    vm:publish('child', snapshot.parse(declaration .. 'function Child:choose() end'))
    optional(false)
    vm:publish('call', snapshot.parse [[
---@type ChoiceChild
local receiver
return receiver:choose()
]])
    local result, complete = vm:getMainReturn('call')
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(result), 'string | nil')
    vm:publish('child', snapshot.parse(declaration))
    optional(true)
end

do
    ---@async
    local function check(code, expected)
        local ast = snapshot.parse([[
---@param value any
---@return integer
local function normalize(value) end
---@param value any
---@return string
local function convert(value) end
]] .. code)
        lt.assertEquals(ast.errors, {}, code)
        local vm = newVM()
        vm:publish('assign.lua', ast)
        local target
        for node, kind in ipairs(ast.kind) do
            if kind == 'return' then target = ast.first[node] end
        end
        local value, complete = vm:evaluate('assign.lua', assert(target))
        lt.assertEquals(complete, true, code)
        lt.assertEquals(ls.vm.viewValue(value), expected, code)
    end
    ---@async
    local function example(body, expected)
        check('---@param x integer | string | table\nlocal function f(x, flag)\n' .. body .. '\nreturn x\nend', expected)
    end
    example('x = normalize(x)', 'integer')
    example('x = convert(x)', 'string')
    example('if flag then x = normalize(x) end', 'integer | string | table')
    example('if flag then x = normalize(x) else x = convert(x) end', 'integer | string')
    example('x = normalize(x)\nx = convert(x)', 'string')
    example('x = true', 'integer | string | table')
    example('x = normalize(x)\nlocal function change() x = convert(x) end\nrun(change)', 'integer | string | table')
    check([[
---@return boolean, integer?
local function try() end
---@param x string | integer | nil
local function f(x)
    local ok
    ok, x = try()
    return x
end
]], 'integer | nil')
    check([[
---@generic ID: integer | string | table
---@param x ID
local function f(x)
    x = normalize(x)
    return x
end
]], 'integer')
    check([[
---@param x any
local function f(x)
    x = convert(x)
    return x
end
]], 'string')
    check([[
---@type integer | string
local x
x = normalize(x)
return x
]], 'integer')
end

do
    ---@async
    local function check(body, expected)
        local vm = newVM()
        local code = [[
---@param a true?
---@param b false?
local function choose(a, b)
]] .. body .. '\nend'
        local ast = snapshot.parse(code)
        lt.assertEquals(#ast.errors, 0, code)
        vm:publish('pair.lua', ast)
        local actual = {}
        for node, kind in ipairs(ast.kind) do
            if kind == 'call' and ast.data[ast.first[node]] == 'use' then
                local arg = ast.next[ast.first[node]]
                while arg do
                    local value, ready = vm:evaluate('pair.lua', arg)
                    lt.assertEquals(ready, true, code)
                    actual[#actual+1] = ls.vm.viewValue(value)
                    arg = ast.next[arg]
                end
            end
        end
        lt.assertEquals(actual, expected, code)
    end

    check([[
if a == nil and b == nil then use(a, b)
elseif a ~= nil and b == nil then use(a, b)
elseif a == nil and b ~= nil then use(a, b)
else use(a, b) end
]], { 'nil', 'nil', 'true', 'nil', 'nil', 'false', 'true', 'false' })

    check([[
if nil == b and a == nil then return end
if (a ~= nil and b == nil) then return end
if b ~= nil and nil == a then return end
use(a, b)
]], { 'true', 'false' })

    check([[
if a == nil and b == nil then return end
if a ~= nil and b == nil then return end
use(a, b)
]], { 'true | nil', 'false' })

    check([[
if a == nil and b == nil then return end
if a ~= nil and b ~= nil then return end
use(a, b)
]], { 'true | nil', 'false | nil' })

    check([[
if a == nil and b == nil then use(a, b) end
if a ~= nil and b == nil then return end
use(a, b)
]], { 'nil', 'nil', 'true | nil', 'false | nil' })

    check([[
if a == nil and b == nil then return end
b = nil
if a ~= nil and b == nil then return end
use(b)
]], { 'nil' })

    check([[
if a == nil and b == nil then return end
if a ~= nil and b ~= nil then return end
if a ~= nil and b == nil then return end
use(a, b)
]], { 'nil', 'false' })

    check([[
local c = a
if a == nil and b == nil then return end
if c ~= nil and b == nil then return end
use(b)
]], { 'false | nil' })

    check([[
if a == nil and b == nil then return end
if a ~= nil and b == nil then return end
b = nil
use(b)
]], { 'nil' })

    check([[
if a ~= nil and b == nil then use(a, b)
elseif a ~= nil and b ~= nil then use(a, b)
else use(a, b) end
]], { 'true', 'nil', 'true', 'false', 'nil', 'false | nil' })
end
