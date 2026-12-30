local parse = require 'parser'.parse
local vm = ls.vm.create()

local function publish(uri, source)
    local ast = parse(source)
    lt.assertEquals(#ast.errors, 0, source)
    vm:publish(uri, ast)
    return ast
end

for _, name in ipairs { 'tools-lua', 'table' } do
    local path = 'meta/template/' .. name .. '.lua'
    publish(path, assert(ls.fs.read(ls.env.ROOT_URI / path)))
end

---@async
local function check(source, expected, precise, target)
    local ast = publish('main', source)
    local actual = {}
    for node, kind in ipairs(ast.kind) do
        if kind ~= 'call' then goto continue end
        local callee = ast.first[node]
        local name = ast.kind[callee] == 'field' and ast.next[ast.first[callee]] or callee
        if ast.data[name] ~= 'remove' and ast.data[name] ~= (target or 'head') then goto continue end
        local result, complete = vm:evaluate('main', node)
        lt.assertEquals(complete, true, source)
        local value, present, nullable, ready = ls.vm.splitNil(result)
        lt.assertEquals(ready and present, true, source)
        local optional = nullable and ls.vm.asUnion(result)
        actual[#actual+1] = precise and ls.vm.viewValue(result) or ls.vm.viewValue(value) .. (optional and '?' or '')
        ::continue::
    end
    lt.assertEquals(actual, expected, source)
end

check([[
---@param a integer[]
---@param pos integer
local function test(a, pos)
    table.remove(a)
    table.remove(a, 1)
    if #a > 0 then
        table.remove(a, 1)
        table.remove(a, 1)
    end
    if #a > 0 then table.remove(a, 2) end
    if #a > 0 then table.remove(a, pos) end
    while #a > 0 do
        table.remove(a, 1)
        table.remove(a, 1)
    end
end
]], { 'integer', 'integer?', 'integer', 'integer?', 'integer?', 'integer?', 'integer', 'integer?' })

check([[
local items = {}
items[#items+1] = 'x'
if #items > 0 then
    items[1] = nil
    table.remove(items, 1)
end
]], { 'string?' })

check([[
---@param a false[]
---@param sparse integer?[]
---@param maybe string[]?
local function test(a, sparse, maybe)
    if a then table.remove(a, 1) end
    if 0 < #a then table.remove(a, 1) end
    if #sparse > 0 then table.remove(sparse, 1) end
    if maybe then table.remove(maybe, 1) end
    if maybe and #maybe >= 1 then table.remove(maybe, 1) end
end
]], { 'false?', 'false', 'integer?', 'string?', 'string' })

check([[
---@class Holder
---@field queue string[]
---@field other string[]
---@field busy boolean
---@type Holder
Store = {}
---@param self Holder
local function test(self)
    if self.busy or #self.queue == 0 then return end
    self.busy = true
    table.remove(self['queue'], 1)
    if #self.queue > 0 then table.remove(self.other, 1) end
    if #Store.queue > 0 then table.remove(Store.queue, 1) end
    if #self.queue > 0 then
        self.queue = self.other
        table.remove(self.queue, 1)
    end
end
]], { 'string', 'string?', 'string', 'string?' })

check([[
---@param a integer[]
---@param b integer[]
---@param ok boolean
local function test(a, b, ok)
    local alias = a
    if #a > 0 then
        alias[1] = nil
        table.remove(a, 1)
    end
    if #a > 0 then
        a = b
        table.remove(a, 1)
    end
    if #a > 0 and changed() then table.remove(a, 1) end
    if #a == 0 and ok then return end
    table.remove(a, 1)
    if #a == 0 then return end
    if ok then changed() end
    table.remove(a, 1)
end
]], { 'integer?', 'integer?', 'integer', 'integer?', 'integer' })

check([[
---@generic A: any[]
---@param (readonly) a A
---@return A[1]
local function head(a) end
---@param a string[]
local function test(a)
    head(a)
    if #a ~= 0 then head(a) end
    if #a < 1 then return end
    head(a)
end
]], { 'string?', 'string', 'string' })

check([[
---@generic A: string[]
---@param a A
---@return A[1]
local function head(a) end
---@param a string[]
local function test(a)
    head(a)
    if #a > 0 then head(a) end
end
]], { 'string?', 'string' })

check([[
local q = {}
q[#q+1] = 1
local function callback()
    table.remove(q, 1)
end
if #q > 0 and changed() then table.remove(q, 1) end
]], { 'integer?', 'integer' })

check([[
local q = {}
local function insert(url, icon)
    q[#q+1] = { url = url, icon = icon }
    if #q == 1 then
        local function download()
            table.remove(q, 1)
        end
        download()
    end
end
local M = {}
M.queue = {}
function M:consume()
    if not M.queue[1] then return end
    if not waitSendable() then return end
    table.remove(M.queue, 1)
end
]], { '{ icon: any, url: any }?', 'any?' })

check([[
local queue = {}
queue[#queue+1] = 1
if #queue > 0 then
    table.remove(queue, 1)
    table.remove(queue, 1)
end
while #queue > 0 do table.remove(queue, 1) end
]], { 'integer', 'integer?', 'integer' })

check([[
---@class Boxes
---@field pending { queue: integer[] }
---@param boxes Boxes
---@param other Boxes
local function test(boxes, other)
    if #boxes.pending.queue > 0 then
        table.remove((boxes.pending.queue), 1)
    end
    if #boxes.pending.queue > 0 then
        local boxes = other
        table.remove(boxes.pending.queue, 1)
    end
    if #boxes.pending.queue > 0 then
        boxes.pending = other.pending
        table.remove(boxes.pending.queue, 1)
    end
end
]], { 'integer', 'integer?', 'integer?' })

check([[
---@param a integer[]
---@param ok boolean
local function test(a, ok)
    if ok then
        if #a == 0 then return end
    else
        if not (#a > 0) then return end
    end
    table.remove(a, 1)
    if #a > 0 or ok then table.remove(a, 1) end
    if #a > 0 then
        local copy = a
        table.remove(copy, 1)
    end
end
]], { 'integer', 'integer?', 'integer?' })

check([[
---@return 1
local function changed() end
---@param a integer[]
local function test(a)
    if #a > 0 then table.remove(a, changed()) end
    if #a > 0 then
        local function later() table.remove(a, 1) end
    end
end
]], { 'integer', 'integer?' })

check([[
---@class Board
---@field queue { id: integer }[]
---@field visible fun(self: Board): boolean
---@param self Board
local function test(self)
    if #self.queue > 0 and not self:visible() then
        local first = table.remove(self.queue, 1)
        local second = table.remove(self.queue, 1)
        if #self.queue > 0 then table.remove(self.queue, 1) end
    end
end
]], { '{ id: integer }', '{ id: integer }?', '{ id: integer }' })

check([[
---@param list integer[]
local function test(list)
    if #list > 0 then
        table.remove(list, 1)
        table.remove(list, 1)
        if #list > 0 then table.remove(list, 1) end
    end
    table.remove(list, 2)
end
]], { 'integer', 'integer?~', 'integer', 'integer | nil' }, true)

check([[
---@param list integer?[]
local function test(list)
    if #list > 0 then table.remove(list, 1) end
    table.remove(list, 1)
end
]], { 'integer | nil', 'integer | nil' }, true)

check([[
---@overload fun(mode: 'observe', (readonly) list: string[])
---@overload fun(mode: 'edit', (mutable) list: string[])
local function use(mode, list) end
---@generic A: any[]
---@param (readonly) a A
---@return A[1]
local function head(a) end
---@param a string[]
local function test(a)
    if #a > 0 then
        use('observe', a)
        head(a)
        use('edit', a)
        head(a)
    end
end
]], { 'string', 'string?' })

check([[
---@generic A: any[], B: any[]
---@param (readonly) a A
---@param (readonly) b B
---@return A[1]
local function head(a, b) end
---@param a integer[]
---@param b integer[]
local function test(a, b)
    if #a > 0 then
        head(a, b)
        head(b, a)
        head(a, b)
    end
end
]], { 'integer', 'integer?~', 'integer' }, true)

check([[
---@alias Items integer[]
---@generic A: any[]
---@param (mutable) list A
---@return A[1]
local function head(list) end
---@param a Items
---@param b integer[] | string[]
local function test(a, b)
    if #a > 0 then
        head(a)
        head(a)
        if #a > 0 then head(a) end
    end
    if #b > 0 then
        head(b)
        head(b)
    end
end
]], { 'integer', 'integer?~', 'integer', 'integer | string', '(integer | string)?~' }, true)

check([[
---@generic A: any[]
---@param (readonly) list A
---@return A[1]
local function head(list) end
---@param pair [string, integer]
local function test(pair)
    head(pair)
    table.remove(pair, 1)
    table.remove(pair, 1)
end
]], { 'string', '(string | integer)?~', '(string | integer)?~' }, true)

check([[
---@generic A: any[]
---@param (readonly) list A
---@return A[2]
local function second(list) end
---@param list string[]
local function test(list)
    second(list)
    if #list > 0 then second(list) end
end
]], { 'string', 'string' }, true, 'second')

check([[
---@generic T
---@param (readonly) list T[]
---@return T[]
local function copy(list) end
---@param list integer[]
local function test(list)
    copy(list)
    table.remove(list, 1)
    copy(list)
end
]], { 'integer[]', 'integer?~', 'integer[]' }, true, 'copy')

check([[
---@generic A: any[]
---@param (readonly) a A
---@param (readonly) b A
---@return A[1]
local function head(a, b) end
---@param a integer[]
---@param b integer[]
local function test(a, b)
    if #a > 0 then
        head(a, b)
        head(b, a)
        if #b > 0 then head(a, b) end
    end
end
]], { 'integer?~', 'integer?~', 'integer' }, true)

check([[
---@param a string[]
---@param (mutable) a2 string[]
local function change(a, a2) end
---@param a string[]
local function test(a)
    local saved = #a > 0
    if not saved then return end
    change(a, {})
    table.remove(a, 1)
    table.remove(a, 1)
    local empty = #a == 0
    if empty then return end
    table.remove(a, 1)
end
]], { 'string', 'string?', 'string' })

check([[
---@param (mutable) a string[]
local function change(a) end
---@param a string[]
local function test(a)
    local alias = a
    local yes = #a > 0
    change(alias)
    if yes then table.remove(a, 1) end
    local again = #a > 0
    alias[1] = nil
    if again then table.remove(a, 1) end
end
---@param a string[]
local function rebind(a)
    local old = #a > 0
    a = {}
    if old then table.remove(a, 1) end
end
]], { 'string?', 'string?', 'string?' })

---@async
local function elements(source, expected)
    local ast = publish('main', source)
    local actual = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' then
            local child = ast.first[node]
            while child do
                if ast.kind[child] == 'field' then
                    local value, complete = vm:evaluate('main', child)
                    lt.assertEquals(complete, true, source)
                    actual[#actual+1] = ls.vm.viewValue(value)
                end
                child = ast.next[child]
            end
        end
    end
    lt.assertEquals(actual, expected, source)
end

local build = [[
local function build(flag)
    if flag then return {} end
    local values = {}
    values[#values+1] = 42
    return values
end
local list = build(unknown)
]]

local fallback = [[
---@type integer[]?
local items
local list = items or {}
]]

elements(fallback .. [[
local i = 0
while i < #list do
    if done then return list[i + 1], list[i + 2] end
    i = i + 1
end
]], { 'integer', 'integer | nil' })

elements(fallback .. [[
local i = 1
while #list >= i do
    if done then return list[i] end
    i = i + 1
end
return list[i]
]], { 'integer', 'integer | nil' })

elements(build .. [[
local i = 0
while i < #list do
    if done then return list[i + 1] end
    i = i + 1
end
]], { 'integer' })

elements([[
---@type integer?[]?
local items
local list = items or {}
local i = 0
while i < #list do
    if done then return list[i + 1] end
    i = i + 1
end
]], { 'integer | nil' })

elements(fallback .. [[
local other = {}
local i = 1
while i <= #list do
    if done then return list[i] end
    other[i] = i
    i = i + 1
end
]], { 'integer' })

elements(fallback .. [[
local alias = list
local i = 1
while i <= #list do
    alias[2] = nil
    if done then return list[i] end
    i = i + 1
end
]], { 'integer | nil' })

elements(fallback .. [[
---@param (mutable) a integer[]
local function change(a) end
local i = 1
while i <= #list do
    change(list)
    if done then return list[i] end
    i = i + 1
end
]], { 'integer | nil' })

elements(fallback .. [[
local j = 4
local i = 1
while i <= #list do
    if done then return list[j] end
    i = i + 1
end
]], { 'integer | nil' })

elements(fallback .. [[
local i = 1
while i <= #list do
    if done then return list[i] end
    i = i - 1
end
]], { 'integer | nil' })

elements(fallback .. [[
local i = 1
while i <= #list do
    list = items or {}
    if done then return list[i] end
    i = i + 1
end
]], { 'integer | nil' })

elements(fallback .. [[
local alias = list
---@param (mutable) a integer[]
local function change(a) end
local i = 1
while i <= #list do
    change(alias)
    if done then return list[i] end
    i = i + 1
end
]], { 'integer | nil' })

elements(fallback .. [[
local i = 1
while i <= #list do
    local left = i
    if done then return list[left] end
    i = i + 1
end
]], { 'integer | nil' })

elements(fallback .. [[
if #list > 0 then return list[1], list[2] end
]], { 'integer', 'integer | nil' })

for _, prefix in ipairs {
    'local i = -1\nwhile i < #list do',
    'local i = 0\nwhile i <= #list do',
    'local i = 0\nwhile i < #list do\ni = i + 1',
    'local i = 0\nwhile i < #list do\nif reset then i = -1 end',
    'local i = 0\nwhile i < #list do\nlocal list = items or {}',
    'local i = 0\nwhile i < #list do\nlocal i2 = i\ni = 10',
} do
    elements(fallback .. prefix .. [[

    if done then return list[i + 1] end
    i = i + 1
end
]], { 'integer | nil' })
end

elements(build .. [[
if #list == 0 then return end
return list[1], list[2]
]], { 'integer', 'nil | integer' })

elements(build .. [[
local hasItems = not (0 == #list)
if not hasItems then return end
return list[1], list[2]
]], { 'integer', 'nil | integer' })

elements(build .. [[
local hasItems = #list >= 1
if hasItems then return end
return list[1]
]], { 'nil | integer' })

elements(build .. [[
list[1] = false
if #list > 0 then return list[1] end
]], { 'false | integer' })

elements(build .. [[
list[2] = 2
if #list > 0 then return list[1] end
]], { 'nil | integer' })

elements([[
---@param list integer?[]
local function test(list)
    local yes = #list > 0
    if yes then return list[1] end
end
]], { 'integer | nil' })

check([[
---@param (mutable) a string[]
local function change(a) end
---@param a string[]
local function test(a)
    local alias = a
    local ready = #a > 0
    change(alias)
    if ready then table.remove(a, 1) end
    a = {}
end
]], { 'string?' })

check([[
---@param (mutable) a string[]
local function change(a) end
---@param a string[]
local function test(a)
    local before = #a > 0
    change(a)
    local after = #a > 0
    if before and after then table.remove(a, 1) end
end
]], { 'string' })
