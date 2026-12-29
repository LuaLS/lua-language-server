TEST_FRAME('', function (_, uri, scope)
    scope:buildRoots({})
    local root = scope.roots[1]
    local lib = assert(scope.roots[3])
    local source = lib.uri / 'geometry.lua'
    local other = lib.uri / 'ui' / 'geometry.lua'
    root.uriSet[uri] = true
    lib.uriSet[source] = true
    lib.uriSet[other] = true
    local text = [[
---@meta
---@class Point
---@field x integer
---@class(local) State<T>
---@field value T
---@alias(local) Private string
]]
    local module <close> = ls.file.setServerText(source, text)
    local extra <close> = ls.file.setServerText(other, [[
---@class(local) State<T>
---@field value boolean
]])
    assert(scope:awaitSnapshot(source))
    assert(scope:awaitSnapshot(other))
    local code = [[
---@import Base 'geometry.lua' { State as Pos }
---@import Base as b
---@type Pos<string>
local p
---@type b.Point
local pt
local a = p.value
local n = pt.x
]]
    local user <close> = ls.file.setServerText(uri, code)
    assert(scope:awaitSnapshot(uri))
    local function hover(needle, match) ---@async
        local offset = assert(code:find(needle, 1, true))
        local label = assert(ls.feature.hover(uri, offset)).value
        assert(label:find(match, 1, true), label)
    end
    hover('a =', 'a: string')
    hover('n =', 'n: integer')
    local function target(needle, match) ---@async
        local definitions = ls.feature.definition(uri, assert(code:find(needle, 1, true)))
        lt.assertEquals(#definitions, 1, needle)
        lt.assertEquals(definitions[1].uri, source)
        lt.assertEquals(definitions[1].range[1], match and assert(text:find(match, 1, true)) - 1 or 0)
    end
    target('State as', 'State<T>')
    target('Pos }', 'State<T>')
    target('Pos<string>', 'State<T>')
    target('b.Point', 'Point')
    target('geometry.lua')
    hover('State as', 'State')
    local references = ls.feature.references(uri, assert(code:find('Pos<string>', 1, true)), true)
    lt.assertEquals(#references, 4, ls.inspect(references))
    local function rename(needle, name) ---@async
        local ast = assert(scope.vm.files[uri])
        local target = assert(ls.feature.rename.target(scope, ast, code, assert(code:find(needle, 1, true))))
        return ls.feature.rename.locations(scope, uri, target, name, ls.task.create())
    end
    local edits = assert(rename('Pos<string>', 'Position'))
    lt.assertEquals(#edits, 2)
    for _, edit in ipairs(edits) do
        lt.assertEquals(edit.uri, uri)
        lt.assertEquals(code:sub(edit.range[1] + 1, edit.range[2]), 'Pos')
    end
    assert(not rename('State as', 'OtherState'))
    lt.assertEquals(#assert(rename('b\n---@type', 'geom')), 2)
    module:setServerText((text:gsub('x integer', 'x string')))
    assert(scope:awaitSnapshot(source))
    hover('n =', 'n: string')
    local function candidates(line, expected, absent) ---@async
        user:setServerText(line)
        assert(scope:awaitSnapshot(uri))
        local found = {}
        for _, item in ipairs(ls.feature.completion(uri, #line)) do found[item.label] = true end
        assert(found[expected], line .. ' -> ' .. ls.inspect(found))
        if absent then assert(not found[absent], absent) end
    end
    candidates('---@import Ba', 'Base')
    candidates("---@import Base 'ui/g", 'ui/geometry.lua')
    candidates("---@import Base 'geometry.lua' { St", 'State')
    candidates('---@import Base { ', 'Point', 'State')
    candidates('---@import Base as b\n---@type b.', 'b.Point', 'b.Private')
    candidates("---@import 'geo", 'geometry')
    candidates("---@import 'geometry' { Pri", 'Private')
    local function diagnostics(line) ---@async
        user:setServerText(line)
        assert(scope:awaitSnapshot(uri))
        local found = {}
        for _, issue in ipairs(ls.feature.diagnostic(uri)) do
            if issue.code == 'cats-undefined-name' or issue.code == 'cats-type-argument-count' then
                found[#found+1] = line:sub(issue.start + 1, issue.finish)
            end
        end
        return found
    end
    lt.assertEquals(diagnostics("---@import Base { State }"), { 'State' })
    lt.assertEquals(diagnostics("---@import Base 'geometry.lua' { State as S }\n---@type S<number>\nlocal v"), {})
    lt.assertEquals(diagnostics("---@import Base 'geometry.lua' as *\n---@type Private\nlocal v"), { 'Private' })
    lt.assertEquals(diagnostics("---@import Base 'bad/geometry.lua' { Point }"), { 'Point' })
    lt.assertEquals(diagnostics("---@import Base as geo\n---@type geo.Missing\nlocal v"), { 'geo.Missing' })
    lt.assertEquals(diagnostics("---@import 'geometry' { Private }\n---@type Private\nlocal v"), {})
    local second = [[
---@import Base 'ui/geometry.lua' { State as Selected }
---@type Selected<string>
local item
local value = item.value
]]
    user:setServerText(second)
    assert(scope:awaitSnapshot(uri))
    local value = assert(ls.feature.hover(uri, assert(second:find('value =', 1, true))))
    assert(value.value:find('value: boolean', 1, true), value.value)
    local sibling = root.uri / 'local_types.lua'
    root.uriSet[sibling] = true
    local original = [[
---@class(local) Entry
---@class Tag
]]
    local siblingFile <close> = ls.file.setServerText(sibling, original)
    assert(scope:awaitSnapshot(sibling))
    code = [[
---@import 'local_types' { Entry as Row }
---@import 'local_types' as data
---@type Row, data.Tag
local row, tag
]]
    user:setServerText(code)
    assert(scope:awaitSnapshot(uri))
    local renameEntry = assert(rename('Entry as', 'Record'))
    lt.assertEquals(#renameEntry, 2)
    for _, edit in ipairs(renameEntry) do
        local content = edit.uri == sibling and original or code
        lt.assertEquals(content:sub(edit.range[1] + 1, edit.range[2]), 'Entry')
    end
    local renameTag = assert(rename('Tag', 'Label'))
    lt.assertEquals(#renameTag, 2)
    for _, edit in ipairs(renameTag) do
        local content = edit.uri == sibling and original or code
        lt.assertEquals(content:sub(edit.range[1] + 1, edit.range[2]), 'Tag')
    end
    scope.vm:publish(sibling, nil)
    scope.vm:publish(source, nil)
    scope.vm:publish(other, nil)
    scope.vm:flushPublications()
    scope.roots = {}
end, {
    ['Lua.workspace.library'] = { Base = '../../test/feature/diagnostic' },
    ['Lua.workspace.imports'] = {},
})
