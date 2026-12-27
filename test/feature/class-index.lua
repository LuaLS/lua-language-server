local text = [[
---@class Switches
local C = {
    ---@type boolean
    [0] = true,
    ---@type number
    [false] = 1,
}
C[2] = "label"
---@type Switches
local item
local enabled = item[0]
local count = item[false]
local name = item[2]
item[0] = false
item[false] = 2
item[0] = 41
item[false] = "oops"
]]

TEST_FRAME(text, function (_, uri)
    local function verify(name, key, target, expected) ---@async
        local nameAt = assert(text:find('local ' .. name, 1, true)) + 6
        local label = assert(ls.feature.hover(uri, nameAt)).value
        assert(label:find(name .. ': ' .. expected, 1, true), label)
        local use = assert(text:find('item[' .. key, nameAt, true)) + 5
        local locations = ls.feature.definition(uri, use)
        lt.assertEquals(#locations, 1, name)
        lt.assertEquals(locations[1].range[1], assert(text:find(target, 1, true)), name)
    end
    verify('enabled', '0', '[0] = true', 'boolean')
    verify('count', 'false', '[false] = 1', 'number')
    verify('name', '2', '[2] = "label"', "'label'")
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code:find('^type%-') then
            errors[diag.start+1] = diag.code
        end
    end
    lt.assertEquals(errors, {
        [text:find('41', 1, true)] = 'type-assign-mismatch',
        [text:find('"oops"', 1, true)] = 'type-assign-mismatch',
    })
end)
