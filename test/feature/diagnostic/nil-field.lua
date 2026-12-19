local prefix = [[
---@class Item
---@field id integer
---@class Owner
---@field item? Item
---@field run? fun()
---@field child Owner
local Owner = {}
]]

---@async
local function check(text, expected, hideDead)
    TEST_FRAME(prefix .. text, function (_, uri, scope)
        local source = scope:getDocument(uri).text
        local found = {}
        lt.assertEquals(#scope.vm.files[uri].errors, 0, text)
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if hideDead then assert(d.code ~= 'unreachable-code') end
            if d.code == 'type-need-check-nil' then
                found[#found+1] = source:sub(d.start+1, d.finish)
            end
        end
        table.sort(found)
        table.sort(expected)
        lt.assertEquals(found, expected, text)
    end, {
        ['Lua.diagnostics.disable'] = hideDead and { 'unreachable-code' } or {},
        ['Lua.diagnostics.neededFileStatus'] = { ['type-need-check-nil'] = 'Any' },
        ['Lua.runtime.nonstandardSymbol'] = { '?.', '?:', '?(', '?[' },
    })
end

check([[
function Owner:read()
    local item = self.item
    return item.id, self.item.id, self['item'].id
end
---@param o Owner
local function call(o)
    o.run()
    o:run()
    o.run?()
    if o.run then o.run() end
    if o.run then o:run() end
    return o.item?.id, o?.item?.id
end
]], { 'item', 'self.item', "self['item']", 'o.run', 'o:run' })

check([[
---@param o Owner
---@param v { item?: Item }
---@param items Item?[]
---@param dict table<string, Item | nil>
---@param i integer
local function read(o, v, items, dict, i)
    local a = o.child.item.id
    local b = items[i].id
    local c = items[1].id
    local d = dict['key'].id
    local e = v.item.id
    if items[1] then return items[1].id end
    if dict.key then return dict.key.id end
    if v['item'] then return v.item.id end
    if not o.item then return end
    return o.item.id
end
]], { 'items[1]', "dict['key']", 'v.item' })

check([[
---@param o Owner
---@param other Owner
---@param update fun()
local function invalidated(o, other, update)
    if o.item then
        update()
        local a = o.item.id
    end
    if o.item then
        o.item = nil
        local b = o.item.id
    end
    if o.item then
        o = other
        local c = o.item.id
    end
    return o.item and o.item.id
end
]], { 'o.item', 'o.item', 'o.item' })

check([[
---@param o Owner
---@param anyValue any
---@param lookup fun(): Item?
local function skip(o, anyValue, lookup)
    return o.missing.id, anyValue.item.id, lookup().id, o.item
end
local obj = {}
return obj.noSuchField.id
]], {})

check([[
---@class Library
local M = {}
function M:read()
    self:finish()
    M.done()
    return M.options.value
end
function M:finish() end
function M.done() end
M.options = { value = 7 }
]], {})

check([[
---@class Module
local M = {}
function M.done() end
function M:reset()
    M.done = nil
    M.done()
end
]], { 'M.done' })

check([[
---@class Converted
---@field (get) item? Item
---@field (set) item string
---@param o Converted
local function read(o)
    o.item = 'key'
    return o.item.id
end
]], { 'o.item' })

check([[
function Owner:early()
    do return end
    if self.item then return self.item.id end
end
]], {})

check([[
---@param item Item?
local function visit(item)
    do return end
    local ignored = function ()
        return item.id
    end
end
]], { 'item' })

check([[
function Owner:jump()
    goto use
    self.run()
    ::use::
    return self.item.id
end
]], { 'self.item' })

check([[
function Owner:early()
    do return end
    self.run()
    return self.item.id
end
]], {}, true)

check([[
local function outer()
    do return end
    ---@param owner Owner
    local function inner(owner)
        local item = owner.item.id
        do return end
        owner.run()
    end
end
]], { 'owner.item' })
