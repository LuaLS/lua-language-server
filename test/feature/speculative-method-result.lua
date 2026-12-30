local parse = require 'parser'.parse
local widget, sourceMarks = test.catch([[
---@class Widget
local Widget = {}
---@param name string
---@return Widget
function Widget:child(name) end
---@param state boolean
function Widget:<!show!>(state) end
]], '!?')
local panel = [[
---@class Panel
local Panel = {}
---@param name? string
---@return Widget?
function Panel:child(name) end
]]

TEST_FRAME([[
local function lookup(root)
    local <?owner?> = root
    local <?value?> = root:child('title')
    if value then
        local <?present?> = value
        value:<?show?>('wrong')
    end
    local <?leaf?> = root:child('label'):child('text')
    local <?sibling?> = root:child(1)
end
]], function (marks, uri, scope)
    local source = scope.uri / 'widget.lua'
    local other = scope.uri / 'panel.lua'
    local third = scope.uri / 'toolbar.lua'
    scope.vm:publish(source, parse(widget))
    scope.vm:publish(other, parse(panel))
    local function expect(index, expected) ---@async
        local hover = assert(ls.feature.hover(uri, marks['?'][index][1]))
        lt.assertEquals(hover.items[1].label, 'local ' .. expected, index)
    end
    expect(1, 'owner: any')
    expect(2, 'value: (Widget?)~')
    expect(3, 'present: Widget~')
    expect(5, 'leaf: Widget~')
    expect(6, 'sibling: any')
    local offset = marks['?'][4][1]
    local definitions = ls.feature.definition(uri, offset)
    lt.assertEquals(#definitions, 1)
    lt.assertEquals(definitions[1].uri, source)
    lt.assertEquals(definitions[1].range, sourceMarks['!'][1])
    lt.assertEquals(#ls.feature.references(source, sourceMarks['!'][1][1], false), 0)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        if item.label == 'show' or item.label:match('^show%(') then found = true end
    end
    assert(found)
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'type-param-mismatch' and diag.code ~= 'type-need-check-nil', diag.code)
    end
    local conflict = panel:gsub('Panel', 'Toolbar'):gsub('Widget%?', 'Toolbar')
    scope.vm:publish(third, parse(conflict))
    expect(2, 'value: any')
    scope.vm:publish(third, nil)
    expect(2, 'value: (Widget?)~')
    scope.vm:publish(other, parse((panel:gsub('Widget%?', 'Widget'))))
    expect(2, 'value: Widget~')
    scope.vm:publish(other, parse((panel:gsub('Widget%?', 'any'))))
    expect(2, 'value: any')
    scope.vm:publish(other, nil)
    expect(1, 'owner: Widget~')
    scope.vm:publish(source, nil)
    expect(2, 'value: any')
end)
