local parse = require 'parser'.parse
local vm = ls.vm.create()
local declarations = [[
_G = _ENV
---@generic K, V
---@param key K
---@param value V
---@writes target[K]: V
function put(target, key, value) end
]]
local function publish(uri, code)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
end
---@async
local function expect(code, expected, checkEffects)
    publish('main', code)
    if checkEffects then
        local ast = assert(vm.files.main)
        local graph = assert(vm:getGraph('main'))
        for node, kind in ipairs(ast.kind) do
            if kind == 'function' then
                local signature = vm:evaluate('main', node)
                assert(ls.vm.isSignature(signature))
                local effects = assert(signature.effects)
                lt.assertEquals(#effects, 2)
                lt.assertEquals(effects[2].fixed, 'name')
            elseif kind == 'call' then
                local effects = assert(graph.callWrites?[node])
                lt.assertEquals(#effects, 2)
                for _, effect in ipairs(effects) do
                    assert(ls.vm.confirmSignatureWrite(vm, 'main', ast, effect))
                end
            elseif kind == 'field' then
                lt.assertEquals(#(graph.fieldReadWrites[node] or {}), 2)
            end
        end
    end
    local value, ready = vm:getMainReturn('main')
    lt.assertEquals(ready, true, code)
    lt.assertEquals(ls.vm.viewValue(value), expected, code)
end
do
    local store = ls.vm.create()
    store:publish('effects', parse(declarations))
    store:publish('alias', parse('notify = put'))
    store:publish('caller', parse([[
local function put(t, key, value) end
local function notify(t, key, value) end
local forward = notify
local t = { child = {} }
put(t.child, 'name', 1)
notify(t.child, 'name', 2)
forward(t.child, 'name', 3)
return t.child.name
]]))
    lt.assertEquals(ls.vm.signatureGlobals(store, 'name', 'use'), nil)
    lt.assertEquals(store.graphs.caller?.flowReady == true, false)
    local graph = assert(store:getGraph('caller'))
    lt.assertEquals(graph.callWrites, nil)
    local value, ready = store:getMainReturn('caller')
    assert(ready and value == nil)

    store:publish('caller', parse([[
local function notify(t, key, value) end
notify = put
local t = {}
notify(t, 'name', 42)
return t.name
]]))
    value, ready = store:getMainReturn('caller')
    assert(ready)
    lt.assertEquals(value, 42)
end

publish('lib', declarations)
do
    local getters = [[
---@generic K
---@param name K
---@reads t[K]
local function get(t, name) end
---@reads t['name']
local function fixed(t, name) end
local item = { name = 'Lua', id = 42, enabled = false }
]]
    expect(getters .. "return get(item, 'id')", '42')
    expect(getters .. "return fixed(item, 'id')", '"Lua"')
    expect(getters .. "return get(item, 'enabled')", 'false')
    expect(getters .. "return get(item, 'missing')", 'nil')
    expect(getters .. "item.id = 11\nreturn get(item, 'id')", '11')
    expect(getters .. "local read = get\nreturn read({ id = 8 }, 'id')", '8')
    expect(getters .. [[
---@type { name?: string }
local user
return fixed(user, 'id')
]], 'string | nil')
    expect(getters .. [[
---@reads t[missing]
local function invalid(t) end
return invalid({ missing = 9 })
]], 'any')
    expect(getters .. [[
---@reads t['name']
---@return boolean, integer
local function custom(t) end
local first, second = custom(item)
return second
]], 'integer')
    expect(getters .. [[
---@return boolean
---@reads t['name']
local function custom(t) end
return custom(item)
]], 'boolean')
    expect(getters .. [[
---@generic T, K
---@param target T
---@param k K
---@reads target[K]
local function reverse(k, target) end
return reverse('name', item)
]], '"Lua"')
    expect([[
local obj = { count = 7 }
---@generic K
---@param key K
---@reads self[K]
function obj:get(key) end
return obj:get('count')
]], '7')
end
do
    local lookup = [[
---@overload fun(path: string, key: string): integer
---@param path string
---@param out? table
---@writes out: { size?: integer }
local function lookup(path, out) end
local t = {}
]]
    expect(lookup .. [[
lookup('.', t)
return t.size
]], 'integer | nil')
    expect(lookup .. [[
local read = lookup
local alias = t
local result = read('.', alias)
return t.size
]], 'integer | nil')
    expect(lookup .. [[
t.size = false
lookup(false, t)
return t.size
]], 'false')
    expect(lookup .. [[
lookup('.', t)
t = {}
return t.size
]], 'nil')
    expect([[
---@overload fun(out: table, flag: boolean)
---@param out table
---@param flag string
---@writes out: { value: integer }
local function fill(out, flag) end
local t = { value = false }
fill(t, true)
return t.value
]], 'false')
    expect([[
---@overload fun(out: table)
---@param out table
---@writes out: { value: integer }
local function fill(out) end
local t = { value = false }
fill(t)
return t.value
]], 'false')
    expect([[
---@overload fun(path: string, key: string): integer
---@generic V
---@param path string
---@param out table
---@param value V
---@writes out: { entry: { data: V } }
local function fill(path, out, value) end
local t = {}
fill('.', t, 42)
return t.entry.data
]], '42')
end
do
    local variants = [[
---@return ...Variants
local function choose() end
---@overload fun(out: table, name: string, enabled: boolean)
---@param out table
---@param name string
---@writes out: { id: integer }
local function update(out, name) end
local t = { id = false }
update(t, choose())
return t.id
]]
    expect('---@alias Variants [string] | [string, boolean]\n' .. variants, 'false')
    expect('---@alias Variants ["a"] | ["b"]\n' .. variants, 'integer')
end
do
    local def = [[
---@overload fun(key: string)
---@param out table
]]
    local fn = 'function loadInfo(out) end'
    publish('writer', def .. '---@writes out: { size: integer }\n' .. fn)
    expect([[
local t = { size = false }
loadInfo(t)
return t.size
]], 'integer')
    publish('writer', def .. fn)
    local value, ready = vm:getMainReturn('main')
    lt.assertEquals(ready, true)
    lt.assertEquals(ls.vm.viewValue(value), 'false')
    vm:publish('writer', nil)
end
expect([[
---@alias value string
---@writes target: { key: value }
local function put(target, key, value) end
local t = {}
put(t, 'other', 42)
return t.key
]], 'value')
do
    local value, complete = ls.vm.expandAliases((vm:getMainReturn('main')))
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'string')
end
expect([[
---@writes list[]: number
local function fillRandomNumbers(list) end
local t = {}
local before = t[1]
fillRandomNumbers(t)
return before
]], 'nil')
expect([[
---@writes list[]: number
local function fillRandomNumbers(list) end
local t = {}
local function fillRandomNumbers(list) end
fillRandomNumbers(t)
return t[1]
]], 'nil')
expect([[
---@type 'x' | 'y'
local key
local t = { x = true, y = 'before' }
put(t, key, 42)
return t.x
]], '42 | true')
expect([[
---@writes list[]: number
local function fillRandomNumbers(list) end
local t = {}
fillRandomNumbers(t)
return t[1]
]], 'number')
expect([[
---@generic T
---@param value T
---@writes list[]: { item: T }
local function box(list, value) end
local t = {}
box(t, 42)
return t[1].item
]], '42')
expect([[
---@type 'x' | 'y'
local key
local t = {}
put(t, key, 42)
return t.x
]], '42 | nil')
expect([[
---@type 'x' | 'y'
local key
local t = { y = 'old' }
put(t, key, 42)
return t.y
]], '42 | "old"')
expect([[
---@writes t: { id?: integer, name: string }
local function update(t) end
local t = { id = false }
update(t)
return t.id
]], 'integer | false')
do
    local previous = vm
    vm = ls.vm.create(true)
    publish('tools', assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/tools.lua')))
    expect([[
---@alias Fields { id: number, active: boolean }
---@writes target: Partial<Fields>
local function update(target) end
local t = {}
update(t)
return t.id
]], 'number | nil')
    local accessors = [=[
--[[@@@ alias(transparent) Join<P: string, N: string>
local p, n = P:literal(), N:literal()
if type(p) == 'string' and type(n) == 'string' then
    return lua.value(p .. n)
end
return lua.type 'never'
]]
---@alias Accessors<N: string, T> { [Join<'Get', N>]: fun(self: table): T, [Join<'Set', N>]: fun(self: table, value: T) }
---@generic N: string
---@param name N
---@writes obj: Accessors<N, number>
local function install(obj, name) end
local obj = { id = 7 }
local alias = obj
install(alias, 'Score')
]=]
    expect(accessors .. 'return obj.id', '7')
    expect(accessors .. 'return obj.GetScore', 'function')
    expect(accessors .. 'return obj.GetScore(obj)', 'number')
    local optional = parse(accessors .. 'return obj?:GetScore()', { nonstandardSymbols = { '?:' } })
    lt.assertEquals(#optional.errors, 0)
    vm:publish('main', optional)
    lt.assertEquals(ls.vm.viewValue((vm:getMainReturn('main'))), 'number')
    publish('main', accessors .. 'if flag then return obj:GetScore() end')
    local branch = assert(vm.files.main)
    local guide = require 'parser.guide'
    local statement = assert(guide.eachKind(branch, 'return')())
    local call = assert(branch.first[statement])
    lt.assertEquals(ls.vm.viewValue((vm:evaluate('main', call))), 'number')
    expect(accessors .. 'return obj:GetScore()', 'number')
    local ast = assert(vm.files.main)
    local method = assert(guide.eachKind(ast, 'method')())
    local names = vm:getFieldCompletionNames('main', assert(ast.first[method]))
    lt.assertEquals(names.GetScore, true)
    lt.assertEquals(names.SetScore, true)
    vm = previous
end
do
    local copy = [[
---@generic Src: any[]
---@param (readonly) src Src
---@writes dest[]: Src[integer] - nil
local function copy(dest, src) end
]]
    expect(copy .. [[
---@generic T
---@param (readonly) list T[]
---@return T
local function first(list) end
local items = { 1 }
copy(items, {})
return first(items)
]], '1')
    expect(copy .. [[
local items = { 1 }
copy(items, {})
return items[1]
]], '1')
    expect(copy .. [[
local items = {}
copy(items, {})
return items[1]
]], 'nil')
    expect(copy .. [[
local items = { 1 }
copy(items, {})
copy(items, { 'x' })
copy(items, {})
return items[2]
]], 'integer | "x"')
    expect([[
---@alias Empty never
---@writes items[]: Empty
local function noop(items) end
local items = { false }
noop(items)
return items[1]
]], 'false')
    expect([[
---@writes items[]: nil
local function clear(items) end
local items = { 1 }
clear(items)
return items[1]
]], 'integer | nil')
end
do
    local push = [[
---@generic T
---@param value T
---@writes list[]: T
local function push(list, value) end
]]
    local seed = push .. 'local t = { 1 }\n'
    expect(seed .. [[
local before = t[1]
push(t, 'a')
return before
]], '1')
    expect(seed .. [[
push(t, 'a')
return t[1]
]], 'integer | string')
    expect(seed .. [[
push(t, 'a')
return t[2]
]], 'integer | string')
    expect(seed .. [[
t[#t+1] = false
return t[2]
]], 'integer | boolean')
    expect(seed .. [[
---@type boolean
local cond
if cond then
    push(t, 'a')
end
return t[2]
]], 'integer | string')
    expect(seed .. [[
push(t, 'a')
t = {}
push(t, true)
return t[1]
]], 'boolean')
    expect(push .. [[
local t = { { id = 1 } }
push(t, { id = 'x' })
return t[1].id
]], 'integer | string')
    expect(push .. [[
local t = { 1, 2, 3 }
push(t, 'a')
local first = t[1]
push(t, true)
return t[2]
]], 'integer | string | boolean')
    expect(push .. [[
local t = { 1, 2, 3 }
push(t, 'a')
local first = t[1]
push(t, true)
return first
]], 'integer | string')
    expect(push .. [[
local t = { 1, name = 'x' }
push(t, 'a')
return t[1]
]], '1')
    expect(push .. [[
local t = { [2] = 'x' }
push(t, 1)
return t[2]
]], '"x"')
    expect(push .. [[
---@type integer[]
local t = { 1 }
push(t, 'a')
return t[1]
]], 'integer')
    expect(seed .. [[
local function push(list, value) end
push(t, 'a')
return t[1]
]], '1')
    expect(push .. [[
local t = { [2] = false, [1] = 0 }
push(t, 'a')
return t[3]
]], 'integer | boolean | string')
    expect(push .. [[
local t = { 1, nil, 3 }
push(t, 'a')
return t[1]
]], '1')
    expect(push .. [[
local t = { 1 }
t[1] = 2
push(t, 'a')
return t[1]
]], '2')
    expect(push .. [[
local function pair() return 1, false end
local t = { pair() }
push(t, 'a')
return t[3]
]], 'integer | boolean | string')
    expect(seed .. [[
push(t, 'a')
put(t, 'name', 42)
return t.name
]], '42')
end
local useAppend = [[
local list = {}
enqueue(list, 'abc')
return list[1]
]]
publish('queue', [[
---@generic T
---@param value T
---@writes list[]: T
function enqueue(list, value) end
]])
expect(useAppend, 'string')
publish('seeded', [[
local items = { 1 }
enqueue(items, 'x')
return items[1]
]])
lt.assertEquals(ls.vm.viewValue((vm:getMainReturn('seeded'))), 'integer | string')
publish('queue', [[
function enqueue(list, value) end
]])
lt.assertEquals(ls.vm.viewValue((vm:getMainReturn('main'))), 'nil')
lt.assertEquals(ls.vm.viewValue((vm:getMainReturn('seeded'))), '1')
expect([[
local t = {}
t[#t+1] = 'a'
put(t, 'label', 42)
return t.label
]], '42')
expect([[
---@generic T
---@param item T
---@writes queue[]: T
local function push(item, queue) end
local queue = {}
push(42, queue)
return queue[1]
]], 'integer')
expect([[
---@generic T
---@overload fun(value: T, list: table)
---@param list table
---@param index integer
---@param value T
---@writes list[]: T
local function putItem(list, index, value) end
local t = {}
putItem('a', t)
return t[1]
]], 'string')
expect([[
---@generic T
---@param value T
---@writes list[]: T
local function push(list, value) end
local t = {}
local function push(list, value) end
push(t, 1)
return t[1]
]], 'nil')
expect([[
local t = {}
t[#t+1] = { id = 1 }
t[#t+1] = { id = 2 }
return t[1].id
]], 'integer')
expect([[
local t = {}
t[#t+1] = nil
t[#t+1] = { false, 2 }
return t[1][2]
]], 'integer')
expect([[
---@type integer?
local item
local t = {}
t[#t+1] = item
return t[1]
]], 'integer')
expect([[
local t = {}
local a = t
put(a, 'id', 42)
return t.id
]], '42')
expect([[
---@writes t: { id: integer, name: string }
local function init(t) end
local t = {}
init(t)
return t.name
]], 'string', true)
expect([[
local t = { id = 0 }
local a = t
local before = a.id
put(t, 'id', 1)
return before
]], '0')
expect([[
local t = {}
local a = t
put(t, 'id', 1)
a.id = 2
return t.id
]], '2')
expect([[
local t = { id = false }
local function put(target, key, value) end
put(t, 'id', 1)
return t.id
]], 'false')
expect([[
local t, other = { id = 0 }, {}
local a = t
put(t, 'id', 1)
t = other
return a.id
]], '1')
expect([[
local t = { id = 0 }
local a = t
if condition then put(a, 'id', 1) end
return t.id
]], '1 | 0')
expect([[
local t = { id = 0 }
local a = { id = 2 }
put(a, 'id', 1)
return t.id
]], '0')
expect([[
local t = {}
local assign = put
assign(t, 'id', false)
return t.id
]], 'false')
do
    publish('arguments', [[
put(_G, 'other', 'Candidate')
put(_G, 'Candidate')
put({}, 'Candidate', 1)
]])
    publish('unrelated', "check(_G, 'Candidate', true)")
    publish('nested', [[
local function later()
    put(_G, 'Candidate', 1)
end
]])
    lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Candidate'), false)
    lt.assertEquals(vm.graphs.arguments, nil)
    lt.assertEquals(vm.graphs.unrelated?.flowReady == true, false)
    lt.assertEquals(vm.graphs.nested?.flowReady == true, false)

    publish('aliases', 'check = put')
    expect('return Candidate', 'true')
    vm:publish('aliases', nil)
    lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Candidate'), false)

    publish('caller', "local alias = install\nalias('Installed', _G, { id = 41 })")
    lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Installed'), false)
    publish('installer', [[
---@generic K, V
---@param key K
---@param value V
---@writes target: { [K]: V }
function install(key, target, value) end
]])
    expect('return Installed.id', '41')
    vm:publish('installer', nil)
    lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Installed'), false)
end
publish('init', "put(_G, 'Game', { id = 33 })")
expect('return Game.id', '33')
do
    local ast = assert(vm.files.main)
    for node, kind in ipairs(ast.kind) do
        if kind == 'read' and ast.data[node] == 'Game' then
            local definitions = vm:getDefinitions('main', node)
            local key = definitions?.init?[1]
            lt.assertEquals(vm.files.init.data[key], 'Game')
        end
    end
    local names = vm:getSharedEnvironmentFieldCompletionNames('main', 0, 'Ga', function () return true end)
    lt.assertEquals(names.Game, true)
end
vm:publish('lib', nil)
lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Game'), false)
publish('lib', declarations)
expect('return Game.id', '33')

publish('init', "local _G = {}\nput(_G, 'Game', { id = 1 })")
lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Game'), false)
publish('init', "put(_G, 'Else', 'Game')")
lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Game'), false)
publish('init', "local name = 'Game'\nput(_G, name, {})")
lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Game'), false)

publish('init', "if flag then put(_G, 'Game', {}) end")
lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Game'), false)
publish('init', "local assign = put\nassign(_G, 'Game', { id = 31 })")
expect('return Game.id', '31')

do
    require 'scope.meta-builder'
    vm = ls.vm.create(true)
    publish('tools', assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/tools-lua.lua')))
    local basic = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/basic.lua'))
    publish('main', [[
local t = {}
local a = t
local before = a.id
rawset(t, 'id', false)
return a.id
]])
    publish('basic', New 'MetaBuilder' ('Lua 5.5', 'auto', 'utf-8'):compileFile(basic))
    vm:prepareGraph('main', function () end)
    local ast = assert(vm.files.main)
    local seen = 0
    for node, kind in ipairs(ast.kind) do
        if kind == 'field' then
            seen = seen + 1
            local names = vm:getFieldCompletionNames('main', assert(ast.first[node]))
            lt.assertEquals(names.id == true, seen == 2)
        end
    end
    lt.assertEquals(seen, 2)
    local value, ready = vm:getMainReturn('main')
    lt.assertEquals(ready, true)
    lt.assertEquals(value, false)
    local insert = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/table.lua'))
    publish('table', New 'MetaBuilder' ('Lua 5.5', 'auto', 'utf-8'):compileFile(insert))
    publish('main', [[
---@generic Src: any[]
---@param (readonly) src Src
---@writes dest[]: Src[integer] - nil
local function copy(dest, src) end
local items = { 1 }
copy(items, {})
for _, value in ipairs(items) do
    local original = value
end
table.insert(items, 1, 'x')
for _, value in ipairs(items) do
    local item = value
end
]])
    local iteration = assert(vm.files.main)
    local values = {}
    for node, kind in ipairs(iteration.kind) do
        if kind == 'read' and iteration.data[node] == 'value' then
            local item, complete = vm:evaluate('main', node)
            lt.assertEquals(complete, true)
            values[#values+1] = ls.vm.viewValue(item)
        end
    end
    lt.assertEquals(values, { '1', 'integer | string' })
    expect([[
local t = {}
rawset(t, 'id', false)
return rawget(t, 'id')
]], 'false')
    expect([[
local function run()
    local t = {}
    local a = t
    rawset(t, 'id', 17)
    return rawget(a, 'id')
end
return run()
]], '17')
    local delegated = [=[
--[[@@@ alias(transparent) Keep<T>
    return T
]]
---@generic T: table
---@param t T
---@return Keep<T>
local function pass(t) return t end
local m = pass({ count = 1 })
local alias = m
---@return integer
function alias.run() return 42 end
]=]
    expect(delegated .. 'return m.run()', 'integer')
    expect(delegated .. 'return m.count', '1')
    expect(delegated .. 'return m.absent', 'nil')
    expect(delegated .. 'm = pass({})\nreturn m.run', 'nil')
    expect(delegated .. 'return pass({}).run', 'nil')
    expect([[
local m = setmetatable({}, { __newindex = function(t, k, v) rawset(t, k, v) end })
---@return integer
function m.run() return 42 end
local function use()
    return m.run()
end
return use()
]], 'integer')
    publish('main', [[
local m = setmetatable({}, { __newindex = function(t, k, v) rawset(t, k, v) end })
function m.run() end
---@type {}
local declared = {}
local explicit = setmetatable(declared, {})
function explicit.run() end
return m.run
]])
    local tree = assert(vm.files.main)
    local graph = assert(vm:getGraph('main'))
    lt.assertEquals(vm:getFieldWriteStatus('main', graph.fieldWrites[1].target, 'run'), 'unknown')
    lt.assertEquals(vm:getFieldWriteStatus('main', graph.fieldWrites[2].target, 'run'), 'missing')
    local field = require('test.vm.return-read')(tree)
    lt.assertEquals(vm:getFieldStatus('main', field), 'found')
    assert(vm:getFieldCompletionNames('main', assert(tree.first[field])).run)
    local rawWrite = [[
local sink = { id = 1 }
local t = setmetatable({}, { __newindex = sink })
local a = t
rawset(t, 'id', false)
]]
    expect(rawWrite .. 'return a.id', 'false')
    expect(rawWrite .. 'return sink.id', '1')
    expect(rawWrite .. "return rawget(t, 'id')", 'false')
    expect(rawWrite .. "return rawget(a, 'id')", 'false')
    local inherited = [[
local sink = { id = 'default' }
local mt = { __index = sink, __newindex = sink }
local t = setmetatable({}, mt)
local other = setmetatable({}, mt)
local a = t
]]
    local withDefault = [[
local mt = { __index = { id = 'default' } }
local t = setmetatable({}, mt)
local other = setmetatable({}, mt)
local a = t
]]
    expect(withDefault .. "a.name = 3\nreturn t.name", '3')
    expect(withDefault .. "t.id = 7\nreturn a.id", '7')
    expect(withDefault .. "t.id = false\nreturn a.id", 'false')
    expect(withDefault .. "t.id = 7\nreturn other.id", '"default"')
    expect(withDefault .. "t.id = 7\na.id = 8\nreturn t.id", '8')
    expect(withDefault .. "a.name = 3\nreturn t.id", '"default"')
    expect(withDefault .. "a.name = 3\nreturn other.name", 'nil')
    local changed = inherited .. "rawset(t, 'id', false)\n"
    expect(inherited .. 'return a.id', '"default"')
    expect(inherited .. "return rawget(a, 'id')", 'nil')
    expect(inherited .. [[
---@reads obj['id']
local function getId(obj) end
return getId(a)
]], '"default"')
    expect(inherited .. [[
---@generic K, V
---@param name K
---@param value V
---@writes t: { [K]: V }
local function put(t, name, value) end
put(t, 'id', 7)
return a.id
]], '7')
    expect(inherited .. [[
local function rawset(t, k, v) end
rawset(t, 'id', false)
return a.id
]], '"default"')
    expect(changed .. 'return a.id', 'false')
    expect(changed .. "return rawget(a, 'id')", 'false')
    expect(changed .. 'return other.id', '"default"')
    expect(changed .. "return rawget(other, 'id')", 'nil')
    expect(changed .. "rawset(a, 'id', nil)\nreturn t.id", '"default"')
    expect(changed .. "rawset(a, 'id', nil)\nreturn rawget(t, 'id')", 'nil')
    expect(changed .. "a.id = 12\nreturn t.id", '12')
    expect(changed .. "t = {}\nreturn a.id", 'false')
    expect(changed .. "t = {}\nreturn rawget(t, 'id')", 'nil')
    expect(inherited .. "if cond then rawset(t, 'id', false) end\nreturn a.id", 'false | "default"')
    expect(inherited .. "if cond then rawset(t, 'id', false) end\nreturn rawget(a, 'id')", 'false | nil')
    local cleared = changed .. "if cond then rawset(a, 'id', nil) end\n"
    expect(cleared .. 'return t.id', 'false | "default"')
    expect(cleared .. "return rawget(t, 'id')", 'nil | false')
    expect([[
local t = setmetatable({ child = { id = 1 } }, { __index = { id = 2 } })
rawset(t, 'id', 3)
return t.child.id
]], '1')
    local separate = [[
local function make()
    return setmetatable({}, { __index = { id = 1 } })
end
local first = make()
local second = make()
rawset(first, 'id', 18)
]]
    local expected = { '18', 'nil', '1', '18' }
    for _, order in ipairs { { 1, 2, 3, 4 }, { 4, 3, 2, 1 } } do
        publish('main', separate .. "return first.id, rawget(second, 'id'), second.id, rawget(first, 'id')")
        local tree = assert(vm.files.main)
        local nodes = { require('test.vm.return-read')(tree) }
        for i = 2, 4 do nodes[i] = tree.next[nodes[i-1]] end
        for _, i in ipairs(order) do
            local result, complete = vm:evaluate('main', nodes[i])
            assert(complete)
            result, complete = ls.vm.expandAliases(result)
            assert(complete)
            lt.assertEquals(ls.vm.viewValue(result), expected[i])
        end
    end
    publish('call', "local t = { id = 1 }\nsave(t, 'id', 7)\nreturn t.id")
    lt.assertEquals((vm:getMainReturn('call')), 1)
    publish('aliases', 'save = rawset')
    lt.assertEquals((vm:getMainReturn('call')), 7)
    vm:publish('aliases', nil)
    lt.assertEquals((vm:getMainReturn('call')), 1)
    publish('main', 'return Added.id')
    publish('init', "local env = _G\nrawset(env, 'Added', { id = 88 })")
    local names = vm:getSharedEnvironmentFieldCompletionNames('main', 0, 'Ad', function () return true end)
    lt.assertEquals(names.Added, true)
    expect('return Added.id', '88')
    publish('init', "local _ENV = { rawset = rawset }\nrawset(_ENV, 'Added', {})")
    lt.assertEquals(vm:hasSharedEnvironmentDeclaration('main', 'Added'), false)
end

do
    local code = [[
---@type { item?: string }
local t = {}
local fetch = lookup
if not fetch(t, 'item') then return end
return t.item
]]
    local returnRead = require 'test.vm.return-read'
    ---@async
    local function checkRead(expected)
        local ast = assert(vm.files.main)
        local node = returnRead(ast)
        local graph = assert(vm:getGraph('main'))
        local read = assert(graph.flowReads[node])
        local proof = assert(read.reader)
        lt.assertEquals(ls.vm.confirmFieldReads(vm, 'main', proof), expected == 'string')
        local value, ready = vm:evaluate('main', node)
        lt.assertEquals(ready, true)
        lt.assertEquals(ls.vm.viewValue(value), expected)
    end
    local definition = 'function lookup(t, k) end'
    publish('lookup', '---@generic K\n---@param k K\n---@reads t[K]\n' .. definition)
    publish('main', code)
    checkRead('string')
    publish('lookup', definition)
    checkRead('string | nil')
    publish('lookup', '---@generic K\n---@param k K\n---@reads t[K]\n' .. definition)
    checkRead('string')
    publish('main', code:gsub('lookup', 'rawget'))
    checkRead('string')
end

-- 不同线程可能有相同的代次。候选和必经写入的身份可以复用，签名确认结果必须重新判断。
do
    local transfer = require 'vm.graph-transfer'
    local function workspace(alias)
        local store = ls.vm.create()
        store:publish('lib', parse(declarations))
        store:publish('alias', parse('assign = ' .. alias))
        store:publish('init', parse("assign(_G, 'Game', { id = 3 })"))
        store:publish('main', parse('return Game.id'))
        return store
    end
    local source = workspace('put')
    assert(source:hasSharedEnvironmentDeclaration('main', 'Game'))
    local graph = assert(source:getGraph('init'))
    local node, write = next(assert(graph.confirmedGlobals))
    assert(node and write and write.confirmedAt == source.generation)
    local target = assert(write).target
    local bytes = transfer.pack(graph)
    ---@async
    local function receive(alias)
        local store = workspace(alias)
        assert(source.generation == store.generation)
        local copy = assert(transfer.receive(bytes, 0))
        local candidate = assert(copy.callWrites?[target]?[1])
        assert(copy.definiteCalls?[candidate])
        assert(not copy.confirmedGlobals and not candidate.confirmedAt)
        store.graphs.init = copy
        return store:hasSharedEnvironmentDeclaration('main', 'Game')
    end
    lt.assertEquals(receive('unknownFunction'), false)
    lt.assertEquals(receive('put'), true)
    assert(write.confirmedAt == source.generation)
end

-- 主 VM 未建图或尚未收集写入候选时，新增别名和更换写入声明也须撤销诊断线程的图。
do
    local native = require 'luals.native'
    local store = ls.vm.create()
    store:publish('lib', parse(declarations))
    store:publish('caller', parse("local t = {}\nassign(t, 'id', 1)\nreturn t.id"))
    local batch = native.beginGraphTransfer()
    local bytes = require 'vm.graph-transfer'.pack(assert(store:getGraph('caller')))
    local key = assert(native.storeGraphData(batch, bytes))
    local _, ref = native.readGraphData(batch, key, true, true)
    native.endGraphTransfer(batch)
    store.graphs.caller = nil
    store.writeShapes = nil
    store.diagnosticGraphs = { caller = assert(ref) }
    store:publish('alias', parse('assign = put'))
    assert(not store.diagnosticGraphs.caller)
    assert(assert(store:getGraph('caller')).callWrites)

    store.diagnosticGraphs.caller = ref
    store:publish('also', parse('assign = put'))
    store:publish('alias', nil)
    assert(store.graphs.caller and store.diagnosticGraphs.caller == ref)
    store:publish('also', nil)
    assert(not store.graphs.caller and not store.diagnosticGraphs.caller)
    assert(not assert(store:getGraph('caller')).callWrites)

    store.diagnosticGraphs.caller = ref
    store:publish('lib', nil)
    assert(not store.graphs.caller and not store.diagnosticGraphs.caller)
end
