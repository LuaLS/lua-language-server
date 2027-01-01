local source = [[
---@class Card
local Card = {}
---@return integer
function Card:<!cost!>() end
---@return Card
local function make() end
---@class Deck
local Deck = {}
function Deck:build(n)
    self.cards = {}
    local i = 0
    while i < n do
        local card = make()
        self.cards[#self.cards + 1] = card
        i = i + 1
    end
end
]]

local code, declarations = test.catch(source, '!?')

TEST_FRAME(code .. [[
---@generic K,V
---@param t table<K,V>
---@return K,V
local function entry(t) end
---@generic T
---@param t T[]
---@return T
local function first(t) end
function Deck:visit(index)
    local <?list?> = self.cards
    local <?alias?> = list
    local <?k?>, <?v?> = entry(alias)
    local <?card?> = first(self.cards)
    local <?offset?> = alias[index - 1]
    local <?at?> = self.cards[1]
    local <?row?> = self.cards[index + 1]
    local <?cost?> = self.cards[index + 1]:cost()
    for <?id?>, <?item?> in pairs(alias) do
        local <?amount?> = item:cost()
    end
    for <?i?>, <?element?> in ipairs(self.cards) do
        element:cost()
    end
end
]], function (marks, uri, scope)
    scope:buildRoots({})
    local dir = scope.roots[2].uri
    local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
    local tools <close> = test.openBuiltin(scope, dir / 'tools.lua')
    local labels = {}
    for i, offsets in ipairs(marks['?']) do
        labels[i] = assert(ls.feature.hover(uri, offsets[1])).items[1].label
    end
    lt.assertEquals(labels, {
        'local list: Card[]~',
        'local alias: Card[]~',
        'local k: integer~',
        'local v: Card~',
        'local card: Card~',
        'local offset: (Card?)~',
        'local at: Card?~',
        'local row: (Card?)~',
        'local cost: integer~',
        'local id: integer~',
        'local item: Card~',
        'local amount: integer~',
        'local i: integer',
        'local element: Card~',
    })
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        assert(not diagnostic.code:match('^type%-'), diagnostic.message)
    end
    scope.roots = {}
end)

TEST_FRAME([[
---@type Deck
local deck
local <?list?> = deck.<?cards?>
---@generic T
---@param t T[]
---@return T
local function first(t) end
local <?card?> = first(list)
local function visit(index)
    local <?row?> = deck.cards[index + 1]
    local <?cost?> = list[index - 1]:<?cost?>()
end
list[1] = false
local <?after?> = list[1]
]], function (marks, uri, scope)
    local file = scope.uri / 'deck.lua'
    local parse = require 'parser'.parse
    local function expect(i, expected) ---@async
        local result = assert(ls.feature.hover(uri, marks['?'][i][1]))
        lt.assertEquals(result.items[1].label, expected, i)
    end
    scope.vm:publish(file, parse(code))
    expect(1, 'local list: Card[]~')
    expect(2, '(field) deck.cards: Card[]~')
    expect(3, 'local card: Card~')
    expect(4, 'local row: (Card?)~')
    expect(5, 'local cost: integer~')
    expect(7, 'local after: false')
    local locations = ls.feature.definition(uri, marks['?'][6][1])
    lt.assertEquals(#locations, 1)
    lt.assertEquals(locations[1].uri, file)
    lt.assertEquals(locations[1].range, declarations['!'][1])
    local document = assert(scope:getDocument(uri))
    local field = assert(document:findSnapshotNode(marks['?'][2][1] + 1, 'field'))
    local base, ready = scope.vm:evaluate(uri, field)
    assert(ready and type(base) == 'table' and scope.vm.tableSources[base]?.uri == file)
    local alias = code:gsub('self.cards%[#self.cards %+ 1%]', 'local t = self.cards\n        t[#t+1]')
    scope.vm:publish(file, parse(alias))
    expect(1, 'local list: Card[]~')
    expect(3, 'local card: Card~')
    for _, changed in ipairs {
        code:gsub('#self.cards', '#self.other'),
        code:gsub('#self.cards', '#'),
        code:gsub('#self.cards %+ 1', '1'),
        code:gsub('= card\n', '= unknown()\n'),
        code:gsub('= card\n', '= nil\n'),
        code:gsub('= card\n', '= self.cards[1]\n'),
        code .. 'function Deck:replace() self.cards = {} end',
        code .. 'function Deck:set() self.cards[1] = false end',
        code .. 'function Deck:put(id) self.cards[id] = false end',
        alias:gsub('t%[#t', 't = {}\n        t[#t'),
        code .. 'function Deck:extend() self.cards.extra = true end',
    } do
        scope.vm:publish(file, parse(changed))
        expect(1, 'local list: {}')
        expect(3, 'local card: any')
        expect(4, 'local row: any')
    end
    scope.vm:publish(file, parse((code:gsub('class Deck', 'class Deck\n---@field cards string[]'))))
    expect(1, 'local list: string[]')
    expect(3, 'local card: string')
    scope.vm:publish(file, parse(code))
    expect(4, 'local row: (Card?)~')
    scope.vm:publish(file, nil)
end)

TEST_FRAME([[
---@class Widget
local Widget = {}
---@class Window
local Window = {}
---@generic T
---@param items T[]
---@return T
local function first(items) end
function Window:init()
    self.children = {}
end
---@param widget Widget
function Window:add(widget)
    local <?before?> = first(self.children)
    local list = self.children
    list[#list + 1] = widget
end
---@param name string
function Window:get(index, name)
    local <?item?> = first(self.children)
    local <?row?> = self.children[index + 1]
    local <?other?> = self.children[missing + 1]
    local <?invalid?> = self.children[name + 1]
    local <?fraction?> = self.children[index + 0.5]
end
]], function (marks, uri)
    local values = {}
    for i, offsets in ipairs(marks['?']) do
        values[i] = assert(ls.feature.hover(uri, offsets[1])).items[1].label
    end
    lt.assertEquals(values, {
        'local before: any',
        'local item: Widget~',
        'local row: (Widget?)~',
        'local other: any',
        'local invalid: any',
        'local fraction: any',
    })
end)
