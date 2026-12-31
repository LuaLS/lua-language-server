local snapshot = require 'parser'
local newVM    = ls.vm.create

local function publishCode(vm, code, options)
    local ast = snapshot.parse(code, options)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('test.lua', ast)
    return ast
end

-- 只有真正的空函数能共用自然落空结果。显式空返回和有返回值的函数仍保留各自的返回点。
do
    local vm = newVM()
    local ast = publishCode(vm, [[
---@meta
function first() end
function second(x) end
function stop() return end
function value() return 1 end
]])
    local graph = assert(vm:getGraph('test.lua'))
    local functions = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'function' then
            functions[#functions+1] = node
        end
    end
    lt.assertEquals(#functions, 4)
    local empty = assert(graph.returnFlows[functions[1]])
    assert(empty == graph.returnFlows[functions[2]])
    lt.assertEquals(#empty.returns, 0)
    for i, node in ipairs(functions) do
        lt.assertEquals(vm:canFallThrough('test.lua', node), i <= 2)
        if i > 2 then
            lt.assertEquals(#graph.returnFlows[node].returns, 1)
        end
    end
end

---@async
local function expectReadViews(code, expected, options)
    local vm = newVM()
    local ast = publishCode(vm, code, options)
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
        if kind == 'read' and ast.data[nodeId] == 'value' and not targets[nodeId] then
            index = index + 1
            local value, complete = vm:evaluate('test.lua', nodeId)
            lt.assertEquals(complete, true, code)
            value, complete = ls.vm.expandAliases(value)
            lt.assertEquals(complete, true, code)
            lt.assertEquals(ls.vm.viewValue(value), expected[index], 'read #{} of {}' % { index, code })
        end
    end
    lt.assertEquals(index, #expected, code)
end

expectReadViews([[
local flag, value
for i = 1, 10 do
    if match(i) then
        flag = i
        value = 1
        break
    end
end
use(value)
if not flag then return end
use(value)
later(function () later(function () use(value) end) end)
]], { 'nil | 1', '1', '1' })

-- 合流时只有来源的非空事实变化，后续复制仍须撤回目标的非空事实。
expectReadViews([[
---@param source integer?
---@param value integer?
local function copy(source, value)
    if not source then return end
    if flag then source = nil end
    use(source)
    value = source
    use(value)
end
]], { 'integer | nil' })

expectReadViews([[
local value = nil
local flag
if ok then value, flag = false, 1 end
if flag ~= nil then use(value) else use(value) end
]], { 'false', 'nil | false' })

expectReadViews([[
---@param input integer?
local function f(input)
    local flag, value
    if ok then
        value = input
        flag = true
    end
    if flag then use(value) end
end
]], { 'integer | nil' })

for _, body in ipairs {
    'if ok then flag = true end if other then value = 1 end',
    'if ok then flag = true if other then value = 1 end end',
    'if ok then flag = true value = 1 end flag = true',
    'if ok then flag = true value = 1 end if bad then value = nil end',
    'if ok then flag = true value = 1 end local function change() flag = true end',
} do
    expectReadViews([[
local flag, value
{}
if flag then use(value) end
]] % { body }, { 'nil | 1' })
end

expectReadViews([[
local flag, value
if ok then flag, value = true, nil end
if flag then use(value) end
]], { 'nil' })

expectReadViews([[
local flag, value
local function early() return value end
if ok then
    flag = true
    local input = 1
    value = input
end
if flag then
    use(value)
end
]], { 'nil | 1', '1' })

expectReadViews([[
local flag
for i = 1, 3 do
    local value
    if ok then flag = true value = 1 end
    if flag then use(value) end
end
]], { 'nil | 1' })

expectReadViews([[
---@param value table?
local function f(value)
    local flag
    if value then flag = fetch(value) end
    if flag then use(value) else use(value) end
    use(value)
end
]], { 'table | nil', 'table', 'table', 'table | nil', 'table | nil' })

expectReadViews([[
---@param value table?
local function f(value)
    local flag = nil
    if value then flag = fetch() end
    if not flag then return end
    use(value)
end
]], { 'table | nil', 'table' })

for _, change in ipairs {
    'flag = other()',
    'value = other()',
    'local function change() value = nil end',
    'local function change() flag = true end',
} do
    expectReadViews([[
---@param value table?
local function f(value)
    local flag
    if value then flag = fetch() end
    {}
    if flag then use(value) end
end
]] % { change }, { 'table | nil', 'table | nil' })
end

expectReadViews([[
local flag
while running do
    ---@type table?
    local value = get()
    if value then flag = fetch() end
    if flag then use(value) end
end
]], { 'table | nil', 'table | nil' })

do
    local vm = newVM()
    local ast = snapshot.parse([[
local value = { x = 1 }
value = { x = 2 }
value:x
]])
    lt.assertEquals(ast.errors[#ast.errors].code, 'unsupported-statement')
    vm:publish('test.lua', ast)
    local declaration = ast.first[ast.root]
    local method = ast.next[ast.next[declaration]]
    lt.assertEquals(ast.kind[method], 'method')
    local receiver = ast.first[method]
    local graph = assert(vm:getGraph('test.lua'))
    lt.assertEquals(graph.definitions[receiver], ast.first[declaration])
    local value, complete = vm:evaluate('test.lua', receiver)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.valueType(value), 'table')
end

do
    ---@type VM.FieldWrite
    local earlier = { finish = 1, target = 1, initializer = false, scope = 1 }
    ---@type VM.FieldWrite
    local later = { finish = 2, target = 2, initializer = false, scope = 1 }
    ---@param events VM.FlowEvent[]
    ---@return VM.FlowPoint
    local function flowPoint(events)
        return { edges = {}, events = events }
    end
    local entry = flowPoint {}
    local first = flowPoint { { kind = 'field-write', write = earlier } }
    local loop  = flowPoint {}
    local exit  = flowPoint { { kind = 'field-write', write = later } }
    local read  = flowPoint { { kind = 'read', node = 1 } }
    local points = { entry, first, loop, exit, read }
    local predecessors = {
        [first] = { entry },
        [loop] = { first, loop },
        [exit] = { loop },
        [read] = { exit },
    }
    local graph = { definitions = {}, fieldReadWrites = {} }
    local build = { ast = { kind = { 'field' }, first = {} }, graph = graph }
    ---@cast build VM.FlowBuild
    ls.vm.readFieldWrites(build, entry, points, predecessors, {})
    local writes = assert(graph.fieldReadWrites[1])
    lt.assertEquals(#writes, 2)
    lt.assertEquals(writes[1].write, earlier)
    lt.assertEquals(writes[1].coveredBy[later], true)
    lt.assertEquals(writes[2].write, later)
    lt.assertEquals(writes[2].coveredBy, nil)

    -- 异名写入不保留覆盖关系。动态键在任意一侧都可能命中，false 也是固定键。
    local function checkCoverage(firstKey, lastKey, expected)
        assert(first.events)[1].key = firstKey
        assert(exit.events)[1].key = lastKey
        ls.vm.readFieldWrites(build, entry, points, predecessors, {})
        local current = assert(graph.fieldReadWrites[1])
        lt.assertEquals(current[1].coveredBy?[later], expected)
    end
    checkCoverage(false, 'x', nil)
    checkCoverage(false, false, true)
    checkCoverage(nil, 'x', true)
    checkCoverage('x', nil, true)
    checkCoverage('x', 'x', true)

    -- 较早的写入只在部分路径出现，但所有到达读点的路径都经过最后一次写入。
    predecessors[exit] = { loop, entry }
    checkCoverage('x', 'x', true)
    lt.assertEquals(graph.fieldReadWrites[1][1].conditional, true)
    predecessors[exit] = { loop }

    predecessors[read] = { exit, first }
    graph.fieldReadWrites = {}
    ls.vm.readFieldWrites(build, entry, points, predecessors, {})
    writes = assert(graph.fieldReadWrites[1])
    lt.assertEquals(#writes, 2)
    lt.assertEquals(writes[1].coveredBy, nil)
    lt.assertEquals(writes[2].conditional, true)
    lt.assertEquals(writes[1].rank, 1)
    lt.assertEquals(writes[2].rank, 1)

    -- 唯一写入经回边到达读点。入口到读点还有一条不经过写入的路径。
    entry.events = { { kind = 'read', node = 2 } }
    build.ast.kind[2] = 'field'
    first.events = {}
    predecessors[loop] = { first, exit }
    predecessors[read] = { loop }
    ls.vm.readFieldWrites(build, entry, { entry, first, read, loop, exit }, predecessors, {})
    lt.assertEquals(#assert(graph.fieldReadWrites[2]), 0)
    local backedge = assert(graph.fieldReadWrites[1])
    lt.assertEquals(#backedge, 1)
    lt.assertEquals(backedge[1].write, later)
    lt.assertEquals(backedge[1].rank, 2)
    lt.assertEquals(backedge[1].conditional, true)

    -- 先遇到尚未收到前驱结果的流点，环路仍须收敛到入口写入。
    entry.events = { { kind = 'field-write', write = earlier } }
    first.events = { { kind = 'read', node = 1 } }
    loop.events = {}
    exit.events = { { kind = 'field-write', write = later } }
    local cycle = { [first] = { entry, loop }, [loop] = { exit }, [exit] = { first } }
    ls.vm.readFieldWrites(build, entry, { entry, first, loop, exit }, cycle, {})
    local reached = assert(graph.fieldReadWrites[1])
    lt.assertEquals(#reached, 2)
    lt.assertEquals(reached[1].write, earlier)
    lt.assertEquals(reached[1].conditional, nil)
    lt.assertEquals(reached[2].conditional, true)
    lt.assertEquals(reached[2].rank, 2)

    -- 前一个读点可以经回边看到后写入的值，当前读点不能读到同一点后方的写入。
    loop.events = { { kind = 'read', node = 2 }, { kind = 'field-write', write = later } }
    local back = { [first] = { entry, loop }, [loop] = { first } }
    ls.vm.readFieldWrites(build, entry, { entry, first, loop }, back, {})
    lt.assertEquals(#assert(graph.fieldReadWrites[1]), 2)
    local current = assert(graph.fieldReadWrites[2])
    lt.assertEquals(#current, 1)
    lt.assertEquals(current[1].write, earlier)
    lt.assertEquals(current[1].rank, 2)
end

-- 调用转移到顶层的固定字段仍然是不同的键，覆盖关系不应取决于遍历顺序。
do
    local vm = newVM()
    local ast = publishCode(vm, [[
local api = {}
function api.init()
    api.x = 1
    api.y = 2
end
api.init()
return api.x, api.y
]])
    local graph = assert(vm:getGraph('test.lua'))
    lt.assertEquals(#assert(graph.rootFieldCallWrites), 2)
    local x = ast.first[graph.returnFlows[ast.root].returns[1]]
    lt.assertEquals(vm:evaluate('test.lua', x), 1)
    lt.assertEquals(vm:evaluate('test.lua', ast.next[x]), 2)
    for _, candidate in ipairs(graph.fieldReadWrites[x]) do
        assert(not candidate.coveredBy)
    end
end

-- 两条调用链共用同一个读取点，仍需分别检查调用发生在初始化之前还是之后。
do
    local prefix = [[
local value
local function init() value = 1 end
local function get() return value end
local function a() return get() end
local function b() return get() end
]]
    expectReadViews(prefix .. 'init() return a(), b()', { '1' })
    expectReadViews(prefix .. 'a() init() return b()', { 'nil | 1' })
end

-- 同一段内只有发生重绑定的接收者需要独立的候选信息。
do
    ---@type VM.FlowPoint
    local point = { edges = {}, events = {
        { kind = 'read', node = 2 },
        { kind = 'field-write', write = { finish = 1, target = 1, initializer = false, scope = 1 }, key = 'x' },
        { kind = 'read', node = 3 },
        { kind = 'write', declaration = 10, source = 20 },
        { kind = 'read', node = 5 },
        { kind = 'read', node = 7 },
    } }
    local graph = {
        definitions = { [2] = 10, [4] = 11, [6] = 10, [8] = 11 },
        valueReads = { [2] = { 10, 20 }, [4] = { 11 }, [6] = { 10, 20 }, [8] = { 11 } },
        capturedWrites = {}, castReads = {}, declaredTypes = {}, fieldReadWrites = {},
    }
    local ast = {
        kind = { 'field', 'read', 'field', 'read', 'field', 'read', 'field', 'read' },
        first = { [1] = 2, [3] = 4, [5] = 6, [7] = 8 },
    }
    local build = { ast = ast, graph = graph }
    ---@cast build VM.FlowBuild
    ls.vm.readFieldWrites(build, point, { point }, {}, {})
    local writes = graph.fieldReadWrites
    assert(writes[3] == writes[7])
    assert(writes[3] ~= writes[5])
    lt.assertEquals(writes[5][1].rebindings, { [20] = true })
    lt.assertEquals(writes[3][1].rebindings, nil)
end

-- 连续方法声明共用写入记录，较早的读点只能看到已执行的部分。
do
    local vm = newVM()
    local code = { 'Api = {}' }
    for i = 1, 128 do
        code[#code+1] = 'function Api.f{}() end' % { i }
    end
    code[#code+1] = 'return Api'
    local ast = publishCode(vm, table.concat(code, '\n'))
    local graph = assert(vm:getGraph('test.lua'))
    local final = ast.first[graph.returnFlows[ast.root].returns[1]]
    local all = assert(graph.fieldReadWrites[final])
    local count = 0
    for index, entry in ipairs(all) do
        local write = entry.write
        if write.methodVisibility then
            count = count + 1
            local receiver = ast.first[write.target]
            local visible = assert(graph.fieldReadWrites[receiver])
            lt.assertEquals(#visible, index - 1)
            lt.assertEquals(visible[index], nil)
            if index > 1 then
                assert(visible[index - 1] == all[index - 1])
            end
        end
    end
    lt.assertEquals(count, 128)
end

-- 后发现的前驱也参与汇合；两条路径各有一次不同的写入时，不能仅按次数判等。
do
    local commonPrefixes = require 'luals.native'.commonPrefixes
    if commonPrefixes then
        local entry, left, right, join, tail = {}, {}, {}, {}, {}
        local reached = { entry, left, join, tail, right }
        local parents = { [left] = { entry }, [right] = { entry }, [join] = { left, right }, [tail] = { join } }
        local writes = { [entry] = { 1 }, [join] = { 2 } }
        lt.assertEquals(commonPrefixes(reached, parents, writes), { 0, 1, 1, 2, 1 })
        writes[left] = { 3 }
        assert(not commonPrefixes(reached, parents, writes)[3])
        writes[right] = { 4 }
        local split = commonPrefixes(reached, parents, writes)
        assert(not split[3] and not split[4] and not split[5])
        parents[join] = { left, right, tail }
        local loop = commonPrefixes(reached, parents, {})
        assert(not loop[3] and not loop[4])
        assert(not commonPrefixes({ entry, entry }, {}, {}))
        assert(not commonPrefixes({ entry, left }, { [left] = { right } }, {}))
    end
end

-- 两个出口共享前 16 条写入。出口所在点之后的写入只在另一条路径出现。
do
    local writes = {}
    ---@type VM.FlowEvent[]
    local events = {}
    ---@type VM.FlowPoint
    local entry = { events = events, edges = {} }
    for i = 1, 16 do
        local write = { target = i, finish = i, initializer = false, scope = 1 }
        events[i] = { kind = 'field-write', write = write }
        writes[write] = true
    end
    ---@type VM.FlowPoint
    local early = { edges = {} }
    ---@type VM.FlowPoint
    local more = { edges = {}, events = {
        { kind = 'field-write', write = { target = 17, finish = 17, initializer = false, scope = 1 } },
    } }
    ---@type VM.FlowPoint
    local last = { edges = {} }
    local parents = { [early] = { entry }, [more] = { entry }, [last] = { more } }
    local build = { ast = { first = {} }, graph = { definitions = {}, fieldReadWrites = {} } }
    ---@cast build VM.FlowBuild
    local common = ls.vm.readFieldWrites(build, entry, { entry, early, more, last }, parents, {}, { last, early })
    lt.assertEquals(common, writes)
end

-- 同名字段按已求出的表身份区分，读点之前的别名写入仍然生效。
do
    local code = { 'local t = {}' }
    for i = 1, 64 do
        code[#code+1] = 't.k' .. i .. ' = {}'
        code[#code+1] = 't.k{}.id = {}' % { i, i }
    end
    code[#code+1] = [[
t.alias = t.k1
local first = t.k1.id
local last = t.k64.id
t.alias.id = 100
local updated = t.k1.id
return first, last, updated
]]
    local vm = newVM()
    local ast = publishCode(vm, table.concat(code, '\n'))
    local expected = { first = 1, last = 64, updated = 100 }
    ---@async
    local function check()
        local index = 0
        for node, kind in ipairs(ast.kind) do
            if kind == 'read' and expected[ast.data[node]] then
                index = index + 1
                local value, complete = vm:evaluate('test.lua', node)
                lt.assertEquals(complete, true)
                lt.assertEquals(value, expected[ast.data[node]])
            end
        end
        lt.assertEquals(index, 3)
    end
    check()
    vm:resetValues()
    check()
end

-- 长写入历史共享前缀时，各读点只看当时可达的同名写入和可能命中的动态写入。
do
    local code = { 'local t = {}', 'local alias = t' }
    for i = 1, 80 do
        code[#code+1] = 't.k{} = {}' % { i, i }
    end
    code[#code+1] = [[
local value = t.k1
use(value)
local value = alias.k80
use(value)
---@type string
local key = ...
alias[key] = 81
local value = t.k1
use(value)
t['k1'] = 82
local value = alias.k1
use(value)
if flag then alias.k1 = 83 end
local value = t.k1
use(value)
]]
    expectReadViews(table.concat(code, '\n'), { '1', '80', '81 | 1', '82', '83 | 82' })
end

-- 固定数字和布尔键按实际键区分，动态写入和别名仍参与覆盖。
do
    local code = { 'local t = {}', 'local alias = t' }
    for i = 1, 80 do
        code[#code+1] = 't[{}] = {}' % { i, i }
    end
    code[#code+1] = [[
t[false] = 81
t["false"] = 82
t[-2] = 83
t[1.5] = 84
local value = alias[1.0]
use(value)
local value = alias[(80)]
use(value)
local value = alias[false]
use(value)
local value = alias["false"]
use(value)
local value = alias[-(2)]
use(value)
local value = alias[1.5]
use(value)
---@type integer
local key = ...
alias[key] = 85
local value = t[1]
use(value)
local value = t[false]
use(value)
t[1.0] = 86
local value = alias[1]
use(value)
t[false] = nil
local value = alias[false]
use(value)
]]
    expectReadViews(table.concat(code, '\n'), {
        '1', '80', '81', '82', '83', '84', '85 | 1', '81', '86', 'nil',
    })
end

-- 已缓存接收者的同一下标按表身份分开，重新求值后仍可逐个读取。
do
    local code = { 'local rows = {}' }
    for i = 1, 48 do
        code[#code+1] = 'rows[{}] = ' % { i } .. '{}'
        code[#code+1] = 'rows[{}][false] = {}' % { i, i }
    end
    code[#code+1] = [[
local alias = rows[35]
---@type boolean
local flag = ...
alias[flag] = 49
local before = rows[35][false]
alias[false] = 50
return rows[1][false], before, rows[35][false], rows[48][false]
]]
    local vm = newVM()
    local ast = publishCode(vm, table.concat(code, '\n'))
    local graph = assert(vm:getGraph('test.lua'))
    local result = ast.first[graph.returnFlows[ast.root].returns[1]]
    local function check() ---@async
        for _, write in ipairs(graph.fieldWrites) do
            local _, ready = vm:evaluate('test.lua', ast.first[write.target])
            assert(ready)
        end
        local node = result
        for _, expected in ipairs { '1', '49 | 35', '50', '48' } do
            local value, complete = vm:evaluate('test.lua', node)
            assert(complete)
            lt.assertEquals(ls.vm.viewValue(value), expected)
            node = ast.next[node]
        end
    end
    check()
    vm:resetValues()
    check()
end

-- 短路不改变已执行的写入。动态键写入后，较早的读点仍保留当时的值。
do
    local code = { 'local t = {}', 'local key = "x"' }
    for i = 1, 20 do
        code[#code+1] = 't.x = {}' % { i }
    end
    code[#code+1] = [[
local first = t.x
local either = ... or first
t[key] = 21
local second = t.x
t.x = 22
local third = t.x
if either then t.x = 23 else t.x = 24 end
return first, second, third, t.x
]]
    local vm = newVM()
    local ast = publishCode(vm, table.concat(code, '\n'))
    local graph = assert(vm:getGraph('test.lua'))
    local result = ast.first[graph.returnFlows[ast.root].returns[1]]
    local first
    for i = 1, 3 do
        lt.assertEquals(vm:evaluate('test.lua', result), 19 + i)
        local source = graph.declaredInitializers[graph.definitions[result]]
        local writes = assert(graph.fieldReadWrites[source])
        lt.assertEquals(#writes, 19 + i)
        lt.assertEquals(writes[20 + i], nil)
        first = first or writes[1]
        if require 'luals.native'.commonPrefixes then
            assert(first == writes[1])
        end
        result = ast.next[result]
    end
    local writes = graph.fieldReadWrites[result]
    assert(writes[#writes].conditional and writes[#writes - 1].conditional)
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('test.lua', result)), '23 | 24')
end

-- 大量确定写入后，只有只读的循环才能共享循环前的写入。
do
    ---@param tail string
    ---@return VM
    ---@return LuaParser.Ast
    ---@return VM.Graph
    ---@return integer
    local function inspect(tail)
        local vm = newVM()
        local code = 'local t = {}\n' .. ('t.x = 1\n'):rep(64)
            .. 'local before = t.x\nt.x = 2\n' .. tail .. '\nreturn t.x'
        local ast = publishCode(vm, code)
        local graph = assert(vm:getGraph('test.lua'))
        local result = ast.first[graph.returnFlows[ast.root].returns[1]]
        return vm, ast, graph, result
    end
    local vm, ast, graph, result = inspect('for k, v in pairs(t) do local inside = t.x end')
    local writes = graph.fieldReadWrites[result]
    lt.assertEquals(#writes, 65)
    lt.assertEquals(vm:evaluate('test.lua', result), 2)
    local reads = 0
    for name, field in pairs(graph.declaredInitializers) do
        if field and (ast.data[name] == 'before' or ast.data[name] == 'inside') then
            reads = reads + 1
            local visible = assert(graph.fieldReadWrites[field])
            lt.assertEquals(vm:evaluate('test.lua', field), ast.data[name] == 'before' and 1 or 2)
            assert(visible[1] == writes[1])
        end
    end
    lt.assertEquals(reads, 2)
    for _, tail in ipairs {
        'if ... then t.x = 3 end',
        'if ... then goto skip end\nt.x = 3\n::skip::',
        'for k, v in pairs(t) do t.x = 3 end',
    } do
        local _, _, graph, result = inspect(tail)
        local conditional
        for _, candidate in ipairs(graph.fieldReadWrites[result]) do
            if candidate.conditional then conditional = true end
        end
        assert(conditional, tail)
    end
end

-- 没有可用的局部来源时使用 false。两次写入之间的读点不可看到第二次写入。
do
    local graph = { definitions = {}, fieldReadWrites = {}, valueReads = { [2] = false } }
    local ast = { kind = { 'field', 'read', 'field', 'field', 'field' }, first = { [1] = 2, [4] = 2 } }
    local build = { ast = ast, graph = graph }
    ---@cast build VM.FlowBuild
    ---@type VM.FlowPoint
    local point = { edges = {}, events = {
        { kind = 'field-write', key = 'x', write = { target = 1, finish = 1, initializer = false, scope = 1 } },
        { kind = 'read', node = 3 },
        { kind = 'field-write', key = 'x', write = { target = 4, finish = 4, initializer = false, scope = 1 } },
        { kind = 'read', node = 5 },
    } }
    ls.vm.readFieldWrites(build, point, { point }, {}, {})
    local earlier = assert(build.graph.fieldReadWrites[3])
    local later = assert(build.graph.fieldReadWrites[5])
    lt.assertEquals(#earlier, 1)
    lt.assertEquals(#later, 2)
    assert(earlier[1] == later[1])
    local count = 0
    for _ in ipairs(earlier) do count = count + 1 end
    lt.assertEquals(count, 1)
end

-- 同一点内可达写入在写入事件处分段。调用和普通读取不产生新的字段写入。
do
    ---@type VM.FlowPoint
    local point = { edges = {}, events = {
        { kind = 'read', node = 1 },
        { kind = 'field-write', write = { finish = 2, target = 2, initializer = false, scope = 1 } },
        { kind = 'read', node = 3 },
        { kind = 'call' },
        { kind = 'read', node = 4 },
        { kind = 'field-write', write = { finish = 5, target = 5, initializer = false, scope = 1 } },
        { kind = 'read', node = 6 },
    } }
    local graph = { definitions = {}, fieldReadWrites = {} }
    local build = { ast = { kind = { 'field', 'field', 'field', 'safe-field', 'field', 'field' }, first = {} }, graph = graph }
    ---@cast build VM.FlowBuild
    ls.vm.readFieldWrites(build, point, { point }, {}, {})
    local writes = graph.fieldReadWrites
    lt.assertEquals(#assert(writes[1]), 0)
    lt.assertEquals(#assert(writes[3]), 1)
    assert(writes[3] == writes[4])
    lt.assertEquals(#assert(writes[6]), 2)
end

expectReadViews([[
local value = 10
value = 5
use(value)
]], { '5' })

expectReadViews([[
local value = 10
use(value)
value = 5
use(value)
]], { '10', '5' })

expectReadViews([[
---@type integer?
local value
if value then
    use(value)
else
    use(value)
end
use(value)
]], { 'integer | nil', 'integer', 'nil', 'integer | nil' })

expectReadViews([[
---@type 1 | 2 | 3 | 4
local value
if value == 1 then
    use(value)
elseif value == 2 then
    use(value)
else
    use(value)
end
use(value)
]], { '1 | 2 | 3 | 4', '1', '2 | 3 | 4', '2', '3 | 4', '1 | 2 | 3 | 4' })

expectReadViews([[
---@type 1 | 2 | 3 | 4
local value
if 1 == value then
    use(value)
end
]], { '1 | 2 | 3 | 4', '1' })

expectReadViews([[
---@type 1 | 2 | 3 | 4
local value
if value ~= 1 then
    use(value)
end
]], { '1 | 2 | 3 | 4', '2 | 3 | 4' })

expectReadViews([[
---@type boolean
local input
local value = input and 3
use(value)
]], { 'false | 3' })

expectReadViews([[
---@type string?
local input
local value = input and input or 1
use(value)
]], { 'string | 1' })

expectReadViews([[
---@type integer[]
local list
---@param index integer
local function probe(index)
    local value = list[index]
    use(value)
end
]], { 'integer' })

-- 动态键写入保留为可能命中的写入，读取另一动态键得到写入值
expectReadViews([[
local tableValue = {}
---@param key integer
---@param other integer
local function probe(key, other)
    tableValue[key] = 1
    local value = tableValue[other]
    use(value)
end
]], { '1' })

expectReadViews([[
---@overload fun(): true
---@overload fun(): false, string
local function probe() end
local value = probe()
if value then
    use(value)
else
    use(value)
end
]], { 'true | false', 'true', 'false' })

expectReadViews([[
local missing
local a, b = missing.field()
if a then
end
if b then
end
]], {})

do
    local code = { 'local t = {}', 't.n = 0', 'if flag then' }
    for i, arm in ipairs { 'left', 'right' } do
        if i == 2 then code[#code+1] = 'else' end
        for n = 1, 32 do
            code[#code+1] = 't.n = {}' % { i * 100 + n }
            if n == 16 or n == 32 then
                code[#code+1] = 'local {}{} = t.n' % { arm, n }
            end
        end
    end
    code[#code+1] = 'end\nreturn t.n'
    local vm = newVM()
    local ast = publishCode(vm, table.concat(code, '\n'))
    local graph = assert(vm:getGraph('test.lua'))
    local expected = { left16 = 116, left32 = 132, right16 = 216, right32 = 232 }
    local first = {}
    for name, field in pairs(graph.declaredInitializers) do
        local label = ast.data[name]
        if field and expected[label] then
            lt.assertEquals(vm:evaluate('test.lua', field), expected[label])
            local writes = assert(graph.fieldReadWrites[field])
            lt.assertEquals(#writes, expected[label] % 100 + 1)
            first[label] = writes[2]
        end
    end
    assert(first.left16 and first.left16 == first.left32)
    assert(first.right16 and first.right16 == first.right32)
    assert(first.left16 ~= first.right16)
    local result = ast.first[graph.returnFlows[ast.root].returns[1]]
    lt.assertEquals(ls.vm.viewValue(vm:evaluate('test.lua', result)), '132 | 232')
end

do
    ---@param n integer
    ---@return VM.FlowPoint
    local function point(n)
        ---@type VM.FieldWrite
        local write = { finish = n, target = n, initializer = false, scope = 1 }
        return { edges = {}, events = { { kind = 'field-write', write = write, key = 'v' } } }
    end
    local entry = point(1)
    local points = { entry }
    local predecessors, exits = {}, {}
    for arm = 1, 2 do
        local previous = entry
        for _ = 1, 8 do
            local nextPoint = point(#points + 1)
            predecessors[nextPoint] = { previous }
            points[#points+1] = nextPoint
            previous = nextPoint
        end
        ---@type VM.FlowPoint
        local exit = { edges = {} }
        predecessors[exit] = { previous }
        exits[arm] = exit
        points[#points+1] = exit
    end
    local build = { ast = { kind = {}, first = {} }, graph = { definitions = {}, fieldReadWrites = {} } }
    ---@cast build VM.FlowBuild
    local common = assert(ls.vm.readFieldWrites(build, entry, points, predecessors, {}, exits))
    lt.assertEquals(common, { [assert(entry.events)[1].write] = true })
end

-- 较早的普通比较也要为后面相同的短路条件提供可达性证据。
expectReadViews([[
---@param kind 'a' | 'b' | 'c'
local function read(kind)
    if kind == 'a' then
        local value = 0
        if kind ~= 'a' and other then value = 1 end
        use(value)
    elseif kind == 'b' then
        local value = kind
        use(value)
    else
        local value = kind
        use(value)
    end
end
]], { '0', '"b"', '"c"' })

-- 两个局部表上的动态写入只在可能影响别名时撤回收窄。
expectReadViews([[
---@param key string
local function read(key)
    local source, other = {}, {}
    ---@type { id?: integer }
    local alias = source
    if alias.id then
        other[key] = nil
        local value = alias.id
        use(value)
        source[key] = nil
        local value = alias.id
        use(value)
    end
end
]], { 'integer', 'integer | nil' })

-- 写入经循环回边到达更早的读点，重新绑定不会带走上一个表的元素。
expectReadViews([[
local items = {}
while more do
    local value = items[1]
    use(value)
    items[#items+1] = 1
end
local value = items[1]
use(value)
items = {}
items[#items+1] = 'x'
local value = items[1]
use(value)
]], { 'integer', 'integer', 'string' })
