local base = [[
---@class Owner
---@field package storage boolean
---@field protected token integer
---@field(protected, package) family number
---@field open string
local Owner = {}
---@package
function Owner:internal() end
function Owner:visible() end
]]

local child = [[
---@class Child: Owner
local <?Child?> = {}
function Child:show()
    return <?self?>
end
---@type <?Owner?>
local x
]]

---@async
local function check(sameFile)
    TEST_FRAME((sameFile and base or '') .. child, function (marks, uri, scope)
        local other = uri .. '.base.lua'
        if not sameFile then
            scope.vm:publish(other, require 'parser'.parse(base))
        end
        for index, mark in ipairs(marks['?']) do
            local hover = assert(ls.feature.hover(uri, mark[1])).value
            assert(hover:find('open: string', 1, true), hover)
            assert(hover:find('family: number', 1, true), hover)
            assert(hover:find('token: integer', 1, true), hover)
            lt.assertEquals(hover:find('storage: boolean', 1, true) ~= nil, sameFile)
            if index <= 2 then
                assert(hover:find('visible: function', 1, true), hover)
                lt.assertEquals(hover:find('internal: function', 1, true) ~= nil, sameFile)
            end
        end
        if not sameFile then scope.vm:publish(other, nil) end
    end)
end

check(false)
check(true)

TEST_FRAME([[
---@type Owner?~
local owner
return <?owner?>
]], function (marks, uri, scope) ---@async
    local other = uri .. '.base.lua'
    scope.vm:publish(other, require 'parser'.parse(base))
    local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
    lt.assertEquals(hover.items[1].label, 'local owner: Owner?~')
    assert(hover.value:find('open: string', 1, true), hover.value)
    assert(hover.value:find('visible: function', 1, true), hover.value)
    assert(not hover.value:find('storage: boolean', 1, true), hover.value)
    assert(not hover.value:find('internal: function', 1, true), hover.value)
    scope.vm:publish(other, nil)
end)
