TEST_FRAME([[
---@class Card
local Card = {}
---@return integer
function Card:cost() end
---@generic T
---@param t T[]
---@param value T
---@writes t[]: T
local function push(t,value) end
---@param t Card[]
---@writes t[]: Card
local function fill(t) end
local function fake(t, value) end
---@class Deck
local Deck = {}
function Deck:init()
    self.cards = {}
    self.more = {}
    self.others = {}
    self.empty = {}
    self.stored = {}
end
---@param card Card
function Deck:add(card)
    table.insert(self.cards, card)
    push(self.more, card)
    local other = self.others
    table.insert(other, 1, card)
    fake(self.empty, card)
    fill(self.stored)
end
function Deck:show()
    local <?cards?> = self.cards
    local <?more?> = self.more
    local <?others?> = self.others
    local <?empty?> = self.empty
    local <?stored?> = self.stored
    local <?one?> = self.cards[1]
    local <?two?> = self.more[2]
    for _, <?item?> in ipairs(self.cards) do
        local <?count?> = item:cost()
    end
    table.sort(self.<?cards?>,function(<?a?>, b) return a:cost() < b:cost() end)
end
]], function (marks, uri, scope)
    scope:buildRoots({})
    local dir = scope.roots[2].uri
    local tbl <close> = test.openBuiltin(scope, dir / 'table.lua')
    local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
    local tools <close> = test.openBuiltin(scope, dir / 'tools.lua')
    local results = {}
    for i, m in ipairs(marks['?']) do
        results[i] = assert(ls.feature.hover(uri, m[1])).items[1].label
    end
    lt.assertEquals(results, {
        'local cards: Card[]~',
        'local more: Card[]~',
        'local others: Card[]~',
        'local empty: {}',
        'local stored: Card[]~',
        'local one: (Card?)~',
        'local two: (Card?)~',
        'local item: Card~',
        'local count: integer~',
        '(field) self.cards: Card[]~',
        '(parameter) a: Card~',
    })
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        assert(not diagnostic.code:match('^type%-'), diagnostic.message)
    end
    scope.roots = {}
end)

local data = [[
---@class ExampleItem
local ExampleItem = {}
---@return integer
function ExampleItem:size() end
---@class Items
local Items = {}
function Items:reset()
    self.list = {}
end
---@param item ExampleItem
function Items:append(item)
    <write>
end
]]
local writer = [[
---@generic T
---@param target T[]
---@param value T
---@writes target[]: T
function add(target, value) end
]]
TEST_FRAME([[
---@type Items
local store
local <?items?> = store.list
local <?first?> = store.list[1]
local <?zero?> = store.list[0]
local <?other?> = store.list['other']
---@generic T
---@param list T[]
---@return T
local function pick(list) end
local <?chosen?> = pick(items)
items[1] = false
local <?after?> = items[1]
]], function (marks, uri, scope)
    local provider = scope.uri / 'store.lua'
    local api = scope.uri / 'api.lua'
    local parse = require 'parser'.parse
    local guessed = { 'ExampleItem[]~', '(ExampleItem?)~', 'any', 'any', 'ExampleItem~', 'false' }
    local empty = { '{}', 'any', 'any', 'any', 'any', 'false' }
    local mixed = { "('a' | ExampleItem)[]~", "('a'~ | ExampleItem~)?~", 'any', 'any', "'a'~ | ExampleItem~", 'false' }
    local function check(expected, declaration, write) ---@async
        if declaration then scope.vm:publish(api, parse(declaration)) end
        if write then scope.vm:publish(provider, parse((data:gsub('<write>', write)))) end
        local labels = {}
        for i, m in ipairs(marks['?']) do
            labels[i] = assert(ls.feature.hover(uri, m[1])).items[1].label:match(': (.*)$')
        end
        lt.assertEquals(labels, expected, write or declaration)
    end
    check(guessed, writer, 'add(self.list, item)')
    check(empty, 'function add(target, value) end')
    check(guessed, writer)
    check(empty, nil, 'local add = function(t,v) end add(self.list, item)')
    check(empty, nil, 'local t = self.list\n    t = {}\n    add(t, item)')
    check(guessed, nil, 'local t = self.list\n    add(t, item)')
    check(empty, nil, 'add(self.list, self.list[1])')
    check(empty, nil, 'add(self.list, unknown())')
    check(empty, nil, 'add(self.list, item)\n    self.list.extra = true')
    check(mixed, nil, 'add(self.list, item)\n    self.list[#self.list+1] = "a"')
    check(guessed, nil, 'add(self.list, item)')
    scope.vm:publish(api, nil)
    check(empty)
    check(guessed, [[
---@generic T
---@overload fun(value: T, list: table)
---@param list table
---@param index integer
---@param value T
---@writes list[]: T
function add(list, index, value) end
]], 'add(item, self.list)')
    check(guessed, [[
---@generic T
---@param value T
---@writes list[]: T
function add(value, list) end
]], 'add(item, self.list)')
    check(empty, [[
---@overload fun(list: table, item: ExampleItem)
---@param list table
---@param item ExampleItem
---@writes list[]: string
function add(list, item) end
]], 'add(self.list, item)')
    scope.vm:publish(api, nil)
    scope.vm:publish(provider, nil)
end)

TEST_FRAME([[
---@type Deck
local deck
local <?normal?> = deck.cards[1]
local <?zero?> = deck.cards[0]
local <?negative?> = deck.cards[-2]
local <?fraction?> = deck.cards[1.5]
local <?name?> = deck.cards['A']
]], function (marks, uri, scope)
    local path = scope.uri / 'cards.lua'
    local parse = require 'parser'.parse
    local result = {}
    for _, push in ipairs({ 'self.cards[#self.cards+1] = c', 'self.cards[n] = c' }) do
        scope.vm:publish(path, parse((([[
---@class Card
---@class Deck
local Deck = {}
function Deck:start()
    self.cards = {}
end
---@param c Card
---@param n integer
function Deck:add(c, n)
    <push>
end
]]):gsub('<push>', push))))
        for _, mark in ipairs(marks['?']) do
            result[#result+1] = assert(ls.feature.hover(uri, mark[1])).items[1].label
        end
    end
    scope.vm:publish(path, nil)
    lt.assertEquals(result, {
        'local normal: (Card?)~', 'local zero: any', 'local negative: any',
        'local fraction: any', 'local name: any',
        'local normal: (Card?)~', 'local zero: (Card?)~', 'local negative: (Card?)~',
        'local fraction: any', 'local name: any',
    })
end)

TEST_FRAME([[
---@class Token
local Token = {}
---@generic T
---@param items T[]
---@param item T
---@writes items[]: T
local function put(items, item) end
---@generic T
---@param items T[]
---@return T
local function read(items) end
---@class Owner
---@field typed string[]
local Owner = {}
---@param item Token
function Owner:init(item)
    self.start = {}
    put(self.start, item)
    self.items = {}
    self.replaced = {}
    self.typed = {}
    self.other = {}
    self.captured = {}
    self.unknown = {}
    self.only = {}
end
---@param item Token
function Owner:add(item)
    local <?before?> = read(self.items)
    put(self.items, item)
    local ref = self.other
    ref = {}
    put(ref, item)
    put(self.replaced, item)
    self.replaced = {}
    put(self.typed, item)
    local function delayed()
        put(self.captured, item)
    end
    put(self.unknown, item)
    put(self.unknown, unknown())
    local function nop(t, i) end
    nop(self.only, item)
end
function Owner:view()
    local <?start?> = read(self.start)
    local <?items?> = read(self.items)
    local <?other?> = read(self.other)
    local <?replaced?> = read(self.replaced)
    local <?typed?> = read(self.typed)
    local <?captured?> = read(self.captured)
    local <?unknown?> = read(self.unknown)
    local <?only?> = read(self.only)
end
]], function (marks, uri)
    local labels = {}
    for i, mark in ipairs(marks['?']) do
        labels[i] = assert(ls.feature.hover(uri, mark[1])).items[1].label
    end
    lt.assertEquals(labels, {
        'local before: any',
        'local start: Token~',
        'local items: Token~',
        'local other: any',
        'local replaced: any',
        'local typed: string',
        'local captured: any',
        'local unknown: any',
        'local only: any',
    })
end)

TEST_FRAME([[
---@type Items
local store
local values = store.list
---@generic T
---@param entries T[]
---@param compare fun(a: T, b: T): boolean
local function order(entries, compare) end
order(values, function(a, b)
    local <?rank?> = a.rank
    local <?other?> = b.other
    ---@type boolean
    local unchecked = a.rank
    return a.rank < b.rank
end)
]], function (marks, uri, scope)
    local provider = scope.uri / 'store.lua'
    local api = scope.uri / 'api.lua'
    local parse = require 'parser'.parse
    local function check(kind, write, declaration) ---@async
        if declaration then scope.vm:publish(api, parse(declaration)) end
        if write then scope.vm:publish(provider, parse((data:gsub('<write>', write)))) end
        local before = ls.feature.diagnostic(uri)
        local labels = {}
        for i, mark in ipairs(marks['?']) do
            labels[i] = assert(ls.feature.hover(uri, mark[1])).items[1].label
        end
        lt.assertEquals(labels, { 'local rank: ' .. kind, 'local other: any' }, write or declaration)
        lt.assertEquals(ls.feature.diagnostic(uri), before)
        for _, diagnostic in ipairs(before) do
            assert(diagnostic.code ~= 'type-assign-mismatch', diagnostic.message)
        end
    end
    local row = 'local row = { rank = 1, other = unknown() }\n'
    local append = 'add(self.list, row)'
    check('integer~', row .. append, writer)
    check('any', nil, 'function add(t, value) end')
    check('integer~', nil, writer)
    check('any', row .. 'unknown(row)\n' .. append)
    check('string~', (row:gsub('1', '"ok"')) .. append)
    check('integer~', row .. append)
    scope.vm:publish(api, nil)
    scope.vm:publish(provider, nil)
end)
