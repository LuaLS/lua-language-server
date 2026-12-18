local native = require 'luals.native'
if not native.beginGraphTransfer then return end

local transfer = require 'vm.graph-transfer'
local parser = require 'parser'
local createCoverIndex = require 'vm.flow-cover'
local prefix = require 'vm.flow-write-prefix'

if native.packSnapshotColumn then
    local values = { [1] = false, [3] = true, [4] = 1.0, [5] = 1, [6] = 'x', [7] = 'x' }
    for i = 8, 300 do values[i] = i end
    local pool, data = native.packSnapshotColumn(values, 300)
    local view = assert(native.openSnapshotColumn(data, 300, pool))
    assert(view[1] == false and view[2] == nil and view[3] == true)
    assert(math.type(view[4]) == 'float' and math.type(view[5]) == 'integer')
    assert(not view[0] and not view[301] and not view[-1] and not view[1.2])
    local copy = {}
    for i, value in pairs(view) do copy[i] = value end
    lt.assertEquals(copy, values)
    assert(not native.openSnapshotColumn(data, 0, pool))
    assert(not native.packSnapshotColumn({}, 2, true))
    for _, stop in ipairs { 65535, 65536, 1234567 } do
        local positions = { 0, ((stop - 1) << 32) | stop }
        local _, bytes = native.packSnapshotColumn(positions, 2, true)
        local ranges = assert(native.openSnapshotColumn(bytes, 2))
        assert(#ranges == 2 and ranges[1] == 0 and ranges[2] == positions[2])
        assert(#bytes == (stop == 65535 and 8 or 16))
    end
    local shared = require 'parser.shared-snapshot'
    local id = native.beginGraphTransfer()
    local source = 'local x = { ' .. ('yes, false, "data", '):rep(160) .. '}\nreturn x'
    local ast = parser.parse(source)
    local key = assert(shared.store(id, ast, nil, source))
    local first = assert(shared.read(id, key))
    local second, text = shared.read(id, key, true)
    assert(second and text == source and not shared.read(id, key))
    native.endGraphTransfer(id)
    collectgarbage('collect')
    for _, snapshot in ipairs { first, second } do
        for i, kind in ipairs(ast.kind) do
            assert(snapshot.kind[i] == kind)
            assert(snapshot.positions[i] == ast.positions[i])
            lt.assertEquals(snapshot.data[i], ast.data[i])
        end
    end
end

if native.storeGraphData then
    local batch = native.beginGraphTransfer()
    local other = native.beginGraphTransfer()
    local data = ('a\0bc'):rep(512)
    local key = assert(native.storeGraphData(batch, data))
    assert(not native.readGraphData(other, key))
    assert(not native.takeGraphColumn(batch, key, {}))
    local first = assert(native.readGraphData(batch, key))
    local second = assert(native.readGraphData(batch, key, true))
    assert(not native.readGraphData(batch, key))
    local column = {}
    for i = 1, 512 do column[i] = i end
    local pins, index = native.packGraphColumn(column, batch)
    assert(not native.readGraphData(batch, index))
    local left = assert(native.takeGraphColumn(batch, index, pins, true))
    local right = assert(native.takeGraphColumn(batch, index, pins))
    native.endGraphTransfer(batch)
    native.endGraphTransfer(other)
    assert(not native.storeGraphData(batch, data))
    collectgarbage('collect')
    assert(first == data and second == data)
    lt.assertEquals(left(), column)
    lt.assertEquals(right(), column)
end

do
    local batch = native.beginGraphTransfer()
    local other = native.beginGraphTransfer()
    assert(native.graphTransferActive(batch))
    local column = {}
    for i = 1, 512 do column[i] = i end
    local pins, key = native.packGraphColumn(column, batch)
    assert(key and not native.takeGraphColumn(other, key, pins))
    local open = assert(native.takeGraphColumn(batch, key, pins))
    assert(not native.takeGraphColumn(batch, key, pins))
    assert(native.endGraphTransfer(batch) == 0)
    assert(not native.graphTransferActive(batch) and native.graphTransferActive(other))
    assert(not native.packGraphColumn(column, batch))
    lt.assertEquals(open(), column)
    assert(native.packGraphColumn(column, other))
    assert(native.endGraphTransfer(other) == 1)
    assert(not native.endGraphTransfer(other))
end

do
    local batch = native.beginGraphTransfer()
    local vm = ls.vm.create()
    vm:publish('test', parser.parse('return 1'))
    local graph = assert(vm:getGraph('test'))
    local write, later = { target = 1 }, { target = 2 }
    local covered = setmetatable({}, createCoverIndex())
    covered[later] = true
    local history = { { write = write, coveredBy = covered }, { write = later } }
    local view = { history = history, limit = 1 }
    prefix.attach(view)
    graph.fieldWritesByNode = { write, later }
    graph.fieldReadWrites[1] = view
    graph.fieldReadWrites[2] = history
    for i = 3, 512 do
        graph.fieldReadWrites[i] = view
        graph.fieldReadScopes[i] = 1
    end
    local data = transfer.pack(graph, batch)
    local restored = assert(transfer.receive(data, batch))
    assert(native.endGraphTransfer(batch) == 0)
    assert(restored.packedColumns?.fieldReadWrites)
    assert(restored.readOwners == restored.fieldReadScopes)
    local first = restored.fieldReadWrites[1]
    local all = restored.fieldReadWrites[2]
    assert(first == restored.fieldReadWrites[512])
    assert(#first == 1 and first[2] == nil and #all == 2)
    assert(first[1].write == restored.fieldWritesByNode[1])
    assert(first[1].coveredBy[restored.fieldWritesByNode[2]])
    assert(not first[1].coveredBy[first[1].write])
end
