require 'test.lsp.harness'
local parser = require 'parser'
local scope <close> = ls.scope.create('incremental', test.rootUri / 'incremental')
local uri = scope.uri / 'main.lua'
local file <close> = ls.file.setServerText(uri, '')
local vm = scope.vm
local version = 0

---@async
local function loadSource(source)
    version = version + 1
    file:setClientText(source, version)
    local ast = assert(scope:awaitSnapshot(uri))
    lt.assertEquals(#ast.errors, 0, source)
    return assert(vm:getGraph(uri))
end

local function edit(line, first, last, text)
    version = version + 1
    file:applyClientChanges({ {
        range = { start = { line = line, character = first }, ['end'] = { line = line, character = last } },
        text = text,
    } }, version, 'utf-16')
end

---@async
local function compare()
    local ast = assert(scope:awaitSnapshot(uri))
    local graph = assert(vm:getGraph(uri))
    assert(not vm.previousFlows[uri])
    local fresh = ls.vm.create()
    fresh:publish(uri, parser.parse(file:getText()))
    local expected = assert(fresh:getGraph(uri))
    lt.assertEquals(graph.definitions, expected.definitions)
    lt.assertEquals(graph.returnFlows, expected.returnFlows)
    lt.assertEquals(graph.typeReads, expected.typeReads)
    lt.assertEquals(graph.castReads, expected.castReads)
    lt.assertEquals(graph.flowReads, expected.flowReads)
    lt.assertEquals(graph.valueReads, expected.valueReads)
    lt.assertEquals(graph.implicitEnvironmentReads, expected.implicitEnvironmentReads)
    lt.assertEquals(graph.bindingDiagnostics, expected.bindingDiagnostics)
    for node, kind in ipairs(ast.kind) do
        if kind == 'read' or kind == 'field' then
            local actual, reference = graph.fieldReadWrites[node], expected.fieldReadWrites[node]
            lt.assertEquals(#(actual or {}), #(reference or {}))
            for index, entry in ipairs(actual or {}) do
                local other = reference[index]
                lt.assertEquals(entry.write.target, other.write.target)
                lt.assertEquals(entry.conditional, other.conditional)
                lt.assertEquals(entry.rank, other.rank)
                assert(graph.fieldWritesByNode[entry.write.target] == entry.write)
                for write in pairs(entry.coveredBy or {}) do
                    assert(graph.fieldWritesByNode[write.target] == write)
                    assert(other.coveredBy[expected.fieldWritesByNode[write.target]])
                end
            end
        end
    end
    return graph
end

local function functions()
    local owners = {}
    for id, kind in ipairs(vm.files[uri].kind) do
        if kind == 'function' then
            owners[#owners+1] = id
        end
    end
    return table.unpack(owners)
end

-- 在中间函数增加读点。只有前一个函数的节点号可以沿用。
local before = loadSource([[
local function first(x)
    local t = {}
    t.x = 1
    if x then t.x = 2 end
    return t.x
end
local function second(y)
    return y
end
local function third(z) return z end
]])
local a, b, c = functions()
local generation = vm.generation
edit(7, 4, 4, 'local n = y.x; ')
local after = compare()
assert(vm.generation == generation + 1)
assert(after.returnFlows[a] == before.returnFlows[a])
assert(after.returnFlows[b] ~= before.returnFlows[b])
local third = select(3, functions())
assert(after.returnFlows[third] ~= before.returnFlows[c])

-- 同一补全会话收到多个编辑，解析按最早修改处截断，不能越过被修改的函数。
before = after
edit(7, 14, 15, 'v')
edit(7, 15, 15, 'al')
after = compare()
assert(after.returnFlows[a] == before.returnFlows[a])
assert(after.returnFlows[b] ~= before.returnFlows[b])

-- 新写入和撤销写入均打破跨函数读取的旧证明；无关函数仍可复用。
before = loadSource([[
local x = 1
local function outer() return x end
local function untouched(t) if t then return t end end
]])
a, b = functions()
edit(3, 0, 0, 'x = 2')
after = compare()
assert(after.returnFlows[a] ~= before.returnFlows[a])
assert(after.returnFlows[b] == before.returnFlows[b])
edit(3, 0, 5, '')
before = compare()
assert(before.returnFlows[a] ~= after.returnFlows[a])
assert(before.returnFlows[b] == after.returnFlows[b])

-- 跨作用域写入证明仍要检查调用位置。
before = loadSource([[
local x
local function init() x = 1 end
local function use() init() return x end
local function observe() return use() end
local function independent(t) return t.x end
]])
local init, use, observe, independent = functions()
edit(5, 0, 0, 'local n = observe()')
after = compare()
assert(before.returnFlows[init] ~= after.returnFlows[init])
assert(before.returnFlows[use] ~= after.returnFlows[use])
assert(before.returnFlows[observe] == after.returnFlows[observe])
assert(before.returnFlows[independent] == after.returnFlows[independent])

before = loadSource('local function f() return answer end\n')
a = functions()
edit(1, 0, 0, '_ENV = {}')
after = compare()
assert(before.returnFlows[a] ~= after.returnFlows[a])

-- 整文替换和批量编辑不提供可靠前缀。
before = loadSource('local function f() return 1 end\n')
a = functions()
after = loadSource('local function f() return 1 end\nlocal v = 1')
assert(before.returnFlows[a] ~= after.returnFlows[a])
local pos = { line = 1, character = 11 }
version = version + 1
file:applyClientChanges({
    { range = { start = pos, ['end'] = pos }, text = '0' },
    { range = { start = pos, ['end'] = pos }, text = '1' },
}, version, 'utf-16')
before = compare()
assert(before.returnFlows[a] ~= after.returnFlows[a])

-- 声明点继承的事实不能叠加到新版本，即使更深层闭包自身没有条件。
before = loadSource([[
local v = input
if v then
    local function outer()
        local function inner() return v end
        return inner
    end
end
local marker = 1
]])
a, b = functions()
assert(before.inheritedFlows and before.inheritedFlows[b])
edit(8, 0, 0, 'local n = marker')
after = compare()
assert(after.returnFlows[a] ~= before.returnFlows[a])
assert(after.returnFlows[b] ~= before.returnFlows[b])

-- 在同一版本等待窗口内先改早期函数，再修改文件结尾。取最短前缀。
before = loadSource('local function f(x) return x end\nlocal tail = 1\n')
a = functions()
edit(0, 27, 28, 'nil')
edit(2, 0, 0, 'local n = tail')
after = compare()
assert(after.returnFlows[a] ~= before.returnFlows[a])

-- 共享环境字段在流图中有独立的写入副本，不得以普通字段写入替代。
before = loadSource('local function f(v) _ENV.item = v return _ENV.item end\n')
a = functions()
edit(1, 0, 0, 'local n = f')
assert(scope:awaitSnapshot(uri))
after = assert(vm:getGraph(uri))
assert(after.returnFlows[a] ~= before.returnFlows[a])

-- 同文本关闭重开时没有文件变更通知，下一次编辑仍必须核对客户端会话。
local reopened = 'local function f() return 1 end\n'
before = loadSource(reopened)
a = functions()
file:setServerText(reopened)
file:removeByClient()
version = version + 1
file:setClientText(reopened, version)
edit(1, 0, 0, 'local n = f')
after = compare()
assert(after.returnFlows[a] ~= before.returnFlows[a])

-- 多个字段读点共用写入列表。复用函数时只重建一次，写入对象归新图所有。
before = loadSource([[
local function pair()
    local t = {}
    t.a = 1
    return t.x, t.y
end
]])
a = functions()
local function pairWrites(graph)
    local ast = vm.files[uri]
    local x = ast.first[graph.returnFlows[a].returns[1]]
    local y = ast.next[x]
    local writes = assert(graph.fieldReadWrites[x])
    assert(#writes == 1 and graph.fieldReadWrites[y] == writes)
    return writes[1].write
end
local previousWrite = pairWrites(before)
edit(5, 0, 0, 'local n = 1')
after = compare()
assert(before.returnFlows[a] == after.returnFlows[a])
assert(pairWrites(after) ~= previousWrite)

-- 顶层调用的确定写入依赖方法退出路径，此时所有函数均须完整分析。
before = loadSource([[
local M = {}
function M.init()
    M.ready = true
end
M.init()
local function get() return M.ready end
]])
a, b = functions()
assert(before.rootFieldCallWrites and #before.rootFieldCallWrites > 0)
edit(6, 0, 0, 'local result = get()')
after = compare()
assert(after.returnFlows[a] ~= before.returnFlows[a])
assert(after.returnFlows[b] ~= before.returnFlows[b])
lt.assertEquals(after.rootFieldCallWrites, before.rootFieldCallWrites)
