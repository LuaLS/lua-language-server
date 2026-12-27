---@async
local function check(text, expected)
    TEST_FRAME(text, function (marks, uri)
        local found = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code:find('^type%-') then
                lt.assertEquals(diag.code, expected)
                found[#found+1] = { diag.start, diag.finish }
            end
        end
        lt.assertEquals(found, marks['?'])
    end)
end

check([[
---@class FlowItem
---@field tag string
local FlowItem = {}
---@return FlowItem?
local function getItem() end
---@param item FlowItem
local function expect(item) end
---@type boolean
local ok
---@type boolean
local changed
---@type FlowItem
local other

---@return FlowItem?
local function read()
    local item = ok and getItem()
    if not item or not item.tag then return nil end
    if changed then item = other end
    expect(item)
    return item
end

local function check()
    local item = ok and getItem()
    if not item then return end
    if changed then item = false end
    expect(<?item?>)
end

local function nonNil()
    local item = ok and getItem()
    if item == nil then return end
    if changed then item = other end
    expect(<?item?>)
end
]], 'type-param-mismatch')

check([[
---@param value string
local function expect(value) end
---@type boolean
local change
---@type string
local replacement

---@param item string | false | nil
---@return string?
local function read(item)
    if not item then return nil end
    if change then item = replacement end
    expect(item)
    if change then item = false end
    expect(<?item?>)
    item = nil
    return item
end
read(false)
read(nil)
]], 'type-param-mismatch')

check([[
---@type string | false | nil
local item
---@type boolean
local change
if not item then return end
if change then item = <?3?> end
item = false
item = nil
]], 'type-assign-mismatch')
