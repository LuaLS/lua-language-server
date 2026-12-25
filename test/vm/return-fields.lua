local parser = require 'parser'
local returnRead = require 'test.vm.return-read'

local types = [[
---@class Stats
---@field snapshot fun(): integer
---@class Parent
---@field stats Stats?
---@class Actor: Parent
---@field name string
---@field active boolean?
---@class Service
Service = {}
]]

local function publish(vm, uri, text)
    local ast = parser.parse(text, { nonstandardSymbols = { '?.' } })
    lt.assertEquals(#ast.errors, 0, text)
    vm:publish(uri, ast)
    return ast
end

for _, source in ipairs { 't', 'make()' } do
    local vm = ls.vm.create()
    local text = [[
local t = { speed = 9 }
function t:run() end
t.extra = 42
local function make() return t end
local other = { x = 0 }
function other:skip() end
local receiver = ]] .. source .. '\nreturn receiver.run, receiver.extra, receiver'
    local ast = publish(vm, 'use', text)
    local method = returnRead(ast)
    local extra = assert(ast.next[method])
    local receiver = assert(ast.next[extra])
    local value, ready = vm:evaluate('use', method)
    lt.assertEquals(ready, true, text)
    lt.assertEquals(ls.vm.isFunctionSignature(value), true, source)
    lt.assertEquals(vm:evaluate('use', extra), 42, source)
    local names, records = vm:getFieldCompletionList('use', receiver)
    lt.assertEquals(names.run, true, source)
    lt.assertEquals(ls.vm.isFunctionSignature(records.run[1].value), true, source)
    assert(records.run[1].sources?.use?[1])
    lt.assertEquals(records.extra[1].value, 42, source)
    assert(names.speed and not names.skip)
end

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'use', [[
local t = {}
local old = t
function t:run() end
t.extra = 1
t.extra = 2
t.removed = 1
t.removed = nil
t = {}
function t:other() end
local new = t
return old, new
]])
    local old = returnRead(ast)
    local names, fields = vm:getFieldCompletionNames('use', old)
    assert(names.run and names.extra and not names.other and not names.removed)
    lt.assertEquals(fields.extra[1].value, 2)
    local other = vm:getFieldCompletionNames('use', assert(ast.next[old]))
    assert(other.other and not other.run and not other.extra)
end

do
    local vm = ls.vm.create()
    local text = [[
local t = {}
t['run'] = function(self, n) return n end
local obj = t
local current = obj
function t:later() end
return current, obj
]]
    local ast = publish(vm, 'use', text)
    local previous = returnRead(ast)
    local read = assert(ast.next[previous])
    local graph = assert(vm:getBindings('use'))
    local binding = assert(graph.definitions[previous])
    local earlier = assert(graph.declaredInitializers[binding])
    local first = vm:getFieldCompletionList('use', earlier)
    assert(first.run and not first.later)
    local last = vm:getFieldCompletionList('use', read)
    assert(last.run and last.later)
end

---@async
local function check(vm, text, expected)
    local ast = publish(vm, 'use', text)
    local child = returnRead(ast)
    local result = {}
    for index, name in ipairs(expected) do
        local value, ready = vm:evaluate('use', child)
        lt.assertEquals(ready, true, text)
        local union = ls.vm.asUnion(value) or { value, n = 1 }
        local names = {}
        for i = 1, union.n do names[i] = ls.vm.viewValue(union[i]) end
        table.sort(names)
        lt.assertEquals(table.concat(names, ' | '), name, text)
        result[index] = value
        child = ast.next[child]
    end
    return result, ast
end

do
    local vm = ls.vm.create()
    publish(vm, 'service', types .. [[
---@return (Actor & {stats: Stats, id: integer})?
function Service:get() end
]])
    check(vm, [[
local actor = Service:get()
if not actor then return nil end
return actor.stats, actor.stats.snapshot(), actor.name, actor.id
]], { 'Stats', 'integer', 'string', 'integer' })
    check(vm, [[
---@type { stats: Stats, id: integer } & Actor
local actor
return actor.stats, actor.id
]], { 'Stats', 'integer' })
    check(vm, [[
---@type Actor & { name: integer, stats: string }
local bad
return bad.name, bad.stats, bad.active
]], { 'never', 'never', 'boolean | nil' })
end

local source = [[
---@param actor any
---@return Actor?
function Service:find(actor)
    if not actor or actor.stats == nil then return nil end
    return actor
end
]]

local usage = [[
local actor = Service:find(input)
if not actor then return nil end
return actor, actor.stats, actor.stats.snapshot(), actor.name
]]

do
    local vm = ls.vm.create()
    publish(vm, 'service', types .. source)
    local _, ast = check(vm, usage, { 'Actor', 'Stats', 'integer', 'string' })
    publish(vm, 'service', types .. source:gsub(' or actor.stats == nil', ''))
    local stats, known = vm:evaluate('use', ast.next[returnRead(ast)])
    lt.assertEquals(known, true)
    lt.assertEquals(ls.vm.asUnion(stats)?.n, 2)
end

do
    local vm = ls.vm.create()
    publish(vm, 'service', types .. source)
    check(vm, [[
local a = Service:find(input)
local b = Service:find(other)
if not a or not b then return nil end
local alias = a
a.stats = nil
return b.stats, a.stats, alias.stats
]], { 'Stats', 'Stats | nil', 'Stats | nil' })
end

do
    local vm = ls.vm.create()
    publish(vm, 'service', types)
    check(vm, [[
---@param a Actor
---@param b Actor
---@return Actor?
local function find(a, b)
    if a.stats and a.active ~= nil then return a end
    if b.stats then return b end
end
local actor = find(first, second)
if not actor then return nil end
return actor.stats, actor.active
]], { 'Stats', 'boolean | nil' })
end

do
    local vm = ls.vm.create()
    publish(vm, 'service', types .. source)
    for _, edit in ipairs {
        'if condition then current.stats = nil end',
        'local alias = current; alias.stats = nil',
        'current[key] = nil',
        'change(current)',
    } do
        check(vm, [[
---@param (mutable) actor Actor
local function change(actor) end
local current = Service:find(input)
if not current then return nil end
]] .. edit .. [[

return current.stats
]], { 'Stats | nil' })
    end
end

do
    local vm = ls.vm.create()
    for _, edit in ipairs {
        'if condition then actor.stats = nil end',
        'change(actor)',
    } do
        publish(vm, 'service', types .. [[
---@param (mutable) actor Actor
local function change(actor) end
]] .. source:gsub('return actor', edit .. '\n    return actor'))
        check(vm, usage, { 'Actor', 'Stats | nil' })
    end
end

do
    local vm = ls.vm.create()
    publish(vm, 'service', types .. [[
---@class Box<T>
---@field item T?
---@field owner Actor
]])
    local values, ast = check(vm, [[
---@type Box<Stats> & {item: Stats, id: integer}
local box
---@type Box<Stats>
local other
return box, other, box.item, box.owner.name, box.id, other.item
]], { 'Box<Stats> & { item: Stats, id: integer }', 'Box<Stats>', 'Stats', 'string', 'integer', 'Stats | nil' })
    lt.assertEquals(ls.vm.isSubtype(values[1], values[2]), true)
    lt.assertEquals(ls.vm.isSubtype(values[2], values[1]), false)
    local names, fields = vm:getFieldCompletionNames('use', returnRead(ast))
    assert(names.item and names.owner and names.id)
    lt.assertEquals(ls.vm.viewValue(fields.item[1].value), 'Stats')
end

do
    local vm = ls.vm.create()
    publish(vm, 'service', types .. source)
    check(vm, [[
local actor = Service:find(input)
return actor?.stats
]], { 'Stats | nil' })
    check(vm, [[
---@param (readonly) actor Actor
local function inspect(actor) end
local actor = Service:find(input)
if not actor then return nil end
inspect(actor)
local alias = actor
if condition then actor = Service:find(other) end
if not actor then return nil end
return alias.stats, actor.stats
]], { 'Stats', 'Stats | nil' })
end

do
    local vm = ls.vm.create()
    publish(vm, 'service', types)
    check(vm, [[
---@param a Actor
---@return Actor?
local function find(a)
    if a.active == nil then return nil end
    return a
end
local actor = find(first)
if not actor then return nil end
return actor.active, actor.stats
]], { 'boolean', 'Stats | nil' })
end
