---@diagnostic disable: await-in-sync

local function founded(targets, results)
    targets = targets or {}
    if #targets ~= #results then
        return false
    end
    for _, target in ipairs(targets) do
        for _, result in ipairs(results) do
            if target[1] == result[1] and target[2] == result[2] then
                goto NEXT
            end
        end
        do return false end
        ::NEXT::
    end
    return true
end

---@param script string
---@param includeDeclaration boolean?
function TEST_REF(script, includeDeclaration)
    local ranges, catched = TEST_FRAME(script, function (catched, uri)
        local results = ls.feature.references(uri, catched['?'][1][1], includeDeclaration)

        local ranges = ls.util.map(results, function (v)
            return v.range
        end)

        return ranges
    end)
    if not founded(catched['!'], ranges) then
        print('FAILED TEST_REF:')
        print(script)
        print('Expected:', #catched['!'], 'got:', #(ranges or {}))
        ---@type string?
        local lastCode = rawget(_G, 'LAST_CODE')
        if type(lastCode) == 'string' then
            ls.fs.write(ls.env.ROOT_URI / 'tmp' / 'LAST_CODE', lastCode)
        end
        assert(false)
    end
end

test.require 'test.feature.references.local'
test.require 'test.feature.references.field'
test.require 'test.feature.references.method'

TEST_FRAME([[
<!SharedSymbol!> = 1
return <?SharedSymbol?>
]], function (marks, uri, scope)
    local reader = scope.uri / 'references-reader.lua'
    local isolated = scope.uri / 'references-isolated.lua'
    local text, readerMarks = test.catch([[
local first = <!SharedSymbol!>
local SharedSymbol = 2
return SharedSymbol
]], '!')
    local readerFile <close> = ls.file.setServerText(reader, text)
    local isolatedFile <close> = ls.file.setServerText(isolated, [[
local _ENV = {}
SharedSymbol = 3
return SharedSymbol
]])
    assert(scope:awaitSnapshot(reader))
    assert(scope:awaitSnapshot(isolated))

    ---@async
    local function check(origin, offset, includeDeclaration, readerRanges)
        local sourceRanges = {}
        if includeDeclaration then
            sourceRanges[#sourceRanges+1] = marks['!'][1]
        end
        sourceRanges[#sourceRanges+1] = marks['?'][1]
        local expected = { [uri] = sourceRanges, [reader] = readerRanges }
        local results = ls.feature.references(origin, offset, includeDeclaration)
        lt.assertEquals(#results, #sourceRanges + #readerRanges)
        local actual = {}
        for _, result in ipairs(results) do
            assert(result.uri and expected[result.uri], '引用不应来自隔离环境')
            local ranges = actual[result.uri] or {}
            ranges[#ranges+1] = result.range
            actual[result.uri] = ranges
        end
        for source, ranges in pairs(expected) do
            assert(founded(ranges, actual[source] or {}), '引用范围不匹配')
        end
    end

    check(uri, marks['!'][1][1], true, readerMarks['!'])
    lt.assertEquals(not scope.vm.graphs[reader]?.flowReady, true)
    lt.assertEquals(not scope.vm.graphs[isolated]?.flowReady, true)
    check(reader, readerMarks['!'][1][1], false, readerMarks['!'])

    local updated, updatedMarks = test.catch([[
function <!SharedSymbol!>() end
return <?SharedSymbol?>
]], '!?')
    readerFile:setServerText(updated)
    assert(scope:awaitSnapshot(reader))
    check(uri, marks['?'][1][1], true, { updatedMarks['!'][1], updatedMarks['?'][1] })
    check(reader, updatedMarks['!'][1][1], false, updatedMarks['?'])

    scope.vm:publish(reader, nil)
    check(uri, marks['?'][1][1], true, {})
    scope.vm:publish(isolated, nil)
end)

TEST_FRAME([[
SharedTable = {}
SharedTable.<!x!> = 1
]], function (marks, uri, scope)
    local reader = scope.uri / 'cross-table-reader.lua'
    local text, readerMarks = test.catch([[
local alias = SharedTable
alias.<?x?> = 2
]], '!?')
    local readerFile <close> = ls.file.setServerText(reader, text)
    assert(scope:awaitSnapshot(reader))
    local results = ls.feature.references(reader, readerMarks['?'][1][1], false)
    lt.assertEquals(#results, 2)
    local ranges = {}
    for _, location in ipairs(results) do
        ranges[location.uri] = location.range
    end
    lt.assertEquals(ranges[uri], marks['!'][1])
    lt.assertEquals(ranges[reader], readerMarks['?'][1])
end)

TEST_FRAME([[
SharedTableMulti = {}
SharedTableMulti.<!x!> = 1
]], function (marks, uri, scope)
    local reader = scope.uri / 'cross-table-multi-alias-reader.lua'
    local text, readerMarks = test.catch([[
local first = SharedTableMulti
local second = first
second.<!x!> = 2
return second.<?x?>
]], '!?')
    local readerFile <close> = ls.file.setServerText(reader, text)
    assert(scope:awaitSnapshot(reader))

    local expected = {
        [uri] = { marks['!'][1] },
        [reader] = { readerMarks['!'][1], readerMarks['?'][1] },
    }

    ---@async
    local function check(origin, offset)
        local results = ls.feature.references(origin, offset, false)
        local actual = {}
        for _, result in ipairs(results) do
            assert(expected[result.uri], tostring(result.uri))
            local ranges = actual[result.uri] or {}
            ranges[#ranges+1] = result.range
            actual[result.uri] = ranges
        end
        for target, ranges in pairs(expected) do
            lt.assertEquals(#(actual[target] or {}), #ranges)
            assert(founded(ranges, actual[target] or {}), '引用范围不匹配')
        end
    end

    check(uri, marks['!'][1][1])
    check(reader, readerMarks['?'][1][1])
end)

TEST_FRAME([[
SharedTableDeepAlias = {}
SharedTableDeepAlias.<!x!> = 1
]], function (marks, uri, scope)
    local reader = scope.uri / 'cross-table-deep-alias-reader.lua'
    local text, readerMarks = test.catch([[
local first = SharedTableDeepAlias
local second = first
local third = second
third.<!x!> = 2
return third.<?x?>
]], '!?')
    local readerFile <close> = ls.file.setServerText(reader, text)
    assert(scope:awaitSnapshot(reader))

    local expected = {
        [uri] = { marks['!'][1] },
        [reader] = { readerMarks['!'][1], readerMarks['?'][1] },
    }

    ---@async
    local function check(origin, offset)
        local results = ls.feature.references(origin, offset, false)
        local actual = {}
        for _, result in ipairs(results) do
            assert(expected[result.uri], tostring(result.uri))
            local ranges = actual[result.uri] or {}
            ranges[#ranges+1] = result.range
            actual[result.uri] = ranges
        end
        for target, ranges in pairs(expected) do
            lt.assertEquals(#(actual[target] or {}), #ranges)
            assert(founded(ranges, actual[target] or {}), '引用范围不匹配')
        end
    end

    check(uri, marks['!'][1][1])
    check(reader, readerMarks['?'][1][1])
end)

TEST_FRAME([[
SharedTableRebind = {}
SharedTableRebind.<!x!> = 1
]], function (marks, uri, scope)
    local reader = scope.uri / 'cross-table-rebind-reader.lua'
    local text, readerMarks = test.catch([[
local alias = SharedTableRebind
alias.<!x!> = 2
alias = {}
alias.<!x!> = 3
return alias.<?x?>
]], '!?')
    local readerFile <close> = ls.file.setServerText(reader, text)
    assert(scope:awaitSnapshot(reader))

    ---@async
    local function check(origin, offset, expected, includeDeclaration)
        local results = ls.feature.references(origin, offset, includeDeclaration)
        local actual = {}
        for _, result in ipairs(results) do
            assert(expected[result.uri], tostring(result.uri))
            local ranges = actual[result.uri] or {}
            ranges[#ranges+1] = result.range
            actual[result.uri] = ranges
        end
        local count = 0
        for target, ranges in pairs(expected) do
            count = count + #ranges
            lt.assertEquals(#(actual[target] or {}), #ranges)
            assert(founded(ranges, actual[target] or {}), '引用范围不匹配')
        end
        lt.assertEquals(#results, count)
    end

    check(uri, marks['!'][1][1], {
        [uri] = marks['!'],
        [reader] = { readerMarks['!'][1] },
    }, false)
    check(reader, readerMarks['?'][1][1], {
        [reader] = { readerMarks['!'][2], readerMarks['?'][1] },
    }, true)
end)

TEST_FRAME([[
SharedPath = {}
local object = {}
SharedPath.child = object
object.<!value!> = 1
SharedPath.child.<!value!> = 3
]], function (marks, uri, scope)
    local reader = scope.uri / 'cross-table-path-reader.lua'
    local text, readerMarks = test.catch([[
local child = SharedPath.child
child.<!value!> = 2
return child.<?value?>
]], '!?')
    local readerFile <close> = ls.file.setServerText(reader, text)
    assert(scope:awaitSnapshot(reader))

    ---@async
    local function check(origin, offset, expected)
        local results = ls.feature.references(origin, offset, true)
        local actual = {}
        for _, result in ipairs(results) do
            assert(expected[result.uri], tostring(result.uri))
            local ranges = actual[result.uri] or {}
            ranges[#ranges+1] = result.range
            actual[result.uri] = ranges
        end
        local count = 0
        for target, ranges in pairs(expected) do
            count = count + #ranges
            assert(founded(ranges, actual[target] or {}), '引用范围不匹配')
        end
        lt.assertEquals(#results, count)
    end

    check(uri, marks['!'][1][1], { [uri] = { marks['!'][1] } })
    local shared = {
        [uri] = { marks['!'][2] },
        [reader] = { readerMarks['!'][1], readerMarks['?'][1] },
    }
    check(reader, readerMarks['?'][1][1], shared)
    check(uri, marks['!'][2][1], shared)
end)

TEST_FRAME([[
local t = {}
t.<!x!> = 1
return t.<?x?>
]], function (marks, uri, scope)
    local other = scope.uri / 'cross-table-local-reader.lua'
    local text = test.catch([[
local t = {}
t.<!x!> = 2
return t.<?x?>
]], '!?')
    local otherFile <close> = ls.file.setServerText(other, text)
    assert(scope:awaitSnapshot(other))

    local results = ls.feature.references(uri, marks['?'][1][1], true)
    lt.assertEquals(#results, 2)
    for _, result in ipairs(results) do
        lt.assertEquals(result.uri, uri)
    end
    local ranges = {}
    for _, result in ipairs(results) do
        ranges[#ranges+1] = result.range
    end
    assert(founded({ marks['!'][1], marks['?'][1] }, ranges))
end)

TEST_FRAME([[
---@type <?FuturePlayer?>
local x
]], function (marks, uri, scope)
    local vm = scope.vm
    local b, c = scope.uri / 'future-b.lua', scope.uri / 'future-c.lua'
    local parse = require 'parser'.parse
    vm:publish(b, parse([[
---@type FuturePlayer
local y
local FuturePlayer = 1
---@generic FuturePlayer
---@param player FuturePlayer
local function take(player) end
]]))
    local at = marks['?'][1][1]
    ---@async
    local function count(n)
        lt.assertEquals(#ls.feature.references(uri, at, false), n)
    end
    count(2)
    assert(#ls.feature.definition(uri, at) == 0)
    vm:publish(c, parse('---@class FuturePlayer'))
    count(2)
    lt.assertEquals(#ls.feature.references(uri, at, true), 3)
    vm:publish(c, nil)
    count(2)
    vm:publish(b, nil)
end)
