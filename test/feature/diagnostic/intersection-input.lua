---@async
local function check(code, expected)
    TEST_FRAME(code, function (_, uri)
        local found = {}
        for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
            if diagnostic.code == 'type-param-mismatch' then
                found[#found+1] = code:sub(diagnostic.start+1, diagnostic.finish)
            end
        end
        table.sort(found)
        table.sort(expected)
        lt.assertEquals(found, expected)
    end, { ['Lua.diagnostics.neededFileStatus'] = { ['type-param-mismatch'] = 'Any' } })
end

check([[
---@alias Input<A> { count: integer, value?: A }
---@generic A
---@param t A & Input<A>
local function left(t) end
---@type fun<A>(t: Input<A> & A)
local right
left({ count = 1 })
right({ count = 2 })
left({ count = false })
right({ count = 'bad' })
---@alias Loop Loop
---@type unknown, any, Loop
local missing, opaque, loop
left(missing)
left(opaque)
right(loop)
]], { 'false', "'bad'" })

check([[
---@alias Input<A, V> { [integer]: V }
---@class Container<V>
local C = {}
---@generic A
---@param self Container<V>
---@param t A & Input<A, V>
function C:update(t) end
---@type Container<string>
local c
c:update({ [30000000] = 'ok' })
c:update({ [3] = false })
c:update({ [1] = 1 })
]], { 'false', '1' })

check([[
---@alias Same<A> A
---@type fun<A>(v: A & Same<A>, other: A)
local after
---@type fun<A>(other: A, v: Same<A> & A)
local before
---@type string
local s
after(s, s)
before(s, s)
after(1, s)
before(s, false)
]], { '1', 'false' })

check([[
---@alias Input<A> A
---@generic A: number
---@param v A & Input<A>
local function use(v) end
use(5)
use('text')
]], { "'text'" })

check([[
---@alias Input<A> { id: integer, extra?: A }
---@generic A
---@param t A & Input<A>
local function use(t) end
local item = { id = false }
item.id = 1
use(item)
item.id = 'bad'
use(item)
item.id = 3
use(item)
]], { 'item' })

check([[
---@generic M, K, V
---@param obj M & { pick: fun(key: K): V, count: integer }
---@return M, integer
local function wrap(obj) return obj, 1 end
local ok = { count = 7, pick = function(k) return k end }
local bad = { count = false, pick = function(k) return k end }
wrap(ok)
wrap(bad)
]], { 'bad' })

check([[
---@class Rotation
---@field enabled boolean
---@class MyRotation
---@field name string
---@class Unrelated
---@generic T
---@param name `T`
---@return T & Rotation
local function make(name) end
---@param value MyRotation
local function accept(value) end
---@param value Rotation & MyRotation
local function acceptBoth(value) end
local result = make('MyRotation')
accept(result)
acceptBoth(result)
---@type MyRotation, Unrelated & Rotation
local own, other
acceptBoth(own)
accept(other)
]], { 'own', 'other' })
