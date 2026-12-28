local parser = require 'parser'
local returnRead = require 'test.vm.return-read'
local packColumn = require 'luals.native'.packGraphColumn

if packColumn then
    local write = { target = 3 }
    local opaque = setmetatable({}, {})
    local entry = { write = write, [write] = true, opaque = opaque }
    local source = { entry, entry, min = math.mininteger, max = math.maxinteger, float = 0.5, flag = false }
    source.self = source
    for i = 1, 200 do source[i * 5] = i end
    local open = assert(packColumn(source))
    local result = assert(open())
    assert(result ~= source and result.self == result)
    assert(result[1] == result[2] and result[1].write == write and result[1][write])
    assert(result[1].opaque == opaque and result.flag == false)
    assert(result.min == math.mininteger and result.max == math.maxinteger and result.float == 0.5)
    for i = 1, 200 do assert(result[i * 5] == i) end
    assert(not packColumn({ 1 }))
    assert(not packColumn(setmetatable(source, {})))
    setmetatable(source, nil)
    source.callback = print
    assert(not packColumn(source))
    source.callback = nil
    local nested = {}
    for _ = 1, 80 do nested = { nested } end
    source.nested = nested
    assert(not packColumn(source))
end

do
    local vm = ls.vm.create()
    local ast = parser.parse('return { id = 1 }')
    vm:publish('module', ast)
    local node = returnRead(ast)
    local value = assert(vm:evaluate('module', node))
    local source = assert(vm.tableSources[value])
    vm:getModuleReturn('module')
    local observed = assert(vm.observedModules.module)
    local old = vm.values
    local generation = vm.valueGeneration
    local version = vm:diagnosticRevision('module')
    vm:withEvaluation(function ()
        assert(not vm:releaseValues())
        vm:compactIdle()
        assert(vm.values == old)
    end)
    assert(vm:releaseValues())
    assert(not next(vm.values) and vm.tableSources[value] == source)
    assert(vm.observedModules.module == observed)
    assert(vm.valueGeneration == generation and vm:diagnosticRevision('module') == version)
    local restored, ready = vm:evaluate('module', node)
    assert(ready and type(restored) == 'table')
    lt.assertEquals(restored.id, 1)
end

do
    local code = { 'local t = {}', 'if flag then t.id = 0 end' }
    for i = 1, 130 do code[#code+1] = 't.id = {}' % { i } end
    code[#code+1] = 'return t.id'
    local vm = ls.vm.create()
    local ast = parser.parse(table.concat(code, '\n'))
    vm:publish('file', ast)
    local graph = assert(vm:getBindings('file'))
    vm:compactGraph('file')
    assert(not graph.packedColumns)
    assert(vm:getGraph('file') == graph)
    local node = returnRead(ast)
    lt.assertEquals(vm:evaluate('file', node), 130)
    local definitions = graph.definitions
    local owners = graph.readOwners
    local candidates = graph.fieldReadWrites[node]
    vm:withEvaluation(function ()
        vm:compactGraph('file')
        assert(not graph.packedColumns)
    end)
    vm:compactIdle()
    if packColumn then
        assert(not rawget(graph, 'definitions') and not rawget(graph, 'readOwners'))
        assert(not rawget(graph, 'fieldReadScopes') and not rawget(graph, 'fieldReadWrites'))
        vm:compactGraph('file')
        assert(next(graph.definitions))
        lt.assertEquals(graph.definitions, definitions)
        assert(not rawget(graph, 'fieldReadWrites'))
        lt.assertEquals(graph.readOwners, owners)
        assert(graph.fieldReadScopes == graph.readOwners)
        local restored = assert(graph.fieldReadWrites[node])
        assert(#restored == #candidates and restored ~= candidates)
        for i, entry in ipairs(restored) do
            assert(entry.write == candidates[i].write)
            for write in pairs(entry.coveredBy or {}) do
                assert(write == graph.fieldWritesByNode[write.target])
            end
        end
    end
    vm:compactIdle()
    lt.assertEquals(vm:evaluate('file', node), 130)
    vm:publish('file', parser.parse('return 2'))
    assert(vm:getGraph('file') ~= graph)
end
