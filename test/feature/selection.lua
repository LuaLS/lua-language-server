local parse = require 'parser'.parse

---@param text string
---@param needle string
---@return string[]
local function selectAt(text, needle)
    local offset = assert(text:find(needle, 1, true)) - 1
    local ranges = ls.feature.structure.selectionRanges(parse(text), text, { offset })[1]
    local values = {}
    for i, range in ipairs(ranges) do
        lt.assertEquals(range[1] <= offset and range[2] >= offset, true)
        values[i] = text:sub(range[1] + 1, range[2])
    end
    return values
end

do
    local text = 'hs.alert(prefix .. " an example string " .. suffix)'
    lt.assertEquals(selectAt(text, 'example'), {
        ' an example string ',
        '" an example string "',
        '" an example string " .. suffix',
        'prefix .. " an example string " .. suffix',
        text,
    })
    local fn = 'local myFunction = function () return true end'
    lt.assertEquals(selectAt(fn, 'return'), { 'function () return true end', fn })
    local field = 'Object.property = true'
    lt.assertEquals(selectAt(field, 'property'), { 'property', 'Object.property', field })
end

do
    local long = '[==[\r\n你好\r\nworld]==]'
    local escaped = [["a\"b\\"]]
    for _, sample in ipairs {
        { long, 'world', '\r\n你好\r\nworld' },
        { escaped, 'b', [[a\"b\\]] },
        { "'abc'", 'b', 'abc' },
    } do
        local text = 'return ' .. sample[1]
        lt.assertEquals(selectAt(text, sample[2]), { sample[3], sample[1], text })
    end
    for _, literal in ipairs { '""', '"', [["abc\"]], '[=[unfinished' } do
        local text = 'return ' .. literal
        lt.assertEquals(selectAt(text, literal), { literal, text })
    end
end

do
    local text = 'a.b = 1'
    local ast = parse(text)
    local result = ls.feature.structure.selectionRanges(ast, text, { 6, 0, 2, 6 })
    lt.assertEquals(result, {
        { { 6, 7 }, { 0, 7 } },
        { { 0, 1 }, { 0, 3 }, { 0, 7 } },
        { { 2, 3 }, { 0, 3 }, { 0, 7 } },
        { { 6, 7 }, { 0, 7 } },
    })
    lt.assertEquals(ls.feature.structure.selectionRanges(ast, text, {}), {})
    lt.assertEquals(ls.feature.structure.selectionRanges(parse(''), '', { 0 }), { { { 0, 0 } } })
end

do
    local path = 'a' .. ('.b'):rep(500)
    local text = 'return ' .. path
    local selected = selectAt(text, 'a')
    lt.assertEquals(#selected, 80)
    lt.assertEquals(selected[1], 'a')
    lt.assertEquals(selected[2], 'a.b')
    lt.assertEquals(selected[#selected-1], path)
    lt.assertEquals(selected[#selected], text)
end
