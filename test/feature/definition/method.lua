TEST_DEF [[
---@class Bag
local bag = {}
---@return integer[]
function bag:<!list!>() return {} end
local first = bag:<?list?>()[1]
]]

TEST_DEF [[
---@class Store
local store = {}
---@return { price: integer }
function store:<!item!>() return { price = 2 } end
local price = store:<?item?>().price
]]

TEST_DEF [[
---@class Shelf
local shelf = {}
---@return Shelf
function shelf:<!next!>() return self end
function shelf:price() return 2 end
local price = shelf:<?next?>():price()
]]

TEST_DEF [[
---@class Shelf
local shelf = {}
---@return Shelf
function shelf:next() return self end
function shelf:<!price!>() return 2 end
local price = shelf:next():<?price?>()
]]

TEST_DEF [[
---@class Bag
local bag = {}
---@return integer[]
function bag:<!list!>() return {} end
local first = bag?:<?list?>()?[1]
]]

TEST_DEF [[
---@class Bag
local bag = {}
---@return integer[]
function bag:list() return {} end
local <!index!> = 1
local first = bag:list()[<?index?>]
]]

TEST_DEF [[
---@class StoreItem
---@field <!price!> integer
---@class Store
local store = {}
---@return StoreItem
function store:item() end
local price = store:item().<?price?>
]]

TEST_DEF [[
function mt:<!a!>()
end
function mt:b()
    mt:<?a?>()
end
]]

TEST_DEF [[
function mt:<!m1!>()
end
function mt:m2()
    self:<?m1?>()
end
]]

TEST_DEF [[
function mt:m3()
    mt:<?m4?>()
end
function mt:<!m4!>()
end
]]

TEST_DEF [[
function mt:m3()
    self:<?m4?>()
end
function mt:<!m4!>()
end
]]

TEST_DEF [[
local mt

function mt:f()
    self.<!x!> = 1
end

mt.<?x?>
]]

TEST_DEF [[
function G:f()
    self.<!x!> = 1
end

G.<?x?>
]]

TEST_DEF [[
function G.H:f()
    self.<!x!> = 1
end

G.H.<?x?>
]]

TEST_FRAME([[
---@type Widget
local item
item:<?on?>('first', function() end)
local saved = item.<?on?>
item[<?'on'?>](item, 'second', function() end)
]], function (marks, uri, scope)
    local base = scope.uri / 'event-base.lua'
    local child = scope.uri / 'event-child.lua'
    local common = [[
---@class Emitter
---@field on fun(self: Emitter, name: 'close', cb: fun())
---@field on fun(self: Emitter, name: string, cb: function)
local emitter = {}
function emitter:on(...) end
]]
    local specific = [[
---@class Widget: Emitter
---@field on fun(self: Widget, name: 'first', cb: fun(n: string))
---@field on fun(self: Widget, name: 'second', cb: fun(n: boolean))
local widget = {}
]]
    local parent <close> = ls.file.setServerText(base, common)
    local file <close> = ls.file.setServerText(child, specific)
    assert(scope:awaitSnapshot(base))
    assert(scope:awaitSnapshot(child))
    local function check(results, expected)
        local rows = {}
        for _, item in ipairs(results) do
            local source = item.uri == base and common or specific
            local start, finish = item.range[1], item.range[2]
            lt.assertEquals(source:sub(start + 1, finish), 'on')
            local _, line = source:sub(1, start):gsub('\n', '')
            rows[#rows+1] = (item.uri == base and 'base' or 'child') .. (line + 1)
        end
        table.sort(rows)
        lt.assertEquals(rows, expected)
    end
    for _, range in ipairs(marks['?']) do
        local offset = range[1] + 1
        check(ls.feature.declaration(uri, offset), { 'base2', 'base3', 'child2', 'child3' })
        check(ls.feature.definition(uri, offset), { 'base2', 'base3', 'base5', 'child2', 'child3' })
        check(ls.feature.implementation(uri, offset), { 'base5' })
    end
    specific = '---@class Widget: Emitter\nlocal widget = {}'
    file:setServerText(specific)
    assert(scope:awaitSnapshot(child))
    check(ls.feature.declaration(uri, marks['?'][1][1]), { 'base2', 'base3' })
    scope.vm:publish(base, nil)
    scope.vm:publish(child, nil)
    scope.vm:flushPublications()
end)

TEST_DEF [[
---@class Emitter
---@field <!on!> <!fun(self: Emitter, name: 'open')!>
---@field <!on!> <!fun(self: Emitter, name: 'close')!>
local emitter = {}
---@type Emitter
local stream
stream:<?on?>('open')
]]

TEST_FRAME([[
---@alias NamedHandler fun(self: Base, key: string)
---@class Base
---@field private hidden fun(self: Base, key: string)
---@field label number
---@field <!named!> NamedHandler
---@field base fun(self: Base, key: string)
local proto = {}
---@class Sub: Base
---@field <!hidden!> fun(self: Sub, key: boolean)
---@field <!label!> string
---@field <!named!> fun(self: Sub, key: number)
---@field <!base!> string
local sub = {}
---@type Sub
local obj
local hidden = obj.<?hidden?>
local label = obj.<?label?>
local named = obj.<?named?>
local base = obj.<?base?>
obj.<?named?> = nil
]], function (marks, uri)
    for index, targets in ipairs { { 2 }, { 3 }, { 1, 4 }, { 5 }, { 4 } } do
        local hits = ls.feature.declaration(uri, marks['?'][index][1])
        lt.assertEquals(#hits, #targets)
        for i, target in ipairs(targets) do
            lt.assertEquals(hits[i].range, marks['!'][target])
        end
    end
end)

TEST_FRAME([[
---@class Parent
local Parent = {}
function Parent:<!open!>() end
function Parent:<!size!>() end
---@class Sub: Parent
local Sub = { <!open!> = 42, [<!'size'!>] = 3 }
---@type Sub
local child
---@type Parent
local base
local a = child.<?open?>
local b = child.<?size?>
base:<?open?>()
base:<?size?>()
]], function (marks, uri)
    for index, target in ipairs { 3, 4, 1, 2 } do
        local hits = ls.feature.definition(uri, marks['?'][index][1])
        lt.assertEquals(#hits, 1)
        lt.assertEquals(hits[1].range, marks['!'][target])
    end
end)
