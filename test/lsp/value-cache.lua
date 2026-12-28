require 'test.lsp.harness'
local scope <close> = ls.scope.create('value-cache', test.rootUri / 'value-cache')
local uri = scope.uri / 'edit.lua'
local file <close> = ls.file.setServerText(uri, '')
local other <close> = ls.file.setServerText(scope.uri / 'read.lua', '---@alias Count integer\nreturn exported')
local vm = scope.vm
local version = 0

---@async
local function loadSource(source)
    version = version + 1
    file:setClientText(source, version)
    return assert(scope:awaitSnapshot(uri))
end

---@async
local function edit(line, first, last, text)
    local generation = vm.generation
    version = version + 1
    file:applyClientChanges({ {
        range = { start = { line = line, character = first }, ['end'] = { line = line, character = last } },
        text = text,
    } }, version, 'utf-16')
    local ast = assert(scope:awaitSnapshot(uri))
    lt.assertEquals(vm.generation, generation + 1)
    return ast
end

-- 同一位置连续输入再退格。尾部节点号即使相同，也要重新求值。
assert(scope:awaitSnapshot(other.uri))
loadSource('exported = { x = 1, y = 2 }\nlocal stable = 1\n')
---@async
local function exportedTable()
    local value, complete = vm:getMainReturn(other.uri)
    assert(complete and type(value) == 'table')
    return value
end
local original = exportedTable()
local source = assert(vm.tableSources[original])
local cached = assert(vm.values[other.uri])
local alias = assert(ls.vm.evaluateNamedType(vm, other.uri, 'Count'))
local epoch = vm.valueGeneration
local line = ''
---@async
local function tail(first, text)
    local ast = edit(2, first, #line, text)
    line = line:sub(1, first) .. text
    assert(vm.valueGeneration == epoch)
    assert(vm.values[other.uri] == cached)
    assert(vm:getMainReturn(other.uri) == original)
    assert(vm.tableSources[original] == source)
    assert(vm.values[uri][source.node] == original)
    lt.assertEquals(ls.vm.viewValue((ls.vm.expandAliases(alias))), 'integer')
    return ast.next[ast.first[#ast.kind]]
end
local function uses()
    return #(vm:getDeclarations('name-use:exported')?[uri] or {})
end
local initial = uses()
tail(0, 'local probe = ')
tail(#line, 'exported')
lt.assertEquals(uses(), initial + 1)
tail(#line, '.')
local field = tail(#line, 'x')
lt.assertEquals(ls.vm.viewValue((vm:evaluate(uri, field))), '1')
lt.assertEquals(tail(#line - 1, 'y'), field)
lt.assertEquals(ls.vm.viewValue((vm:evaluate(uri, field))), '2')
tail(0, '')
lt.assertEquals(uses(), initial)
assert(not vm.values[uri][field])

-- 改动实际导出值后，跨文件缓存、表来源和旧别名一起失效。
edit(0, 17, 18, '3')
assert(vm.valueGeneration == vm.generation and vm.values[other.uri] ~= cached)
assert(not vm.tableSources[original])
assert(not select(2, ls.vm.expandAliases(alias)))
lt.assertEquals(exportedTable().x, 3)

-- 独立文件只丢弃自己的缓存。访问过模块返回值后则必须同时更新调用方。
loadSource('local t = { x = 1 }\nreturn t')
local t = assert(vm:getMainReturn(uri))
assert(vm.tableSources[t])
local values = vm.values
edit(0, 16, 17, '2')
assert(vm.values == values and not vm.tableSources[t])
assert(vm:getMainReturn(uri) ~= t)
assert(vm:getModuleReturn(uri))
edit(0, 16, 17, '3')
assert(vm.values ~= values)

-- 模块暂时没有返回值时调用方仍可能缓存回退结果。
scope:buildRoots({})
local root, meta = scope.roots[1], scope.roots[2]
local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
local packageUri = meta.uri / 'package.lua'
local library <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
assert(scope:awaitSnapshot(packageUri))
root.uriSet[uri] = true
root.uriSet[other.uri] = true
other:setServerText("local result = require 'edit'\nreturn result")
assert(scope:awaitSnapshot(other.uri))
loadSource('local v = 1\n')
---@async
local function imported()
    local value, complete = vm:getMainReturn(other.uri)
    assert(complete)
    return ls.vm.expandAliases(value)
end
assert(not select(2, imported()))
assert(vm.observedModules[uri] and vm.values[other.uri])
values = vm.values
edit(1, 0, 0, 'return v')
assert(vm.values ~= values)
lt.assertEquals(imported(), 1)
edit(0, 10, 11, '2')
lt.assertEquals(imported(), 2)

-- 成功构造的导出类可跨查询复用。下一版本尚未发布时不允许从缓存返回旧类。
loadSource('---@class Example\nlocal api = { count = 1 }\nreturn api')
local exported = assert(vm:getModuleReturn(uri))
assert(vm:getModuleReturn(uri) == exported)
version = version + 1
file:setClientText('---@class Example\nlocal api = { count = 2 }\nreturn api', version)
assert(not select(2, vm:getModuleReturn(uri)))
assert(scope:awaitSnapshot(uri))
local updated = assert(vm:getModuleReturn(uri))
assert(updated ~= exported)
lt.assertEquals(updated.exportRecord.fields[1].value, 2)

-- 新会话已确认同内容快照后，首个增量编辑无需丢弃工作区求值结果。
local saved = 'exported = { x = 1 }\n'
file:setServerText(saved)
local snapshot = loadSource(saved)
other:setServerText('return exported')
assert(scope:awaitSnapshot(other.uri))
local savedValue = assert(vm:getMainReturn(other.uri))
file:removeByClient()
assert(loadSource(saved) == snapshot)
edit(1, 0, 0, 'local probe = exported.')
assert(vm:getMainReturn(other.uri) == savedValue)

-- 关闭时丢弃未保存的外部写入，调用方必须重新读到磁盘版本。
edit(0, 17, 18, '2')
lt.assertEquals(exportedTable().x, 2)
file:removeByClient()
assert(scope:awaitSnapshot(uri))
lt.assertEquals(exportedTable().x, 1)

-- 新增、移除外部定义和可能改变逃逸分析的读取都要保守失效。
for _, pair in ipairs {
    { 'local v = 1', 'exported = v' },
    { 'local v = 1', '---@class Added' },
    { 'local v = 1', '---@alias Added integer' },
    { 'local t = {}\nexported = t', 'local probe = t' },
    { 'local function f() end\nexported = f', 'local probe = f' },
    { 'exported = 1\nlocal _ENV = {}', 'local probe = x' },
    { 'exported = 1', 'local probe = f()' },
} do
    loadSource(pair[1] .. '\n')
    local row = select(2, pair[1]:gsub('\n', ''))
    values = vm.values
    edit(row + 1, 0, 0, pair[2])
    assert(vm.values ~= values, pair[2])
    values = vm.values
    edit(row + 1, 0, #pair[2], '')
    assert(vm.values ~= values, pair[2])
end
