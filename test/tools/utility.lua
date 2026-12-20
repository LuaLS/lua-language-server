local utility = require 'utility'

lt.assertEquals(utility.pack({ [1] = 'root' }), 'root')
lt.assertEquals(utility.pack(utility.unpack({ value = 42 })), { value = 42 })

local shared = { value = 1 }
assert(not utility.equal({ shared, shared }, { { value = 1 }, { value = 2 } }))
lt.assertEquals(utility.viewString('中\xff文\x80'), [["中\255文\128"]])
lt.assertEquals(utility.multiTable(3, 42).a.b, 42)
lt.assertEquals(utility.arrayIntersect({ { 3, 2, 3, 1 }, { 1, 2, 3 }, { 1, 3 } }), { 3, 1 })

local merged = utility.mergeStruct({ options = { 1, x = 2 } }, { options = { 3, y = 4 } })
lt.assertEquals(merged, { options = { 1, 3, x = 2, y = 4 } })
local sparse = { [1] = 1, [3] = 3 }
lt.assertEquals(utility.toList(sparse), { sparse })
lt.assertEquals(utility.toList({ 1, 2 }), { 1, 2 })

local caseless = require 'tools.caseless-table'
for _, weak in ipairs { false, true } do
    local map = caseless.create(weak)
    map.Foo = 1
    map.Bar = 2
    map.Baz = 3
    map.FOO = 4
    local expected = { Foo = 4, Bar = 2, Baz = 3 }
    local visited = {}
    for k, v in pairs(map) do
        visited[k] = v
        local nested = {}
        for key, value in pairs(map) do
            nested[key] = value
        end
        lt.assertEquals(nested, expected)
    end
    lt.assertEquals(visited, expected)
    local step, state = pairs(map)
    local first = assert(step(state))
    local second = assert(step(state, first))
    lt.assertEquals(step(state, first:upper()), second)
    local removed = {}
    for k, v in pairs(map) do
        map[k:lower()] = nil
        removed[k] = v
    end
    lt.assertEquals(removed, expected)
    assert(map.foo == nil)
end

-- 行索引按查询扩展。跨越 CRLF、单独 CR、UTF-16 代理对后，仍能回到前面的行。
do
    local text = '甲\r\nx𐐷\ny\rz\n'
    local converter = require 'tools.position-converter'.parse(text)
    local function position(offset, line, column)
        local row, col = converter:offsetToPosition(offset, 'utf-16')
        assert(row == line and col == column)
        assert(converter:positionToOffset(line, column, 'utf-16') == offset)
    end
    position(0, 0, 0)
    position(3, 0, 1)
    assert(converter:positionToOffset(2, 0, 'utf-16') == 11)
    position(5, 1, 0)
    position(10, 1, 3)
    position(13, 3, 0)
    position(#text, 4, 0)
    assert(converter:positionToOffset(99, 0) == #text)
    position(6, 1, 1)
    assert(converter:positionToOffset(0, 3) == 3)
end
