-- 嵌套遍历、删除当前键和让出后恢复都要从正确的槽位继续。
do
    local key = {}
    local values = { 11, 22, [4] = false, [key] = 33, tag = 44, [0] = 55 }
    ---@type table<any, integer|boolean>
    local seen = {}
    local walk = coroutine.wrap(function () ---@async
        for k, v in pairs(values) do
            local count = 0
            for _ in pairs(values) do
                count = count + 1
            end
            values[k] = nil
            coroutine.yield(k, v, count)
        end
    end)
    for left = 6, 1, -1 do
        local k, v, count = walk()
        assert(k ~= nil and seen[k] == nil and count == left)
        seen[k] = v
    end
    assert(walk() == nil and next(values) == nil)
    assert(seen[1] == 11 and seen[2] == 22 and seen[4] == false)
    assert(seen[key] == 33 and seen.tag == 44 and seen[0] == 55)
end

-- 普通表进入循环后可以加上元表。后续迭代仍应调用 __index。
do
    local values = { 'a' }
    local result = {}
    for i, value in ipairs(values) do
        result[i] = value
        if i == 1 then
            setmetatable(values, { __index = { [2] = 'b' } })
        end
    end
    lt.assertEquals(result, { 'a', 'b' })
    local custom = setmetatable({}, {
        __pairs = function ()
            return next, { key = false }, nil
        end,
    })
    local seen
    for k, v in pairs(custom) do
        assert(k == 'key')
        seen = v
    end
    assert(seen == false)
end

-- 普通调用可接收四个结果。调用钩子仍可观察 pairs 和 next。
do
    local values = { 'a', 'b' }
    local iter, state, first, close = pairs(values)
    assert(iter == next and state == values and first == nil and close == nil)
    local calls = {}
    local co = coroutine.create(function ()
        local sum = 0
        for i in pairs(values) do
            sum = sum + i
        end
        return sum
    end)
    debug.sethook(co, function ()
        local func = assert(debug.getinfo(2, 'f')).func
        calls[func] = (calls[func] or 0) + 1
    end, 'c')
    local ok, sum = coroutine.resume(co)
    debug.sethook(co)
    assert(ok and sum == 3)
    assert(calls[pairs] == 1 and calls[next] == 3)
end

-- 反复跨越小对象和大哈希区的容量边界。
do
    for _ = 1, 3 do
        local tables = {}
        for i = 1, 256 do
            local t = table.create(0, 1 << (i % 7))
            for j = 1, 80 do
                t['key{}' % { j }] = i + j
            end
            tables[i] = t
        end
        collectgarbage('collect')
        for i, t in ipairs(tables) do
            assert(t.key1 == i + 1 and t.key80 == i + 80)
        end
    end
end

local native = require 'luals.native'
if native.packColdData then
    local block = ('\0\255中文'):rep(128)
    assert(not native.openGraphData('not a reference'))
    assert(not native.packColdData(0))
    assert(not native.packColdData(block:sub(1, 1023)))
    assert(not native.packColdData(block:rep(512) .. '!'))
    assert(not native.packColdData(block, 0))
    assert(not native.packColdData(block, 1 << 32))
    assert(not native.packColdData(block, 12))
    assert(not native.packColdData(block, 1024))
    local bytes = {}
    local seed = 12345
    for i = 1, 4096 do
        seed = (seed * 1664525 + 1013904223) & 0xffffffff
        bytes[i] = string.char(seed >> 24)
    end
    assert(not native.packColdData(table.concat(bytes)))
    for _, size in ipairs { 1024, 65536, 65544, 512 * 1024 } do
        local data = block:rep(512):sub(1, size)
        local packed = assert(native.packColdData(data))
        assert(native.openGraphData(packed) == data)
        assert(native.openGraphData(packed) == data)
        for _, width in ipairs { 4, 8 } do
            local column = assert(native.packColdData(data, size // width))
            assert(native.openGraphData(column) == data)
        end
    end
end

if native.trimHeap then
    assert(type(native.trimHeap()) == 'boolean')
end

-- 编码宽度取决于相对距离。零留给空洞，自指和稀疏列回退到普通表。
if native.packIndices then
    for _, case in ipairs { { 127, 1 }, { 128, 2 }, { 32767, 2 }, { 32768, 4 } } do
        local count = case[1] + 1
        local source = { [1] = count, [count] = 1 }
        for node = 3, count - 1, 2 do
            source[node] = node - 1
        end
        local data = assert(native.packIndices(source, count))
        lt.assertEquals(#data, count * case[2])
        local column = assert(native.openIndices(data, count))
        for node = 1, count do
            assert(column[node] == source[node])
        end
        local visited = 0
        for node, value in pairs(column) do
            assert(source[node] == value)
            visited = visited + 1
        end
        lt.assertEquals(visited, (count - 2) // 2 + 2)
        lt.assertEquals(column[1.0], count)
        for _, key in ipairs { false, '1', 0, -1, 1.5, count + 1, math.maxinteger } do
            lt.assertEquals(column[key], nil)
        end
        lt.assertEquals(column[nil], nil)
        assert(not native.openIndices(data, count + 1))
        assert(not native.packIndices(column, count))
    end
    assert(not native.packIndices({ [1] = 2 }, 512))
    assert(not native.packIndices({ 1 }, 1))
    assert(not native.packIndices({ 2 }, 1))
    assert(not native.packIndices({ [0] = 1 }, 1))
    assert(not native.packIndices({ false }, 1))

end

local function checkIndexHook(column, expected)
    local getter = assert(getmetatable(column)).__index
    local observed = false
    local reader = coroutine.create(function ()
        return column[1]
    end)
    debug.sethook(reader, function ()
        if assert(debug.getinfo(2, 'f')).func == getter then
            observed = true
        end
    end, 'c')
    local ok, value = coroutine.resume(reader)
    debug.sethook(reader)
    assert(ok and value == expected and observed)
end

if native.packIndices then
    local data = assert(native.packIndices({ 2, 1 }, 2))
    checkIndexHook(assert(native.openIndices(data, 2)), 2)
end

if native.packSnapshotColumn then
    local pool, bytes = native.packSnapshotColumn({ 'read', 'name' }, 2)
    local kinds = assert(native.openSnapshotColumn(bytes, 2, pool))
    checkIndexHook(kinds, 'read')
    assert(kinds[1.0] == 'read' and kinds[2.0] == 'name')
    assert(not kinds['1'] and not kinds[math.maxinteger] and not kinds[nil])
    local position = (87654 << 32) | 87655
    local _, data = native.packSnapshotColumn({ position }, 1, true)
    checkIndexHook(assert(native.openSnapshotColumn(data, 1)), position)
end
