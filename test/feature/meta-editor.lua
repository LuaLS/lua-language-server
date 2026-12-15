TEST_FRAME([=[
local outside = 1
--[[@@@function(local) plus(amount: integer)
local temp = amount
return temp + Limit
]]
--[[@@@const
Limit = 9
]]
--[[@@@hover example
local v = plus(2)
return workspace:readServerText('x')
]]
]=], function (_, uri, scope)
    local text = scope:getDocument(uri).text
    local function offset(name)
        return assert(text:find(name, 1, true)) - 1
    end
    local function target(position)
        local result = assert(ls.feature.definition(uri, position)[1])
        return text:sub(result.range[1]+1, result.range[2])
    end
    lt.assertEquals(target(offset('plus(2)')+1), 'plus')
    lt.assertEquals(target(offset('temp +')+2), 'temp')
    lt.assertEquals(target(offset('Limit\n')+2), 'Limit')
    assert(ls.feature.hover(uri, offset('plus(2)')+1).value:find('amount: integer', 1, true))
    ---@param pos integer
    ---@return table<string, boolean>
    local function labels(pos)
        local names = {}
        for _, item in ipairs(ls.feature.completion(uri, pos)) do names[item.label] = true end
        return names
    end
    local shared = labels(offset('return temp'))
    assert(shared.amount and shared.temp and shared.Limit and not shared.push and not shared.outside)
    assert(labels(offset('readServerText')+4).readServerText)
    local entry = labels(offset('return workspace'))
    assert(entry.push and entry.plus and not entry.amount and not entry.temp)
end)

TEST_FRAME([=[
--[[@@@alias Label string
@hover
local found = c.findModules(c.text)
return found
@completion
local choices = c.completeModules(c.prefix)
return choices
]]
]=], function (_, uri, scope)
    local text = scope:getDocument(uri).text
    ---@param name string
    ---@param shift integer
    ---@return table<string, boolean>
    local function labels(name, shift)
        local pos = assert(text:find(name, 1, true)) - 1 + shift
        local names = {}
        for _, item in ipairs(ls.feature.completion(uri, pos)) do names[item.label] = true end
        return names
    end
    assert(labels('c.find', 2).findModules and not labels('c.find', 2).completeModules)
    assert(labels('c.complete', 2).completeModules and not labels('c.complete', 2).findModules)
    local visible = labels('return choices', 0)
    assert(visible.choices and visible.c and not visible.found and not visible.push)
    local offset = assert(text:find('return choices', 1, true)) + 8
    local result = assert(ls.feature.definition(uri, offset)[1])
    lt.assertEquals(text:sub(result.range[1]+1, result.range[2]), 'choices')
end)
