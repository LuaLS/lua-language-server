local snapshot   = require 'parser'
local newVM      = ls.vm.create
local returnRead = require 'test.vm.return-read'

-- 两个方向的声明索引只共享完整相同的编号列表，更新和移除只替换对应文件。
do
    local vm = newVM()
    local key = 'field-write:x'
    local function publish(uri, body)
        local ast = snapshot.parse('local t = {}\n' .. body .. '\nreturn t')
        local expected = vm:collectDeclarations(ast)[key]
        vm:publish(uri, ast)
        local nodes = assert(vm:getDeclarations(key))[uri]
        assert(nodes == vm.fileDeclarations[uri][key])
        lt.assertEquals(nodes, expected)
        return nodes
    end
    local a = publish('a.lua', 't.x = 1\nt.x = 2')
    local b = publish('b.lua', 't.x = 3\nt.x = 4')
    assert(a == b and #a == 2)
    local moved = publish('a.lua', 't.x = 1\nt.y = 2\nt.x = 3')
    assert(moved[1] == b[1] and moved[2] ~= b[2])
    local short = publish('a.lua', 't.x = 1')
    assert(short[1] == b[1] and #short == 1 and #b == 2)
    vm:publish('a.lua', nil)
    local remaining = assert(vm:getDeclarations(key))
    assert(not remaining['a.lua'] and remaining['b.lua'] == b)
end

-- 读点列表在两个方向的索引中共享。批次转发不应提前展开其他文件。
do
    local index = require 'vm.declarations'
    local serialization = require 'bee.serialization'
    local name, kind = 'name-use:read', 'type-use:T'
    local function ids(n)
        local nodes = {}
        for i = 1, n do nodes[i] = i * 2 end
        nodes[n] = 65535
        return nodes
    end
    local data = index.packReads({
        [name] = ids(12),
        [kind] = ids(2048),
        ['name-use:short'] = ids(11),
        ['name-use:long'] = ids(2049),
        ['field-write:read'] = ids(40),
    }, 65535)
    local function restore(input)
        return index.openLists(serialization.unpack(serialization.packstring(input)))
    end
    local first = restore(data)
    local second = restore(index.transferLists(first))
    local slots = {}
    assert(first[name] == index.share(slots, first[name]))
    assert(first[name] == index.share(slots, second[name]))
    assert(rawget(first[name], 'bytes') and rawget(first[kind], 'bytes'))
    local other = ids(12)
    other[6] = 99
    local changed = restore(index.packReads({ [name] = other }, 65535))
    assert(index.share(slots, changed[name]) ~= first[name])
    assert(rawget(first[name], 'bytes') and rawget(changed[name], 'bytes'))
    assert(#first[name] == 12 and #first[kind] == 2048)
    lt.assertEquals(table.move(first[name], 1, 12, 1, {}), ids(12))
    assert(not getmetatable(first[name]) and rawget(first[kind], 'bytes'))
    lt.assertEquals(first[kind], ids(2048))
    assert(not getmetatable(first['name-use:short']) and not getmetatable(first['name-use:long']))
    assert(not getmetatable(first['field-write:read']))
    assert(second[kind][2048] == 65535 and not second[kind][2049])
    local wide = ids(12)
    wide[12] = 65536
    assert(index.packReads({ [name] = wide }, 65536)[name] == wide)
    lt.assertEquals(changed[name], other)
end

local function publishCode(vm, uri, code)
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast, returnRead(ast)
end

---@param value? VM.Value
---@return VM.Signature
local function checkSignature(value)
    assert(ls.vm.isSignature(value))
    return value --[[@as VM.Signature]]
end

local function firstLocalName(ast)
    local declaration = ast.first[ast.root]
    return ast.first[declaration]
end

---@async
local function expectType(vm, uri, node, expected)
    local value, complete = vm:evaluate(uri, node)
    lt.assertEquals(complete, true)
    if ls.vm.asType(value)?.aliases and ls.vm.viewValue(value) ~= expected then
        value, complete = ls.vm.expandAliases(value)
    end
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), expected)
    return value
end

do
    local vm = newVM()
    local code = [[
---@class Library
local lib = {}
---@class Library.Options
---@field overwrite integer
lib.options = { overwrite = 1, extra = true }
---@class Unrelated
---@field next Unrelated

lib.mode = ''
---@class Replaced
lib.entry = {}
lib.entry = { changed = true }
return lib
]]
    vm:setParseState('library.lua', 1, 1)
    lt.assertEquals(vm:parseSnapshot({
        awaitRequest = function () return snapshot.parse(code) end,
    }, 'library.lua', { text = code, version = 1, configRevision = 1 }), true)
    local lib, exported = vm:getModuleReturn('library.lua')
    lt.assertEquals(exported, true)
    local options, found = ls.vm.evaluateTypeField(vm, lib, 'options')
    lt.assertEquals(found, true)
    lt.assertEquals(ls.vm.viewValue(options), 'Library.Options')
    lt.assertEquals(ls.vm.viewValue((ls.vm.evaluateTypeField(vm, options, 'overwrite'))), 'integer')
    lt.assertEquals((ls.vm.evaluateTypeField(vm, options, 'extra')), true)
    lt.assertEquals((ls.vm.evaluateTypeField(vm, lib, 'mode')), '')
    local entry = ls.vm.evaluateTypeField(vm, lib, 'entry')
    lt.assertEquals((ls.vm.evaluateTypeField(vm, entry, 'changed')), true)
    local _, node = publishCode(vm, 'caller.lua', [[
---@type Library
local lib
return lib.options.overwrite
]])
    expectType(vm, 'caller.lua', node, 'integer')
end

do
    local vm = newVM()
    local ast = snapshot.parse [[
---@class Bound
---@field x integer
---@field y? string
local t = {}
t.x = 3
if flag then
    print(t.x)
end
if t.y then print(t.y) end
local function read()
    if t.y then print(t.y) end
    print(t.x)
    t.x = 7
    print(t.x)
end
]]
    vm:publish('contract.lua', ast)
    local graph = assert(vm:getGraph('contract.lua'))
    local views = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'field' and not graph.fieldWritesByNode[node] then
            local value, complete = vm:evaluate('contract.lua', node)
            lt.assertEquals(complete, true)
            views[#views+1] = ls.vm.viewValue(value)
        end
    end
    lt.assertEquals(views, { 'integer', 'string | nil', 'string | nil', 'string | nil', 'string', 'integer', '7' })
end

do
    local vm = newVM()
    local lines = { 'local object = { child = {} }' }
    for index = 1, 12 do
        lines[#lines+1] = 'object.child.key{} = {}' % { index, index }
    end
    for index = 1, 5 do
        lines[#lines+1] = 'local list = object.child.list{} or { }' % { index }
        lines[#lines+1] = 'list[#list+1] = 1'
        lines[#lines+1] = 'object.child.list{} = list' % { index }
    end
    lines[#lines+1] = 'return object.child.key12'
    local _, read = publishCode(vm, 'nested.lua', table.concat(lines, '\n'))
    local evaluateField = ls.vm.evaluateField
    local calls = 0
    ---@async
    ---@diagnostic disable-next-line: duplicate-set-field
    ls.vm.evaluateField = function (context, source, ast, node, queryStatus)
        calls = calls + 1
        return evaluateField(context, source, ast, node, queryStatus)
    end
    local ok, value, complete = pcall(vm.evaluate, vm, 'nested.lua', read)
    ls.vm.evaluateField = evaluateField
    lt.assertEquals(ok, true)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), '12')
    assert(calls < 100, 'nested field reads repeated {} evaluations' % { calls })
end

do
    local vm = newVM()
    publishCode(vm, 'members.lua', '---@class string\n---@field marker integer\nreturn nil')
    local _, read = publishCode(vm, 'usage.lua', "return ('text').marker")
    expectType(vm, 'usage.lua', read, 'integer')

    publishCode(vm, 'members.lua', '---@class string\n---@field marker boolean\nreturn nil')
    expectType(vm, 'usage.lua', read, 'boolean')
    vm:publish('members.lua', nil)
    local value, complete = vm:evaluate('usage.lua', read)
    lt.assertEquals(value, nil)
    lt.assertEquals(complete, false)
end

do
    local vm = newVM()
    local _, localRead = publishCode(vm, 'local.lua', [[
---@class(local) string
---@field marker integer
return ('text').marker
]])
    local _, otherRead = publishCode(vm, 'other.lua', "return ('text').marker")
    expectType(vm, 'local.lua', localRead, 'integer')
    local value, complete = vm:evaluate('other.lua', otherRead)
    lt.assertEquals(value, nil)
    lt.assertEquals(complete, false)
end

do
    local vm = newVM()
    publishCode(vm, 'declaration.lua', [[
---@class(local) string
---@field marker integer
---@alias StringMarker string['marker']
return nil
]])
    local _, read = publishCode(vm, 'caller.lua', [[
---@class(local) string
---@field marker boolean
---@type StringMarker
local value
return value
]])
    expectType(vm, 'caller.lua', read, 'integer')
end

-- 其他文件共享每个来源的末次写入，来源文件自身仍按读点过滤。
do
    local vm = newVM()
    local source = 'source.lua'
    local ast = snapshot.parse('Shared = 1\nShared = 2')
    vm:publish(source, ast)
    local _, read = publishCode(vm, 'caller.lua', 'return Shared')
    local _, other = publishCode(vm, 'other.lua', 'return Shared')
    local writes = assert(vm:getSharedEnvironmentWrites('caller.lua', read, 'Shared'))
    assert(writes[source])
    assert(rawequal(writes, vm:getSharedEnvironmentWrites('other.lua', other, 'Shared')))
    local early = assert(vm:getSharedEnvironmentWrites(source, ast.root, 'Shared', 0))
    assert(not early[source])
    local middle = assert(vm:getSharedEnvironmentWrites(source, ast.root, 'Shared', #'Shared = 1'))
    assert(middle[source] and middle[source] ~= writes[source])
    lt.assertEquals(vm:evaluate('caller.lua', read), 2)
    assert(not assert(vm:getBindings('caller.lua')).flowReady)
    assert(not assert(vm:getBindings(source)).flowReady)
    local definitions = assert(vm:getDefinitions('caller.lua', read))
    lt.assertEquals(definitions[source], { middle[source], writes[source] })
    assert(not assert(vm:getBindings(source)).flowReady)

    vm:publish(source, snapshot.parse('Shared = 3'))
    lt.assertEquals(vm:evaluate('caller.lua', read), 3)
    vm:publish(source, nil)
    assert(not vm:getSharedEnvironmentWrites('caller.lua', read, 'Shared'))

    vm:publish(source, snapshot.parse('local env = _ENV\nenv.Shared = 4'))
    local direct = assert(vm:getSharedEnvironmentWrites('caller.lua', read, 'Shared'))
    assert(direct[source] and not vm.latestGlobalWrites.Shared)
end

-- 直接写入可以复用，读点的先后顺序、跨文件歧义和快照替换仍要分别处理。
do
    local vm = newVM()
    local function define(uri, name)
        vm:publish(uri, snapshot.parse('---@class ' .. name .. '\nShared = {}'))
    end
    define('source.lua', 'First')
    vm:publish('fields.lua', snapshot.parse('Shared.x = 1'))
    local _, read = publishCode(vm, 'read.lua', 'return Shared')
    ---@async
    local function className(uri, node)
        local source, class = vm:getClassTypeDeclaration(uri, node)
        return source and vm.files[source].data[class]
    end
    lt.assertEquals(className('read.lua', read), 'First')
    assert(not vm.directGlobalWrites.Shared['fields.lua'])
    local ast, after = publishCode(vm, 'other.lua', [[
local before = Shared
---@class Second
Shared = {}
return Shared
]])
    local before = ast.next[firstLocalName(ast)]
    lt.assertEquals(className('other.lua', before), 'First')
    lt.assertEquals(className('other.lua', after), 'Second')
    lt.assertEquals(className('read.lua', read), nil)
    vm:publish('other.lua', nil)
    lt.assertEquals(className('read.lua', read), 'First')
    define('source.lua', 'Updated')
    lt.assertEquals(className('read.lua', read), 'Updated')
    vm:publish('source.lua', nil)
    lt.assertEquals(className('read.lua', read), nil)
end

-- 外部函数签名和字面量实参只需绑定。局部实参有重赋值时仍按读点求值。
do
    local vm = newVM()
    local uri = 'caller.lua'
    vm:publish('lib.lua', snapshot.parse([[
---@generic T
---@param value T
---@return T
function identity(value) end
]]))
    local _, call = publishCode(vm, uri, 'return identity(42)')
    expectType(vm, uri, call, '42')
    assert(not assert(vm:getBindings(uri)).flowReady)
    local updated = select(2, publishCode(vm, uri, 'local x = 0\nx = 42\nreturn identity(x)'))
    expectType(vm, uri, updated, '42')
    assert(assert(vm:getBindings(uri)).flowReady)
end

do
    local vm = newVM()
    vm:publish('lib.lua', snapshot.parse([[
Catalog = {}
---@class CatalogTools
local M = {}
Catalog.tools = M
function M.count() return 42 end
]]))
    local _, node = publishCode(vm, 'reader.lua', 'return Catalog.tools.count()')
    expectType(vm, 'reader.lua', node, '42')
end

-- 方法的声明文件在父表之前或之后都应能查到。
for _, filename in ipairs { 'aaa.lua', 'zzz.lua' } do
    local vm = newVM()
    vm:publish('lib.lua', snapshot.parse('Catalog = {}\nCatalog.sub = {}\nCatalog.pending = missing()'))
    vm:publish(filename, snapshot.parse('function Catalog.sub.lookup() return 42 end'))
    local _, node = publishCode(vm, 'reader.lua', 'return Catalog.sub.lookup()')
    expectType(vm, 'reader.lua', node, '42')
end

do
    local vm = newVM()
    local uri = 'reader.lua'
    vm:publish('catalog.lua', snapshot.parse('Catalog = {}\nfunction Catalog.lookup() end'))
    local ast, after = publishCode(vm, uri, [[
Catalog.version = 1
local before = Catalog.version
Catalog.version = 2
return Catalog.version
]])
    local declaration = ast.next[ast.first[ast.root]]
    local before = ast.next[ast.first[declaration]]
    expectType(vm, uri, before, '1')
    expectType(vm, uri, after, '2')
    vm:resetValues()
    expectType(vm, uri, after, '2')
    expectType(vm, uri, before, '1')
    local _, rebuilt = publishCode(vm, uri, [[
Catalog.sub = {}
Catalog.sub.old = missing()
Catalog.sub = {}
Catalog.sub.leaf = 0
Catalog.sub.count = missing()
Catalog.sub.count = 3
return Catalog.sub.count
]])
    expectType(vm, uri, rebuilt, '3')
end

-- 导出未改写的局部函数时只需绑定。重新赋值和显式类型仍以读点为准。
do
    local vm = newVM()
    local source = 'export.lua'
    vm:publish(source, snapshot.parse([[
Catalog = {}
---@return integer
local function fetch() return 42 end
Catalog.fetch = fetch
]]))
    local _, call = publishCode(vm, 'reader.lua', 'return Catalog.fetch()')
    expectType(vm, 'reader.lua', call, 'integer')
    assert(not assert(vm:getBindings(source)).flowReady)
    vm:publish(source, snapshot.parse([[
Catalog = {}
local function fetch() return 42 end
fetch = function () return 'updated' end
Catalog.fetch = fetch
]]))
    expectType(vm, 'reader.lua', call, '"updated"')
    vm:publish(source, snapshot.parse([[
Catalog = {}
---@type fun(): string
local fetch = function () return 'updated' end
Catalog.fetch = fetch
]]))
    expectType(vm, 'reader.lua', call, 'string')
    vm:publish(source, snapshot.parse([[
Catalog = {}
local function fetch() return 42 end
---@cast fetch fun(): boolean
Catalog.fetch = fetch
]]))
    expectType(vm, 'reader.lua', call, 'boolean')
end

-- 同一来源的静态数据表按键复用，整表、同文件读点和其他来源独立求值。
do
    local vm = newVM()
    local source = [[
---@class LibraryData
Dataset = {}
Dataset.rows = {}
Dataset.rows[1] = {}
Dataset.rows[1].value = 11
Dataset.title = "ready"
]]
    local _, own = publishCode(vm, 'data.lua', source .. 'return Dataset.rows[1].value')
    local _, a = publishCode(vm, 'a.lua', 'local ref = Dataset\nreturn ref.rows[1].value')
    local _, b = publishCode(vm, 'b.lua', 'return Dataset.rows[1].value')
    local _, c = publishCode(vm, 'c.lua', 'return Dataset.title')
    expectType(vm, 'a.lua', a, '11')
    local projected = assert(vm.sharedFieldValues.Dataset.fields.rows)
    expectType(vm, 'b.lua', b, '11')
    expectType(vm, 'c.lua', c, '"ready"')
    expectType(vm, 'data.lua', own, '11')
    assert(rawequal(vm.sharedFieldValues.Dataset.fields.rows, projected))
    vm:resetValues()
    assert(not vm.sharedFieldValues.Dataset)
    expectType(vm, 'b.lua', b, '11')
    vm:publish('data.lua', snapshot.parse((source:gsub('11', '13'))))
    assert(not vm.sharedFieldValues.Dataset)
    expectType(vm, 'a.lua', a, '13')
    vm:publish('update.lua', snapshot.parse('Dataset.rows[1].value = 14'))
    assert(not vm.sharedFieldValues.Dataset)
    vm:evaluate('b.lua', b)
    assert(not vm.sharedFieldValues.Dataset)
    vm:publish('update.lua', nil)
    expectType(vm, 'b.lua', b, '13')
    vm:publish('data.lua', nil)
    assert(not vm.sharedFieldValues.Dataset)
end

-- 同名普通字段禁止复用求值结果。外部读点仍能复用不含值的写入计划。
do
    local vm = newVM()
    vm:publish('noise.lua', snapshot.parse('local t = {}\nt.Catalog = 0'))
    local _, own = publishCode(vm, 'owner.lua', 'Catalog = {}\nCatalog.id = 1\nreturn Catalog.id')
    local _, a = publishCode(vm, 'a.lua', 'return Catalog.id')
    local _, b = publishCode(vm, 'b.lua', 'return Catalog.id')
    expectType(vm, 'a.lua', a, '1')
    local cached = assert(vm.externalFieldPlans.Catalog)
    assert(not vm.sharedFieldValues.Catalog)
    expectType(vm, 'owner.lua', own, '1')
    expectType(vm, 'b.lua', b, '1')
    assert(vm.externalFieldPlans.Catalog == cached)
    vm:resetValues()
    assert(not vm.externalFieldPlans.Catalog)
    expectType(vm, 'b.lua', b, '1')
    vm:publish('extra.lua', snapshot.parse('Catalog.id = 2'))
    assert(not vm.externalFieldPlans.Catalog)
    local _, complete = vm:evaluate('a.lua', a)
    assert(not complete)
    expectType(vm, 'owner.lua', own, '1')
    vm:publish('extra.lua', nil)
    expectType(vm, 'a.lua', a, '1')
    vm:publish('owner.lua', snapshot.parse('Catalog = {}\nCatalog.id = 3'))
    expectType(vm, 'a.lua', a, '3')
end

local function secondInitializer(vm, uri, ast)
    local statement = ast.next[ast.first[ast.root]]
    local name = ast.first[statement]
    return assert(vm:getBindings(uri)).declaredInitializers[name]
end

-- 不同声明文件为同一全局名补充子表，固定路径的存在性检查不展开兄弟表。
do
    local vm = newVM()
    local uri = 'owner.lua'
    vm:publish('other.lua', snapshot.parse([[
---@meta
Catalog.Tools.Writer = {}
function Catalog.Tools.Writer.save() end
]]))
    local ast, result = publishCode(vm, uri, [[
---@meta
Catalog.Tools.Reader = {}
function Catalog.Tools.Reader.load() end
return Catalog.Tools.Writer.save
]])
    local writes = assert(vm:getGraph(uri)).fieldWrites
    local first = assert(ast.first[writes[1].target])
    local reader = assert(ast.first[writes[2].target])
    local tools = assert(ast.first[reader])
    lt.assertEquals(vm:getFieldStatus(uri, first), 'found')
    lt.assertEquals(vm:getFieldStatus(uri, tools), 'found')
    lt.assertEquals(vm:getFieldStatus(uri, reader), 'found')
    lt.assertEquals(vm:getFieldWriteStatus(uri, writes[1].target, 'Reader'), 'unknown')
    local expected, ready = ls.vm.getFieldExpectedValue(vm, uri, writes[1].target)
    lt.assertEquals(expected, nil)
    lt.assertEquals(ready, true)
    lt.assertEquals(vm.values[uri]?[tools], nil)
    local index = assert(vm.namespaceFields.Catalog)
    vm:resetValues()
    lt.assertEquals(vm.namespaceFields.Catalog, nil)
    lt.assertEquals(vm:getFieldStatus(uri, reader), 'found')
    assert(vm.namespaceFields.Catalog ~= index)
    checkSignature(vm:evaluate(uri, result))
    vm:publish('base.lua', snapshot.parse('---@meta\n---@class Catalog\nCatalog = {}'))
    lt.assertEquals(vm:getFieldStatus(uri, reader), 'found')
    lt.assertEquals(vm.values[uri]?[tools], nil)
    vm:publish('merge.lua', snapshot.parse('---@meta\n---@class Catalog\n---@field Tools integer'))
    lt.assertEquals(vm:getFieldStatus(uri, reader), 'unknown')
    vm:publish('merge.lua', nil)
    lt.assertEquals(vm:getFieldStatus(uri, reader), 'found')
    vm:publish('base.lua', snapshot.parse('---@meta\n---@class Catalog\n---@field Tools integer\nCatalog = {}'))
    lt.assertEquals(vm:getFieldStatus(uri, reader), 'unknown')
    vm:publish('base.lua', nil)
    vm:publish('other.lua', nil)
    lt.assertEquals(vm:getFieldStatus(uri, first), 'unknown')
    lt.assertEquals(vm:getFieldStatus(uri, reader), 'found')
    vm:publish('other.lua', snapshot.parse('---@meta\nCatalog.Other = {}'))
    lt.assertEquals(vm:getFieldStatus(uri, first), 'missing')
    vm:publish('other.lua', snapshot.parse('Catalog = { Tools = { Reader = 42 } }'))
    lt.assertEquals(vm:getFieldStatus(uri, first), 'found')
    local previous = assert(vm:evaluate(uri, first))
    lt.assertEquals(previous.Reader, 42)
end

-- 重新赋值的父表遮蔽此前写入，不能把历史路径继续当成可见成员。
do
    local vm = newVM()
    local uri = 'owner.lua'
    local _, node = publishCode(vm, uri, [[
---@meta
Catalog.Tools.Reader = {}
Catalog.Tools = {}
return Catalog.Tools.Reader
]])
    lt.assertEquals(vm:getFieldStatus(uri, node), 'missing')
    local _, restored = publishCode(vm, uri, [[
---@meta
Catalog.Tools.Reader = {}
return Catalog.Tools.Reader
]])
    lt.assertEquals(vm:getFieldStatus(uri, restored), 'found')
end

-- 两个来源的同名表不能按普通的隐式父路径合并。
do
    local vm = newVM()
    vm:publish('left.lua', snapshot.parse('---@meta\nCatalog.Tools = {}'))
    vm:publish('right.lua', snapshot.parse('---@meta\nCatalog.Tools = {}'))
    local _, node = publishCode(vm, 'read.lua', '---@meta\nreturn Catalog.Tools')
    lt.assertEquals(vm:getFieldStatus('read.lua', node), 'unknown')
    vm:publish('right.lua', nil)
    lt.assertEquals(vm:getFieldStatus('read.lua', node), 'found')
end

-- 数字读取和刚构造的表不必求值无关的具名写入，内层旧表仍在当前读点取值。
for expression, expected in pairs {
    ['list[1]'] = '7',
    ['list[index]'] = '7',
    ['list["1"]'] = '"key"',
    ['{ id = 2 }'] = '{ id: 2 }',
    ['{ child = child }'] = '{ child: { id: 8 } }',
} do
    local vm = newVM()
    local uri = 'keys.lua'
    local ast, read = publishCode(vm, uri, [[
local list = { 7, ["1"] = 'key' }
local rows = { {} }
rows[1].state = true
local child = {}
local alias = child
alias.id = 8
---@type integer
local index
return ]] .. expression)
    local value, complete = vm:evaluate(uri, read)
    if ast.kind[read] == 'table' then
        value, complete = vm:withEvaluation(ls.vm.evaluateTableValue, uri, ast, value, nil, nil, read)
    end
    lt.assertEquals(complete, true, expression)
    lt.assertEquals(ls.vm.viewValue(value), expected, expression)
    if expression ~= '{ child = child }' then
        local target = assert(vm:getGraph(uri)).fieldWrites[1].target
        lt.assertEquals(vm.values[uri]?[ast.first[target]], nil, expression)
    end
end

-- 逆序读取共享长写入列表，固定下标和动态下标按各自的读点合并。
do
    local vm = newVM()
    local uri = 'indexes.lua'
    local ast, read = publishCode(vm, uri, [[
local list = {}
local alias = list
---@type integer
local index
alias[2] = 5
]] .. ('list.tag = true\n'):rep(40) .. [[
local first = list[index]
local second = list[index]
list[index] = 12
local last = list[index]
return last, second, first
]])
    for _, expected in ipairs { 12, 5, 5 } do
        lt.assertEquals(vm:evaluate(uri, read), expected)
        read = ast.next[read]
    end
end

-- 带类型的占位字段和同名导出不需要为每次写入缓存整张全局表。
do
    local vm = newVM()
    local uri = 'keys.lua'
    local ast, node = publishCode(vm, uri, [[
---@meta
Keys = {}
---@type integer
Keys.first = nil
---@type string
Keys.second = nil
Library.Keys = Keys
return Keys.first
]])
    local graph = assert(vm:getGraph(uri))
    local target = graph.globalFieldWrites[2].target
    lt.assertEquals(vm:getFieldWriteStatus(uri, target, 'second'), 'unknown')
    assert(vm.namespaceFields.Keys)
    lt.assertEquals(vm.values[uri]?[ast.first[target]], nil)
    lt.assertEquals(ls.vm.viewValue(vm:evaluate(uri, node)), 'integer')
    local _, replaced = publishCode(vm, uri, [[
Keys = {}
---@type integer
Keys.first = nil
local env = _ENV
env.Keys = { first = 'new' }
return Keys.first
]])
    lt.assertEquals(vm:getFieldStatus(uri, replaced), 'found')
    assert(not vm.namespaceFields.Keys)
    lt.assertEquals(vm:evaluate(uri, replaced), 'new')
end

-- 普通脚本和声明文件共享路径，查询方法声明不需要先构造整张表。
do
    local vm = newVM()
    local uri = 'project.lua'
    vm:publish('entry.lua', snapshot.parse('Catalog = {}'))
    vm:publish('library.lua', snapshot.parse('---@meta\nCatalog.Tools.Writer = {}'))
    local ast, node = publishCode(vm, uri, [[
Catalog.Tools.Reader = {}
function Catalog.Tools.Reader.load() end
return Catalog.Tools.Writer
]])
    local writes = assert(vm:getGraph(uri)).fieldWrites
    local target = writes[2].target
    local reader = assert(ast.first[target])
    lt.assertEquals(vm:getFieldStatus(uri, node), 'found')
    lt.assertEquals(vm:getFieldStatus(uri, reader), 'found')
    lt.assertEquals(vm:getFieldWriteStatus(uri, target, 'load'), 'unknown')
    lt.assertEquals(vm.values[uri]?[reader], nil)
    lt.assertEquals(vm.values[uri]?[ast.first[reader]], nil)
    assert(vm.namespaceFields.Catalog)
    vm:publish('library.lua', nil)
    lt.assertEquals(vm:getFieldStatus(uri, node), 'missing')
    vm:publish('library.lua', snapshot.parse('Catalog.Tools.Writer = {}'))
    lt.assertEquals(vm:getFieldStatus(uri, node), 'found')
end

-- 普通项目的父表重绑、函数子路径和字段类型转换仍以实际求值为准。
do
    local vm = newVM()
    local uri = 'project.lua'
    local _, replaced = publishCode(vm, uri, [[
Catalog.Tools.Reader = {}
Catalog.Tools = {}
return Catalog.Tools.Reader
]])
    lt.assertEquals(vm:getFieldStatus(uri, replaced), 'missing')
    local _, invalid = publishCode(vm, uri, [[
Catalog.Tools.run = function () end
Catalog.Tools.run.extra = {}
return Catalog.Tools.missing
]])
    lt.assertEquals(vm:getFieldStatus(uri, invalid), 'unknown')
    local _, cast = publishCode(vm, uri, [[
Catalog.Tools.Reader = {}
---@cast Catalog.Tools { Writer: integer }
return Catalog.Tools.Writer
]])
    lt.assertEquals(vm:getFieldStatus(uri, cast), 'found')
end

-- 固定键的写入检查只求对应成员，不把该结果当作整表或其他键的值。
do
    local vm = newVM()
    local uri = 'fields.lua'
    local ast, result = publishCode(vm, uri, [[
Catalog = {}
Catalog.id = 42
Catalog.title = 'book'
Catalog['id'] = Catalog.id or 0
return Catalog.title
]])
    local writes = assert(vm:getGraph(uri)).fieldWrites
    local target = writes[#writes].target
    ls.vm.getFieldExpectedValue(vm, uri, target)
    lt.assertEquals(vm:getFieldWriteStatus(uri, target, 'id'), 'unknown')
    local receiver = ast.first[target]
    lt.assertEquals(vm.values[uri]?[receiver], nil)
    expectType(vm, uri, result, '"book"')
    local record = assert(vm:evaluate(uri, receiver))
    assert(vm.values[uri][receiver] == record)
end

-- 不同读点的键集可以缩小或替换，只有顺序能复用。
do
    local vm = newVM()
    local code = { 'Catalog = {}' }
    for i = 1, 70 do
        code[#code+1] = 'Catalog.all.k{} = {}' % { i, i }
        if i > 2 then
            code[#code+1] = 'Catalog.part.k{} = -{}' % { i, i }
        end
        if i > 1 then
            code[#code+1] = 'Catalog.other.k{} = {}' % { i, i }
        end
    end
    code[#code+1] = 'Catalog.other.extra = 99'
    vm:publish('keys.lua', snapshot.parse(table.concat(code, '\n')))
    local ast, all = publishCode(vm, 'use.lua', 'return Catalog.all, Catalog.part, Catalog.other')
    ---@async
    local function fields(node, count)
        local value, ready = vm:evaluate('use.lua', node)
        assert(ready)
        local entries = assert(ls.vm.asType(value)?.fields)
        lt.assertEquals(#entries, count)
        for i = 2, count do
            local prior, current = entries[i-1].name, entries[i].name
            assert(type(prior) == 'string' and type(current) == 'string')
            assert(ls.util.stringLess(prior, current))
        end
        return entries
    end
    lt.assertEquals(fields(all, 70)[1].name, 'k1')
    local order = assert(vm.fieldOrders)
    local slot, keys = next(order)
    local part = ast.next[all]
    lt.assertEquals(fields(part, 68)[1].value, -10)
    assert(order[slot] == keys and not next(order, slot))
    lt.assertEquals(fields(ast.next[part], 70)[1].name, 'extra')
    assert(order[slot] ~= keys)
end

-- 单个别名须保留 nil 和 false，联合仍返回独立的成员列表。
do
    local vm = newVM()
    vm:publish('aliases.lua', snapshot.parse([[
---@alias Off false
---@alias Empty nil
---@alias Answer false | "ok"
]]))
    ---@async
    local function expand(name)
        local alias = assert(ls.vm.evaluateNamedType(vm, 'aliases.lua', name))
        local value, complete = ls.vm.expandAliases(alias)
        assert(complete)
        return value
    end
    lt.assertEquals(expand('Off'), false)
    lt.assertEquals(expand('Empty'), nil)
    local first = assert(ls.vm.asUnion(expand('Answer')))
    first:add(42)
    lt.assertEquals(assert(ls.vm.asUnion(expand('Answer'))).n, 2)
end

-- 交替读取同名全局表时，完整结果归属各自的可见写入计划。
do
    local vm = newVM()
    vm:publish('base.lua', snapshot.parse('Catalog = {}\nfunction Catalog.init() end'))
    local ast, last = publishCode(vm, 'a.lua', 'Catalog.id = 1\nlocal first = Catalog.id\nreturn Catalog.id')
    local _, other = publishCode(vm, 'b.lua', 'Catalog.id = 2\nreturn Catalog.id')
    local first = secondInitializer(vm, 'a.lua', ast)
    expectType(vm, 'a.lua', first, '1')
    local own = assert(vm.sharedFieldValues.Catalog)
    expectType(vm, 'b.lua', other, '2')
    assert(vm.sharedFieldValues.Catalog ~= own)
    expectType(vm, 'a.lua', last, '1')
    assert(vm.sharedFieldValues.Catalog == own)
    assert(vm:releaseValues())
    assert(not vm.recentFieldPlans and not vm.sharedFieldValues.Catalog)
    expectType(vm, 'a.lua', last, '1')
    assert(vm.sharedFieldValues.Catalog ~= own)
end

-- 交替读取多个写入文件，计划按读点复用，值不跨文件共享。
do
    local vm = newVM()
    vm:publish('noise.lua', snapshot.parse('local t = {}\nt.Catalog = 0'))
    vm:publish('base.lua', snapshot.parse('Catalog = {}\nCatalog.title = 5\nfunction Catalog.init() end'))
    local owner, a = publishCode(vm, 'a.lua', 'Catalog.id = 1\nlocal first = Catalog.title\nreturn Catalog.title')
    local _, b = publishCode(vm, 'b.lua', 'Catalog.id = 2\nreturn Catalog.title')
    local _, c = publishCode(vm, 'c.lua', 'Catalog.id = 3\nreturn Catalog.title')
    local first = secondInitializer(vm, 'a.lua', owner)
    expectType(vm, 'a.lua', first, '5')
    local recent = assert(vm.recentFieldPlans)
    local plan = assert(recent[1].plan)
    expectType(vm, 'b.lua', b, '5')
    assert(recent[1].plan ~= plan)
    expectType(vm, 'c.lua', c, '5')
    expectType(vm, 'a.lua', a, '5')
    assert(recent[1].plan == plan)
    assert(not vm.sharedFieldValues.Catalog)
    vm:resetValues()
    assert(not vm.recentFieldPlans)
    expectType(vm, 'a.lua', a, '5')
    vm:publish('b.lua', nil)
    assert(not vm.recentFieldPlans)
    expectType(vm, 'c.lua', c, '5')
end

do
    local vm = newVM()
    vm:publish('base.lua', snapshot.parse('Catalog = {}\nfunction Catalog.init() end'))
    local ast, last = publishCode(vm, 'orders.lua', 'Catalog.id = 1\nlocal first = Catalog.id\nCatalog.id = 2\nreturn Catalog.id')
    local first = secondInitializer(vm, 'orders.lua', ast)
    expectType(vm, 'orders.lua', last, '2')
    expectType(vm, 'orders.lua', first, '1')
    vm:publish('noise.lua', snapshot.parse('local t = {}\nt = _ENV\nt.Catalog = {}'))
    expectType(vm, 'orders.lua', last, '2')
    assert(not vm.sharedFieldValues.Catalog)
    assert(not vm.recentFieldPlans)
end

-- 不同文件写入相同路径时，只影响有冲突的分支。当前文件的同路径写入优先。
do
    local vm = newVM()
    vm:publish('lib.lua', snapshot.parse('Catalog = {}\nfunction Catalog.lookup() return 42 end'))
    vm:publish('a.lua', snapshot.parse('Catalog.sub.id = 1'))
    vm:publish('b.lua', snapshot.parse('Catalog.sub.id = 2'))
    local ast, field = publishCode(vm, 'reader.lua', 'return Catalog.sub.id')
    local _, complete = vm:evaluate('reader.lua', field)
    assert(not complete)
    local _, whole = vm:evaluate('reader.lua', ast.first[ast.first[field]])
    assert(not whole)
    local _, call = publishCode(vm, 'other.lua', 'return Catalog.lookup()')
    expectType(vm, 'other.lua', call, '42')
    vm:publish('sibling.lua', snapshot.parse('function Catalog.sub.fetch() return 7 end'))
    local _, sibling = publishCode(vm, 'sibling-reader.lua', 'return Catalog.sub.fetch()')
    expectType(vm, 'sibling-reader.lua', sibling, '7')
    local _, own = publishCode(vm, 'local.lua', 'Catalog.sub.id = 3\nreturn Catalog.sub.id')
    expectType(vm, 'local.lua', own, '3')
    vm:publish('local.lua', nil)
    vm:publish('b.lua', nil)
    expectType(vm, 'reader.lua', field, '1')
end

do
    local vm = newVM()
    vm:publish('base.lua', snapshot.parse('---@class Catalog\nCatalog = {}'))
    vm:publish('tools.lua', snapshot.parse('---@class Tools\nCatalog.tools = {}'))
    vm:publish('functions.lua', snapshot.parse([[
function Catalog.tools.lookup() return 42 end
function Catalog.tools.wrap() return 1 end
Catalog.tools.slots[1] = 'a'
Catalog.tools.slots[2] = 'b'
]]))
    local uri = 'reader.lua'
    local ast, lookup = publishCode(vm, uri, [[
return Catalog.tools.lookup(), Catalog.tools.wrap, Catalog.tools.slots[1], Catalog.tools.slots[2], Catalog.tools.wrap()
]])
    local wrap = assert(ast.next[lookup])
    local first = assert(ast.next[wrap])
    local second = assert(ast.next[first])
    expectType(vm, uri, lookup, '42')
    local replacement = snapshot.parse([[
local saved = Catalog.tools.wrap
Catalog.tools.wrap = function () return 2 end
Catalog.tools.wrap = saved
Catalog.tools.slots[1] = 'x'
]])
    ---@async
    local function checkRestored()
        local value, known = vm:evaluate(uri, wrap)
        assert(known and ls.vm.isSignature(value) and value.uri == 'functions.lua')
        lt.assertEquals(vm:getFieldStatus(uri, wrap), 'found')
        expectType(vm, uri, ast.next[second], '1')
        expectType(vm, uri, lookup, '42')
        expectType(vm, uri, second, '"b"')
    end
    vm:publish('override.lua', replacement)
    checkRestored()
    local _, complete = vm:evaluate(uri, first)
    assert(not complete)
    lt.assertEquals(vm:getFieldStatus(uri, first), 'found')
    vm:publish('override.lua', nil)
    checkRestored()
    expectType(vm, uri, first, '"a"')
    vm:publish('override.lua', replacement)
    checkRestored()
end

-- 只读取固定键，独立字段的失败不能污染该读点或把部分结果当成整表。
do
    local vm = newVM()
    local uri = 'reader.lua'
    vm:publish('lib.lua', snapshot.parse([[
Catalog = { id = 1, other = missing() }
Catalog.version = 2
Catalog.pending = missing()
]]))
    local ast, field = publishCode(vm, uri, 'return Catalog.id')
    expectType(vm, uri, field, '1')
    local _, complete = vm:evaluate(uri, ast.first[field])
    assert(not complete)
    local _, version = publishCode(vm, uri, "return Catalog['version']")
    expectType(vm, uri, version, '2')
    vm:publish('lib.lua', snapshot.parse('Catalog = { id = 1 }\nCatalog.version = 3\nCatalog.pending = missing()'))
    expectType(vm, uri, version, '3')
    vm:publish('conflict.lua', snapshot.parse('Catalog.version = 4'))
    local _, ambiguous = vm:evaluate(uri, version)
    assert(not ambiguous)
    local _, override = publishCode(vm, uri, 'Catalog.version = 5\nCatalog.version = 6\nreturn Catalog.version')
    expectType(vm, uri, override, '6')
    local _, pending = publishCode(vm, uri, 'return Catalog.pending')
    local _, resolved = vm:evaluate(uri, pending)
    assert(not resolved)
    local _, shadow = publishCode(vm, uri, 'local Catalog = { id = 7 }\nreturn Catalog.id')
    expectType(vm, uri, shadow, '7')
    local _, rebound = publishCode(vm, uri, 'local _ENV = { Catalog = { id = 8 } }\nreturn Catalog.id')
    expectType(vm, uri, rebound, '8')
end

-- 同文件前后两次读取全局表，只有后一次能读到新写入的成员。
do
    local vm = newVM()
    local uri = 'caller.lua'
    vm:publish('lib.lua', snapshot.parse('Library = {}'))
    local ast, last = publishCode(vm, uri, 'local before = Library\nLibrary.extra = true\nreturn Library')
    local first = ast.next[firstLocalName(ast)]
    local before, complete = vm:evaluate(uri, first)
    assert(complete and type(before) == 'table' and not before.extra)
    assert(not ls.vm.getNamedRecordFields(vm, before))
    local after, resolved = vm:evaluate(uri, last)
    assert(resolved)
    local fields = assert(ls.vm.getNamedRecordFields(vm, after))
    assert(#fields == 1 and fields[1].name == 'extra' and fields[1].value == true)
    assert(not assert(vm:getBindings(uri)).flowReady)
    local _, read = publishCode(vm, 'user.lua', 'return Library')
    local definitions = assert(vm:getDefinitions('user.lua', read))
    assert(definitions['lib.lua'])
    assert(not definitions[uri])
    assert(not assert(vm:getBindings(uri)).flowReady)
end

-- 建图后读取共享环境，不能仅为排查 cast 而求值无关的写入接收者。
do
    ---@async
    local function check(code, expected)
        local vm = newVM()
        vm:publish('other.lua', snapshot.parse('Other = {}'))
        local uri = 'caller.lua'
        local _, read = publishCode(vm, uri, 'Shared = 1\n' .. code .. '\nreturn Shared')
        local graph = assert(vm:getGraph(uri))
        assert(graph.fieldReadWrites[read])
        expectType(vm, uri, read, expected)
        assert(not vm.graphs['other.lua'], code)
    end
    check('Other.extra = 2', '1')
    check('---@cast Other.extra boolean', '1')
    check('---@cast Shared string\nOther.extra = 2', 'string')
    check('local env = _ENV\n---@cast env.Shared string\nenv.Shared = 3', '3')
end

do
    local vm = newVM()
    local uri = 'caller.lua'
    vm:publish('host.lua', snapshot.parse('---@type string?\nHostValue = nil'))
    local _, read = publishCode(vm, uri, 'return HostValue')
    expectType(vm, uri, read, 'string | nil')
    assert(not assert(vm:getBindings(uri)).flowReady)
    local body = 'if not HostValue then return end\nprepare()\nreturn HostValue'
    local _, guarded = publishCode(vm, uri, body)
    expectType(vm, uri, guarded, 'string')
    assert(assert(vm:getBindings(uri)).flowReady)
    local _, restored = publishCode(vm, uri, 'return HostValue')
    expectType(vm, uri, restored, 'string | nil')
end

-- 局部表写入无需流分析。改写为共享环境后，必须按读点判断。
do
    local vm = newVM()
    local uri = 'environment.lua'
    vm:publish(uri, snapshot.parse('local t = {}\nt.extra = 1'))
    assert(not vm:hasSharedEnvironmentDeclaration(uri, 'extra'))
    assert(not assert(vm:getBindings(uri)).flowReady)
    vm:publish(uri, snapshot.parse('local t = {}\nt = _ENV\nt.extra = 1'))
    assert(vm:hasSharedEnvironmentDeclaration(uri, 'extra'))
    assert(assert(vm:getBindings(uri)).flowReady)
end

-- 只有绑定能排除全部环境别名时，才跳过重赋值的流分析。
do
    local vm = newVM()
    local uri = 'writes.lua'
    vm:publish(uri, snapshot.parse('local t = {}\nt = make()\nt = {}\nt.extra = 1'))
    assert(not vm:hasSharedEnvironmentDeclaration(uri, 'extra'))
    assert(not assert(vm:getBindings(uri)).flowReady)
    vm:publish(uri, snapshot.parse('local t, other = {}, {}\nt = (other)\nt.extra = 1'))
    assert(not vm:hasSharedEnvironmentDeclaration(uri, 'extra'))
    assert(not assert(vm:getBindings(uri)).flowReady)
    vm:publish(uri, snapshot.parse('local t, other = {}, {}\nother = _ENV\nt = other\nt.extra = 1'))
    assert(vm:hasSharedEnvironmentDeclaration(uri, 'extra'))
    vm:publish(uri, snapshot.parse('local t = {}\nt = (_ENV)\nt.extra = 1'))
    assert(vm:hasSharedEnvironmentDeclaration(uri, 'extra'))
    assert(assert(vm:getBindings(uri)).flowReady)
end

-- 外部全局类的简单读取可直接枚举。强制建图后名称、声明和函数签名仍一致。
do
    local vm = newVM()
    local uri = 'caller.lua'
    vm:publish('lib.lua', snapshot.parse([[
---@class Library
---@field limit integer
Library = {}
function Library.run(x) end
]]))
    local _, read = publishCode(vm, uri, 'return Library')
    assert(vm:getStableCompletionReceiver(uri, 0, 'Library') == read)
    local keys = vm:getNumericFieldCompletionKeys(uri, read)
    local names, records = vm:getFieldCompletionNames(uri, read)
    assert(names.run and names.limit and records.run and records.limit)
    assert(not vm:isFieldCompletionFunction(uri, read, 'limit'))
    local predicate = vm:fieldCompletionPredicate(uri, read)
    assert(not predicate('limit') and not predicate('missing'))
    assert(not assert(vm:getBindings(uri)).flowReady)
    assert(vm:getGraph(uri))
    local fullNames, fullRecords = vm:getFieldCompletionNames(uri, read)
    lt.assertEquals(names, fullNames)
    lt.assertEquals(keys, vm:getNumericFieldCompletionKeys(uri, read))
    lt.assertEquals(records.run[1].sources, fullRecords.run[1].sources)
    lt.assertEquals(records.run[1].value, fullRecords.run[1].value)

    ---@async
    local function fallback(code, requireFlow)
        local _, node = publishCode(vm, uri, code .. '\nreturn Library')
        assert(not vm:getStableCompletionReceiver(uri, #code + 1, 'Library'), code)
        -- 不能复用别处的读点。当前读点的结果仍应与完整流分析一致。
        local fields = vm:getFieldCompletionNames(uri, node)
        if requireFlow then
            assert(assert(vm:getBindings(uri)).flowReady, code)
        end
        local _, fresh = publishCode(vm, uri, code .. '\nreturn Library')
        assert(vm:getGraph(uri))
        local fullFields = vm:getFieldCompletionNames(uri, fresh)
        lt.assertEquals(fields, fullFields, code)
        return fields
    end
    assert(fallback('local Library = { other = true }', true).other)
    assert(fallback('Library.extra = true').extra)
    fallback('Library[key] = true')
    fallback('local _ENV = { Library = {} }', true)
    fallback('_ENV = { Library = {} }', true)
    fallback('---@cast Library table', true)
    vm:publish('other.lua', snapshot.parse('Library = {}'))
    fallback('')
end

-- 局部类的稳定接收者只靠声明和方法签名即可补全。无返回注解时仍需求解函数体。
do
    local vm = newVM()
    local uri = 'api.lua'
    local source = [[
---@class Api
---@field [1] string
local api = {}
---@param n integer
---@return integer
function api.run(n) return n end
]]
    vm:publish(uri, snapshot.parse(source))
    local receiver = assert(vm:getStableCompletionReceiver(uri, #source, 'api'))
    local keys = vm:getNumericFieldCompletionKeys(uri, receiver)
    local names, records = vm:getFieldCompletionNames(uri, receiver)
    assert(keys[1] and names.run)
    lt.assertEquals(ls.vm.viewSignature(checkSignature(records.run[1].value)), 'function api.run(n: integer)\n  -> integer')
    assert(not assert(vm:getBindings(uri)).flowReady)
    local combined = {}
    local all = vm:getFieldCompletionNames(uri, receiver, combined)
    lt.assertEquals(all, names)
    lt.assertEquals(combined, keys)
    assert(not assert(vm:getBindings(uri)).flowReady)

    local untyped = source .. 'function api.count() return 42 end\n'
    vm:publish(uri, snapshot.parse(untyped))
    receiver = assert(vm:getStableCompletionReceiver(uri, #untyped, 'api'))
    local _, updated = vm:getFieldCompletionNames(uri, receiver)
    lt.assertEquals(ls.vm.viewSignature(checkSignature(updated.count[1].value)), 'function api.count()\n  -> 42')
    assert(assert(vm:getBindings(uri)).flowReady)
end

-- 方法节点与同名重载共享绑定索引，更新快照时撤销旧的冒号声明。
do
    local vm = newVM()
    local uri = 'method.lua'
    local ast = snapshot.parse('local api = {}\nfunction api:run() end')
    vm:publish(uri, ast)
    local graph = assert(vm:getBindings(uri))
    local node, name = next(graph.functionNames)
    assert(node and name)
    assert(ls.vm.isMethodSignature(vm, { uri = uri, node = node }))
    assert(ls.vm.isMethodSignature(vm, { uri = uri, node = ast.root, name = name }))
    assert(not graph.flowReady)
    vm:publish(uri, snapshot.parse('local api = {}\nfunction api.run() end'))
    assert(not ls.vm.isMethodSignature(vm, { uri = uri, node = node, name = name }))
end

-- 局部类的写入只查声明文件。替换为全局绑定后另一个文件的写入可见。
do
    local vm = newVM()
    local uri = 'owner.lua'
    ---@param binding string
    ---@return VM.TypeDeclaration
    local function publishClass(binding)
        vm:publish(uri, snapshot.parse('---@class Service\n' .. binding .. ' = {}\napi.localField = 1'))
        local declarations = assert(vm:getClassDeclarations('Service'))
        return { uri = uri, node = declarations[uri][1], filename = uri }
    end
    vm:publish('extension.lua', snapshot.parse('api.extra = 2'))
    local scoped = publishClass('local api')
    assert(vm:getClassFieldWrites(scoped, 'localField'))
    assert(not vm:getClassFieldWrites(scoped, 'extra'))
    assert(not vm.graphs['extension.lua'])
    vm:publish('unrelated.lua', snapshot.parse('other.extra = 3'))
    vm:publish('shadow.lua', snapshot.parse('local api = {}\napi.extra = 4'))
    local shared = publishClass('api')
    local writes = assert(vm:getClassFieldWrites(shared, 'extra'))
    lt.assertEquals(#writes['extension.lua'], 1)
    assert(not writes['shadow.lua'] and not writes['unrelated.lua'])
    assert(not vm.graphs['unrelated.lua'])
    vm:publish('method.lua', snapshot.parse('function api:setup() self.value = 5 end'))
    vm:publish('env.lua', snapshot.parse('local _ENV = {}\napi.invisible = 6'))
    for source in pairs(vm.files) do assert(vm:getBindings(source)) end
    ---@async
    local function compare()
        local all = vm:getClassCompletionWrites(shared, {})
        for _, name in ipairs { 'extra', 'localField', 'value', 'setup', 'invisible', 'other' } do
            lt.assertEquals(all['field-write:' .. name], vm:getClassFieldWrites(shared, name))
        end
        return all
    end
    local all = compare()
    assert(all['field-write:value'] and not all['field-write:invisible'])
    assert(not vm:getClassCompletionWrites(shared, { extra = true })['field-write:extra'])
    vm:publish('extension.lua', snapshot.parse('api.other = 7'))
    assert(compare()['field-write:other'])
    vm:publish('extension.lua', nil)
    assert(not compare()['field-write:other'])
    vm:publish('method.lua', snapshot.parse('local api = {}\nfunction api:setup() self.value = 8 end'))
    assert(not compare()['field-write:value'])
end

-- 同一来源文件的全局写入只在绑定稳定的区间内复用，不能跨过初始化或重赋值。
do
    local vm = newVM()
    vm:publish('api.lua', snapshot.parse [[
function Remote.before() end
---@class API
Remote = {}
function Remote.first() end
function Remote.second() end
]])
    vm:publish('other.lua', snapshot.parse [[
---@class API
local ext = {}
function Remote.external() end
function Remote.another() end
]])
    ---@async
    local function check(reassigned)
        local value = assert(ls.vm.evaluateNamedType(vm, 'api.lua', 'API'))
        local index = vm:indexClassCompletionWrites(value.classes)
        for _, class in ipairs(value.classes) do
            local writes = assert(index[class])
            for _, key in ipairs { 'before', 'first', 'second', 'external', 'another', 'after' } do
                lt.assertEquals(writes['field-write:' .. key], vm:getClassFieldWrites(class, key))
            end
            if class.uri == 'api.lua' then
                assert(writes['field-write:first'] and writes['field-write:second'])
                assert(not writes['field-write:before'] and not writes['field-write:after'])
                if not reassigned then
                    assert(writes['field-write:external'] and writes['field-write:another'])
                end
            end
        end
    end
    check(false)
    vm:publish('api.lua', snapshot.parse [[
---@class API
Remote = {}
function Remote.first() end
function Remote.second() end
Remote = {}
function Remote.after() end
]])
    check(true)
end

-- 合并类只在列表查询时延迟单一函数。普通求值和已声明重载保持完整。
do
    local vm = newVM()
    local uri = 'main.lua'
    local _, receiver = publishCode(vm, uri, 'return Remote')
    vm:publish('api.lua', snapshot.parse [[
---@class RemoteAPI
Remote = {}
---@param id? integer
---@return string
function Remote.lookup(id, ...) end
---@overload fun(key: string): boolean
---@overload fun(id: integer): string
function Remote.read(key) end
---@type fun(label: string): boolean
Remote.typed = function (input) end
function Remote.shared(x) end
function Remote.fromParent(actual) end
]])
    vm:publish('other.lua', snapshot.parse [[
---@class Parent
---@field fromParent fun(code: integer): boolean
local parent = {}
function parent:base() end
function parent:send(old) end
---@class RemoteAPI: Parent
local other = {}
function other:send(value) end
function other.shared(y) end
]])
    vm:publish('extend.lua', snapshot.parse [[
function Remote.extra(text) end
local Remote = {}
function Remote.shadow() end
]])
    ---@async
    local function check()
        local value = assert(ls.vm.evaluateNamedType(vm, uri, 'RemoteAPI'))
        local index = vm:indexClassCompletionWrites(value.classes)
        for _, class in ipairs(value.classes) do
            local writes = assert(index[class])
            for _, key in ipairs { 'lookup', 'read', 'send', 'extra', 'shadow', 'base' } do
                lt.assertEquals(writes['field-write:' .. key], vm:getClassFieldWrites(class, key))
            end
        end
        return vm:getFieldCompletionList(uri, receiver)
    end
    local names, records = check()
    assert(names.lookup and names.send and names.extra and names.base and not names.shadow)
    local filtered, selected = vm:getFieldCompletionList(uri, receiver, nil, nil, 's')
    assert(filtered.send and filtered.shared and not filtered.lookup and not filtered.base)
    lt.assertEquals(selected.shared[1].sources, records.shared[1].sources)
    assert(not selected.lookup and not selected.shadow)
    local all, repeated = vm:getFieldCompletionList(uri, receiver)
    lt.assertEquals(all, names)
    assert(repeated.lookup[1].value == records.lookup[1].value)
    local head = checkSignature(records.lookup[1].value)
    assert(head.completionWrite and head.variadic and head.parameters[1].optional)
    lt.assertEquals(head.parameters[1].name, 'id')
    assert(ls.vm.isOverloadSet(records.read[1].value))
    local _, full = vm:getFieldCompletionNames(uri, receiver)
    for _, key in ipairs { 'lookup', 'base', 'send', 'shared', 'typed', 'extra', 'fromParent' } do
        local listed = records[key][1]
        local resolved = full[key][1]
        lt.assertEquals(listed.sources, resolved.sources)
        local preview = checkSignature(listed.value)
        local parameter = checkSignature(resolved.value).parameters[1]
        lt.assertEquals(preview.parameters[1]?.name, parameter?.name)
    end
    assert(not checkSignature(records.typed[1].value).completionWrite)
    assert(not checkSignature(records.fromParent[1].value).completionWrite)
    lt.assertEquals(checkSignature(records.send[1].value).parameters[1].name, 'value')
    local signature = checkSignature(full.lookup[1].value)
    assert(not signature.completionWrite)
    lt.assertEquals(signature.parameters[1].type, 'integer')
    lt.assertEquals(signature.returns[1].type, 'string')
    vm:publish('extend.lua', snapshot.parse 'function Remote.extra(newName, ...) end')
    local _, updated = check()
    local extra = checkSignature(updated.extra[1].value)
    assert(extra.variadic)
    lt.assertEquals(extra.parameters[1].name, 'newName')
    lt.assertEquals(checkSignature(records.extra[1].value).parameters[1].name, 'text')
    vm:publish('extend.lua', nil)
    assert(not check().extra)
end

-- 合并类的补全记录要与完整字段查询选中相同的声明和写入。
do
    local vm = newVM()
    local classField = require 'vm.class-field'
    vm:publish('a.lua', snapshot.parse [[
---@class Service
local a = {}
function a.open(x) end
]])
    vm:publish('b.lua', snapshot.parse [[
---@class Service
local b = {}
function b.open(y) end
function b.close() end
]])
    ---@async
    local function check(extra)
        local value = assert(ls.vm.evaluateNamedType(vm, 'a.lua', 'Service'))
        local records = {}
        local names = ls.vm.getTypeFieldCompletionNames(vm, value, 'a.lua', records)
        local keys = { 'open', 'close' }
        if extra then
            keys[3], keys[4], keys[5] = 'finish', 'inherited', 'start'
        end
        for _, key in ipairs(keys) do
            local full = assert(classField.record(vm, value.classes, key))
            assert(names[key] and records[key])
            lt.assertEquals(records[key].sources, full.sources)
            lt.assertEquals(ls.vm.viewValue(records[key].value), ls.vm.viewValue(full.value))
        end
    end
    check()
    vm:publish('base.lua', snapshot.parse [[
---@class Base
local base = {}
function base.close() end
function base.inherited(value) end
---@class Service: Base
local extended = {}
function extended.finish() end
function extended.start() end
]])
    check(true)
    vm:publish('b.lua', snapshot.parse [[
---@class Service
local b = {}
function b.close() end
function b.inherited(other) end
]])
    check(true)
    vm:publish('base.lua', snapshot.parse [[
---@class Service
---@field ['open'] integer
]])
    check()
end

-- 重发同一份快照保留缓存。替换文件时保留其他文件的绑定图，清除所有求值。
do
    local vm = newVM()
    local first, firstRead = publishCode(vm, 'a.lua', [[
    local value = 1
    return value
    ]])
    local second, secondRead = publishCode(vm, 'b.lua', [[
    local value = 'second'
    return value
    ]])
    local bindings = assert(vm:getBindings('a.lua'))
    assert(not bindings.flowReady)
    assert(vm:getBindings('a.lua') == bindings)
    local firstValue = expectType(vm, 'a.lua', firstRead, '1')
    assert(bindings.flowReady and vm:getGraph('a.lua') == bindings)
    local secondValue = expectType(vm, 'b.lua', secondRead, ls.vm.viewValue('second'))

    local firstGraph, secondGraph = vm.graphs['a.lua'], vm.graphs['b.lua']
    local firstValues = assert(vm.values['a.lua'])
    local secondValues = assert(vm.values['b.lua'])
    assert(vm:getGraph('a.lua') == firstGraph, 'expected the cached binding graph')
    assert(firstValues[firstRead] == firstValue)
    assert(secondValues[secondRead] == secondValue)

    vm:publish('b.lua', second)
    assert(vm.graphs['b.lua'] == secondGraph, 'publishing the same snapshot replaced the binding graph')
    assert(vm.values['b.lua'] == secondValues, 'publishing the same snapshot replaced the value cache')

    local originalLocations = assert(vm:getDeclarations('value'))
    lt.assertEquals(originalLocations['a.lua'][1], firstLocalName(first))
    lt.assertEquals(originalLocations['b.lua'][1], firstLocalName(second))

    local updated, updatedRead = publishCode(vm, 'b.lua', [[
    local renamed = false
    return renamed
    ]])
    assert(vm.files['a.lua'] == first, 'publishing b.lua replaced the snapshot for a.lua')
    local remainingLocations = assert(vm:getDeclarations('value'))
    lt.assertEquals(remainingLocations['a.lua'][1], firstLocalName(first))
    lt.assertEquals(remainingLocations['b.lua'], nil)
    local renamedLocations = assert(vm:getDeclarations('renamed'))
    lt.assertEquals(renamedLocations['b.lua'][1], firstLocalName(updated))
    assert(vm.graphs['a.lua'] == firstGraph)
    lt.assertEquals(vm.graphs['b.lua'], nil)
    lt.assertEquals(next(vm.values), nil)

    expectType(vm, 'a.lua', firstRead, '1')
    expectType(vm, 'b.lua', updatedRead, 'false')
    assert(vm.graphs['a.lua'] == firstGraph)
    assert(vm.graphs['b.lua'] ~= secondGraph)
    assert(vm.values['a.lua'] ~= firstValues)
    assert(vm.values['b.lua'] ~= secondValues)
end

do
    local vm = newVM()
    local ast, call = publishCode(vm, 'caller.lua', [[
    return annotated(false), annotated
    ]])
    publishCode(vm, 'declaration.lua', [[
    ---@param item boolean
    ---@return integer
    function annotated(item) end
    return annotated
    ]])
    expectType(vm, 'caller.lua', call, 'integer')
    local value, complete = vm:evaluate('caller.lua', assert(ast.next[call]))
    assert(complete)
    local signature = checkSignature(value)
    lt.assertEquals(#signature.parameters, 1)
    lt.assertEquals(signature.parameters[1].name, 'item')
    lt.assertEquals(signature.parameters[1].type, 'boolean')

    publishCode(vm, 'declaration.lua', [[
    ---@return string
    function annotated(item) end
    return annotated
    ]])
    expectType(vm, 'caller.lua', call, 'string')

    vm:publish('declaration.lua', nil)
    local value, found = vm:evaluate('caller.lua', call)
    lt.assertEquals(found, false)
    lt.assertEquals(value, nil)
    lt.assertEquals(vm.values['caller.lua']?[call], nil)
end

-- 嵌套求值复用上下文；异常退出最外层时应用待处理的删除。
do
    local vm = newVM()
    local ast, read = publishCode(vm, 'test.lua', [[
    local value = 3
    return value
    ]])
    local original = expectType(vm, 'test.lua', read, '3')

    local expectedFailure = {}
    local ok, failure = pcall(function () ---@async
        vm:withEvaluation(function (context) ---@async
            vm:publish('test.lua', nil)
            assert(vm.files['test.lua'] == ast, 'deletion must wait for evaluation to end')
            vm:withEvaluation(function (nested) ---@async
                assert(nested == context, 'nested evaluation did not reuse the context')
                local locations = assert(vm:getDeclarations('value'))
                lt.assertEquals(locations['test.lua'][1], firstLocalName(ast))
                assert(vm:evaluate('test.lua', read) == original)
            end)
            error(expectedFailure)
        end)
    end)
    lt.assertEquals(ok, false)
    assert(failure == expectedFailure, tostring(failure))
    lt.assertEquals(vm.files['test.lua'], nil)
    lt.assertEquals(vm:getDeclarations('value'), nil)
    lt.assertEquals(next(vm.graphs), nil)
    lt.assertEquals(next(vm.values), nil)
end

-- 实参因递归暂时不可用时，不能将回退的 any 缓存为调用结果。
do
    local vm = newVM()
    local uri = 'generic.lua'
    local ast, call = publishCode(vm, uri, [[
---@generic T
---@param id T
---@param options table
---@return T
local function first(id, options) return id end
local entry = { id = 1121 }
return first(entry.id, {})
]])
    local argument = assert(ast.next[ast.first[call]])
    vm:withEvaluation(function (context) ---@async
        context.active[uri] = { [argument] = true }
        local _, complete = vm:evaluate(uri, call)
        context.active[uri] = nil
        lt.assertEquals(complete, false)
        expectType(vm, uri, call, '1121')
    end)
end

-- 循环依赖不写入求值缓存，修复依赖后可以重新求值。
do
    local vm = newVM()
    local _, read = publishCode(vm, 'test.lua', [[
    local value = 1
    return value
    ]])
    local graph = assert(vm:getGraph('test.lua'))
    local initializer = graph.initializers[read]
    graph.initializers[read] = read

    local value, complete = vm:evaluate('test.lua', read)
    lt.assertEquals(complete, false)
    lt.assertEquals(value, nil)
    lt.assertEquals(vm.values['test.lua'], nil)

    graph.initializers[read] = initializer
    expectType(vm, 'test.lua', read, '1')
end

do
    local vm = newVM()
    publishCode(vm, 'a.lua', '---@alias Id integer\nreturn nil')
    publishCode(vm, 'b.lua', '---@alias Id string\nreturn nil')
    local _, read = publishCode(vm, 'usage.lua', '---@type Id\nlocal value\nreturn value')

    local value, complete = vm:evaluate('usage.lua', read)
    lt.assertEquals(complete, true)
    assert(type(value) == 'table')
    lt.assertEquals(ls.vm.viewValue(value), 'Id')
    local expanded, expandedComplete = ls.vm.expandAliases(value)
    lt.assertEquals(expandedComplete, true)
    lt.assertEquals(ls.vm.viewValue(expanded), 'integer | string')

    publishCode(vm, 'b.lua', '---@alias Id Id\nreturn nil')
    lt.assertEquals(select(2, ls.vm.expandAliases(value)), false)
    local recursive = expectType(vm, 'usage.lua', read, 'Id')
    local partial, finished = ls.vm.expandAliases(recursive)
    lt.assertEquals(partial, nil)
    lt.assertEquals(finished, false)

    publishCode(vm, 'b.lua', '---@alias Id nil\nreturn nil')
    local updated = expectType(vm, 'usage.lua', read, 'Id')
    local result, resolved = ls.vm.expandAliases(updated)
    lt.assertEquals(resolved, true)
    local union = assert(ls.vm.asUnion(result))
    lt.assertEquals(union.n, 2)
    lt.assertEquals(union[2], nil)
end

do
    local vm = newVM()
    publishCode(vm, 'a.lua', '---@class Record\n---@field id integer\nreturn nil')
    publishCode(vm, 'b.lua', '---@class Record\n---@field id string\nreturn nil')
    local _, read = publishCode(vm, 'usage.lua', '---@type Record\nlocal record\nreturn record.id')
    expectType(vm, 'usage.lua', read, 'integer')

    publishCode(vm, 'a.lua', '---@class Record\n---@field id boolean\nreturn nil')
    expectType(vm, 'usage.lua', read, 'boolean')
    vm:publish('a.lua', nil)
    expectType(vm, 'usage.lua', read, 'string')
end

do
    local vm = newVM()
    publishCode(vm, 'a.lua', '---@alias Id integer\nreturn nil')
    publishCode(vm, 'b.lua', '---@alias Id string\nreturn nil')
    publishCode(vm, 'declaration.lua', [[
    ---@class(local) Record
    ---@field id Id
    ---@param item Record
    ---@return Record, nil, Id
    function exported(item) end
    return exported
    ]])
    local ast, signatureRead = publishCode(vm, 'caller.lua', [[
    ---@alias(local) Record boolean
    ---@alias(local) Id false
    local record, empty, id = exported()
    return exported, record.id, empty, id
    ]])
    local value, complete = vm:evaluate('caller.lua', signatureRead)
    lt.assertEquals(complete, true)
    local signature = checkSignature(value)
    lt.assertEquals(signature.parameters[1].type, 'Record')
    local parameter = assert(ls.vm.asType(signature.parameters[1].value))
    local classes = assert(parameter.classes)
    lt.assertEquals(classes[1].uri, 'declaration.lua')
    local field = assert(ast.next[signatureRead])
    local empty = assert(ast.next[field])
    local id = assert(ast.next[empty])
    expectType(vm, 'caller.lua', field, 'integer | string')
    local nilValue, nilComplete = vm:evaluate('caller.lua', empty)
    lt.assertEquals(nilValue, nil)
    lt.assertEquals(nilComplete, true)
    expectType(vm, 'caller.lua', id, 'integer | string')

    publishCode(vm, 'b.lua', '---@alias Id boolean\nreturn nil')
    expectType(vm, 'caller.lua', field, 'integer | boolean')
    expectType(vm, 'caller.lua', id, 'integer | boolean')
    vm:publish('a.lua', nil)
    vm:publish('b.lua', nil)
    local unresolved = expectType(vm, 'caller.lua', id, 'Id')
    lt.assertEquals(select(2, ls.vm.expandAliases(unresolved)), true)
    expectType(vm, 'caller.lua', field, 'Id')

    publishCode(vm, 'a.lua', '---@alias Id string\nreturn nil')
    expectType(vm, 'caller.lua', id, 'string')
    lt.assertEquals(select(2, ls.vm.expandAliases(unresolved)), true)
end

do
    local vm = newVM()
    publishCode(vm, 'declaration.lua', [[
    ---@alias(local) Result false
    ---@type fun<T>(item: Result, input: T): (T, Result)
    function exported(item) end
    return exported
    ]])
    local ast, signatureRead = publishCode(vm, 'caller.lua', [[
    ---@alias(local) Result string
    local results = { exported(false, 'text') }
    return exported, results[2]
    ]])
    local call = assert(ast.next[signatureRead])
    local value, complete = vm:evaluate('caller.lua', signatureRead)
    assert(complete)
    local signature = checkSignature(value)
    local parameter = signature.parameters[1].value
    lt.assertEquals(ls.vm.viewValue(parameter), 'Result')
    local value, callComplete = vm:evaluate('caller.lua', call)
    lt.assertEquals(callComplete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'Result')
    lt.assertEquals(ls.vm.sameTypeMember(parameter, value), true)
    local expanded, resolved = ls.vm.expandAliases(value)
    lt.assertEquals(resolved, true)
    lt.assertEquals(expanded, false)

    publishCode(vm, 'declaration.lua', [[
    ---@alias(local) Result integer
    ---@type fun<T>(item: Result, input: T): (T, Result)
    function exported(item) end
    return exported
    ]])
    expectType(vm, 'caller.lua', call, 'integer')

    publishCode(vm, 'declaration.lua', [[
    ---@type fun<T>(item: Result, input: T): (T, Result)
    function exported(item) end
    return exported
    ]])
    local unresolved = expectType(vm, 'caller.lua', call, 'Result')
    lt.assertEquals(select(2, ls.vm.expandAliases(unresolved)), true)
end

-- 关闭暂停中的求值协程也会应用待处理的删除。
do
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', [[
    local value = 1
    return value
    ]])

    ---@async
    local evaluation = coroutine.create(function ()
        vm:withEvaluation(coroutine.yield)
    end)
    assert(coroutine.resume(evaluation))

    vm:publish('test.lua', nil)
    local locations = assert(vm:getDeclarations('value'))
    lt.assertEquals(locations['test.lua'][1], firstLocalName(ast))

    assert(coroutine.close(evaluation))
    lt.assertEquals(vm.files['test.lua'], nil)
    lt.assertEquals(vm:getDeclarations('value'), nil)
end

do
    local vm = newVM()
    vm:publish('user', snapshot.parse('---@alias Account Player'))
    vm:publish('consumer', snapshot.parse('---@type Account\nlocal current'))
    vm:publish('types', snapshot.parse('local x = 1'))
    vm:publish('other', snapshot.parse('local y = true'))
    local before = vm:diagnosticRevision('other')
    local old = vm:diagnosticRevision('consumer')
    lt.assertEquals(#vm:getTypeDeclarations('user', 'Player'), 0)
    vm:publish('types', snapshot.parse('---@class Player'))
    assert(vm:diagnosticRevision('consumer') > old)
    lt.assertEquals(vm:diagnosticRevision('other'), before)
    lt.assertEquals(#vm:getTypeDeclarations('user', 'Player'), 1)
    old = vm:diagnosticRevision('consumer')
    vm:publish('types', snapshot.parse('local z = 2'))
    assert(vm:diagnosticRevision('consumer') > old)
    lt.assertEquals(vm:diagnosticRevision('other'), before)
    lt.assertEquals(#vm:getTypeDeclarations('user', 'Player'), 0)
    vm:observeFile('user', 'consumer')
    vm:observeFile('consumer', 'user')
    old = vm:diagnosticRevision('user')
    vm:publish('consumer', snapshot.parse('return false'))
    assert(vm:diagnosticRevision('user') > old)
    lt.assertEquals(vm:diagnosticRevision('other'), before)
end

do
    local vm = newVM()
    local workspace, library = { priority = 0 }, { priority = -1 }
    vm:setTypeRootResolver(function (uri)
        return uri == 'library' and library or workspace
    end)
    vm:publish('library', snapshot.parse('---@alias Selected string'))
    vm:publish('local', snapshot.parse('return 1'))
    local _, read = publishCode(vm, 'caller', '---@type Selected\nlocal selected\nreturn selected')
    ---@async
    local function check(expected, source)
        local decls = vm:getTypeDeclarations('caller', 'Selected')
        lt.assertEquals(#decls, 1)
        lt.assertEquals(decls[1].uri, source)
        expectType(vm, 'caller', read, expected)
        return vm:diagnosticRevision('caller')
    end
    local previous = check('string', 'library')
    vm:publish('local', snapshot.parse('---@alias Selected integer'))
    local current = check('integer', 'local')
    lt.assertEquals(current > previous, true)
    vm:publish('local', snapshot.parse('return 1'))
    lt.assertEquals(check('string', 'library') > current, true)
end

do
    local vm = newVM()
    ---@async
    local function query(value)
        local ast, node = publishCode(vm, 'local.lua', 'local t = { x = ' .. value .. ', other = missing() } return t')
        assert(not vm.partialQuery)
        local first = vm:withEvaluation(ls.vm.partialTable, 'local.lua', ast, node)
        local cached = assert(vm.partialQuery)
        local second = vm:withEvaluation(ls.vm.partialTable, 'local.lua', ast, node)
        assert(rawequal(first, second))
        assert(rawequal(cached, vm.partialQuery))
        lt.assertEquals(assert(second).x, value)
    end
    query(1)
    query(2)
end

-- 静态别名只共享声明体，跨代与泛型实例仍分别求值。
do
    local vm = newVM()
    local uri = 'use.lua'
    vm:publish('types.lua', snapshot.parse([[
---@alias Packet { count: integer, next?: Packet }
---@alias Box<T> { data: T }
]]))
    local ast, read = publishCode(vm, uri, [[
---@type Packet, Packet, Box<integer>, Box<string>
local a, b, c, d
return a, b, c.data, d.data, a.count
]])
    local other = ast.next[read]
    local number = ast.next[other]
    local text = ast.next[number]
    local count = ast.next[text]
    local old = expectType(vm, uri, read, 'Packet')
    local first = ls.vm.expandAliases(old)
    local second = ls.vm.expandAliases(expectType(vm, uri, other, 'Packet'))
    assert(first and rawequal(first, second))
    expectType(vm, uri, number, 'integer')
    expectType(vm, uri, text, 'string')
    expectType(vm, uri, count, 'integer')
    assert(vm:releaseValues())
    assert(not vm.aliasBodies)
    local fresh, complete = ls.vm.expandAliases(old)
    assert(complete and fresh and not rawequal(first, fresh))
    expectType(vm, uri, number, 'integer')
    vm:publish('types.lua', snapshot.parse('---@alias Packet Packet'))
    lt.assertEquals(select(2, ls.vm.expandAliases(old)), false)
    local recursive = expectType(vm, uri, read, 'Packet')
    lt.assertEquals(select(2, ls.vm.expandAliases(recursive)), false)
    vm:publish('types.lua', snapshot.parse('---@alias Packet { count: string }'))
    expectType(vm, uri, count, 'string')
end

do
    local vm = newVM()
    local workspace, library = { priority = 0 }, { priority = -1 }
    vm:setTypeRootResolver(function (uri)
        return uri == 'lib' and library or workspace
    end)
    vm:publish('lib', snapshot.parse('---@class Options'))
    vm:publish('a', snapshot.parse('---@class Options'))
    vm:publish('b', snapshot.parse('return 1'))
    local first = vm:getTypeDeclarations('a', 'Options')
    local second = vm:getTypeDeclarations('b', 'Options')
    lt.assertEquals(#first, 2)
    lt.assertEquals(first[2].viewUri, 'a')
    lt.assertEquals(second[2].viewUri, 'b')
    lt.assertEquals(#vm:getTypeDeclarations('lib', 'Options'), 1)
    vm:publish('a', nil)
    lt.assertEquals(#vm:getTypeDeclarations('b', 'Options'), 1)
    vm:setTypeRootResolver(function () return workspace end)
    lt.assertEquals(vm:getTypeDeclarations('b', 'Options')[1].viewUri, nil)
end

-- 相同字段数不代表键集相同。局部查询的结果不能提升为普通全局表。
do
    local vm = newVM()
    local definitions = { 'Catalog = {}', 'Catalog.a = {}', 'Catalog.b = {}' }
    for i = 1, 18 do
        definitions[#definitions+1] = 'Catalog.a.x{} = {}' % { i, i }
        definitions[#definitions+1] = 'Catalog.b.y{} = {}' % { i, i + 20 }
    end
    vm:publish('catalog.lua', snapshot.parse(table.concat(definitions, '\n')))
    local uri = 'consumer.lua'
    local ast, node = publishCode(vm, uri, [[
local t = { a = Catalog.a.x3, b = Catalog.b.y3, c = Catalog.a.x4, other = missing() }
return t, Catalog.b.y18, Catalog.a.x18
]])
    local partial = vm:withEvaluation(ls.vm.partialTable, uri, ast, node)
    assert(partial)
    lt.assertEquals(partial.a, 3)
    lt.assertEquals(partial.b, 23)
    lt.assertEquals(partial.c, 4)
    assert(vm.partialQuery?.shared?.Catalog)
    assert(not vm.sharedFieldValues.Catalog.fields.a)
    expectType(vm, uri, ast.next[node], '38')
    expectType(vm, uri, ast.next[ast.next[node]], '18')
    assert(vm:releaseValues())
    assert(not vm.partialQuery and not vm.fieldOrders and not vm.visibleClasses)
end
