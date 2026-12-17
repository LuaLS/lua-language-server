local snapshot = require 'parser'
local newVM    = ls.vm.create

local function publishCode(vm, code, options)
    local ast = snapshot.parse(code, options)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('test.lua', ast)
    return ast
end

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
    local points = { {}, {}, {}, {}, {} }
    for _, point in ipairs(points) do
        point.events = {}
    end
    local entry, first, loop, exit, read = table.unpack(points)
    local earlier = { finish = 1 }
    local later = { finish = 2 }
    first.events = { { kind = 'field-write', write = earlier } }
    exit.events = { { kind = 'field-write', write = later } }
    read.events = { { kind = 'read', node = 1 } }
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
        first.events[1].key = firstKey
        exit.events[1].key = lastKey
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
    local point = { events = {
        { kind = 'read', node = 2 },
        { kind = 'field-write', write = { finish = 1, target = 1 }, key = 'x' },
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

-- 同一点内可达写入在写入事件处分段。调用和普通读取不产生新的字段写入。
do
    local point = { events = {
        { kind = 'read', node = 1 },
        { kind = 'field-write', write = { finish = 2 } },
        { kind = 'read', node = 3 },
        { kind = 'call' },
        { kind = 'read', node = 4 },
        { kind = 'field-write', write = { finish = 5 } },
        { kind = 'read', node = 6 },
    } }
    local graph = { definitions = {}, fieldReadWrites = {} }
    local build = { ast = { kind = { 'field', 'field', 'field', 'safe-field', 'field', 'field' }, first = {} }, graph = graph }
    ---@cast build VM.FlowBuild
    ls.vm.readFieldWrites(build, point, { point }, {}, {})
    local writes = graph.fieldReadWrites
    lt.assertEquals(#writes[1], 0)
    lt.assertEquals(#writes[3], 1)
    assert(writes[3] == writes[4])
    lt.assertEquals(#writes[6], 2)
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
