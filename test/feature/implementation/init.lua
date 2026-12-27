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
function TEST_IMPL(script)
    local ranges, catched = TEST_FRAME(script, function (catched, uri)
        local results = ls.feature.implementation(uri, catched['?'][1][1])

        local ranges = ls.util.map(results, function (v)
            return v.range
        end)

        return ranges
    end)
    if not founded(catched['!'], ranges) then
        print('FAILED TEST_IMPL:')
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

test.require 'test.feature.implementation.local'
test.require 'test.feature.implementation.field'
test.require 'test.feature.implementation.method'
test.require 'test.feature.implementation.interface'

TEST_FRAME([[
ImplementationSharedTable = {}
ImplementationSharedTable.<!x!> = 1
]], function (marks, uri, scope)
    local reader = scope.uri / 'cross-table-implementation-reader.lua'
    local text, readerMarks = test.catch([[
local alias = ImplementationSharedTable
alias.<?x?> = 2
]], '!?')
    local readerFile <close> = ls.file.setServerText(reader, text)
    assert(scope:awaitSnapshot(reader))
    local results = ls.feature.implementation(reader, readerMarks['?'][1][1])
    lt.assertEquals(#results, 2)
    local ranges = {}
    for _, location in ipairs(results) do
        ranges[location.uri] = location.range
    end
    lt.assertEquals(ranges[uri], marks['!'][1])
    lt.assertEquals(ranges[reader], readerMarks['?'][1])
end)

TEST_FRAME([[
SharedAPI = {}
SharedAPI.child = {}
function SharedAPI.child:<!run!>() end
SharedAPI.child:run()
SharedAPI.other = {}
function SharedAPI.other:run() end
local copy = SharedAPI
copy.child.run()
]], function (marks, uri, scope)
    local writer = scope.uri / 'shared-implementation-writer.lua'
    local text, writerMarks = test.catch([[
local first = SharedAPI
local child = first.child
child.<!run!> = function () end
child.run()
child = {}
child.run = false
SharedAPI.child[<!'run'!>] = true
local key = 'run'
SharedAPI.child[key] = 3
do
    local SharedAPI = { child = {} }
    SharedAPI.child.run = false
end
do
    local _ENV = { SharedAPI = { child = {} } }
    SharedAPI.child.run = 1
end
]], '!?')
    local writerFile <close> = ls.file.setServerText(writer, text)
    assert(scope:awaitSnapshot(writer))
    local reader = scope.uri / 'shared-implementation-reader.lua'
    local code, readerMarks = test.catch([[
local alias = SharedAPI['child']
local second = alias
local read = second.<?run?>
SharedAPI.child:<?run?>()
SharedAPI.child[<?'run'?>]()
local both = SharedAPI.child
if enabled then both = alias end
both.<?run?>()
local mixed = SharedAPI.child
if enabled then mixed = SharedAPI.other end
mixed.run = 42
]], '!?')
    local readerFile <close> = ls.file.setServerText(reader, code)
    assert(scope:awaitSnapshot(reader))
    local function check(from, offset, includeWriter) ---@async
        local results = ls.feature.implementation(from, offset)
        local byFile = {}
        for _, result in ipairs(results) do
            local ranges = byFile[result.uri] or {}
            ranges[#ranges+1] = result.range
            byFile[result.uri] = ranges
        end
        lt.assertEquals(#results, includeWriter and 3 or 1, tostring(from) .. ' ' .. offset)
        assert(founded(marks['!'], byFile[uri] or {}))
        if includeWriter then
            assert(founded(writerMarks['!'], byFile[writer] or {}))
        end
    end
    check(uri, marks['!'][1][1], true)
    for _, range in ipairs(readerMarks['?']) do
        check(reader, range[1], true)
    end
    writerFile:setServerText('SharedAPI.other.run = 0')
    assert(scope:awaitSnapshot(writer))
    check(reader, readerMarks['?'][1][1], false)
    writerFile:setServerText(text)
    assert(scope:awaitSnapshot(writer))
    check(reader, readerMarks['?'][1][1], true)
end)

TEST_FRAME([[
---@meta
---@class NavPanel
NavPanel = {}
function NavPanel:<!open!>() end
function NavPanel.<!size!>() end
]], function (marks, uri, scope)
    local other = scope.uri / 'other-panel.lua'
    local text, extra = test.catch([[
---@meta
---@class NavPanel
NavPanel = NavPanel or {}
function NavPanel:<!open!>() end
function NavPanel.<!size!>() end
---@class Unrelated
Unrelated = {}
function Unrelated:open() end
function Unrelated.size() end
]], '!?')
    local otherFile <close> = ls.file.setServerText(other, text)
    assert(scope:awaitSnapshot(other))
    local input = scope.uri / 'use-panel.lua'
    local code, calls = test.catch([[
NavPanel:<?open?>()
NavPanel.<?size?>()
local alias = NavPanel
alias:<?open?>()
alias.<?size?>()
---@type NavPanel
local view
view:<?open?>()
view.<?size?>()
]], '!?')
    local inputFile <close> = ls.file.setServerText(input, code)
    assert(scope:awaitSnapshot(input))
    local function check(both) ---@async
        for index, range in ipairs(calls['?']) do
            local position = (index - 1) % 2 + 1
            for _, query in ipairs { ls.feature.definition, ls.feature.implementation } do
                local hits = query(input, range[1])
                local expected = { [uri] = marks['!'][position] }
                if both then expected[other] = extra['!'][position] end
                lt.assertEquals(#hits, both and 2 or 1, index)
                for _, hit in ipairs(hits) do
                    lt.assertEquals(hit.range, expected[hit.uri], index)
                    expected[hit.uri] = nil
                end
                assert(not next(expected))
            end
        end
    end
    check(true)
    otherFile:setServerText('---@meta')
    assert(scope:awaitSnapshot(other))
    check(false)
    otherFile:setServerText(text)
    assert(scope:awaitSnapshot(other))
    check(true)
end)

TEST_IMPL [[
---@class LocalParent
local Parent = {}
function Parent:<!show!>() end
---@class LocalChild: LocalParent
local Child = {}
Child:<?show?>()
]]

TEST_IMPL [[
---@class LocalParent
---@field show fun()
local Parent = {}
function Parent:<!show!>() end
---@class LocalChild: LocalParent
local Child = {}
local alias = Child
alias.<?show?>()
]]

TEST_IMPL [[
---@class LocalParent
local Parent = {}
function Parent:show() end
---@class LocalChild: LocalParent
local Child = {}
function Child:<!show!>() end
Child:<?show?>()
]]

TEST_IMPL [[
---@class LocalParent
local Parent = {}
function Parent:show() end
---@class LocalChild: LocalParent
local Child = { <!show!> = false }
return Child.<?show?>
]]

TEST_IMPL [[
---@class LocalParent
local Parent = {}
function Parent:show() end
---@class LocalChild: LocalParent
local Child = {}
Child = {}
local alias = Child
return alias.<?show?>
]]

TEST_IMPL [[
---@class InlineMethod
local Panel = { <!show!> = <!function(self) end!> }
---@type InlineMethod
local p
p:<?show?>()
]]

TEST_IMPL [[
---@class InlineMethod
local Panel = { [<!'open'!>] = <!function(self) end!> }
---@type InlineMethod
local p
p:<?open?>()
]]

TEST_IMPL [[
---@class ParentMethod
local P = {}
function P:run() end
---@class OwnMethod: ParentMethod
local C = {}
C.<?<!run!>?> = function() end
]]
