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
    local lastColumns = {}
    local key = assert(shared.store(id, ast, nil, source, lastColumns))
    local otherText = source:gsub('data', 'item')
    local other = parser.parse(otherText)
    local otherKey = assert(shared.store(id, other, nil, otherText, lastColumns))
    local first, _, textKey = shared.read(id, key, false, true)
    assert(first and textKey and native.readGraphData(id, textKey) == source)
    assert(shared.read(id, key))
    local second, text = shared.read(id, key, true)
    assert(second and text == source and not shared.read(id, key))
    local separate, otherSource = shared.read(id, otherKey, true)
    assert(separate and otherSource == otherText)
    for i = 1, #other.kind do
        lt.assertEquals(separate.data[i], other.data[i])
    end
    native.endGraphTransfer(id)
    collectgarbage('collect')
    for _, snapshot in ipairs { first, second } do
        for i, kind in ipairs(ast.kind) do
            assert(snapshot.kind[i] == kind)
            assert(snapshot.positions[i] == ast.positions[i])
            lt.assertEquals(snapshot.data[i], ast.data[i])
        end
    end

    -- 原批次已经释放。再次分派时可以沿用未改列，但不能漏掉局部覆盖。
    local nextId = native.beginGraphTransfer()
    first.positions[1] = 7
    local stored = assert(shared.store(nextId, first, nil, source))
    local third, content = shared.read(nextId, stored, true)
    native.endGraphTransfer(nextId)
    assert(third and content == source and third.positions[1] == 7)
    assert(getmetatable(third.kind) and third.kind[1] == ast.kind[1])
    for i = 2, #ast.kind do
        assert(third.positions[i] == ast.positions[i] and third.kind[i] == ast.kind[i])
    end

    local guide = require 'parser.guide'
    ---@param snapshot LuaParser.Ast
    ---@param a string
    ---@param b? string
    ---@param c? string
    local function checkKinds(snapshot, a, b, c)
        local expected, actual = {}, {}
        for node, kind in ipairs(snapshot.kind) do
            if kind == a or kind == b or kind == c then
                expected[#expected+1] = { node, kind }
            end
        end
        for node, kind in guide.eachKind(snapshot, a, b, c) do
            actual[#actual+1] = { node, kind }
        end
        lt.assertEquals(actual, expected)
    end

    checkKinds(ast, 'string', 'read', 'boolean')
    checkKinds(first, 'string', 'read', 'boolean')
    checkKinds(second, 'read', 'read')
    checkKinds(second, 'missing')

    local fixture = parser.parse('')
    fixture.kind = setmetatable({ [1] = 'read' }, assert(getmetatable(first.kind)))
    checkKinds(fixture, 'read')

    local kinds = {}
    for i = 1, 300 do kinds[i] = 'kind' .. i end
    local names, bytes = native.packSnapshotColumn(kinds, #kinds)
    assert(#bytes == 2 * #kinds)
    fixture.kind = assert(native.openSnapshotColumn(bytes, #kinds, names))
    checkKinds(fixture, 'kind300', 'kind1')
end

if native.packColdData then
    local shared = require 'parser.shared-snapshot'
    -- 只读扫描不常驻整棵树，遇到同名局部或自定义环境仍须回到绑定图确认。
    do
        local vm = ls.vm.create()
        local name = 'SharedScan'
        local read = test.rootUri / 'read.lua'
        local write = test.rootUri / 'write.lua'
        local shadow = test.rootUri / 'shadow.lua'
        local env = test.rootUri / 'env.lua'
        local function publish(uri, code)
            local tree = parser.parse(('do local n = 1 end\n'):rep(160) .. code)
            vm:publish(uri, tree)
            shared.compact(tree, true)
            assert(not next(tree))
            return tree
        end
        local cold = publish(read, 'return SharedScan, SharedScan')
        publish(write, 'SharedScan = true')
        publish(shadow, 'local SharedScan = false return SharedScan')
        publish(env, 'local _ENV = {} return SharedScan')
        local ids = assert(vm:getDeclarations('name-use:' .. name))[read]
        local view = shared.inspect(cold)
        assert(view ~= cold and view.data[ids[2]] == name and not next(cold))
        for _, include in ipairs { false, true } do
            local results = vm:getSharedGlobalReferences(name, include)
            lt.assertEquals(results[read], ids)
            assert(not results[shadow] and not results[env])
            assert(not next(cold) and not vm.graphs[read])
            if include then
                assert(#results[write] == 1)
            else
                assert(not results[write])
            end
        end

        local count = 0
        ---@async
        local function stopAfter(change)
            count = 0
            local complete = vm:visitSharedGlobalReferences(name, true, function ()
                count = count + 1
                change()
            end)
            assert(not complete and count == 1)
        end
        vm:setParseState(read, 1, 0)
        local revision, generation = vm.inputRevision, vm.generation
        vm:setParseState(read, 1, 0, nil, 2)
        assert(vm.inputRevision == revision)
        stopAfter(function () vm:setParseState(read, 2, 0) end)
        assert(vm.generation == generation and vm.inputRevision ~= revision)
        stopAfter(function () vm:publish(shadow, nil) end)
        assert(vm.generation ~= generation)
    end

    -- 大量类型引用只读候选文件，局部类、局部别名和泛型各自遮蔽外部类型。
    do
        local references = require 'vm.type-references'
        local vm = ls.vm.create()
        local origin = test.rootUri / 'origin.lua'
        local match = test.rootUri / 'match.lua'
        local generic = test.rootUri / 'generic.lua'
        local shadow = test.rootUri / 'shadow.lua'
        local alias = test.rootUri / 'alias.lua'
        local function publish(uri, body)
            local ast = parser.parse(('do local n = 1 end\n'):rep(160) .. body)
            vm:publish(uri, ast)
            shared.compact(ast, true)
            assert(not next(ast))
            return ast
        end
        local use = '---@type SharedType\nlocal value'
        publish(origin, '---@class SharedType\nlocal t = {}')
        local cold = publish(match, use)
        local hidden = publish(generic, '---@generic SharedType\n---@param x SharedType\nlocal function f(x) return x end')
        publish(shadow, '---@class(local) SharedType\nlocal t = {}\n' .. use)
        publish(alias, '---@alias(local) SharedType string\n' .. use)
        local id = assert(vm:getDeclarations('class:SharedType'))[origin][1]
        local read = assert(vm:getDeclarations('type-use:SharedType'))[match][1]
        for _, include in ipairs { false, true } do
            local found = {}
            assert(references(vm, origin, id, include, function (uri, ast, node)
                assert(not found[uri] and ast.data[node] == 'SharedType')
                found[uri] = node
            end))
            lt.assertEquals(found, { [origin] = include and id or nil, [match] = read })
            assert(not next(cold) and not vm.graphs[match])
            assert(not next(hidden) and not vm.graphs[generic])
        end
        local count = 0
        local complete = references(vm, origin, id, true, function ()
            count = count + 1
        end, function () return false end)
        assert(not complete and count == 1)
    end

    -- 表的首次遍历、字段写入和再次分派都不能绕开未展开的完整快照。
    local source = (' '):rep(66000) .. ('local n = f(1.0, 1, "a")\n'):rep(100) .. 'return n'
    local expected = parser.parse(source)
    local function store()
        local batch = native.beginGraphTransfer()
        local key = assert(shared.store(batch, expected, nil, source, {}))
        local ast, text = shared.read(batch, key, true, true)
        assert(ast and text == source and not shared.read(batch, key))
        native.endGraphTransfer(batch)
        return ast
    end
    local ast = store()
    assert(shared.nodeCount(ast) == #expected.kind)
    assert(not ast.metaBlocks and not ast.customOffsets)
    shared.compact(ast)
    collectgarbage('collect')
    local batch = native.beginGraphTransfer()
    local key = assert(shared.store(batch, ast, nil, source))
    local copy = assert(shared.read(batch, key, false, true))
    local worker = assert(shared.read(batch, key, true))
    native.endGraphTransfer(batch)
    assert(not next(ast) and not next(copy))
    local seen = {}
    for name, value in pairs(ast) do seen[name] = value end
    assert(seen.kind == ast.kind and seen.root == expected.root)
    copy.root = 0
    assert(copy.root == 0 and ast.root == expected.root)
    for i, kind in ipairs(expected.kind) do
        for _, view in ipairs { ast, copy, worker } do
            assert(view.kind[i] == kind and view.positions[i] == expected.positions[i])
            assert(view.first[i] == expected.first[i] and view.next[i] == expected.next[i])
            lt.assertEquals(view.data[i], expected.data[i])
        end
    end
    -- 已展开的归档和本地解析的新树都能重新转交。写过的元数据不能换回旧值。
    local edited = parser.parse(source)
    local root = edited.root
    edited.metaBlocks = {}
    shared.compact(edited, true)
    assert(rawget(edited, 'root') == root)
    edited.metaBlocks = nil
    edited.customOffsets = {}
    shared.compact(edited, true)
    assert(rawget(edited, 'root') == root)
    edited.customOffsets = nil
    for _, view in ipairs { ast, copy, edited } do
        local originalRoot = view.root
        for _ = 1, 2 do
            shared.compact(view, true)
            assert(not next(view) and shared.nodeCount(view) == #expected.kind)
            local id = native.beginGraphTransfer()
            local entry = assert(shared.store(id, view, nil, source))
            local reopened = assert(shared.read(id, entry, true))
            native.endGraphTransfer(id)
            assert(not next(view) and reopened.root == originalRoot and view.root == originalRoot)
            for i, kind in ipairs(expected.kind) do
                assert(reopened.kind[i] == kind and view.positions[i] == expected.positions[i])
                assert(view.first[i] == expected.first[i] and reopened.next[i] == expected.next[i])
                lt.assertEquals(reopened.data[i], expected.data[i])
            end
        end
    end
    local positions = copy.positions
    positions[1] = 7
    shared.compact(copy, true)
    assert(rawget(copy, 'positions') == positions and copy.positions[1] == 7)
    -- 压缩失败时必须传原始位置，不能把差分结果当作绝对位置。
    local original = native.packColdData
    native.packColdData = function () return nil end
    local uncompressed = store()
    shared.compact(edited, true)
    native.packColdData = original
    assert(rawget(edited, 'root') == root)
    for i, pos in ipairs(expected.positions) do
        assert(uncompressed.positions[i] == pos and edited.positions[i] == pos)
    end
end

if native.packColdData then
    -- 不同跨度的逐字节差分都为 1，压缩结果相同，原始列仍然不同。
    local function ramp(stride)
        local parts = {}
        for i = 0, 4095 do parts[i+1] = string.char((i // stride + 1) % 256) end
        local data = table.concat(parts)
        return data, assert(native.packColdData(data, #data // stride))
    end
    local a, narrow = ramp(4)
    local b, wide = ramp(8)
    if native.positionDelta then
        local da = assert(native.positionDelta(a, #a // 4))
        local db = assert(native.positionDelta(b, #b // 8))
        assert(da == db)
        assert(native.positionDelta(da, #a // 4, true) == a)
        assert(native.positionDelta(db, #b // 8, true) == b)
        assert(not native.positionDelta(a, 0))
        assert(not native.positionDelta(a, #a))
        assert(not native.positionDelta(a, #a // 4 + 1))
    end
    local channel = native.beginGraphTransfer()
    local key = assert(native.storeGraphData(channel, narrow))
    local other = assert(native.storeGraphData(channel, wide, key))
    local same = assert(native.storeGraphData(channel, wide, other))
    assert(a ~= b and native.readGraphData(channel, key, true) == a)
    assert(native.readGraphData(channel, other, true) == b)
    assert(native.readGraphData(channel, same, true) == b)
    native.endGraphTransfer(channel)
end

if native.packColdData then
    local shared = require 'parser.shared-snapshot'
    local source = 'return { ' .. ('"abc", 42, true, '):rep(512) .. '}'
    local ast = parser.parse(source)
    local count = #ast.kind
    local packed = {
        first = assert(native.packIndices(ast.first, count)),
        next  = assert(native.packIndices(ast.next, count)),
    }
    local id = native.beginGraphTransfer()
    local key = assert(shared.store(id, ast, packed, source))
    local snapshot = assert(shared.read(id, key, false, true))
    native.endGraphTransfer(id)
    collectgarbage('collect')

    local positions, values, first = snapshot.positions, snapshot.data, snapshot.first
    assert(positions[1] == ast.positions[1])
    local active = getmetatable(positions)
    local kinds = assert(getmetatable(snapshot.kind))
    local nextView = getmetatable(snapshot.next)
    snapshot.next[1] = 2
    shared.compact(snapshot)
    assert(getmetatable(positions) ~= active)
    assert(getmetatable(snapshot.kind) == kinds and kinds.selectIndices)
    assert(getmetatable(snapshot.next) == nextView)
    local compacted = getmetatable(positions)
    shared.compact(snapshot)

    -- 向另一线程转发时只还原需要的字节，当前视图可以继续冷存。
    local other = native.beginGraphTransfer()
    local copy = assert(shared.store(other, snapshot, nil, source))
    local duplicate, text = shared.read(other, copy, true)
    native.endGraphTransfer(other)
    assert(duplicate and text == source and duplicate.next[1] == 2)
    assert(getmetatable(positions) == compacted and positions == snapshot.positions)
    assert(#positions == count and getmetatable(positions) ~= compacted)
    assert(values[count] == ast.data[count])
    local restored = {}
    for i, child in pairs(first) do restored[i] = child end
    lt.assertEquals(restored, ast.first)
    for i = 1, count do
        assert(positions[i] == ast.positions[i] and duplicate.positions[i] == positions[i])
        lt.assertEquals(values[i], ast.data[i])
        lt.assertEquals(duplicate.data[i], values[i])
    end

    shared.compact(snapshot)
    positions[1] = 7
    local last = native.beginGraphTransfer()
    local forwarded = assert(shared.store(last, snapshot, nil, source))
    local modified = assert(shared.read(last, forwarded, true))
    native.endGraphTransfer(last)
    assert(modified.positions[1] == 7 and modified.positions[2] == ast.positions[2])
end

if native.storeGraphData then
    -- 同一只读列跨越原传输和字符串的生存期，第二批仍可独立消费。
    local batch = native.beginGraphTransfer()
    local bytes = ('a\0bc'):rep(512)
    local key = assert(native.storeGraphData(batch, bytes))
    local function retain()
        local text, ref = native.readGraphData(batch, key, true, true)
        assert(text == bytes and type(ref) == 'userdata')
        return ref
    end
    local ref = retain()
    assert(not native.readGraphData(batch, key))
    native.endGraphTransfer(batch)
    collectgarbage('collect')
    if native.packColdData then
        local packed, length = native.packColdData(ref)
        assert(packed and length < #bytes and native.openGraphData(packed) == bytes)
        assert(not native.packColdData(packed))
        local channel = native.beginGraphTransfer()
        local entry = assert(native.storeGraphData(channel, packed))
        local retained = assert(native.retainGraphData(channel, entry, true))
        assert(not native.retainGraphData(channel, entry))
        native.endGraphTransfer(channel)
        packed = nil
        collectgarbage('collect')
        assert(native.openGraphData(retained) == bytes)
        local nextBatch = native.beginGraphTransfer()
        local other = assert(native.storeGraphData(nextBatch, retained))
        assert(native.readGraphData(nextBatch, other, true) == bytes)
        native.endGraphTransfer(nextBatch)
    end
    assert(not native.storeGraphData(batch, ref))
    local nextId = native.beginGraphTransfer()
    local published = assert(native.storeGraphData(nextId, ref))
    ref = nil
    collectgarbage('collect')
    local result = assert(native.readGraphData(nextId, published, true))
    assert(not native.readGraphData(nextId, published))
    native.endGraphTransfer(nextId)
    collectgarbage('collect')
    assert(result == bytes)
end

if native.storeGraphData then
    local batch = native.beginGraphTransfer()
    local other = native.beginGraphTransfer()
    local data = ('a\0bc'):rep(512)
    local key = assert(native.storeGraphData(batch, data))
    local same = assert(native.storeGraphData(batch, data, key))
    local changed = data:sub(1, -2) .. '!'
    local different = assert(native.storeGraphData(batch, changed, same))
    assert(same ~= key and different ~= same)
    assert(not native.readGraphData(other, key))
    assert(not native.takeGraphColumn(batch, key, {}))
    local first, ref = native.readGraphData(batch, key, false, true)
    assert(first and ref)
    if native.packColdData then assert(not native.packColdData(ref)) end
    local second = assert(native.readGraphData(batch, key, true))
    assert(not native.readGraphData(batch, key))
    assert(native.readGraphData(batch, same, true) == data)
    assert(native.readGraphData(batch, different, true) == changed)
    local stale = assert(native.storeGraphData(batch, changed, key))
    assert(native.readGraphData(batch, stale, true) == changed)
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

local formats = { 'columns', 'inline' }
if native.packColdData then formats[#formats+1] = 'preview' end
for _, format in ipairs(formats) do
    local split = format == 'columns'
    local batch = native.beginGraphTransfer()
    local vm = ls.vm.create()
    vm:publish('test', parser.parse('return 1'))
    local graph = assert(vm:getGraph('test'))
    ---@type VM.FieldWrite
    local write = { target = 1, finish = 1, scope = 1, initializer = false }
    ---@type VM.FieldWrite
    local later = { target = 2, finish = 2, scope = 1, initializer = false }
    local covered = setmetatable({}, createCoverIndex())
    covered[later] = true
    local history = { { write = write, coveredBy = covered }, { write = later } }
    ---@type VM.FieldWritePrefix
    local view = { history = history, limit = 1 }
    prefix.attach(view)
    graph.fieldWritesByNode = { write, later }
    graph.fieldReadWrites[1] = view
    graph.fieldReadWrites[2] = history
    for i = 3, 512 do
        graph.fieldReadWrites[i] = view
        graph.fieldReadScopes[i] = 1
    end
    local data = transfer.pack(graph, split and batch or nil)
    if format == 'preview' then
        local packed, size = native.packColdData(data)
        assert(packed and size < #data)
        local bytes = assert(native.openGraphData(packed))
        assert(bytes == data)
        data = bytes
    end
    local restored = assert(transfer.receive(data, batch))
    assert(native.endGraphTransfer(batch) == 0)
    assert((restored.packedColumns?.fieldReadWrites ~= nil) == split)
    assert(restored.readOwners == restored.fieldReadScopes)
    local first = restored.fieldReadWrites[1]
    local all = restored.fieldReadWrites[2]
    assert(first == restored.fieldReadWrites[512])
    if not split then
        assert(first[1] == all[1])
    end
    assert(first[1].write == all[1].write)
    assert(all[2].write == restored.fieldWritesByNode[2])
    assert(#first == 1 and first[2] == nil and #all == 2)
    assert(first[1].write == restored.fieldWritesByNode[1])
    assert(first[1].coveredBy[restored.fieldWritesByNode[2]])
    assert(not first[1].coveredBy[first[1].write])
end
