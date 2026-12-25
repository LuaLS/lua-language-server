local parse = require 'parser'.parse
local vm = ls.vm.create()
local declarations = [[
_G = _ENV
---@writes target key value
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
publish('lib', declarations)
local useAppend = [[
local list = {}
enqueue(list, 'abc')
return list[1]
]]
publish('queue', [[
---@writes list [] value
function enqueue(list, value) end
]])
expect(useAppend, 'string')
publish('queue', [[
function enqueue(list, value) end
]])
lt.assertEquals(ls.vm.viewValue((vm:getMainReturn('main'))), 'nil')
expect([[
local t = {}
t[#t+1] = 'a'
put(t, 'label', 42)
return t.label
]], '42')
expect([[
---@writes queue [] item
local function push(item, queue) end
local queue = {}
push(42, queue)
return queue[1]
]], 'integer')
expect([[
---@overload fun(value: string, list: table)
---@param list table
---@param index integer
---@param value string
---@writes list [] value
local function putItem(list, index, value) end
local t = {}
putItem('a', t)
return t[1]
]], 'string')
expect([[
---@writes list [] value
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
---@writes t id integer
---@writes t name string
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
---@writes target key value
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
    expect(withDefault .. "a.name = 3\nreturn t.id", '"default"')
    expect(withDefault .. "a.name = 3\nreturn other.name", 'nil')
    local changed = inherited .. "rawset(t, 'id', false)\n"
    expect(inherited .. 'return a.id', '"default"')
    expect(inherited .. "return rawget(a, 'id')", 'nil')
    expect(inherited .. [[
---@writes t name value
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
        local read = vm:getGraph('main').flowReads[node]
        local proof = assert(read.reader)
        lt.assertEquals(ls.vm.confirmFieldReads(vm, 'main', proof), expected == 'string')
        local value, ready = vm:evaluate('main', node)
        lt.assertEquals(ready, true)
        lt.assertEquals(ls.vm.viewValue(value), expected)
    end
    local definition = 'function lookup(t, k) end'
    publish('lookup', '---@reads t k\n' .. definition)
    publish('main', code)
    checkRead('string')
    publish('lookup', definition)
    checkRead('string | nil')
    publish('lookup', '---@reads t k\n' .. definition)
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
