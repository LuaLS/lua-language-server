TEST_HOVER([[
---@class A
---@class B
---@class C

---@type A|B|C
local <?x?> = class()
]], 'local x: A | B | C')

TEST_HOVER([[
---@overload fun<T: truly>(v: T): T
---@overload fun(v: falsy): never
local function f(v) end
local <?x?> = f(false)
]], 'local x: never')

TEST_FRAME([[
---保存公共字段。
---@class <?Class.Object?>
---@field id integer

---@class <?Class.Base?>: <?Class.Object?>
---@field enabled boolean

---@declareclass name: <?Class.Object?>
---@param name string
function Class(name) end

---@param obj <?Class.Object?>
function flush(obj) end
]], function (marks, uri)
    for i, mark in ipairs(marks['?']) do
        local hover = assert(ls.feature.hover(uri, mark[1] + 2), i)
        lt.assertEquals({ hover.start, hover.finish }, mark)
        if i == 2 then
            lt.assertEquals(hover.items[1].label, '(class) Class.Base {\n    enabled: boolean,\n    id: integer,\n}')
        else
            lt.assertEquals(hover.items[1].label, '(class) Class.Object {\n    id: integer,\n}')
            lt.assertEquals(hover.items[1].description, '保存公共字段。')
        end
    end
end)

TEST_FRAME([[
--- Another class.
---@class Other
local other = {}

--- A class description.
---
---@see Other
---@class <?Item?>
local <?Item?> = {}

---@type <?Item?>
local value = <?Item?>

--- No other class description.
---@class Different
---@see Other
---@class <?Separate?>
]], function (marks, uri)
    for i, mark in ipairs(marks['?']) do
        local hover = assert(ls.feature.hover(uri, mark[1] + 1), i)
        local see = '- @see [`Other`](' .. uri .. '#2)'
        if i == 5 then
            lt.assertEquals(hover.items[1].description, see)
        else
            lt.assertEquals(hover.items[1].description, 'A class description.\n\n' .. see)
            local _, occurrences = hover.value:gsub('A class description%.', '')
            lt.assertEquals(occurrences, 1)
        end
    end
end)

TEST_FRAME([[
local statuses = {
    [100] = 'Continue', -- Not for 200.
    -- Attached docs
    -- Continued
    [200] = { message = 'OK' },
    [404] = 'Missing',
    --- Negative key
    [-1] = 'Invalid',
}
local ok = statuses[<?200?>]
local missing = statuses[<?404?>]
local invalid = statuses[<?-1?>]
statuses[200] = {}
local changed = statuses[<?200?>]
local computed = statuses[<?100?> + 100]
]], function (marks, uri)
    local expected = { 'Attached docs\nContinued', nil, 'Negative key', nil }
    for i = 1, 4 do
        local mark = marks['?'][i]
        local hover = assert(ls.feature.hover(uri, mark[2] - 1), i)
        lt.assertEquals(hover.items[1].description, expected[i], i)
    end
    local computed = ls.feature.hover(uri, marks['?'][5][1])
    lt.assertEquals(computed?.items[1]?.description, nil)
end)

TEST_HOVER([[
---@class <?Box?><T>
---@field value T
]], '(class) Box<T> {\n    value: T,\n}')

TEST_HOVER([[
---@class Box<T>
---@field value T
---@type <?Box?><string>
local item
]], '(class) Box<string> {\n    value: string,\n}')

TEST_HOVER([[
---@alias <?Values?><T: table> T[]
]], '(alias) Values<T: table> = T[]')

TEST_HOVER([[
---@alias Values<T> T[]
---@type <?Values?><string>
local items
]], '(alias) Values<string> 展开为 string[]')

TEST_HOVER([[
---@alias Values<T: table> T[]
---@type <?Values?><string>
local items
]], '(alias) Values<T: table> = T[]')

TEST_HOVER([=[
---保留原类型。
--[[@@@ alias(transparent) <?Identity?><T>
    return T
]]
]=], function (hover)
    assert(hover)
    lt.assertEquals(hover.items[1].label, '(alias) Identity<T>')
    lt.assertEquals(hover.items[1].description, '保留原类型。')
end)

TEST_HOVER([[
---@class Other
---@field <?value?> integer
]], {})

TEST_FRAME([[
---@type <?Partial?><{ id: integer }>
local options
---@type <?Lua.StringBytes?><'AB', 1, 2>
local bytes
]], function (marks, uri, scope)
    local builder = require 'scope.meta-builder'
    local parser = require 'parser'
    local guide = require 'parser.guide'
    local generic = require 'vm.generic'
    for _, language in ipairs { 'en-us', 'zh-cn', 'auto' } do
        local dir = language == 'auto' and ls.env.ROOT_URI / 'meta' / 'template'
                 or builder.compile('Lua 5.5', language, 'utf-8')
        for i, file in ipairs { 'tools.lua', 'tools-lua.lua' } do
            local source = scope.uri / file
            local generated <close> = ls.file.setServerText(source, assert(ls.afs.read(dir / file)))
            local ast = assert(scope:awaitSnapshot(source))
            ---@type table<string, string?>
            local names = {}
            for id, kind in ipairs(ast.kind) do
                if kind == 'cat-alias' then
                    local entry = assert(generic.declarationBody(ast, id))
                    local name = ast.data[entry]
                    local start, finish = guide.getRange(ast, entry)
                    local hover = assert(ls.feature.hover(source, start), name)
                    lt.assertEquals({ hover.start, hover.finish }, { start, finish }, name)
                    local key = name == 'table' and 'table<K, V>' or name
                    local description = ls.locale.get(key, language)
                    assert(description ~= key, name)
                    if language == 'zh-cn' then
                        assert(description ~= ls.locale.get(key, 'en-us'), name)
                    end
                    local expected = description
                    if name == 'Lua.PatternMode' then
                        expected = expected .. "\n\n#### `Lua.PatternMode`\n\n- `'find'`\n- `'match'`\n- `'iterate'`\n- `'replace'`"
                    end
                    lt.assertEquals(hover.items[1].description, expected, name)
                    local example = assert(description:match('```lua\n(.-)\n```'), name)
                    assert(example:find('-- ', 1, true), name)
                    lt.assertEquals(#parser.parse(example).errors, 0, name)
                    assert(hover.value:find(description, 1, true), name)
                    names[name] = description
                end
            end
            local name = i == 1 and 'Partial' or 'Lua.StringBytes'
            local use = assert(ls.feature.hover(uri, marks['?'][i][1]), name)
            local description = assert(names[name], name)
            lt.assertEquals(use.items[1].description, description, name)
            assert(use.value:find(description, 1, true), name)
            scope.vm:publish(source, nil)
        end
    end
end)

TEST_HOVER([[
local <?message?> = "one\ntwo\r\nthree\t9"
]], [[local message: 'one\ntwo\r\nthree\t9']])

TEST_FRAME([[
local <?config?> = { ["a\nb"] = "x\ty", ["some\\path"] = "value" }
local message = <?"one\ntwo"?>
]], function (marks, uri)
    local fields = assert(ls.feature.hover(uri, marks['?'][1][1]))
    assert(fields.value:find([=[['a\nb']: 'x\ty']=], 1, true), fields.value)
    assert(fields.value:find([=[['some\\path']: 'value']=], 1, true), fields.value)
    local preview = assert(ls.feature.hover(uri, marks['?'][2][1] + 2))
    assert(preview.value:find('one\ntwo', 1, true), preview.value)
end)

TEST_FRAME([[
---@class Topic
---@field title string
local Topic = {}

--- Read [the topic](lua://Topic).
---@see Topic.title
---@see absent_name # Other package
---@see `:help autocmd-groups`
---@param item Topic
local function get(item) end

<?get?>(Topic)
]], function (marks, uri)
    local hover = assert(ls.feature.hover(uri, marks['?'][1][1] + 1))
    local text = hover.value
    assert(text:find('[the topic](' .. uri .. '#3)', 1, true), text)
    assert(text:find('[`Topic.title`](' .. uri .. '#2)', 1, true), text)
    assert(text:find('@see `absent_name` # Other package', 1, true), text)
    assert(text:find('@see `:help autocmd-groups`', 1, true), text)
    assert(not text:find('~absent_name~', 1, true))
    assert(not text:find('lua://absent_name', 1, true))
end)

TEST_FRAME([[
---@see missing
---@overload fun(n: integer)
---@param n string
local function show(n) end

<?show?>('hi')
]], function (marks, uri)
    local text = assert(ls.feature.hover(uri, marks['?'][1][1] + 1)).value
    local _, occurrences = text:gsub('@see `missing`', '')
    lt.assertEquals(occurrences, 1, text)
end)

TEST_FRAME([[
---@class Duplicate
local A = {}

---@class Duplicate
local B = {}

---@see
---@seeAlso ignored
---@see Duplicate
local function <?show?>() end
]], function (marks, uri)
    local text = assert(ls.feature.hover(uri, marks['?'][1][1] + 1)).value
    assert(text:find('@see `Duplicate`', 1, true), text)
    assert(not text:find('ignored', 1, true))
    assert(not text:find('](', 1, true))
end)

TEST_HOVER([[
---@class Payload<T>
---@field value T
---@class Tagged
---@field tag string
---@type Payload<integer> & Tagged
local <?item?>
]], {
    'local item: Payload<integer> & Tagged',
    '(class) Payload<integer> & Tagged {\n    tag: string,\n    value: integer,\n}',
})

TEST_FRAME([[
---@class RowBase
---@field private hidden boolean
---@class Row: RowBase
---@field name string
local Row = {}
---@generic T
---@param value T
---@return T
local function identity(value) return value end
local <?alias?> = Row
local <?copy?> = identity(alias)
print(<?copy?>.name)
]], function (marks, uri)
    for index, name in ipairs { 'alias', 'copy', 'copy' } do
        local hover = assert(ls.feature.hover(uri, marks['?'][index][1]))
        lt.assertEquals(hover.items[1].label, 'local ' .. name .. ': Row')
        assert(hover.items[2].label:find('name: string', 1, true))
        assert(not hover.items[2].label:find('hidden', 1, true))
    end
end)
