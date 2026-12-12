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

    predecessors[read] = { exit, first }
    graph.fieldReadWrites = {}
    ls.vm.readFieldWrites(build, entry, points, predecessors, {})
    writes = assert(graph.fieldReadWrites[1])
    lt.assertEquals(#writes, 2)
    lt.assertEquals(writes[1].coveredBy, nil)
    lt.assertEquals(writes[2].conditional, true)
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
