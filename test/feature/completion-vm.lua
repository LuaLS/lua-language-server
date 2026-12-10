---@diagnostic disable: await-in-sync

TEST_FRAME([[
collectgarbage('<??>')
collectgarbage(<??>)
io.open('file', <??>)
io.read(<??>)
io.read('l', '<??>')
io.close(nil, <??>)
io.close(1, <??>)
local value = type()
if value == <??> then end
if type(false) == '<??>' then end
if type(arg) == '<??>' then end
if type(arg) == <??> then end
if type() == <??> then end
local xpcal
xpcal<??>
local utf8Pattern = utf8.charpat<??>
]], function (marks, uri, scope)
    scope:buildRoots({})
    local metaRoot
    for _, root in ipairs(scope.roots) do
        if root.kind == 'meta' then
            metaRoot = root
        end
    end
    assert(metaRoot)
    local metaFiles = {}
    local metaUris = {
        metaRoot.uri / 'basic.lua',
        metaRoot.uri / 'io.lua',
        metaRoot.uri / 'utf8.lua',
    }
    for _, metaUri in ipairs(metaUris) do
        local content = assert(ls.afs.read(metaUri))
        metaFiles[#metaFiles+1] = ls.file.setServerText(metaUri, content)
        metaRoot.uriSet[metaUri] = true
        assert(scope:awaitSnapshot(metaUri))
    end
    for index, expected in ipairs({ "'collect'", '"collect"', '"r"', '"l"', "'l'" }) do
        local found = false
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][index][1])) do
            if item.kind == ls.spec.CompletionItemKind.EnumMember and item.label == expected then
                found = true
            end
        end
        assert(found, 'missing standard library enum ' .. expected)
    end
    for index = 6, 7 do
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][index][1])) do
            assert(item.kind ~= ls.spec.CompletionItemKind.EnumMember)
        end
    end
    local expectedTypes = { '"string"', "'string'", "'string'", '"string"', '"string"' }
    for index, expected in ipairs(expectedTypes) do
        local found = false
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][index + 7][1])) do
            if item.kind == ls.spec.CompletionItemKind.EnumMember and item.label == expected then
                found = true
            end
        end
        assert(found, 'missing type comparison enum ' .. expected)
    end
    local functionCandidates = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][13][1])) do
        if item.label:sub(1, 7) == 'xpcall(' and item.label ~= 'xpcall()' then
            functionCandidates[item.kind] = item
        end
    end
    local functionItem = functionCandidates[ls.spec.CompletionItemKind.Function]
    local snippetItem = functionCandidates[ls.spec.CompletionItemKind.Snippet]
    assert(functionItem and functionItem.insertText == 'xpcall')
    assert(snippetItem and snippetItem.insertTextFormat == 2)
    assert(snippetItem.insertText:find('${1:', 1, true))
    local charpattern
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][14][1])) do
        if item.label == 'charpattern' then
            charpattern = item
        end
    end
    assert(charpattern)
    assert(charpattern.detail == 'string')
    local charpatternDocumentation = charpattern.documentation
    assert(type(charpatternDocumentation) == 'string'
        and charpatternDocumentation:find('---utf8.charpattern', 1, true)
        and charpatternDocumentation:find('---@field charpattern string', 1, true))
    for _, file in ipairs(metaFiles) do
        scope.vm:publish(file.uri, nil)
        metaRoot.uriSet[file.uri] = nil
        file:remove()
    end
    scope.vm:flushPublications()
    scope.roots = {}
end, { ['Lua.completion.callSnippet'] = 'Both' })

TEST_FRAME([[
require '<??>'
require('pack<??>Old')
require 'other<??>'
]], function (marks, uri, scope)
    scope:buildRoots({})
    local workspace, meta = scope.roots[1], scope.roots[2]
    local packageUri = meta.uri / 'package.lua'
    local packageFile <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    assert(scope:awaitSnapshot(packageUri))
    local direct = workspace.uri / 'pack.lua'
    local nested = workspace.uri / 'pack' / 'util.lua'
    local unrelated = workspace.uri / 'plain.lua'
    for _, moduleUri in ipairs { uri, direct, nested, unrelated } do
        workspace.uriSet[moduleUri] = true
    end

    for index, expected in ipairs { { 'pack', 'pack.util', 'plain' }, { 'pack', 'pack.util' }, {} } do
        local offset = marks['?'][index][1]
        local items = ls.feature.completion(uri, offset)
        local labels = {}
        for i, item in ipairs(items) do
            labels[i] = item.label
            lt.assertEquals(item.kind, ls.spec.CompletionItemKind.Module)
        end
        lt.assertEquals(labels, expected)
        if index == 2 then
            lt.assertEquals(items[1].detail, 'pack.lua')
            lt.assertEquals(items[1].documentation, {
                kind = 'markdown',
                value = '* [pack.lua]({}) （搜索路径：`?.lua`）' % { direct },
            })
            lt.assertEquals(items[1].textEdit, { start = offset - #'pack', finish = offset + #'Old', newText = 'pack' })
        end
    end
    scope.vm:publish(packageUri, nil)
    scope.roots = {}
end, {
    ['Lua.runtime.path'] = { '?.lua' },
    ['Lua.runtime.pathStrict'] = true,
})

TEST_FRAME([[
---@param x string
---| "选项1" # 注释1
---| "选项2" # 注释2
local function choose(x) end
choose(<??>)
]], function (marks, uri)
    local options = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            options[item.label] = item
        end
    end
    assert(options['"选项1"'] and options['"选项1"'].documentation == '注释1')
    assert(options['"选项2"'] and options['"选项2"'].documentation == '注释2')
end)

TEST_FRAME([[
---Type documentation.
---@class C
local C = {}
---Variable documentation.
---@type C
local vvv
vvv<??>
]], function (marks, uri)
    local variable
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'vvv' and item.kind == ls.spec.CompletionItemKind.Variable then
            variable = item
        end
    end
    assert(variable)
    assert(variable.detail == 'C')
    local documentation = variable.documentation
    assert(type(documentation) == 'string'
        and documentation:find('---Type documentation.', 1, true)
        and documentation:find('---Variable documentation.', 1, true),
        tostring(documentation))
end)

TEST_FRAME([[
---@param callback fun(x: number, y: number):string
local function run(callback) end
run(<??>)
]], function (marks, uri)
    local callback
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'fun(x: number, y: number):string'
        and item.kind == ls.spec.CompletionItemKind.Function then
            callback = item
        end
    end
    assert(callback)
    lt.assertEquals(callback.documentation, '```lua\nfunction (x, y)\n\t\nend\n```')
end)

TEST_FRAME([[
---@class Documented
---A comment users wrote.
---@field name string
local documented = {}
documented.na<??>
]], function (marks, uri)
    local name
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'name' then
            name = item
        end
    end
    assert(name)
    assert(name.detail == 'string')
    local nameDocumentation = name.documentation
    assert(type(nameDocumentation) == 'string'
        and nameDocumentation:find('---A comment users wrote.', 1, true)
        and nameDocumentation:find('---@field name string', 1, true))
end)

TEST_FRAME([[
---@class QuotedDocumented
---@field ['with quotes'] integer
local documented = {}
documented.<??>
]], function (marks, uri)
    local quotedField
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == "'with quotes'" then
            quotedField = item
        end
    end
    assert(quotedField and quotedField.detail == 'integer')
    local cursor = marks['?'][1][1]
    lt.assertEquals(quotedField.label, "'with quotes'")
    lt.assertEquals(quotedField.textEdit, {
        start = cursor,
        finish = cursor,
        newText = "['with quotes']",
    })
    lt.assertEquals(quotedField.additionalTextEdits, {
        { start = cursor - 1, finish = cursor, newText = '' },
    })
    local quotedDocumentation = quotedField.documentation
    assert(type(quotedDocumentation) == 'string'
        and quotedDocumentation:find("---@field ['with quotes'] integer", 1, true))
end)

TEST_FRAME([[
---Global description.
---@type string
globalText = ''
globalT<??>
]], function (marks, uri)
    local globalText
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'globalText' then
            globalText = item
        end
    end
    assert(globalText)
    assert(globalText.detail == 'string')
    local globalDocumentation = globalText.documentation
    assert(type(globalDocumentation) == 'string'
        and globalDocumentation:find('---Global description.', 1, true)
        and globalDocumentation:find('---@type string', 1, true))
end)

TEST_FRAME([[
---@overload fun(first: any, second: any)
---@param first any
function globalCompute(first) end
globalComp<??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = found[item.label] or {}
        found[item.label][item.kind] = true
    end
    local first = found['globalCompute(first)']
    local second = found['globalCompute(first, second)']
    assert(first and first[ls.spec.CompletionItemKind.Function] and first[ls.spec.CompletionItemKind.Snippet])
    assert(second and second[ls.spec.CompletionItemKind.Function] and second[ls.spec.CompletionItemKind.Snippet])
end, { ['Lua.completion.callSnippet'] = 'Both' })

TEST_FRAME([[
---@param value any
function globalFunction(value) end
global<??>
]], function (marks, uri)
    local functionItem
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'globalFunction(value)' or item.kind ~= ls.spec.CompletionItemKind.Snippet)
        if item.label == 'globalFunction()' then
            functionItem = item
        end
    end
    assert(functionItem)
    assert(type(functionItem.detail) == 'string')
    local documentation = functionItem.documentation
    assert(type(documentation) == 'string' and documentation:find('---@param value any', 1, true), tostring(documentation))
end, { ['Lua.completion.callSnippet'] = 'Disable' })

TEST_FRAME([[
--!include iolib
---@type iolib
local ioTable = {
    <??>
}
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = true
    end
    assert(found.stdin and found.stdout and found.stderr)
end)

TEST_FRAME([[
---@alias Choice 'alpha' | 'beta'
---@param ... Choice
local function choose(...) end
choose('alpha', '<??>')
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found["'alpha'"] and found["'beta'"])
end)

TEST_FRAME([[
---@param first number
---@vararg 'alpha' | 'beta'
local function choose(first, ...) end
choose(1, <??>)
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"alpha"'] and found['"beta"'])
end)

TEST_FRAME([[
---@alias Choice '"alpha"' | '"beta"'
---@param value Choice
local function use(value) end
use('<??>')
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(results[1].label, "'\"alpha\"'")
    lt.assertEquals(results[2].label, "'\"beta\"'")
    lt.assertEquals(results[1].textEdit.newText, '"alpha"')
end)

TEST_FRAME([[
---@class Emit
---@field on fun(self: Emit, event: string, callback: function)
---@field on fun(self: Emit, event: 'start', callback: fun(value: integer))
---@field on fun(self: Emit, event: 'stop', callback: fun(value: string))
local emit = {}
emit:on('<??>')
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found["'start'"] and found["'stop'"])
end)

TEST_FRAME([[
---@alias First
---| 'start'
---@alias Second
---| 'stop'
---@class Emit
---@field on fun(self: Emit, event: string, callback: function)
---@field on fun(self: Emit, event: First, callback: fun(value: integer))
---@field on fun(self: Emit, event: Second, callback: fun(value: string))
local emit = {}
emit:on('<??>')
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found["'start'"] and found["'stop'"])
end)

TEST_FRAME([[
---@param option 'alpha' | 'beta'
local function choose(option) end
choose('<??>')
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, "'alpha'")
    lt.assertEquals(results[2].label, "'beta'")
    lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.EnumMember)
    lt.assertEquals(results[2].kind, ls.spec.CompletionItemKind.EnumMember)
    for _, item in ipairs(results) do
        lt.assertEquals(item.textEdit.start, marks['?'][1][1])
        lt.assertEquals(item.textEdit.finish, marks['?'][1][1])
    end
end)

TEST_FRAME([[
---@alias EnumOption 'alpha' | 'beta'
---@param option EnumOption
local function choose(option) end
choose('a<??>xx')
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, "'alpha'")
    lt.assertEquals(results[1].textEdit, {
        start = marks['?'][1][1] - 1,
        finish = marks['?'][1][1] + 2,
        newText = 'alpha',
    })
end)

TEST_FRAME([[
local object = {}
---@type fun(self: table, option: 'alpha' | 'beta')
object.choose = function(self, option) end
object:choose("<??>")
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, '"alpha"')
    lt.assertEquals(results[2].label, '"beta"')
end)

TEST_FRAME([=[
---@param option "a'b" | "a\\b"
local function choose(option) end
choose('<??>')
]=], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].textEdit.newText, "a\\'b")
    lt.assertEquals(results[2].textEdit.newText, 'a\\\\b')
end)

TEST_FRAME([[
---@param option string
local function choose(option) end
choose('<??>')
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 0)
end)

TEST_FRAME([[
---@param option 'alpha' | 'beta'
local function choose(option) end
choose('alpha')
]], function (_, uri)
    local scope = assert(ls.scope.find(uri))
    local text = scope:getDocument(uri).text
    local cursor = assert(text:find("alpha')", 1, true)) + 2
    local results = ls.feature.completion(uri, cursor)
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, "'alpha'")
end)

TEST_FRAME([[
---@param option 'alpha' | 'beta'
local function choose(option) end
choose('<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].textEdit.newText, "alpha'")
end)

TEST_FRAME([[
local object = {}
---@param option 'alpha' | 'beta'
function object:choose(option) end
object:choose('<??>')
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, "'alpha'")
    lt.assertEquals(results[2].label, "'beta'")
end)

TEST_FRAME([[
---@overload fun(tag: 'one', option: 'alpha')
---@overload fun(tag: 'two', option: 'beta')
local function choose(tag, option) end
choose('one', '<??>')
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, "'alpha'")
end)

TEST_FRAME([[
---@param option 'alpha' | 'beta'
local function choose(option) end
choose(<??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"alpha"'] and found['"beta"'])
end)

TEST_FRAME([[
---@param prefix integer
---@param option 'alpha' | 'beta'
local function choose(prefix, option) end
choose(1, <??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = item.textEdit
        end
    end
    lt.assertEquals(found['"alpha"'], {
        start = marks['?'][1][1],
        finish = marks['?'][1][1],
        newText = '"alpha"',
    })
    assert(found['"beta"'])
end)

TEST_FRAME([[
---@param option 'alpha' | 'beta'
local function choose(option) end
choose(other(<??>))
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.kind ~= ls.spec.CompletionItemKind.EnumMember)
    end
end)

TEST_FRAME([[
---@param option 'alpha' | 'beta'
local function choose(option) end
choose('a<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, "'alpha'")
end)

TEST_FRAME([=[
---@param option "a'b"
local function choose(option) end
choose('a\'<??>b')
]=], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, "'a\\'b'")
end)

TEST_FRAME([[
---@param option 'alpha' | 'beta'
local function choose(option) end
choose('alpha'<??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.kind ~= ls.spec.CompletionItemKind.EnumMember)
    end
end)

TEST_FRAME([[
---@type 'alpha' | 'beta'
local value
value = '<??>'
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, "'alpha'")
    lt.assertEquals(results[2].label, "'beta'")
end)

TEST_FRAME([[
---@type 'alpha' | 'beta'
local value
print(value == '<??>')
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, "'alpha'")
    lt.assertEquals(results[2].label, "'beta'")
end)

TEST_FRAME([[
---@type 'alpha' | 'beta'
local value
value = <??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"alpha"'] and found['"beta"'])
end)

TEST_FRAME([[
---@type 'alpha' | 'beta'
local value
print(value == <??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"alpha"'] and found['"beta"'])
end)

TEST_FRAME([[
---@type 'alpha' | 'beta'
local value
print(value == <??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"alpha"'] and found['"beta"'])
end)

TEST_FRAME([[
---@type { choice: 'alpha' | 'beta' }
local object
object.choice = '<??>'
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, "'alpha'")
    lt.assertEquals(results[2].label, "'beta'")
end)

TEST_FRAME([[
---@type table<string, 'alpha' | 'beta'>
local object
object['choice'] = <??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"alpha"'] and found['"beta"'])
end)

TEST_FRAME([[
---@type table<string, integer>
local values = {
    a = 1,
    b = 2,
    c = 3,
}
values.<??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'a' or item.label == 'b' or item.label == 'c' then
            assert(item.kind == ls.spec.CompletionItemKind.Field)
            found[item.label] = true
        end
    end
    assert(found.a and found.b and found.c)
end)

TEST_FRAME([[
---@type table<'foo' | 'bar', 'red' | 'blue'>
local object
object.foo = <??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"red"'] and found['"blue"'])
end)

TEST_FRAME([[
---@type table<'foo' | 'bar', 'red' | 'blue'>
local object
object['foo'] = <??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"red"'] and found['"blue"'])
end)

TEST_FRAME([[
---@type 'alpha' | 'beta'
local first
---@type 'other'
local second
first, second = '', '<??>'
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, "'other'")
end)

TEST_FRAME([[
---@type 'alpha' | 'beta'
local value
print('' .. '<??>', value)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 0)
end)

TEST_FRAME([[
---@type 'alpha' | 'beta'
local value = <??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"alpha"'] and found['"beta"'])
end)

TEST_FRAME([[
---@type ('alpha' | 'beta')[]
local values = { '<??>' }
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, "'alpha'")
    lt.assertEquals(results[2].label, "'beta'")
end)

TEST_FRAME([[
---@type ['alpha', 'beta']
local values = { 'x', '<??>' }
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, "'beta'")
end)

TEST_FRAME([[
---@type { choice: 'alpha' | 'beta' }
local values = { choice = '<??>' }
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, "'alpha'")
    lt.assertEquals(results[2].label, "'beta'")
end)

TEST_FRAME([[
---@param values ('alpha' | 'beta')[]
local function choose(values) end
choose({ '<??>' })
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, "'alpha'")
    lt.assertEquals(results[2].label, "'beta'")
end)

TEST_FRAME([[
---@type ('alpha' | 'beta')[]
local values = { <??> }
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"alpha"'] and found['"beta"'])
end)

TEST_FRAME([[
---@type ['alpha', 'beta']
local values = { 'other', <??> }
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"beta"'] and not found['"alpha"'])
end)

TEST_FRAME([[
---@param values ('alpha' | 'beta')[]
local function choose(values) end
choose({ <??> })
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"alpha"'] and found['"beta"'])
end)

TEST_FRAME([[
---@type { nested: { choice: 'alpha' | 'beta' } }
local value = { nested = { choice = '<??>' } }
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, "'alpha'")
    lt.assertEquals(results[2].label, "'beta'")
end)

TEST_FRAME([[
---@type { choice: 'alpha' | 'beta' }
local value = { choice = <??> }
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"alpha"'] and found['"beta"'])
end)

TEST_FRAME([[
---@type table<string, 'alpha' | 'beta'>
local value = { ['choice'] = <??> }
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"alpha"'] and found['"beta"'])
end)

TEST_FRAME([[
---@type { nested: { choice: 'alpha' | 'beta' } }
local value = { nested = { choice = <??> } }
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"alpha"'] and found['"beta"'])
end)

TEST_FRAME([[
---@param values { choice: 'alpha' | 'beta' }
local function choose(values) end
choose({ choice = <??> })
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"alpha"'] and found['"beta"'])
end)

TEST_FRAME([[
---@overload fun(tag: 'one', values: { choice: 'alpha' })
---@overload fun(tag: 'two', values: { choice: 'beta' })
local function choose(tag, values) end
choose('one', { choice = <??> })
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"alpha"'] and not found['"beta"'])
end)

TEST_FRAME([[
---@class EnumClass
---@field choice 'alpha' | 'beta'
---@type EnumClass
local value = { choice = '<??>
}
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, "'alpha'")
    lt.assertEquals(results[2].label, "'beta'")
end)

TEST_FRAME([[
---@type `CONST.X` | `CONST.Y`
local value
if value == <??> then end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['CONST.X'] and found['CONST.Y'])
end)

TEST_FRAME([[
---@param value `CONST.X` | `CONST.Y`
local function use(value) end
use(<??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = item.textEdit.newText
        end
    end
    lt.assertEquals(found['CONST.X'], 'CONST.X')
    lt.assertEquals(found['CONST.Y'], 'CONST.Y')
end)

TEST_FRAME([[
---@alias Options `CONST.X` | `CONST.Y`
---@type Options
local value
if value == <??> then end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['CONST.X'] and found['CONST.Y'])
end)

TEST_FRAME([[
---@type `CONST.X` | `CONST.Y`
local value
if value == CON<??> then end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = item.textEdit
        end
    end
    lt.assertEquals(found['CONST.X'], {
        start = marks['?'][1][1] - 3,
        finish = marks['?'][1][1],
        newText = 'CONST.X',
    })
    assert(found['CONST.Y'])
end)

TEST_FRAME([[
---@param value `CONST.X` | 'alpha'
local function use(value) end
use('<??>')
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, "'alpha'")
end)

TEST_FRAME([[
---@param value `CONST.X` | `CONST.Y`
local function use(value) end
use(CON<??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = item.textEdit.newText
        end
    end
    lt.assertEquals(found['CONST.X'], 'CONST.X')
    lt.assertEquals(found['CONST.Y'], 'CONST.Y')
end)

TEST_FRAME([[
---@generic T
---@param value `T`
local function use(value) end
use(<??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.label ~= 'T' or item.kind ~= ls.spec.CompletionItemKind.EnumMember)
    end
end)

TEST_FRAME([[
---@generic T
---@param value `T` | 'default'
local function use(value) end
use(<??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.label ~= 'T' or item.kind ~= ls.spec.CompletionItemKind.EnumMember)
    end
end)

TEST_FRAME([[
---@type fun<T>(value: `T` | 'default')
local use
use(<??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.label ~= 'T' or item.kind ~= ls.spec.CompletionItemKind.EnumMember)
    end
end)

TEST_FRAME([[
---@alias Options<T> `T` | 'default'
---@type Options<string>
local value
if value == <??> then end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.label ~= 'T' or item.kind ~= ls.spec.CompletionItemKind.EnumMember)
    end
end)

TEST_FRAME([[
---@type `CONST.X` | `CONST.Y`
local value
value = <??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['CONST.X'] and found['CONST.Y'])
end)

TEST_FRAME([[
---@type `CONST.X` | `CONST.Y`
local value
value = CON<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['CONST.X'] and found['CONST.Y'])
end)

TEST_FRAME([[
---@generic T
---@param values { value: `T` | 'default' }
local function use(values) end
use({ value = <??> })
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.label ~= 'T' or item.kind ~= ls.spec.CompletionItemKind.EnumMember)
    end
end)

TEST_FRAME([[
---@param value `CONST.X` | `CONST.Y`
local function use(value) end
use(CO<??>)
]], function (marks, uri, scope)
    local initial = ls.feature.completion(uri, marks['?'][1][1])
    local text, updatedMarks = test.catch([[
---@param value `CONST.Z`
local function use(value) end
use(CO<??>)
]], '?')
    local file = assert(ls.file.get(uri))
    file:setServerText(text)
    assert(scope:awaitSnapshot(uri))
    local updated = ls.feature.completion(uri, updatedMarks['?'][1][1])
    local function labels(items)
        local found = {}
        for _, item in ipairs(items) do
            if item.kind == ls.spec.CompletionItemKind.EnumMember then
                found[item.label] = true
            end
        end
        return found
    end
    local before, after = labels(initial), labels(updated)
    assert(before['CONST.X'] and before['CONST.Y'])
    assert(after['CONST.Z'] and not after['CONST.X'] and not after['CONST.Y'])
end)

TEST_FRAME([[
---@alias EnumConstraint 'alpha' | 'beta'
---@generic T: EnumConstraint
---@param value T
local function use(value) end
use('<??>')
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, "'alpha'")
    lt.assertEquals(results[2].label, "'beta'")
end)

TEST_FRAME([[
---@alias EnumConstraint 'alpha' | 'beta'
---@generic T: EnumConstraint
---@param value T
local function use(value) end
use '<??>'
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, "'alpha'")
    lt.assertEquals(results[2].label, "'beta'")
end)

TEST_FRAME([[
---@generic T
---@param value T
local function use(value) end
use('<??>')
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 0)
end)

TEST_FRAME([[
---@alias Options string | 'alpha' | 'beta'
---@param values Options[]
local function use(values) end
use({ '<??>' })
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, "'alpha'")
    lt.assertEquals(results[2].label, "'beta'")
end)

TEST_FRAME([[
---@type ['alpha', 'beta', 'gamma']
local values = { unknown, other, <??> }
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"gamma"'] and not found['"alpha"'] and not found['"beta"'])
end)

TEST_FRAME([[
---@type ['alpha', 'beta']
local values = { 'alpha', <??> }
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['"beta"'] and not found['"alpha"'])
end)

TEST_FRAME([[
---@type `CONST.X` | `CONST.Y`
local value
if value == CONST.<??> then end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['CONST.X'] and found['CONST.Y'])
end)

TEST_FRAME([[
---@param value `CONST.X` | `CONST.Y`
local function use(value) end
use(CONST.X<??>YZ)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = item.textEdit
        end
    end
    lt.assertEquals(found['CONST.X'], {
        start = marks['?'][1][1] - 7,
        finish = marks['?'][1][1] + 2,
        newText = 'CONST.X',
    })
    lt.assertEquals(found['CONST.Y'], nil)
end)

TEST_FRAME([[
---@type `CONST.X` | `CONST.Y`
local value
value = CONST.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = true
        end
    end
    assert(found['CONST.X'] and found['CONST.Y'])
end)

TEST_FRAME([[
---@param value string | 'alpha' | 'beta'
local function use(value) end
use("<??>")
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, '"alpha"')
    lt.assertEquals(results[2].label, '"beta"')
end)

TEST_FRAME([[
---@param value string | 'alpha' | 'beta'
local function use(value) end
use('a<??>')
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, "'alpha'")
end)

TEST_FRAME([[
---@alias Options 'alpha' | 'beta'
---@type Options
local value = 'a<??>'
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, "'alpha'")
end)

TEST_FRAME([[
---@cl<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.label == 'class' and item.kind == ls.spec.CompletionItemKind.Event then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
local function run()
    ---@t<??>
end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.label == 'type' and item.kind == ls.spec.CompletionItemKind.Event then
            found = true
            lt.assertEquals(item.textEdit, {
                start = marks['?'][1][1] - 1,
                finish = marks['?'][1][1],
                newText = 'type',
            })
        end
    end
    assert(found)
end)

TEST_FRAME([[
-- @cl<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 0)
end)

TEST_FRAME([[
---@param class<??> string
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.kind ~= ls.spec.CompletionItemKind.Event)
    end
end)

TEST_FRAME([[
---@cl<??>ass
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].textEdit, {
        start = marks['?'][1][1] - 2,
        finish = marks['?'][1][1] + 3,
        newText = 'class',
    })
end)

TEST_FRAME([[
---@class Candidate
---@alias CandidateAlias Candidate
---@see Can<??>didate
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = item
    end
    assert(found.Candidate and found.CandidateAlias)
    lt.assertEquals(found.Candidate.textEdit, {
        start = marks['?'][1][1] - 3,
        finish = marks['?'][1][1] + 6,
        newText = 'Candidate',
    })
end)

TEST_FRAME([[
---@class Candidate
---@field first integer
---@field next fun()
---@alias CandidateAlias Candidate
---@see CandidateAlias.f<??>irst
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = item
    end
    assert(found.first and not found.next)
    lt.assertEquals(found.first.textEdit, {
        start = marks['?'][1][1] - 1,
        finish = marks['?'][1][1] + 4,
        newText = 'first',
    })
end)

TEST_FRAME([[
---@class First
local first = {}
function first:alpha() end
---@class Second
local second = {}
function second:beta() end
---@see First.<??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = true
    end
    assert(found.alpha and not found.beta)
end)

TEST_FRAME([[
---@class Candidate
local proto = {}
function proto:run() end
---@see Candidate.r<??>
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'run' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@see SharedAlias.<??>
]], function (marks, uri, scope)
    local other = scope.uri / 'completion-see-types.lua'
    local file <close> = ls.file.setServerText(other, [[
---@class SharedSee
---@field first integer
---@alias SharedAlias SharedSee
]])
    assert(scope:awaitSnapshot(other))
    local function has(name)
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.label == name then
                return true
            end
        end
        return false
    end
    assert(has('first') and not has('second'))
    file:setServerText([[
---@class SharedSee
---@field second string
---@alias SharedAlias SharedSee
]])
    assert(scope:awaitSnapshot(other))
    assert(has('second') and not has('first'))
end)

TEST_FRAME([[
---@class LocalType
---@class(local) HiddenType
---@see Local<??>
]], function (marks, uri, scope)
    local other = scope.uri / 'completion-see-private.lua'
    local file <close> = ls.file.setServerText(other, [[
---@class(local) LocalPrivate
---@class LocalPublic
]])
    assert(scope:awaitSnapshot(other))
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = true
    end
    assert(found.LocalType and found.LocalPublic and not found.LocalPrivate)
end)

TEST_FRAME([[
---@class Parent
---@field inherited integer
---@class Child: Parent
---@field own string
---@see Child.<??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = true
    end
    assert(found.inherited and found.own)
end)

TEST_FRAME([[
local original = _ENV
_ENV = {}
_ENV = original
SharedCandidate = 1
---@cast Shared<??> integer
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'SharedCandidate' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
GlobalCandidate = 1
local localCandidate = 2
---@cast lo<??>calCandidate integer
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = item
    end
    assert(found.localCandidate, 'localCandidate missing')
    lt.assertEquals(found.localCandidate.textEdit, {
        start = marks['?'][1][1] - 2,
        finish = marks['?'][1][1] + 12,
        newText = 'localCandidate',
    })
end)

TEST_FRAME([[
local function cast(parameterCandidate)
    ---@cast param<??>eterCandidate integer
end
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = item
    end
    assert(found.parameterCandidate)
    lt.assertEquals(found.parameterCandidate.textEdit, {
        start = marks['?'][1][1] - 5,
        finish = marks['?'][1][1] + 13,
        newText = 'parameterCandidate',
    })
end)

TEST_FRAME([[
GlobalCandidate = 1
local localCandidate = 2
---@cast <??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = true
    end
    assert(found.localCandidate and found.GlobalCandidate)
end)

TEST_FRAME([[
local _ENV = {}
old = 1
_ENV = {}
---@cast old<??> integer
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'old')
    end
end)

TEST_FRAME([[
local _ENV = {}
new = 2
---@cast new<??> integer
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'new' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
local old = {}
local _ENV = old
local x = 1
_ENV = { new = 2 }
---@cast new<??> integer
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'new' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
local _ENV = { old = 1 }
_ENV = { new = 2 }
---@cast n<??> integer
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = true
    end
    assert(found.new and not found.old)
end)

TEST_FRAME([[
local _ENV = { localGlobal = 1 }
---@cast localG<??> integer
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'localGlobal' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
GlobalCandidate = 1
local _ENV = {}
---@cast Global<??> integer
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'GlobalCandidate')
    end
end)

TEST_FRAME([[
GlobalCandidate = 1
local GlobalCandidate = 2
---@cast Global<??> integer
]], function (marks, uri)
    local count = 0
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'GlobalCandidate' then
            count = count + 1
        end
    end
    lt.assertEquals(count, 1)
end)

TEST_FRAME([[
local obj = { nested = { alpha = 1, beta = 2 } }
---@cast obj.nested.al<??>pha integer
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = item
    end
    assert(found.alpha and not found.beta)
end)

TEST_FRAME([[
local target = { nested = { alpha = 1 } }
local other = { nested = { beta = 2 } }
---@cast target.nested.<??> integer
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = true
    end
    assert(found.alpha and not found.beta)
end)

TEST_FRAME([[
---@type { alpha: integer, beta: integer }
local obj
---@cast obj['al<??>pha'] integer
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = item
    end
    assert(found.alpha and not found.beta)
    lt.assertEquals(found.alpha.textEdit, {
        start = marks['?'][1][1] - 2,
        finish = marks['?'][1][1] + 3,
        newText = 'alpha',
    })
end)

TEST_FRAME([[
local obj = { nested = { alpha = 1, beta = 2 } }
---@cast obj.nested['al<??>pha'] integer
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = item
    end
    assert(found.alpha and not found.beta)
    lt.assertEquals(found.alpha.textEdit, {
        start = marks['?'][1][1] - 2,
        finish = marks['?'][1][1] + 3,
        newText = 'alpha',
    })
end)

TEST_FRAME([[
local obj = { nested = { alpha = 1, beta = 2 } }
---@cast obj['nested'].al<??>pha integer
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = item
    end
    assert(found.alpha and not found.beta)
end)

TEST_FRAME([[
local object = { nested = { alpha = 1, beta = 2 } }
local key = 'nested'
---@cast object[key].al<??>pha integer
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = item
    end
    assert(found.alpha and not found.beta)
    lt.assertEquals(found.alpha.textEdit, {
        start = marks['?'][1][1] - 2,
        finish = marks['?'][1][1] + 3,
        newText = 'alpha',
    })
end)

TEST_FRAME([[
local object = { nested = { alpha = 1, beta = 2 } }
---@cast object['nested']['al<??>pha'] integer
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = item
    end
    assert(found.alpha and not found.beta)
end)

TEST_FRAME([[
local object = { nested = { alpha = 1 } }
local key = 'nested'
---@cast object[ key ].al<??>pha integer
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Field and item.label == 'alpha' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@type integer
local candidate = 1
---@cast candidate <??>
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'candidate')
    end
end)

TEST_FRAME([[
---@class Candidate
---@class Child: Can<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.label == 'Candidate' and item.kind == ls.spec.CompletionItemKind.Class then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@class Candidate
---@class Candidate: Can<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.label ~= 'Candidate')
    end
end)

TEST_FRAME([[
---@alias Candidate string
---@type Can<??>didate
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, 'Candidate')
    lt.assertEquals(results[1].textEdit, {
        start = marks['?'][1][1] - 3,
        finish = marks['?'][1][1] + 6,
        newText = 'Candidate',
    })
end)

TEST_FRAME([[
---@class TypeClass
---@alias TypeAlias string
---@type Type<??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Class then
            found[item.label] = true
        end
    end
    assert(found.TypeClass and found.TypeAlias)
end)

TEST_FRAME([[
---@class Package.Type
---@type Package.<??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = item
    end
    assert(found['Package.Type'])
    lt.assertEquals(found['Package.Type'].textEdit, {
        start = marks['?'][1][1] - #'Package.',
        finish = marks['?'][1][1],
        newText = 'Package.Type',
    })
end)

TEST_FRAME([[
---@class ZedType
---@type MissingType | Ze<??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = item
    end
    assert(found.ZedType)
    lt.assertEquals(found.ZedType.textEdit, {
        start = marks['?'][1][1] - 2,
        finish = marks['?'][1][1],
        newText = 'ZedType',
    })
end)

TEST_FRAME([[
---@type Shared<??>
]], function (marks, uri, scope)
    local other = scope.uri / 'completion-types.lua'
    local file <close> = ls.file.setServerText(other, [[
---@class SharedType
---@class(local) SharedPrivate
]])
    assert(scope:awaitSnapshot(other))
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        found[item.label] = true
    end
    assert(found.SharedType and not found.SharedPrivate)
    file:setServerText('---@class SharedUpdated\n')
    assert(scope:awaitSnapshot(other))
    results = ls.feature.completion(uri, marks['?'][1][1])
    found = {}
    for _, item in ipairs(results) do
        found[item.label] = true
    end
    assert(found.SharedUpdated and not found.SharedType)
end)

TEST_FRAME([[
---@class(local) Candidate
---@type Can<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.label == 'Candidate' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@class Visible
---@class Child: Missing, Vis<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.label == 'Visible' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@class Visible
---@class Child: Visible<Vis<??>>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.label == 'Visible' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@class Visible
---@class Child: Visible # Vis<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.label ~= 'Visible')
    end
end)

TEST_FRAME([[
---@class Candidate
---@type Missing | Can<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.label == 'Candidate' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@class Candidate
---@param value Can<??>
local function use(value) end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.label == 'Candidate' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@class Candidate
---@param value 'Ca<??>'
local function use(value) end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.label ~= 'Candidate')
    end
end)

TEST_FRAME([[
---@class Candidate
---@param value 'alpha' | Can<??>
local function use(value) end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.label == 'Candidate' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@param a<??>
local function use(alpha, beta) end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.label == 'alpha' and item.kind == ls.spec.CompletionItemKind.Interface then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@param <??>
local function use(alpha, beta, ...) end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Interface then
            found[item.label] = true
        end
    end
    assert(found.alpha and found.beta and found['...'])
end)

TEST_FRAME([[
---@param a<??>
local function use(alpha, beta) end
local function other(another) end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        found[item.label] = true
    end
    assert(found.alpha and not found.another)
end)

TEST_FRAME([[
---@param <??>
local function use(alpha, beta, ...) end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local snippet
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Snippet then
            snippet = item
        end
    end
    assert(snippet)
    lt.assertEquals(snippet.label, 'alpha, beta, ...')
    lt.assertEquals(snippet.insertText, 'alpha ${1:any}\n---@param beta ${2:any}\n---@param ... ${3:any}')
end)

TEST_FRAME([[
---@param <??>
function object:use(alpha) end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Interface then
            found[item.label] = true
        end
    end
    assert(found.self and found.alpha)
end)

TEST_FRAME([[
---@param <??>
local function use(alpha) end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Snippet then
            lt.assertEquals(item.label, 'alpha')
            lt.assertEquals(item.insertText, 'alpha ${1:any}')
            return
        end
    end
    error('parameter snippet missing')
end)

TEST_FRAME([[
---@param first string
---@param second integer
local function use(f<??>) end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Interface then
            found[item.label] = true
        end
    end
    assert(found.first and not found.second)
end)

TEST_FRAME([[
---@param first string
---@param second integer
local function use(<??>) end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Interface or item.kind == ls.spec.CompletionItemKind.Snippet then
            found[item.label] = true
        end
    end
    assert(found.first and found.second and found['first, second'])
end)

TEST_FRAME([[
---@param first string
local function use(first) end
local function other(<??>) end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.label ~= 'first' or item.kind ~= ls.spec.CompletionItemKind.Interface)
    end
end)

TEST_FRAME([[
---@class Example
---@field name string
---@field id integer
local instance = {}
instance.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Field then
            found[item.label] = true
        end
    end
    assert(found.name and found.id)
end)

TEST_FRAME([[
---@class ParentFields
---@field inherited string
---@class ChildFields: ParentFields
---@field own integer
local instance = {}
instance.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Field then
            found[item.label] = true
        end
    end
    assert(found.inherited and found.own)
end)

TEST_FRAME([[
---@class FirstFields
---@field hidden string
local first = {}
do
    local first = {}
    first.<??>
end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.label ~= 'hidden')
    end
end)

TEST_FRAME([[
---@class NestedFields
---@field name string
local instance = {}
instance = {}
instance.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.label == 'name' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@overload fun(first: any, second: any)
---@param first any
local function compute(first) end
comp<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        found[item.label] = true
    end
    assert(found['compute(first)'] and found['compute(first, second)'])
end, { ['Lua.completion.callSnippet'] = 'Both' })

TEST_FRAME([[
---@param first any
---@param second? any
---@vararg any
local function compute(first, second, ...) end
comp<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.label == 'compute(first, second, ...)' then
            found[item.kind] = item.insertText
        end
    end
    lt.assertEquals(found[ls.spec.CompletionItemKind.Function], 'compute')
    lt.assertEquals(found[ls.spec.CompletionItemKind.Snippet], 'compute(${1:first}, ${2:second?}, ${3:...})')
end, { ['Lua.completion.callSnippet'] = 'Both' })

TEST_FRAME([[
local function compute(first) end
comp<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.kind ~= ls.spec.CompletionItemKind.Snippet)
    end
end, { ['Lua.completion.callSnippet'] = 'Disable' })

TEST_FRAME([[
---@overload fun(first: any, second: any)
local function compute(first) end
comp<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        found[item.label] = true
    end
    assert(found['compute(first)'] and found['compute(first, second)'])
end, { ['Lua.completion.callSnippet'] = 'Both' })

TEST_FRAME([[
---@overload fun(first: any, second: any)
local function compute(first, ...) end
comp<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        found[item.label] = true
    end
    assert(not found['compute(first, ...)'] and found['compute(first, second)'])
end, { ['Lua.completion.callSnippet'] = 'Both' })

TEST_FRAME([[
---@overload fun(first: any, second?: any)
local function compute(first) end
comp<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        found[item.label] = true
    end
    assert(not found['compute(first)'] and found['compute(first, second)'])
end, { ['Lua.completion.callSnippet'] = 'Both' })

TEST_FRAME([[
---@param first string
---@param second integer
local function use(<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Interface then
            found[item.label] = true
        end
    end
    assert(found.first and found.second)
end)

TEST_FRAME([[
---@class OptionsFields
---@field alpha number
---@field beta string
---@param options OptionsFields
local function use(options) end
use({ <??> })
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = true
        end
    end
    assert(found.alpha and found.beta)
end)

TEST_FRAME([[
---@class OptionsFields
---@field alpha number
---@field beta string
---@param options OptionsFields
local function use(options) end
use({ alpha = 1, <??> })
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = true
        end
    end
    assert(not found.alpha and found.beta)
end)

TEST_FRAME([[
---@class OptionsFields
---@field alpha number
---@field beta number
---@param options OptionsFields
local function use(options) end
use({ alpha <??> })
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.kind ~= ls.spec.CompletionItemKind.Property)
    end
end)

TEST_FRAME([[
---@class OptionsFields
---@field alpha number
---@field beta number
---@param options OptionsFields
local function use(options) end
use({ { <??> } })
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.kind ~= ls.spec.CompletionItemKind.Property)
    end
end)

TEST_FRAME([[
---@overload fun(tag: 'one', options: { alpha: number })
---@overload fun(tag: 'two', options: { beta: string })
local function use(tag, options) end
use('one', { <??> })
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = true
        end
    end
    assert(found.alpha and not found.beta)
end)

TEST_FRAME([[
---@param options { alpha: number, beta: string }
local function use(options) end
use({ al<??>pha = 1 })
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = true
        end
    end
    assert(found.alpha and not found.beta)
end)

TEST_FRAME([[
---@param options { alpha: number, beta: string }
local function use(options) end
use({ alpha = <??> })
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.kind ~= ls.spec.CompletionItemKind.Property)
    end
end)

TEST_FRAME([[
---@param options { iffff: number }
local function use(options) end
use({ if<??> })
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Property and item.label == 'iffff' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@param options { iffff: number }
local function use(options) end
use({ if<??> })
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Property and item.label == 'iffff' then
            lt.assertEquals(item.textEdit, {
                start = marks['?'][1][1] - 2,
                finish = marks['?'][1][1],
                newText = 'iffff',
            })
            return
        end
    end
    error('property completion missing')
end)

TEST_FRAME([[
---@param options { alpha: number, beta: string }
local function use(options) end
use({ al<??> })
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Property and item.label == 'alpha' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@param options { alpha: number, beta: string }
local function use(prefix, options) end
use(1, { <??> })
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = true
        end
    end
    assert(found.alpha and found.beta)
end)

TEST_FRAME([[
---@class Namespace.Item
---@type Namespace.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found
    for _, item in ipairs(results) do
        if item.label == 'Namespace.Item' then
            found = item
        end
    end
    assert(found)
    lt.assertEquals(found.textEdit, {
        start = marks['?'][1][1] - #'Namespace.',
        finish = marks['?'][1][1],
        newText = 'Namespace.Item',
    })
end)

TEST_FRAME([[
---@type { [1]: number }
local values
values.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found
    for _, item in ipairs(results) do
        if item.label == '1' and item.kind == ls.spec.CompletionItemKind.Field then
            found = item
        end
    end
    assert(found)
    lt.assertEquals(found.textEdit.newText, '[1]')
end)

TEST_FRAME([[
---@type { [1]: number }
local values
values.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found
    for _, item in ipairs(results) do
        if item.label == '1' then
            found = item
        end
    end
    assert(found)
    lt.assertEquals(found.textEdit, {
        start = marks['?'][1][1] - 1,
        finish = marks['?'][1][1],
        newText = '[1]',
    })
end)

TEST_FRAME([[
---@type { [number]: string }
local values
values.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.label ~= 'number')
    end
end)

TEST_FRAME([[
---@type { [1 | 2]: number }
local values
values.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Field then
            found[item.label] = true
        end
    end
    assert(found['1'] and found['2'])
end)

TEST_FRAME([[
---@class IndexedClass
---@field [1] string
---@type IndexedClass
local values
values.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.label == '1' and item.kind == ls.spec.CompletionItemKind.Field then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@class ParentIndexed
---@field [1] string
---@class ChildIndexed: ParentIndexed
---@type ChildIndexed
local values
values.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.label == '1' and item.kind == ls.spec.CompletionItemKind.Field then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@class Map<K>: { [K]: string }
---@class ChildMap: Map<1>
---@type ChildMap
local values
values.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.label == '1' and item.kind == ls.spec.CompletionItemKind.Field then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@class Options
---@field x number
---@field y number
---@type Options
local options = { <??> }
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = true
        end
    end
    assert(found.x and found.y)
end)

TEST_FRAME([[
---@class Options
---@field x number
---@field y number
---@type Options
local options = { x = 1, y<??> }
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = true
        end
    end
    assert(found.y and not found.x)
end)

TEST_FRAME([[
---@class Options
---@field x number
---@field y number
---@type Options
local options = { x = <??> }
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.kind ~= ls.spec.CompletionItemKind.Property)
    end
end)

TEST_FRAME([[
---@class Options
---@field x number
---@field y number
---@type Options
local options
options = { <??> }
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = true
        end
    end
    assert(found.x and found.y)
end)

TEST_FRAME([[
---@class CompletionParent
---@field inherited number
---@class CompletionChild: CompletionParent
---@field own string
---@alias CompletionChoice CompletionChild
---@type CompletionChoice
local options = { <??> }
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = true
        end
    end
    assert(found.inherited and found.own)
end)

TEST_FRAME([[
---@class Options
---@field x number
---@type { nested: Options }
local options = { nested = { <??> } }
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property and item.label == 'x' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@class Options
---@field x number
---@field y number
---@type Options[]
local options = { { <??> } }
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = true
        end
    end
    assert(found.x and found.y)
end)

TEST_FRAME([[
---@class Options
---@field x number
---@type Options[]
local options = { <??> }
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.kind ~= ls.spec.CompletionItemKind.Property)
    end
end)

TEST_FRAME([[
---@class Options
---@field x number
---@type Options
local options = ({ <??> })
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property and item.label == 'x' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@class Options
---@field x number
---@type { nested: Options }
local options
options.nested = { <??> }
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property and item.label == 'x' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@class Options
---@field x number
---@field y number
---@type Options
local options = { x<??> = 1 }
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = true
        end
    end
    assert(found.x and not found.y)
end)

TEST_FRAME([[
---@param callback fun(first: integer, ...: string): (boolean, number)
local function use(callback) end
use(<??>)
]], function (marks, uri)
    local found
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'fun(first: integer, ...: string):boolean, number' then
            found = item
        end
    end
    assert(found)
    lt.assertEquals(found.textEdit.newText, 'function (${1:first}, ...)\n\t$0\nend')
end)

TEST_FRAME([[
---@param callback fun(value: string | integer): (string | integer, boolean)
local function use(callback) end
use(<??>)
]], function (marks, uri)
    local found
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Function then
            found = item
        end
    end
    assert(found)
    lt.assertEquals(found.label, 'fun(value: string | integer):string | integer, boolean')
end)

TEST_FRAME([[
---@param callback fun(): (boolean, integer) | fun(): (boolean, string)
local function use(callback) end
use(<??>)
]], function (marks, uri)
    local found = {}
    local functionSnippetCount = 0
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Function then
            found[item.label] = true
        elseif item.label == 'function ()' and item.kind == ls.spec.CompletionItemKind.Snippet then
            functionSnippetCount = functionSnippetCount + 1
        end
    end
    assert(found['fun():boolean, integer'] and found['fun():boolean, string'] and functionSnippetCount == 1)
end)

TEST_FRAME([[
---@class CallbackOptions
---@field run fun(value: string): string
---@type CallbackOptions
local options = { run = <??> }
]], function (marks, uri)
    local found
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Function and item.label == 'fun(value: string):string' then
            found = item
        end
    end
    assert(found)
    lt.assertEquals(found.textEdit.newText, 'function (${1:value})\n\t$0\nend')
end)

TEST_FRAME([[
---@class CallbackOptions
---@field run fun()
---@param options CallbackOptions
local function use(options) end
use({
    run = function()
        local candidate
        can<??>
    end,
})
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Variable and item.label == 'candidate' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
local outside
local function use(...) end
use({
    run = function(parameter)
        local outside
        local inner
        <??>
    end,
})
]], function (marks, uri)
    local scope = assert(ls.scope.find(uri))
    local visible = scope.vm:getVisibleLocals(uri, marks['?'][1][1])
    local text = scope:getDocument(uri).text
    local ast = assert(scope.vm.files[uri])
    local innerOutside = assert(text:find('local outside', assert(text:find('local outside', 1, true)) + 1, true))
    assert(visible.outside and visible.inner and visible.parameter and visible.use)
    lt.assertEquals(require('parser.guide').getRange(ast, visible.outside), innerOutside + 5)
end)

TEST_FRAME([[
local function use(...) end
use({ run = function(parameter)
    local inner
end }, <??>)
]], function (marks, uri)
    local scope = assert(ls.scope.find(uri))
    local visible = scope.vm:getVisibleLocals(uri, marks['?'][1][1])
    assert(visible.use and not visible.inner and not visible.parameter)
end)

TEST_FRAME([[
---@type { run: fun(value: string): number }
local options = { run = <??> }
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Function and item.label:find('fun', 1, true) then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@param callback fun(first: string, second: number): boolean
local function use(callback) end
use(fun<??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local foundFunction, foundKeyword, foundSnippet
    for _, item in ipairs(results) do
        if item.label == 'fun(first: string, second: number):boolean'
        and item.kind == ls.spec.CompletionItemKind.Function then
            foundFunction = item
        elseif item.label == 'function' and item.kind == ls.spec.CompletionItemKind.Keyword then
            foundKeyword = true
        elseif item.label == 'function ()' and item.kind == ls.spec.CompletionItemKind.Snippet then
            foundSnippet = true
        end
    end
    assert(foundFunction and foundKeyword and foundSnippet)
    lt.assertEquals(foundFunction.textEdit, {
        start = marks['?'][1][1] - 3,
        finish = marks['?'][1][1],
        newText = 'function (${1:first}, ${2:second})\n\t$0\nend',
    })
end)

TEST_FRAME([[
---@overload fun(tag: 'one', callback: fun(value: integer))
---@overload fun(tag: 'two', callback: fun(other: string))
local function use(tag, callback) end
use('one', <??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Function then
            found[item.label] = true
        end
    end
    assert(found['fun(value: integer)'] and not found['fun(other: string)'])
end)

TEST_FRAME([[
---@param callback fun(value: integer)
local function use(callback) end
use(oth<??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        assert(item.label ~= 'fun(value: integer)')
    end
end)

TEST_FRAME([[
---@class EventSink
---@field on fun(event: 'start', callback: fun(value: integer))
---@field on fun(event: 'stop', callback: fun(value: string))
local sink = {}
sink.on('start', <??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    local foundSnippet = false
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Function then
            found[item.label] = true
        elseif item.label == 'function ()' and item.kind == ls.spec.CompletionItemKind.Snippet then
            foundSnippet = true
        end
    end
    assert(found['fun(value: integer)'] and not found['fun(value: string)'] and not foundSnippet)
end)

TEST_FRAME([[
---@class EventSink
---@field on fun(event: 'start', callback: fun(value: integer))
---@field on fun(event: 'stop', callback: fun(value: string))
local sink = {}
sink.on('start', fun<??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        found[item.label] = true
    end
    assert(found['fun(value: integer)'] and not found['fun(value: string)'])
    assert(not found['function ()'] and not found['function'])
end)

TEST_FRAME([[
---@class Receiver
---@field on fun(event: 'start', callback: fun(value: integer))
---@field on fun(event: 'stop', callback: fun(value: string))
---@field other fun(event: 'stop', callback: fun(value: boolean))
local sink = {}
sink.on('stop', <??>)
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Function then
            found[item.label] = true
        end
    end
    assert(found['fun(value: string)'] and not found['fun(value: integer)'] and not found['fun(value: boolean)'])
end)

TEST_FRAME([[
---@class Receiver
---@field on fun(self: Receiver, event: 'start', callback: fun(value: integer))
---@field on fun(self: Receiver, event: 'stop', callback: fun(value: string))
local sink = {}
sink:on('stop', <??>)
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Function then
            found[item.label] = true
        end
    end
    assert(found['fun(value: string)'] and not found['fun(value: integer)'])
end)

TEST_FRAME([[
---@alias Start 'start'
---@alias Stop 'stop'
---@class Receiver
---@field on fun(self: Receiver, event: string, callback: function)
---@field on fun(self: Receiver, event: Start, callback: fun(value: integer))
---@field on fun(self: Receiver, event: Stop, callback: fun(value: string))
local sink = {}
sink:on('start', <??>)
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Function then
            found[item.label] = true
        end
    end
    assert(found['fun(value: integer)'] and not found['fun(value: string)'])
end)

TEST_FRAME([[
---@alias Start 'start'
---@alias Stop 'stop'
---@class Receiver
---@field on fun(self: Receiver, event: string, callback: function)
---@field on fun(self: Receiver, event: Start, callback: fun(value: integer))
---@field on fun(self: Receiver, event: Stop, callback: fun(value: string))
local sink = {}
sink.on(sink, 'stop', <??>)
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Function then
            found[item.label] = true
        end
    end
    assert(found['fun(value: string)'] and not found['fun(value: integer)'])
end)

TEST_FRAME([[
---@class Receiver
---@field on fun(callback: fun(value: integer))
local sink = {}
sink = { on = function (callback) end }
---@param callback fun(value: string)
function sink.on(callback) end
sink.on(<??>)
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Function then
            found[item.label] = true
        end
    end
    assert(found['fun(value: string)'] and not found['fun(value: integer)'])
end)

TEST_FRAME([[
---@class Receiver
---@field on fun(event: 'start', callback: fun(value: integer))
local sink = {}
---@param event string
function sink.on(event) end
sink.on('start', <??>)
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'fun(value: integer)')
    end
end)

TEST_FRAME([[
---@class Receiver
---@field on fun(callback: fun(value: integer))
local sink = {}
do
    local sink = {}
    sink.on(<??>)
end
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'fun(value: integer)')
    end
end)

TEST_FRAME([[
---@class Receiver: CallbackParent
local sink = {}
sink.on('stop', <??>)
]], function (marks, uri, scope)
    local other = scope.uri / 'completion-callback-parent.lua'
    local file <close> = ls.file.setServerText(other, [[
---@class CallbackParent
---@field on fun(event: 'start', callback: fun(value: integer))
---@field on fun(event: 'stop', callback: fun(value: string))
]])
    assert(scope:awaitSnapshot(other))
    local function has(label)
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.kind == ls.spec.CompletionItemKind.Function and item.label == label then
                return true
            end
        end
        return false
    end
    assert(has('fun(value: string)') and not has('fun(value: boolean)'))
    file:setServerText([[
---@class CallbackParent
---@field on fun(event: 'stop', callback: fun(value: boolean))
]])
    assert(scope:awaitSnapshot(other))
    assert(has('fun(value: boolean)') and not has('fun(value: string)'))
end)

---@async
---@param script string
---@param expected string[]
---@param kind integer
---@param config? table<string, any>
local function expectCompletion(script, expected, kind, config)
    local results = TEST_FRAME(script, function (catched, uri)
        local cursor = catched['?'][1][1]
        return ls.feature.completion(uri, cursor)
    end, config)

    local focused = {}
    for _, item in ipairs(results) do
        if item.kind == kind then
            focused[#focused+1] = item
        end
    end
    lt.assertEquals(#focused, #expected, script)
    for index, label in ipairs(expected) do
        lt.assertEquals(focused[index].label, label, script)
    end
end

expectCompletion('--<??>', { '#endregion', '#region' }, ls.spec.CompletionItemKind.Snippet)
expectCompletion('-- explanation <??>', {}, ls.spec.CompletionItemKind.Snippet)
expectCompletion('---<??>', {}, ls.spec.CompletionItemKind.Snippet)
expectCompletion([[local s = "--<??>"]], {}, ls.spec.CompletionItemKind.Snippet)
expectCompletion([=[
--[[
--<??>
]]
]=], {}, ls.spec.CompletionItemKind.Snippet)

local keywordSnippetConfig = { ['Lua.completion.keywordSnippet'] = 'Both' }
for _, case in ipairs {
    { 'if true <!then!><??>', 'then', 'then .. end', 'then\n\t$0\nend' },
    { 'if true <!then!><??>\nend', 'then' },
    { 'if true <!then!><??>\nelse', 'then' },
    { 'if true <!then!><??>\nelseif', 'then' },
    { 'do\n    if true <!then!><??>\nend', 'then', 'then .. end', 'then\n    \t$0\n    end' },
    { 'do\n    if true <!then!><??>\nend\nend', 'then' },
    { '<!function!><??>', 'function', 'function ()', 'function $1($2)\n\t$0\nend' },
    { 'local t = <!function!><??>', 'function', 'function ()', 'function ($1)\n\t$0\nend' },
    { 'local t = <!function!><??>() end', 'function' },
} do
    local script, keyword, label, snippet = table.unpack(case)
    TEST_FRAME(script, function (marks, uri)
        local results = ls.feature.completion(uri, marks['?'][1][1])
        local items = {}
        for _, item in ipairs(results) do
            if item.kind == ls.spec.CompletionItemKind.Keyword
            or item.kind == ls.spec.CompletionItemKind.Snippet then
                items[#items+1] = item
            end
        end
        lt.assertEquals(#items, label and 2 or 1, script)
        lt.assertEquals(items[1].label, keyword, script)
        lt.assertEquals(items[1].kind, ls.spec.CompletionItemKind.Keyword, script)
        if label then
            lt.assertEquals(items[2].label, label, script)
            lt.assertEquals(items[2].kind, ls.spec.CompletionItemKind.Snippet, script)
            lt.assertEquals(items[2].insertTextFormat, 2, script)
            lt.assertEquals(items[2].textEdit, {
                start = marks['!'][1][1],
                finish = marks['!'][1][2],
                newText = snippet,
            }, script)
        end
    end, keywordSnippetConfig)
end

expectCompletion('if true then<??>', {}, ls.spec.CompletionItemKind.Snippet, {
    ['Lua.completion.keywordSnippet'] = 'Disable',
})
expectCompletion('if true then<??>', {}, ls.spec.CompletionItemKind.Keyword, {
    ['Lua.completion.keywordSnippet'] = 'Replace',
})
for _, script in ipairs { 'if <??> then', 'elseif <??> then' } do
    TEST_FRAME(script, function (marks, uri)
        local results = ls.feature.completion(uri, marks['?'][1][1])
        for _, item in ipairs(results) do
            assert(item.kind ~= ls.spec.CompletionItemKind.Keyword
               and item.kind ~= ls.spec.CompletionItemKind.Snippet, script .. ': ' .. item.label)
        end
    end, keywordSnippetConfig)
end

for _, case in ipairs {
    { '', '${1:comment}\n---@param x ${2:any}\n---@param y ${3:any}' },
    { ' ', '${1:comment}\n--- @param x ${2:any}\n--- @param y ${3:any}' },
} do
    local pad, expected = table.unpack(case)
    TEST_FRAME('---' .. pad .. '<??>\nlocal x = function (x, y) end', function (marks, uri)
        local offset = marks['?'][1][1]
        local results = ls.feature.completion(uri, offset)
        lt.assertEquals(#results, 1)
        lt.assertEquals(results[1].label, '@param;@return')
        lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Snippet)
        lt.assertEquals(results[1].insertTextFormat, 2)
        lt.assertEquals(results[1].textEdit, { start = offset, finish = offset, newText = expected })
    end)
end

TEST_FRAME([[
local object = {}
do
    ---<??>
    function object:f(flag, ...)
        if flag then return 1 end
        return "x"
    end
end
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].textEdit.newText, '${1:comment}\n'
        .. '    ---@param flag ${2:any}\n'
        .. '    ---@param ... ${3:any}\n'
        .. '    ---@return ${4:1 | "x"}')
end)

expectCompletion([[
---@param x number
---<??>
local function f(x) end
]], {}, ls.spec.CompletionItemKind.Snippet)

expectCompletion([[
---<??>
local x = 1
local function f(y) end
]], {}, ls.spec.CompletionItemKind.Snippet)

TEST_FRAME('    --<!#en<??>dregion!> description', function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    local item = results[1]
    lt.assertEquals(item.kind, ls.spec.CompletionItemKind.Snippet)
    lt.assertEquals(item.label, '#endregion')
    lt.assertEquals(item.textEdit, {
        start = marks['!'][1][1],
        finish = marks['!'][1][2],
        newText = '#endregion',
    })
end)

TEST_FRAME([[
local t = {}
function t.myfunc() end
t.my<??>
]], function (catched, uri)
    local results = ls.feature.completion(uri, catched['?'][1][1])
    for _, item in ipairs(results) do
        if item.label == 'myfunc()' and item.kind == ls.spec.CompletionItemKind.Function then
            return
        end
    end
    error('function field completion missing')
end)

TEST_FRAME([[
local t = {}
function t:mymethod() end
t:my<??>
]], function (catched, uri)
    local results = ls.feature.completion(uri, catched['?'][1][1])
    for _, item in ipairs(results) do
        if item.label == 'mymethod()' and item.kind == ls.spec.CompletionItemKind.Method then
            return
        end
    end
    error('method field completion missing')
end)

expectCompletion([[
local t = {}
t.abc = 1
t.abd = 2
t.<??>
]], { 'abc', 'abd' }, ls.spec.CompletionItemKind.Field)

TEST_FRAME([[
local object = { ['with space'] = 1 }
object.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, "'with space'")
    lt.assertEquals(results[1].textEdit.newText, "['with space']")
end)

TEST_FRAME([[
local object = { ['goto'] = 1 }
object.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, 'goto')
end, { ['Lua.runtime.version'] = 'Lua 5.1' })

TEST_FRAME([[
local object = { ['goto'] = 1 }
object.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].textEdit.newText, "['goto']")
end, { ['Lua.runtime.version'] = 'Lua 5.4' })

TEST_FRAME([[
local object = { ['中文'] = 1 }
object.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, '中文')
end, { ['Lua.runtime.unicodeName'] = true })

TEST_FRAME([[
local object = { ['中文'] = 1 }
object.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].textEdit.newText, "['中文']")
end, { ['Lua.runtime.unicodeName'] = false })

TEST_FRAME([[
local object = { ['with space'] = function() end, valid = function() end, ['end'] = function() end }
object:<??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = true
    end
    assert(found.valid and not found['with space'] and not found['with space()'])
    assert(not found['end'] and not found['end()'])
end)

TEST_FRAME([[
local object = { ['中文'] = function() end }
object:<??>
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= '中文' and item.label ~= '中文()')
    end
end, { ['Lua.runtime.unicodeName'] = false })

TEST_FRAME([[
local object = { ['中文'] = function() end }
object:<??>
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == '中文' or item.label == '中文()' then
            found = true
        end
    end
    assert(found)
end, { ['Lua.runtime.unicodeName'] = true })

TEST_FRAME([[
local object = { ['goto'] = function() end }
object:<??>
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'goto' and item.label ~= 'goto()')
    end
end, { ['Lua.runtime.version'] = 'Lua 5.4' })

TEST_FRAME([[
local object = { ['goto'] = function() end }
object:<??>
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'goto' or item.label == 'goto()' then
            found = true
        end
    end
    assert(found)
end, { ['Lua.runtime.version'] = 'Lua 5.1' })

TEST_FRAME([[
local object = { ['end'] = 1 }
object.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].textEdit.newText, "['end']")
end)

TEST_FRAME([[
local t = { ['a.b.c'] = {} }
t.<??>
]], function (catched, uri)
    local cursor = catched['?'][1][1]
    local results = ls.feature.completion(uri, cursor)
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, "'a.b.c'")
    lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Field)
    lt.assertEquals(results[1].textEdit, {
        start = cursor,
        finish = cursor,
        newText = "['a.b.c']",
    })
    lt.assertEquals(results[1].additionalTextEdits, {
        { start = cursor - 1, finish = cursor, newText = '' },
    })
end)

TEST_FRAME([[
local t = { ["a.b'c"] = {} }
t .   a<??>bc
]], function (catched, uri)
    local cursor = catched['?'][1][1]
    local results = ls.feature.completion(uri, cursor)
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, "'a.b\\'c'")
    lt.assertEquals(results[1].filterText, "a.b'c")
    lt.assertEquals(results[1].textEdit, {
        start = cursor - 4,
        finish = cursor + 2,
        newText = "['a.b\\'c']",
    })
    lt.assertEquals(results[1].additionalTextEdits, {
        { start = cursor - 5, finish = cursor - 4, newText = '' },
    })
end)

TEST_FRAME([[
local t = { ['a\n.b'] = 1 }
t.<??>
]], function (catched, uri)
    local cursor = catched['?'][1][1]
    local results = ls.feature.completion(uri, cursor)
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].textEdit.newText, "['a\\010.b']")
end)

expectCompletion([[
--!include setmetatable
local mt = {}
mt.__index = mt
local t = setmetatable({}, mt)
t.<??>
]], { '__index' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
--!include setmetatable
local base = { aaa = 1, bbb = 2 }
local mt = { __index = base }
local t = setmetatable({}, mt)
t.a<??>
]], { 'aaa' }, ls.spec.CompletionItemKind.Field)

TEST_FRAME([[
SharedCandidate = 1

<??>
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'SharedCandidate' and item.kind == ls.spec.CompletionItemKind.Field then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
SharedCandidate = 1
local _ENV = {}

<??>
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'SharedCandidate')
    end
end)

TEST_FRAME([[
SharedCandidate = 1
_ENV = {}

<??>
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'SharedCandidate')
    end
end)

TEST_FRAME([[
local object = { one = { inner = 1 }, two = { other = 2 } }
local key = 'one'
object[key].in<??>
]], function (marks, uri)
    local cursor = marks['?'][1][1]
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, cursor)) do
        found[item.label] = true
    end
    assert(found.inner and not found.other, ls.inspect(found))
end)

TEST_FRAME([[
local object = { one = { inner = 1 }, two = { other = 2 } }
object['one'].in<??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = true
    end
    assert(found.inner and not found.other)
end)

TEST_FRAME([[
local object = { first = { alpha = 1 }, second = { beta = 2 } }
object.first.<??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = true
    end
    assert(found.alpha and not found.beta)
end)

TEST_FRAME([[
local object = { first = { alpha = 1 } }
object.first.<??>alpha
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = true
    end
    assert(found.alpha)
end)

TEST_FRAME([[
local object = { alpha = 1 }
object.al<??>pha
]], function (marks, uri)
    local found
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Field and item.label == 'alpha' then
            found = item
        end
    end
    assert(found)
    lt.assertEquals(found.textEdit, {
        start = marks['?'][1][1] - 2,
        finish = marks['?'][1][1] + 3,
        newText = 'alpha',
    })
end)

TEST_FRAME([[
local object = {}
function object.method() end
object:me<??>thod
]], function (marks, uri)
    local found
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Method and item.label == 'method()' then
            found = item
        end
    end
    assert(found)
    lt.assertEquals(found.textEdit, {
        start = marks['?'][1][1] - 2,
        finish = marks['?'][1][1] + 4,
        newText = 'method',
    })
end)

TEST_FRAME([[
local inferCache
in<??>ferCache
]], function (marks, uri)
    local found
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Keyword and item.label == 'in' then
            found = item
        end
    end
    assert(found)
    lt.assertEquals(found.textEdit, {
        start = marks['?'][1][1] - 2,
        finish = marks['?'][1][1] + 8,
        newText = 'in',
    })
end)

TEST_FRAME([[
GlobalCandidate = 1
local result = GlobalCan<??>didate
]], function (marks, uri)
    local found
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'GlobalCandidate' and item.kind == ls.spec.CompletionItemKind.Field then
            found = item
        end
    end
    assert(found)
    lt.assertEquals(found.textEdit, {
        start = marks['?'][1][1] - 9,
        finish = marks['?'][1][1] + 6,
        newText = 'GlobalCandidate',
    })
end)

TEST_FRAME([[
function GlobalFunction() end
local result = GlobalFun<??>ction
]], function (marks, uri)
    local found
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'GlobalFunction()' then
            found = item
        end
    end
    assert(found)
    lt.assertEquals(found.textEdit, {
        start = marks['?'][1][1] - 9,
        finish = marks['?'][1][1] + 5,
        newText = 'GlobalFunction',
    })
end)

TEST_FRAME([[
ZABC = 1
local zabc
zac<??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = item.kind
    end
    lt.assertEquals(found.zabc, ls.spec.CompletionItemKind.Variable)
    lt.assertEquals(found.ZABC, ls.spec.CompletionItemKind.Field)
end)

TEST_FRAME([[
ZABC = 1
local zabc
local result = zac<??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = item.kind
    end
    lt.assertEquals(found.zabc, ls.spec.CompletionItemKind.Variable)
    lt.assertEquals(found.ZABC, ls.spec.CompletionItemKind.Field)
end)

TEST_FRAME([[
ZABC = 1
local ZABC = 2
local result = Z<??>
]], function (marks, uri)
    local count = 0
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'ZABC' then
            count = count + 1
            lt.assertEquals(item.kind, ls.spec.CompletionItemKind.Variable)
        end
    end
    lt.assertEquals(count, 1)
end)

TEST_FRAME([[
ZABC = 1
local _ENV = {}
local result = Z<??>
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'ZABC', '{}: {}' % { item.label, item.kind })
    end
end)

TEST_FRAME([[
ZABC = 1
_ENV = {}
local result = Z<??>
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'ZABC', '{}: {}' % { item.label, item.kind })
    end
end)

TEST_FRAME([[
ZABC = 1
local _ENV = {}
Z<??>
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'ZABC')
    end
end)

TEST_FRAME([[
ZABC = 1
_ENV = {}
Z<??>
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'ZABC')
    end
end)

TEST_FRAME([[
SharedCandidate = 1
local _ENV = _ENV
local result = Shared<??>
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'SharedCandidate' and item.kind == ls.spec.CompletionItemKind.Field then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
SharedCandidate = 1
local environment = _ENV
_ENV = {}
_ENV = environment
local result = Shared<??>
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'SharedCandidate' and item.kind == ls.spec.CompletionItemKind.Field then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
function SharedFunction() end
local _ENV = {}
local result = Shared<??>
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'SharedFunction' and item.label ~= 'SharedFunction()')
    end
end)

expectCompletion([[
local t = { old = 1 }
t = { new = 2 }
t.<??>
]], { 'new' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = { outer = 1 }
do
    local t = { inner = 2 }
    t.<??>
end
]], { 'inner' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = { outer = 1 }
do
    local t = { inner = 2 }
end
t.<??>
]], { 'outer' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
---@type { inner: integer }?
local t
if t then
    t.<??>
end
]], { 'inner' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = {}
t.abc = 1
t.abd = 2
t.ab<??>
]], { 'abc', 'abd' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = {}
t.a = {}
t.b = {}
t.   <??>
]], { 'a', 'b' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
do
    unknown.<??>
end
]], {}, ls.spec.CompletionItemKind.Field)

expectCompletion([[
debug = {}
debug.x = 1
debug.<??>
]], { 'x' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
t = {}
do
    local t = {}
    t.hidden = 1
end
t.<??>
]], {}, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local other = {}
do
    local _ENV = other
    hidden = 1
end
hidden.<??>
]], {}, ls.spec.CompletionItemKind.Field)

TEST_FRAME([[
do
    local inner = 1
    in<??>
end
]], function (catched, uri)
    local results = ls.feature.completion(uri, catched['?'][1][1])
    local foundVariable, foundKeyword = false, false
    for _, item in ipairs(results) do
        if item.label == 'inner' then foundVariable = true end
        if item.label == 'in' and item.kind == ls.spec.CompletionItemKind.Keyword then foundKeyword = true end
    end
    assert(foundVariable and foundKeyword)
end)

expectCompletion([[
local outer = 1
do
    local inner = 1
    ou<??>
end
]], { 'outer' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local same = 1
do
    local same = 2
    sa<??>
end
]], { 'same' }, ls.spec.CompletionItemKind.Variable)

for _, pair in ipairs {
    { 'loc<??>', 'local' },
    { 'retu<??>', 'return' },
    { 'els<??>', 'else' },
    { 'if<??>', 'if' },
} do
    TEST_FRAME(pair[1], function (catched, uri)
        local results = ls.feature.completion(uri, catched['?'][1][1])
        for _, item in ipairs(results) do
            if item.label == pair[2] and item.kind == ls.spec.CompletionItemKind.Keyword then
                return
            end
        end
        error('keyword missing: ' .. pair[2])
    end)
end

TEST_FRAME([[
local t = { xxxxx = 1 }
xx<??>
]], function (catched, uri)
    local results = ls.feature.completion(uri, catched['?'][1][1])
    for _, item in ipairs(results) do
        if item.label == 'xxxxx' and item.kind == ls.spec.CompletionItemKind.Text then
            return
        end
    end
    error('Text word missing')
end, { ['Lua.completion.showWord'] = 'Enable' })

expectCompletion([[
local outer = 1
do
    local inner = 1
end
ou<??>
]], { 'outer' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local value = 1
do
    local value = 2
    val<??>
end
]], { 'value' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local xxxx
xxxx<??>
]], { 'xxxx' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local index = 1
local tbl = {}
tbl[inde<??>]
]], { 'index' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local arg = 1
local function f(x) end
f(<??>)
]], { 'arg', 'f' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local localName = 1

<??>
]], { 'localName' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local visible = 1; -- comment<??>
]], {}, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local tbl = {}
-- tbl.<??>
]], {}, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local zabcdefg
local zabcde
zabcde<??>
]], { 'zabcde', 'zabcdefg' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local zabcde
za<??>
]], { 'zabcde' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local zabcde
zace<??>
]], { 'zabcde' }, ls.spec.CompletionItemKind.Variable)

TEST_FRAME([[
function myfunc() end
myf<??>
]], function (catched, uri)
    local results = ls.feature.completion(uri, catched['?'][1][1])
    for _, item in ipairs(results) do
        if item.label == 'myfunc()' and item.kind == ls.spec.CompletionItemKind.Function then
            return
        end
    end
    error('global function completion missing')
end)

expectCompletion([[
local function outer(xxx)
    for f in xx<??>
end
]], { 'xxx' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local xxxx
local XXXX
xxxx<??>
]], { 'XXXX', 'xxxx' }, ls.spec.CompletionItemKind.Variable)

TEST_FRAME([[
local fa = 1
local function myfunc(x) end
myfunc(fa<??>)
]], function (catched, uri)
    local results = ls.feature.completion(uri, catched['?'][1][1])
    local foundVariable, foundKeyword = false, false
    for _, item in ipairs(results) do
        if item.label == 'fa' and item.kind == ls.spec.CompletionItemKind.Variable then foundVariable = true end
        if item.label == 'false' and item.kind == ls.spec.CompletionItemKind.Keyword then foundKeyword = true end
    end
    assert(foundVariable and foundKeyword)
end)

expectCompletion([[
local abc
ab<??>c
]], { 'abc' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
function myfunc() end
local myfunc = 1
myf<??>
]], { 'myfunc' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local xxxx = {}
local t = {
    x<??>
}
]], { 'xxxx' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local t = {
    a = {},
}
t.<??>
xxxx()
]], { 'a' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
return function ()
    local t = {
        a = {},
        b = {},
    }
    t.<??>
end
]], { 'a', 'b' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local function f()
    local t = {}
    t.a = 1
    t.<??>
end
]], { 'a' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
inxx = 1
local log
log.in<??>
]], {}, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local x
x.y.z = xxx
x.other.sibling = xxx
local other
other.y.unrelated = xxx
x.y.<??>
]], { 'z' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local m = {}
function m.f() end
m.f()
m.<??>
]], { 'f()' }, ls.spec.CompletionItemKind.Function)

expectCompletion([[
io = {}
io.stdout = {}
io.stderr = {}
print(io.<??>)
]], { 'stderr', 'stdout' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local fff
local function f(ff<??>)
end
]], { 'fff' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
io = { x = 1 }
print(io.<??>)
]], { 'x' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local original = {}
original.nested = {}
original.nested.child = {}
original.nested.child.value = 1
local alias = original
print(alias.nested.<??>)
]], { 'child' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = {}
t.ab = {}
t.ab<??>.c
]], { 'ab' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = {
    a = 1,
}
t .    <??> b
]], { 'a' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = {
    a = 1,
}
t.<??>
]], { 'a' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = {}
t.ab = {
    c1 = 1,
    c2 = 2,
}
t.ab.<??>c
]], { 'c1', 'c2' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local index
tbl[inde<??>]
]], { 'index' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local xxxx = {
    xxyy = 1,
    xxzz = 2,
}
local t = {
    x<??>
}
]], { 'xxxx' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local x
x.y.z = xxx

x.y.<??>
]], { 'z' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = {}
t.loc<??>
]], {}, ls.spec.CompletionItemKind.Keyword)

local legacyCompletionConfig = { ['Lua.completion.callSnippet'] = 'Both' }

expectCompletion('local s = "a:<??>"', {}, ls.spec.CompletionItemKind.Text, legacyCompletionConfig)

expectCompletion([[
local function f(a, <??>)
end
]], {}, ls.spec.CompletionItemKind.Variable, legacyCompletionConfig)

for _, script in ipairs {
    [[
local t = x[<??>]
]],
    [[
local x = {
<??>
})
]],
} do
    local results = TEST_FRAME(script, function (catched, uri)
        return ls.feature.completion(uri, catched['?'][1][1])
    end, legacyCompletionConfig)
    for _, result in ipairs(results) do
        assert(result.label ~= 'do')
    end
end
