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

do
    local vm = ls.vm.create()
    local function lookup(before, after, expected) ---@async
        local code = before .. [[

---@param n integer
---@return string
function t.read(n) end
]] .. after .. [[

return t.read(1)
]]
        local ast = publish(vm, 'use', code)
        local value, complete = vm:evaluate('use', returnRead(ast))
        lt.assertEquals(complete and ls.vm.viewValue(value) == 'string', expected, code)
    end
    local header = '---@type table\nlocal t = {}'
    lookup(header, '', true)
    lookup('---@alias Open table\n---@type Open\nlocal t = {}', '', true)
    lookup(header, 't = {}', false)
    lookup(header, 'local function replace() t = {} end', false)
    lookup(header, '---@cast t any', false)
    lookup('---@type any\nlocal t = {}', '', false)
    lookup('---@type table<string, any>\nlocal t = {}', '', false)
    lookup('---@type table\nlocal t = factory()', '', false)
    lookup('---@type {read:fun(n: integer): number}\nlocal t = {}', '', false)
end

do
    local vm = ls.vm.create()
    for _, result in ipairs { 't', '(t)', 'alias', 'alias, 42' } do
        local code = [[
local function make()
    ---@type table
    local t = { initial = 12 }
    local alias = t
    ---@type string
    alias.name = 'text'
    ---@return boolean
    function t:check() end
    return ]] .. result .. [[

end
local obj = make()
return obj.initial, obj.name, obj:check(), obj.unknown
]]
        local ast = publish(vm, 'use', code)
        local first = returnRead(ast)
        local name = assert(ast.next[first])
        local call = assert(ast.next[name])
        local missing = assert(ast.next[call])
        lt.assertEquals(vm:evaluate('use', first), 12, result)
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('use', name)), 'string', result)
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('use', call)), 'boolean', result)
        lt.assertEquals(vm:getFieldStatus('use', missing), 'unknown', result)
        local names = vm:getFieldCompletionNames('use', assert(ast.first[missing]))
        assert(names.initial and names.name and names.check and not names.unknown)
        local definitions = assert(vm:getFieldDefinitions('use', name))
        lt.assertEquals(#assert(definitions.use), 1, result)
    end
end

do
    local vm = ls.vm.create()
    local code = [[
---@type table
local left = {}
---@type table
local right = {}
local alias = left
---@return integer
function alias.run() end
---@return boolean
function right.run() end
return left.run(), right.run(), alias.run(), left.none
]]
    local ast = publish(vm, 'use', code)
    local first = returnRead(ast)
    local second = assert(ast.next[first])
    local third = assert(ast.next[second])
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('use', first)), 'integer')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('use', second)), 'boolean')
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('use', third)), 'integer')
    lt.assertEquals(vm:getFieldStatus('use', assert(ast.next[third])), 'unknown')
end

do
    local vm = ls.vm.create()
    for _, key in ipairs { '.sub', '[false]', '[-2]', '[1]' } do
        local field = key == '.sub' and 'sub' or key
        for _, init in ipairs {
            'local t = {}\n---@type table\nt' .. key .. ' = { first = 1 }',
            '---@alias Open table\nlocal t = {\n---@type Open\n' .. field .. ' = { first = 1 } }',
        } do
            for _, result in ipairs { 't' .. key, 'alias' } do
                local code = [[
local function make()
{}
local alias = t{}
alias.extra = 42
---@param input string
---@return boolean
t{}.check = function (input) end
return {}
end
local obj = make()
return obj.first, obj.extra, obj.check('ok'), obj.none
]] % { init, key, key, result }
                local ast = publish(vm, 'use', code)
                local first = returnRead(ast)
                local extra = assert(ast.next[first])
                local call = assert(ast.next[extra])
                local missing = assert(ast.next[call])
                lt.assertEquals(vm:evaluate('use', first), 1, code)
                lt.assertEquals(vm:evaluate('use', extra), 42, code)
                lt.assertEquals(ls.vm.viewValue(vm:evaluate('use', call)), 'boolean', code)
                lt.assertEquals(vm:getFieldStatus('use', missing), 'unknown', code)
                local names = vm:getFieldCompletionNames('use', assert(ast.first[missing]))
                assert(names.first and names.extra and names.check and not names.none, code)
                local definitions = assert(vm:getFieldDefinitions('use', extra))
                lt.assertEquals(#assert(definitions.use), 1, code)
            end
        end
    end
end

do
    local vm = test.newIndexVM()
    local ast = publish(vm, 'use', [[
local t = {}
---@type table
t.left = { n = 1 }
---@type table
t.right = { n = 2 }
local old = t.left
local either = flag and t.left or t.right
t.left = { n = 3 }
---@type {n: number}
t.record = { n = 4 }
---@type table<string, string>
t.dict = { n = 'ok' }
return old.n, t.left.n, t.right.n, either.n, t.record.n, t.dict.n, old.missing
]])
    local node = returnRead(ast)
    for _, expected in ipairs { '1', '3', '2', '1 | 2', 'number', 'string' } do
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('use', node)), expected)
        node = assert(ast.next[node])
    end
    lt.assertEquals(vm:getFieldStatus('use', node), 'unknown')
end

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'use', [[
local function make()
    local obj = {}
    ---@type table
    obj.sub = { first = 1 }
    local alias = obj.sub
    alias.extra = 42
    return obj, alias, { obj.sub }
end
local a, alias, items = make()
local b = make()
alias.first = 8
items[1].extra = 3
a.sub.added = true
return a.sub.first, alias.extra, items[1].added, b.sub.first, b.sub.extra, b.sub.added
]])
    local node = returnRead(ast)
    for _, expected in ipairs { '8', '3', 'true', '1', '42' } do
        lt.assertEquals(ls.vm.viewValue(vm:evaluate('use', node)), expected)
        node = assert(ast.next[node])
    end
    lt.assertEquals(vm:getFieldStatus('use', node), 'unknown')
end

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'use', [[
local external = {}
---@type table
external.item = { first = 1 }
local function get() return external.item end
local function make()
    ---@type table
    local obj = { first = 2 }
    if flag then obj.extra = 5 return obj end
    obj.extra = 6
    return obj
end
local x, y = get(), get()
local a, b = make(), make()
x.first = 42
a.first = nil
a.extra = 7
return y.first, external.item.first, a.first, b.first, a.extra, b.extra, a.missing
]])
    local node = returnRead(ast)
    for _, expected in ipairs { '42', '42', 'nil', '2', '7', '5 | 6' } do
        local value, ready = vm:evaluate('use', node)
        assert(ready, expected)
        lt.assertEquals(ls.vm.viewValue(value), expected)
        node = assert(ast.next[node])
    end
    lt.assertEquals(vm:getFieldStatus('use', node), 'unknown')
end

-- 先查定义、先补全或先读值，跨两层工厂的字段都保留各自的写入来源。
do
    local vm = ls.vm.create()
    local ast = publish(vm, 'caller', [[
local obj = wrap()
obj.last = 3
return obj.first, obj.middle, obj.last
]])
    publish(vm, 'wrapper', [[
function wrap()
    local value = make()
    value.middle = 2
    return value
end
]])
    local first = assert(returnRead(ast))
    local middle = assert(ast.next[first])
    local last = assert(ast.next[middle])
    local function verify(node, name, source, expected, order) ---@async
        local receiver = assert(ast.first[node])
        if order == 'definition' then
            assert(vm:getFieldDefinitions('caller', node, true)?[source])
        elseif order == 'completion' then
            assert(vm:getFieldCompletionList('caller', receiver)[name])
        end
        local value, ready = vm:evaluate('caller', node)
        assert(ready, name)
        lt.assertEquals(value, expected, name)
        local names, records = vm:getFieldCompletionNames('caller', receiver)
        assert(names[name], name)
        local field = assert(records[name]?[1], name)
        lt.assertEquals(field.value, expected, name)
        local definitions = assert(vm:getFieldDefinitions('caller', node, true), name)
        assert(definitions[source], name)
        lt.assertEquals(field.sources, definitions, name)
        return definitions[source][1]
    end
    for _, initial in ipairs { 1, 4 } do
        local init = initial == 1 and '{}' or '{ other = true }'
        local factory = publish(vm, 'factory', [[
function make()
    local t = {init}
    t.first = {initial}
    return t
end
]] % { init = init, initial = initial })
        for _, order in ipairs { 'definition', 'completion', 'read' } do
            if order ~= 'definition' then assert(vm:releaseValues()) end
            local target = verify(first, 'first', 'factory', initial, order)
            lt.assertEquals(factory.data[target], 'first')
            verify(middle, 'middle', 'wrapper', 2, order)
            verify(last, 'last', 'caller', 3, order)
        end
    end
end
