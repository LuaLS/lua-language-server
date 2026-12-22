---@async
local function check(text, expected)
    TEST_FRAME(text, function (_, uri, scope)
        scope:buildRoots({})
        local dir = scope.roots[2].uri
        local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
        local tools <close> = test.openBuiltin(scope, dir / 'tools-lua.lua')
        local found = {}
        local source = scope:getDocument(uri).text
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code == 'type-return-mismatch' or d.code == 'type-assign-mismatch' or d.code == 'type-param-mismatch' then
                found[#found+1] = d.code .. '/' .. source:sub(d.start+1, d.finish)
            end
        end
        table.sort(found)
        table.sort(expected)
        scope.roots = {}
        lt.assertEquals(found, expected, text)
    end)
end

check([[
---@class Player
---@field id integer
---@class (shape) HasId
---@field id integer
---@class Item
---@field id integer

---@param player Player
local function take(player) end
---@param view HasId
---@param item Item
---@param t table
---@return Player, Player, Player?, Player, Player, Player
local function create(view, item, t)
    local obj = {}
    obj.id = 1
    local bad = { id = false }
    take(obj)
    take(view)
    ---@type Player
    local a = obj
    ---@type Player
    local b = view
    return obj, view, obj, item, bad, t
end
]], {
    'type-param-mismatch/obj', 'type-param-mismatch/view',
    'type-assign-mismatch/obj', 'type-assign-mismatch/view',
    'type-return-mismatch/item', 'type-return-mismatch/bad',
})

check([[
---@class Child
---@field id integer
---@class Parent
---@field child Child
---@class Id: integer
---@param child { id: integer }
---@return Parent, Id
local function wrap(child)
    local nested = { child = child }
    return nested, {}
end
]], { 'type-return-mismatch/nested', 'type-return-mismatch/{}' })

check([[
---@class Pair
---@field [1] number
---@field [2] integer
---@class API
local M = {}
---@param n number
---@param i integer
---@param s string
---@return Pair, Pair, Pair, Pair, Pair, Pair
local function create(n, i, s)
    local good = { n, i }
    local bad = { n, s }
    return setmetatable({ n, i }, M), good, { n, s }, bad, { n }, setmetatable({ n, s }, M)
end
]], {
    'type-return-mismatch/s', 'type-return-mismatch/bad',
    'type-return-mismatch/{ n }', 'type-return-mismatch/setmetatable({ n, s }, M)',
})

check([[
---@class (shape) Pair<T>
---@field [1] number
---@field [2] T
---@field [3]? boolean
---@class (shape) Named: Pair<integer>
---@field label string
---@param pair Pair<integer>
local function take(pair) end
---@type Pair<integer>
local direct = { 1, 'wrong' }
local wrong = { 1, false }
take(wrong)
take({ 1, 2, 'extra' })
take({ 1, 2 })
---@type Named
local mixed = { [2] = 1, [1] = false, label = 'ok' }
---@type Named
local wrongName = { 1, 2, label = false }
]], {
    "type-assign-mismatch/'wrong'", 'type-param-mismatch/wrong',
    "type-param-mismatch/'extra'", 'type-assign-mismatch/false', 'type-assign-mismatch/false',
})

check([[
---@class Pair
---@field [1] number
---@field [2] integer
---@param n number
---@param i integer
---@param s string
---@return Pair, Pair, Pair, Pair
local function create(n, i, s)
    local mt = { __index = { description = 'Pair' } }
    local good = setmetatable({ n, i }, mt)
    local bad = setmetatable({ n, s }, mt)
    return good, bad, { [1] = n, ['2'] = i }, { n, false }
end
]], {
    'type-return-mismatch/bad', "type-return-mismatch/{ [1] = n, ['2'] = i }",
    'type-return-mismatch/false',
})

check([[
---@class Player
---@field id integer
---@class (shape) Data
---@field id string
---@class Item
---@field id integer
---@param opt { id: integer }?
---@param mixed { id: integer }|Item
---@param invalid Data
---@return Player?, Player, Player, Player
local function create(opt, mixed, invalid)
    return opt, mixed, invalid, opt
end
]], {
    'type-return-mismatch/mixed', 'type-return-mismatch/invalid', 'type-return-mismatch/opt',
})

check([[
---@class Pair
---@field [1] number
---@field [2] integer
---@type Pair
local partial = { 1 }
partial[2] = 2
---@return Pair
local function missing() return {} end
---@return Pair
local function filled() return partial end
]], { 'type-return-mismatch/{}' })

check([[
---@class Token<K>
---@class (shape) PlayerToken: Token<'player'>
---@param token PlayerToken
---@return Token<'item'>
local function wrong(token) return token end
]], { 'type-return-mismatch/token' })

check([[
---@class (shape) Numeric
---@field [1] number
---@field [2] integer
---@field [3]? boolean
---@param obj Numeric
local function copy(obj)
    ---@type [number, integer]
    local ok = (obj)
    ---@type [number, string]
    local wrong = obj
    ---@type [number, integer, boolean]
    local missing = obj
end
]], { 'type-assign-mismatch/obj', 'type-assign-mismatch/obj' })
