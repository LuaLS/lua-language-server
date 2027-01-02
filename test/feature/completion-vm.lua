---@diagnostic disable: await-in-sync

TEST_FRAME([[
---@class Base<E: Base<E>>
local Base = {}
---@return string
function Base:name() end
---@class Child: Base<Child>
local Child = {}
---@type Child
local child
child:<??>
]], function (marks, uri)
    local labels = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        labels[item.filterText or item.label] = true
    end
    lt.assertEquals(labels, { name = true })
end, { ['Lua.completion.showWord'] = 'Disable' })

for _, expression in ipairs {
    'api.get()',
    'api.get(1)',
    'api:get()',
    'api.get "key"',
    'api.get {}',
    'api.get(api.get(1).id)',
    '(api.get())',
    'api.get().next()',
} do
    TEST_FRAME([[
local api = {}
---@param id? any
---@return { id: integer, next: fun(): { id: integer, next: function } }
function api.get(id) end
local item = ]] .. expression .. '.<??>', function (marks, uri)
        local labels = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            labels[item.filterText or item.label] = true
        end
        lt.assertEquals(labels, { id = true, next = true }, expression)
    end)
end

for _, gap in ipairs { '\n  ', ' -- comment\r\n  ', ' -- one.  \n -- two:\n\n  ', ' --[[ inline ]] ' } do
    TEST_FRAME([[
---@class Chain
local obj = {}
---@return Chain
function obj:test() end
obj
    :test()]] .. gap .. ':te<??>', function (marks, uri)
        local labels = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            labels[item.filterText or item.label] = true
        end
        lt.assertEquals(labels, { test = true }, gap)
    end, { ['Lua.completion.showWord'] = 'Disable' })
end

TEST_FRAME([[
---@return { run: fun(self: table), value: integer }
local function create() end
create():<??>
]], function (marks, uri)
    local result = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        result[item.filterText or item.label] = true
    end
    lt.assertEquals(result, { run = true })
end)

TEST_FRAME([[
local api = {}
---@return { id: integer }
function api.get() end
local item = api.get.<??>
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'parameters' and item.label ~= 'returns' and item.label ~= 'node', item.label)
    end
end, { ['Lua.completion.showWord'] = 'Disable' })

TEST_FRAME([=[
---@alias Log fun(self: table, msg: string)
---@alias Level string
--[[@@@ alias(transparent) Logger
    return lua.table { log = lua.type('Log'), level = lua.type('Level') }
]]
---@type Logger
local logger
logger:<??>log('hello')
logger.<??>log(logger, 'hello')
]=], function (marks, uri)
    ---@async
    local function entries(index)
        local result = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][index][1])) do
            if item.filterText == 'log' then
                lt.assertEquals(item.detail, 'function (self: table, msg: string)')
            end
            result[item.label] = item.insertText or item.label
        end
        return result
    end
    lt.assertEquals(entries(1), { ['log(msg)'] = 'log(${1:msg})' })
    lt.assertEquals(entries(2), { ['log(self, msg)'] = 'log(${1:self}, ${2:msg})', level = 'level' })
end, { ['Lua.completion.callSnippet'] = 'Replace', ['Lua.completion.showParams'] = true })

for _, show in ipairs { true, false } do
    TEST_FRAME([[
local t = {}
function t:compute(value) end
t:comp<??>
]], function (marks, uri)
        local found = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            lt.assertEquals(item.label, show and 'compute(value)' or 'compute')
            lt.assertEquals(item.filterText, 'compute')
            lt.assertEquals(assert(item.textEdit).newText, item.insertText)
            found[item.kind] = item.insertText
        end
        lt.assertEquals(found[ls.spec.CompletionItemKind.Method], 'compute')
        lt.assertEquals(found[ls.spec.CompletionItemKind.Snippet], 'compute(${1:value})')
    end, { ['Lua.completion.showParams'] = show, ['Lua.completion.callSnippet'] = 'Both' })
end

TEST_FRAME([[
---@overload fun(value: any, extra: any)
local function compute(value) end
comp<??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        lt.assertEquals(item.label, 'compute')
        lt.assertEquals(item.filterText, 'compute')
        assert(not found[item.insertText])
        found[item.insertText] = true
    end
    assert(found.compute and found['compute(${1:value})'] and found['compute(${1:value}, ${2:extra})'])
end, { ['Lua.completion.showParams'] = false, ['Lua.completion.callSnippet'] = 'Both' })

for _, declaration in ipairs { 'local function', 'function' } do
    for _, mode in ipairs { 'Disable', 'Both', 'Replace' } do
        TEST_FRAME(declaration .. [[ compute(value) end
local result = comp<??>Old
]], function (marks, uri)
            local offset = marks['?'][1][1]
            local found = {}
            for _, item in ipairs(ls.feature.completion(uri, offset)) do
                lt.assertEquals(item.label, 'compute')
                lt.assertEquals(item.filterText, 'compute')
                lt.assertEquals(item.textEdit, {
                    start = offset - 4,
                    finish = offset + 3,
                    newText = item.insertText,
                })
                assert(not found[item.insertText])
                found[item.insertText] = true
            end
            lt.assertEquals(found.compute == true, mode ~= 'Replace')
            lt.assertEquals(found['compute(${1:value})'] == true, mode ~= 'Disable')
        end, { ['Lua.completion.showParams'] = false, ['Lua.completion.callSnippet'] = mode })
    end
end

for _, case in ipairs {
    { 'local function compute', 'comp' },
    { 'function compute', 'comp' },
    { 'function t.compute', 't.comp' },
} do
    TEST_FRAME([[
local t = {}
---@overload fun(first: any)
---@overload fun(second: any)
]] .. case[1] .. '(...) end\n' .. case[2] .. '<??>', function (marks, uri)
        local labels = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.filterText == 'compute' then
                assert(item.kind ~= ls.spec.CompletionItemKind.Snippet)
                lt.assertEquals(assert(item.textEdit).newText, 'compute')
                labels[item.label] = true
            end
        end
        assert(labels['compute(first)'] and labels['compute(second)'])
    end, { ['Lua.completion.callSnippet'] = 'Disable' })
end

for _, show in ipairs { true, false } do
    for _, mode in ipairs { 'Disable', 'Both', 'Replace' } do
        TEST_FRAME([[
---@class Game
---@field event fun(self: self, event: 'start', callback: fun())
---@field event fun(self: self, event: 'stop', callback: fun())
---@field event fun(self: self, event: 'key', key: integer, callback: fun())
local game = {}
function game:event(event, callback) end
game:ev<??>
]], function (marks, uri)
            local plain, snippets = {}, {}
            for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
                lt.assertEquals(item.filterText, 'event')
                local text = assert(item.textEdit).newText
                if item.kind == ls.spec.CompletionItemKind.Snippet then
                    assert(not snippets[text], text)
                    snippets[text] = true
                else
                    lt.assertEquals(text, 'event')
                    assert(not plain[item.label], item.label)
                    plain[item.label] = true
                end
            end
            local labels = show and {
                ['event(event, callback)'] = true,
                ['event(event, key, callback)'] = true,
            } or { event = true }
            lt.assertEquals(plain, mode == 'Replace' and {} or labels)
            lt.assertEquals(snippets, mode == 'Disable' and {} or {
                ['event(${1:event}, ${2:callback})'] = true,
                ['event(${1:event}, ${2:key}, ${3:callback})'] = true,
            })
        end, { ['Lua.completion.showParams'] = show, ['Lua.completion.callSnippet'] = mode })
    end
end

TEST_FRAME([[
---@generic T: number
---@param value T[] # the items
---@param fallback T | "#id" # marker
---@return T[]
local function filterValues(value, fallback) end
filterVal<??>
]], function (marks, uri)
    local item = assert(ls.feature.completion(uri, marks['?'][1][1])[1])
    lt.assertEquals(item.detail, 'function filterValues<T: number>(value: T[], fallback: T | "#id")')
end, { ['Lua.completion.callSnippet'] = 'Disable' })

TEST_FRAME([[
---@param id integer
---@return string, boolean
local function queryInfo(id) end
queryIn<??>
]], function (marks, uri)
    local item = assert(ls.feature.completion(uri, marks['?'][1][1])[1])
    lt.assertEquals(item.detail, 'function queryInfo(id: integer)')
end, { ['Lua.completion.callSnippet'] = 'Disable' })

TEST_FRAME([[
---@overload fun(x: string)
---@overload fun(x: number)
local function compute(x) end
comp<??>
]], function (marks, uri)
    local item = assert(ls.feature.completion(uri, marks['?'][1][1])[1])
    lt.assertEquals(item.documentation, '---@overload fun(x: string)\n---@overload fun(x: number)\n\nlocal function compute(x) end')
end, { ['Lua.completion.displayContext'] = 1 })

for _, case in ipairs {
    { 0, nil },
    { 2, 'local function compute(value)\n    return value' },
    { 9, 'local function compute(value)\n    return value\nend' },
    { 9, nil, '---@meta\n' },
} do
    TEST_FRAME((case[3] or '') .. [[
local before = 1; local function compute(value)
    return value
end; local after = 2
comp<??>
]], function (marks, uri)
        local item = assert(ls.feature.completion(uri, marks['?'][1][1])[1])
        lt.assertEquals(item.label, 'compute(value)')
        lt.assertEquals(assert(item.textEdit).newText, 'compute')
        lt.assertEquals(item.documentation, case[2])
    end, { ['Lua.completion.displayContext'] = case[1] })
end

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
local reassigned = type(false)
reassigned = 'changed'
if reassigned == <??> then end
io.popen('command', '<??>')
os.setlocale(nil, 'nu<??>')
io.stdin:seek('<??>')
io.stdout:setvbuf(<??>)
io.stdin:read('l', '<??>')
io.stdin.seek(io.stdin, '<??>')
io.stdin.seek('<??>')
io.stdin:seek('set', <??>)
---@type integer[]
local ids
table.sort(ids, fun<??>)
load("", "chunk", <??>)
os.setlocale(nil, <??>)
debug.getinfo(1, "Sl<??>")
debug.sethook(function() end, "c<??>")
loadfile("file", <??>)
]], function (marks, uri, scope)
    scope:buildRoots({})
    local metaRoot
    for _, root in ipairs(scope.roots) do
        if root.kind == 'builtin' then
            metaRoot = root
        end
    end
    assert(metaRoot)
    local metaFiles = {}
    local metaUris = {
        metaRoot.uri / 'tools-lua.lua',
        metaRoot.uri / 'basic.lua',
        metaRoot.uri / 'io.lua',
        metaRoot.uri / 'debug.lua',
        metaRoot.uri / 'os.lua',
        metaRoot.uri / 'table.lua',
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
    assert(snippetItem.insertText?:find('${1:', 1, true))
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
        and charpatternDocumentation:find('---' .. ls.locale.get('utf8.charpattern'), 1, true)
        and charpatternDocumentation:find('---@field charpattern string', 1, true))
    local changed
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][15][1])) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            assert(item.label == '"changed"')
            changed = true
        end
    end
    assert(changed)
    for i, expected in ipairs({ "'r'", "'numeric'", "'cur'", '"line"', "'a'", "'set'", false, false }) do
        local labels = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][15+i][1])) do
            if item.kind == ls.spec.CompletionItemKind.EnumMember then
                labels[item.label] = true
            end
        end
        if expected then
            assert(labels[expected], 'missing standard library enum ' .. expected)
        else
            assert(not next(labels), 'unexpected enum at mark ' .. (15+i))
        end
    end
    for index, expected in pairs {
        [1] = "'collect'", [2] = '"collect"', [3] = '"r"', [4] = '"l"', [5] = "'l'",
        [16] = "'r'", [18] = "'cur'",
        [20] = "'l'", [21] = "'cur'", [25] = '"bt"', [26] = '"all"', [29] = '"bt"',
    } do
        local matches = ls.feature.completion(uri, marks['?'][index][1])
        lt.assertEquals(matches[1]?.label, expected, 'standard library default at mark ' .. index)
        assert(matches[1].preselect, 'missing preselection at mark ' .. index)
    end
    for index, expected in pairs { [27] = 'Lfnrtu', [28] = 'lr' } do
        local cursor = marks['?'][index][1]
        local flags = {}
        for _, item in ipairs(ls.feature.completion(uri, cursor)) do
            local edit = assert(item.textEdit)
            lt.assertEquals(edit.start, cursor)
            lt.assertEquals(edit.finish, cursor)
            flags[#flags+1] = edit.newText
        end
        lt.assertEquals(table.concat(flags), expected, 'standard library flags at mark ' .. index)
    end
    local comparator
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][24][1])) do
        if item.label == 'fun(a: integer, b: integer):boolean' then
            comparator = item
        end
    end
    assert(comparator)
    lt.assertEquals(comparator.textEdit?.newText, 'function (${1:a}, ${2:b})\n\t$0\nend')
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
require('<??>')
require 'p<??>'
]], function (marks, uri, scope)
    scope:buildRoots({})
    local workspace, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local packageUri = meta.uri / 'package.lua'
    local packageFile <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    assert(scope:awaitSnapshot(packageUri))
    local direct = workspace.uri / 'pack.lua'
    local nested = workspace.uri / 'pack' / 'util.lua'
    local unrelated = workspace.uri / 'plain.lua'
    local unrelatedFile <close> = ls.file.setServerText(unrelated, "local value = ''")
    for _, moduleUri in ipairs { uri, direct, nested, unrelated } do
        workspace.uriSet[moduleUri] = true
    end
    assert(scope:awaitSnapshot(unrelated))

    local all = { 'pack', 'pack.util', 'plain' }
    for index, expected in ipairs { all, { 'pack', 'pack.util' }, {}, all, all } do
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
    scope.config:set(scope.uri, 'Lua.runtime.pathStrict', false)
    local labels = {}
    for index, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        labels[index] = item.label
    end
    lt.assertEquals(labels, { 'pack', 'pack.util', 'plain', 'util' })
    scope.vm:publish(packageUri, nil)
    scope.vm:publish(unrelated, nil)
    scope.roots = {}
end, {
    ['Lua.runtime.path'] = { '?.lua' },
    ['Lua.runtime.pathStrict'] = true,
})

TEST_FRAME([[
GGG = 1
GGG = function () end
GGG<??>
]], function (marks, uri)
    local candidates = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'GGG' or item.label == 'GGG()' then
            candidates[#candidates+1] = {
                label = item.label,
                kind = item.kind,
                text = item.insertText or item.textEdit?.newText,
            }
        end
    end
    lt.assertEquals(candidates, {
        { label = 'GGG', kind = ls.spec.CompletionItemKind.Field, text = 'GGG' },
        { label = 'GGG()', kind = ls.spec.CompletionItemKind.Function, text = 'GGG' },
    })
end, { ['Lua.completion.callSnippet'] = 'Disable' })

TEST_FRAME([[
myGlobal = 1
local value = 'm<??>'
foo 'm<??>'
m<??>
]], function (marks, uri)
    for index = 1, 2 do
        lt.assertEquals(#ls.feature.completion(uri, marks['?'][index][1]), 0)
    end
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][3][1])) do
        if item.label == 'myGlobal' then
            lt.assertEquals(item.kind, ls.spec.CompletionItemKind.Field)
            return
        end
    end
    error('missing myGlobal outside the string')
end)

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
---@param mode? string @说明
---|> "r" # read
---| "w"
local function open(mode) end
open("<??>")
]], function (marks, uri)
    local matches = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#matches, 2)
    lt.assertEquals(matches[1].label, '"r"')
    lt.assertEquals(matches[1].documentation, 'read')
    lt.assertEquals(matches[2].label, '"w"')
    assert(matches[1].preselect and not matches[2].preselect)
end)

TEST_FRAME([[
---@param callback @说明
---|`function(data) end`
---|`function(err) end`
local function use(callback) end
use(fun<??>)
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = assert(item.textEdit).newText
        end
    end
    lt.assertEquals(found['function(data) end'], 'function(data) end')
    lt.assertEquals(found['function(err) end'], 'function(err) end')
end)

TEST_FRAME([[
---@alias Family
---| "inet" IPv4
---| "inet6": IPv6
--- Local
---
--- socket
---|> "unix"
---@param family Family
local function connect(family) end
connect("<??>")
connect("in<??>")
]], function (marks, uri)
    local selected = ls.feature.completion(uri, marks['?'][1][1])[1]
    lt.assertEquals(selected.label, '"unix"')
    lt.assertEquals(selected.documentation, 'Local\n\nsocket')
    assert(selected.preselect)

    local matches = ls.feature.completion(uri, marks['?'][2][1])
    lt.assertEquals(#matches, 2)
    local docs = {}
    for _, item in ipairs(matches) do
        assert(not item.preselect)
        docs[item.label] = item.documentation
    end
    lt.assertEquals(docs['"inet"'], 'IPv4')
    lt.assertEquals(docs['"inet6"'], 'IPv6')
end)

TEST_FRAME([[
---@alias DeviceSide
---| 'left' # The left side of the device
---| 'right' # The right edge of the device
---| 'up' # value or fallback
---@param side DeviceSide
local function checkSide(side) end
checkSide('LEFT SIDE<??>')
checkSide('edge<??>')
checkSide(dev<??>)
checkSide('unknown<??>')
checkSide(value or fallback<??>)
checkSide(left side<??>)
]], function (marks, uri)
    local function matches(index)
        ---@type table<string, CompletionItem>
        local list = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][index][1])) do
            if item.kind == ls.spec.CompletionItemKind.EnumMember then
                local edit = assert(item.textEdit)
                list[edit.newText] = item
            end
        end
        return list
    end
    local left = assert(matches(1).left)
    local quoted = assert(left.textEdit)
    assert(assert(left.filterText):find('left side', 1, true))
    lt.assertEquals(quoted.start, marks['?'][1][1] - 9)
    lt.assertEquals(quoted.finish, marks['?'][1][1])
    local right = assert(matches(2).right)
    lt.assertEquals(right.documentation, 'The right edge of the device')
    local bare = assert(matches(3)['"left"'])
    lt.assertEquals(assert(bare.textEdit).start, marks['?'][3][1] - 3)
    assert(assert(bare.filterText):find('device', 1, true))
    assert(not next(matches(4)))
    assert(not next(matches(5)))
    local phrase = assert(matches(6)['"left"'].textEdit)
    lt.assertEquals(phrase.start, marks['?'][6][1] - 9)
    lt.assertEquals(phrase.finish, marks['?'][6][1])
end)

for _, marker in ipairs { '|', '|>' } do
    TEST_FRAME([[
---@alias Mode
---| "read" # read access
---{} "write" # write access
---{} "append"
---@param mode Mode
local function open(mode) end
open(<??>)
open("re<??>")
open("wr<??>")
]] % { marker, marker }, function (marks, uri)
        local options = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.kind == ls.spec.CompletionItemKind.EnumMember then
                options[item.label] = item
            end
        end
        local read = assert(options['"read"'])
        local write = assert(options['"write"'])
        local append = assert(options['"append"'])
        lt.assertEquals(read.documentation, 'read access')
        lt.assertEquals(write.documentation, 'write access')
        lt.assertEquals(write.preselect or false, marker == '|>')
        assert(not read.preselect and not append.preselect)

        local matches = ls.feature.completion(uri, marks['?'][2][1])
        lt.assertEquals(#matches, 1)
        lt.assertEquals(matches[1].label, '"read"')
        assert(not matches[1].preselect)

        matches = ls.feature.completion(uri, marks['?'][3][1])
        lt.assertEquals(#matches, 1)
        lt.assertEquals(matches[1].label, '"write"')
        lt.assertEquals(matches[1].preselect or false, marker == '|>')
    end)
end

TEST_FRAME([[
---@alias Level
---| 1
---|> 3 # high
---@alias Pin
---| `gpio.A`
---|> `gpio.B`
---@param level Level
---@param pin Pin
local function set(level, pin) end
set(<??>)
set(1, <??>)
set(1, gpio.A<??>)
---@param level 1|3
local function plain(level) end
plain(<??>)
]], function (marks, uri)
    for index, label in ipairs { '3', 'gpio.B', 'gpio.A' } do
        local matches = ls.feature.completion(uri, marks['?'][index][1])
        local selected = assert(matches[1])
        lt.assertEquals(selected.label, label)
        lt.assertEquals(selected.preselect or false, index ~= 3)
        lt.assertEquals(selected.textEdit?.newText, label)
        if index == 1 then
            lt.assertEquals(selected.documentation, 'high')
            lt.assertEquals(matches[2].label, '1')
        end
    end
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][4][1])) do
        assert(item.kind ~= ls.spec.CompletionItemKind.EnumMember)
    end
end)

TEST_FRAME([[
---@alias First
---|> "x" # first
---| "y"
---@alias Second
---| "x" # second
---|> "y"
---@alias Wrapped Second
---@overload fun(kind: 1, mode: First)
---@param kind 2
---@param mode Wrapped
local function choose(kind, mode) end
choose(2, "<??>")
choose(1, "<??>")
]], function (marks, uri)
    for index, label in ipairs { '"y"', '"x"' } do
        local matches = ls.feature.completion(uri, marks['?'][index][1])
        lt.assertEquals(matches[1].label, label)
        assert(matches[1].preselect and not matches[2].preselect)
        local x = index == 1 and matches[2] or matches[1]
        lt.assertEquals(x.documentation, index == 1 and 'second' or 'first')
    end
end)

TEST_FRAME([[
---@param flags string
---|+ "a"
---|+ "b"
---|+ "c"
local function set(flags) end
set(<??>)
set("aa<??>b")
set("\97<??>b")
set("abc<??>")
set('ab<??>]], function (marks, uri)
    local options = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            options[#options+1] = assert(item.textEdit).newText
        end
    end
    lt.assertEquals(options, { '"a"', '"b"', '"c"' })

    for index = 2, 3 do
        local cursor = marks['?'][index][1]
        local matches = ls.feature.completion(uri, cursor)
        lt.assertEquals(#matches, 1)
        lt.assertEquals(matches[1].textEdit, { start = cursor, finish = cursor, newText = 'c' })
    end
    lt.assertEquals(ls.feature.completion(uri, marks['?'][4][1]), {})
    local cursor = marks['?'][5][1]
    local matches = ls.feature.completion(uri, cursor)
    lt.assertEquals(#matches, 1)
    lt.assertEquals(matches[1].textEdit, { start = cursor, finish = cursor, newText = "c'" })
end)

TEST_FRAME([[
---@alias UserId integer
---@alias(transparent) Resolved UserId
---@type Resolved
local currentId
currentId<??>
]], function (marks, uri)
    local items = ls.feature.completion(uri, marks['?'][1][1])
    local detail
    for _, item in ipairs(items) do
        if item.label == 'currentId' and item.kind == ls.spec.CompletionItemKind.Variable then
            detail = item.detail
        end
    end
    lt.assertEquals(detail, 'UserId')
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
        if item.label == 'globalFunction(value)' then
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

for _, case in ipairs {
    {
        code = [[
---@alias Choice '"alpha"' | '"beta"'
---@param value Choice
local function use(value) end
use('<??>')
]],
        expected = { { "'\"alpha\"'", '"alpha"' }, { "'\"beta\"'", '"beta"' } },
        inString = true,
    },
    {
        code = [[
---@type fun(value: "'alpha'" | "'beta'")
local use
use('<??>')
]],
        expected = { { "'\\'alpha\\''", "\\'alpha\\'" }, { "'\\'beta\\''", "\\'beta\\'" } },
        inString = true,
    },
    {
        code = [[
---@class QuotedEnumMethod
---@field choose fun(self: QuotedEnumMethod, value: "'alpha'" | "'beta'")
local object = {}
object:choose(<??>)
]],
        expected = { { "\"'alpha'\"", "\"'alpha'\"" }, { "\"'beta'\"", "\"'beta'\"" } },
        inString = false,
    },
    {
        code = [[
---@class QuotedEnumField
---@field choose fun(value: "'alpha'" | "'beta'")
local object = {}
object.choose('<??>')
]],
        expected = { { "'\\'alpha\\''", "\\'alpha\\'" }, { "'\\'beta\\''", "\\'beta\\'" } },
        inString = true,
    },
} do
    TEST_FRAME(case.code, function (marks, uri)
        local offset = marks['?'][1][1]
        local results = ls.feature.completion(uri, offset)
        local enums = {}
        for _, item in ipairs(results) do
            if item.kind == ls.spec.CompletionItemKind.EnumMember then
                enums[#enums+1] = { item.label, assert(item.textEdit).newText }
                lt.assertEquals(item.textEdit?.start, offset)
                lt.assertEquals(item.textEdit?.finish, offset)
            end
        end
        if case.inString then
            lt.assertEquals(#results, #case.expected)
        end
        lt.assertEquals(enums, case.expected)
    end)
end

for _, case in ipairs {
    {
        code = [[
---@enum(key) Options
local options = { a = 1, b = 2 }

---@class Settings
---@field option Options

---@param settings Settings
local function configure(settings) end
configure { option = <??> }
]],
        labels = { '"a"', '"b"' },
    },
    {
        code = [[
---@enum(key) Options
local options = { a = 1, b = 2, c = 3 }

---@class Receiver
local Receiver = {}
---@param option Options
function Receiver:choose(option) end
---@return Receiver
function Receiver:self() return self end

---@type Receiver
local receiver
receiver:self(<??>):choose()
]],
        labels = {},
    },
    {
        code = [[
---@enum(key) Options
local options = { a = 1, b = 2, c = 3 }

---@class Receiver
local Receiver = {}
---@return Receiver
function Receiver.create() return Receiver end
---@param option Options
---@return self
function Receiver:choose(option) return self end
---@return Receiver
function Receiver:self() return self end

Receiver.create():choose(<??>):self()
]],
        labels = { '"a"', '"b"', '"c"' },
    },
} do
    TEST_FRAME(case.code, function (marks, uri)
        local results = ls.feature.completion(uri, marks['?'][1][1])
        local labels = {}
        for _, item in ipairs(results) do
            if item.kind == ls.spec.CompletionItemKind.EnumMember then
                labels[#labels+1] = item.label
            end
        end
        lt.assertEquals(labels, case.labels, case.code)
    end)
end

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
        lt.assertEquals(item.textEdit?.start, marks['?'][1][1])
        lt.assertEquals(item.textEdit?.finish, marks['?'][1][1])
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
    local text = assert(scope:getDocument(uri)).text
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
---@overload fun(tag: 'stop')
---@overload fun(tag: 'set', key: 'pause' | 'step', n?: integer)
---@overload fun(tag: 'other', key: 'extra')
local function run(...) end
run('<??>')
run('set', '<??>')
]], function (marks, uri)
    for index, expected in ipairs { { "'other'", "'set'", "'stop'" }, { "'pause'", "'step'" } } do
        local labels = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][index][1])) do
            if item.kind == ls.spec.CompletionItemKind.EnumMember then
                labels[#labels+1] = item.label
            end
        end
        table.sort(labels)
        lt.assertEquals(labels, expected)
    end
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

do
    local catalog = [[
---@type { [string]: integer }
Catalog = { first = 1, second = 2 }
]]
    local holder = '---@class Holder\nHolder = {}\n' .. catalog:gsub('Catalog', 'Holder.items')
    local nested = [[
---@class Car
---@field model string

Catalog = {
    ---@type table<string, Car>
    items = { first = { model = 'A' }, second = { model = 'B' } },
}
]]
    local external = '--!include indexTable\nCatalog.items.<??>'
    local replacement = [[
---@type table<string, Car>
Catalog.items = { other = { model = 'C' } }
Catalog.items.<??>
]]
    for _, example in ipairs {
        { catalog .. 'Catalog.<??>' },
        { 'Catalog.<??>', catalog },
        { holder .. 'Holder.items.<??>' },
        { 'Holder.items.<??>', holder },
        { nested .. 'Catalog.items.<??>' },
        { external, nested },
        { external, (nested:gsub('items =', '["items"] ='):gsub('first =', '["first"] =')) },
        { nested .. replacement, nil, { other = true } },
        { 'local Catalog = { own = true }\nCatalog.<??>', catalog, { own = true } },
    } do
        TEST_FRAME(example[1], function (marks, uri, scope)
            local source = scope.uri / 'catalog.lua'
            local file <close> = example[2] and ls.file.setServerText(source, example[2])
            if file then assert(scope:awaitSnapshot(source)) end
            ---@async
            local function fields()
                local found = {}
                for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
                    found[item.filterText or item.label] = true
                end
                return found
            end
            lt.assertEquals(fields(), example[3] or { first = true, second = true }, (example[2] or '') .. example[1])
            if file and not example[3] and (example[2] == catalog or example[2] == nested) then
                file:setServerText((example[2]:gsub('first', 'third')))
                assert(scope:awaitSnapshot(source))
                lt.assertEquals(fields(), { third = true, second = true })
                local other = scope.uri / 'conflict.lua'
                local conflict <close> = ls.file.setServerText(other, example[2])
                assert(scope:awaitSnapshot(other))
                lt.assertEquals(fields(), {})
                scope.vm:publish(other, nil)
            end
            if file then scope.vm:publish(source, nil) end
        end, { ['Lua.completion.showWord'] = 'Disable' })
    end
end

for _, example in ipairs {
    { 'local t = { s<??> }', { sweet = true, spicy = true } },
    { 'local t = { sweet = 1, s<??> }', { spicy = true } },
    { 'local t = { ["spicy"] = 1, s<??> }', { sweet = true } },
    { 'local t = {}\nt.s<??>', { sweet = true, spicy = true }, ls.spec.CompletionItemKind.Field },
} do
    TEST_FRAME([[
---@alias Flavor 'sweet' | 'spicy' | 'tangy' | 1
---@type { [Flavor]: number }
]] .. example[1], function (marks, uri)
        local found = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.kind == (example[3] or ls.spec.CompletionItemKind.Property) then
                found[item.filterText or item.label] = true
            end
        end
        lt.assertEquals(found, example[2], example[1])
    end, { ['Lua.completion.showWord'] = 'Disable' })
end

TEST_FRAME([[
---@enum Key
local keys = { FIRST = 'alpha', SECOND = 'beta', NUMERIC = 2 }
---@param t table<Key, string>
local function use(t) end
use({ <??> })
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.filterText or item.label] = true
        end
    end
    lt.assertEquals(found, { alpha = true, beta = true })
end, { ['Lua.completion.showWord'] = 'Disable' })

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
            found[item.label] = assert(item.textEdit).newText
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
            found[item.label] = assert(item.textEdit).newText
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
    lt.assertEquals(#results, 1)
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
    lt.assertEquals(#results, 2)
    local expected = { type = true, tag = true }
    for _, item in ipairs(results) do
        assert(expected[item.label] and item.kind == ls.spec.CompletionItemKind.Event)
        expected[item.label] = nil
        lt.assertEquals(item.textEdit, {
            start = marks['?'][1][1] - 1,
            finish = marks['?'][1][1],
            newText = item.label,
        })
    end
    assert(not next(expected))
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
    lt.assertEquals(found.Candidate?.textEdit, {
        start = marks['?'][1][1] - 3,
        finish = marks['?'][1][1] + 6,
        newText = 'Candidate',
    })
end)

TEST_FRAME([[
---@class ABCD
---@see ABCD<??>
]], function (marks, uri)
    local count = 0
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'ABCD' and item.kind == ls.spec.CompletionItemKind.Class then
            count = count + 1
        end
    end
    lt.assertEquals(count, 1)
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
    lt.assertEquals(found.first?.textEdit, {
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
    ---@async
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
    lt.assertEquals(found.localCandidate?.textEdit, {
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
    lt.assertEquals(found.parameterCandidate?.textEdit, {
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
    lt.assertEquals(found.alpha?.textEdit, {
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
    lt.assertEquals(found.alpha?.textEdit, {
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
    lt.assertEquals(found.alpha?.textEdit, {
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
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, 'Candidate')
    lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Class)
end)

TEST_FRAME([[
---@class Candidate
---@class Candidate: Can<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 0)
end)

for _, declaration in ipairs {
    '---@class Candidate\n',
    '',
} do
    local code = declaration .. '---@class Child: <??>\n'
    TEST_FRAME(code, function (marks, uri)
        local found = false
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            assert(item.label ~= 'Child')
            if item.label == 'Candidate' then
                found = true
            end
        end
        lt.assertEquals(found, declaration ~= '')
    end)
end

for _, example in ipairs {
    { "Capture<string, <??>>", "'find'", "'match'" },
    { "Capture<string, 'fi<??>'>", "'find'" },
    { "Capture<string, 'fi<??>", "'find'" },
    { "Capture<string, '<??>", "'find'", "'match'" },
    { "Capture<[integer, string], <??>", "'find'", "'match'" },
    { "Capture<string, 'match', <??>>", 'false', 'true' },
} do
    TEST_FRAME([[
---@alias Mode 'find' | 'match'
---@alias Capture<P, M: Mode, B: boolean = false> P
---@type ]] .. example[1], function (marks, uri)
        local labels = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.kind == ls.spec.CompletionItemKind.EnumMember then
                labels[#labels+1] = item.label
            end
        end
        lt.assertEquals(labels, { table.unpack(example, 2) }, example[1])
    end)
end

TEST_FRAME([[
---@alias Action<T: 'file', Op: 'open'|'close'> T
---@alias Action<T: 'text', Op: 'edit'> T
---@type Action<'text', "<??>">
]], function (marks, uri)
    local items = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#items, 1)
    lt.assertEquals(items[1].textEdit.newText, '"edit"')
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

for _, code in ipairs {
    [[
---@class Candidate
local value
---@type Can<??>
]],
    [[
---@alias Candidate Missing
---@type Can<??>
]],
    [[
---@class Candidate
local value
---@type Missing|Can<??>
]],
    [[
---@class Candidate
---@param value Can<??>
]],
} do
    TEST_FRAME(code, function (marks, uri)
        local items = ls.feature.completion(uri, marks['?'][1][1])
        lt.assertEquals(#items, 1)
        lt.assertEquals(items[1].label, 'Candidate')
        lt.assertEquals(items[1].kind, ls.spec.CompletionItemKind.Class)
    end)
end

for _, code in ipairs {
    [[
---@class Example
local value
---@type <??>
]],
    [[
---@param aaa <??>
function f(aaa, bbb, ccc)
end
]],
} do
    TEST_FRAME(code, function (marks, uri)
        assert(#ls.feature.completion(uri, marks['?'][1][1]) > 0)
    end, { ['Lua.completion.callSnippet'] = 'Both' })
end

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

for _, case in ipairs {
    { [[
---@class AAA
---@class AAA
---@type AAA<??>
]], 'AAA' },
    { [[
---@class AAA
---@class AAA
---@class BBB: AAA<??>
]], 'AAA' },
    { [[
---@class ZZZZZ.XXXX
---@class ZZZZZ.XXXX
---@class ZZZZZ.XXXX
---@class ZZZZZ.XXXX
---@class ZZZZZ.XXXX
---@type <??>
]], 'ZZZZZ.XXXX' },
} do
    TEST_FRAME(case[1], function (marks, uri)
        local count = 0
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.label == case[2] then
                count = count + 1
                lt.assertEquals(item.kind, ls.spec.CompletionItemKind.Class)
            end
        end
        lt.assertEquals(count, 1)
    end)
end

TEST_FRAME([[
---@class AAA
---@class AAA
---@class BBB: A<??>
]], function (marks, uri)
    local items = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#items, 1)
    lt.assertEquals(items[1].label, 'AAA')
    lt.assertEquals(items[1].kind, ls.spec.CompletionItemKind.Class)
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
    lt.assertEquals(found['Package.Type']?.textEdit, {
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
    lt.assertEquals(found.ZedType?.textEdit, {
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

for _, case in ipairs {
    { [[
---@param <??>
function f(a, b, c)
end
]], { a = true, b = true, c = true }, 'a, b, c',
       'a ${1:any}\n---@param b ${2:any}\n---@param c ${3:any}' },
    { [[
---@param <??>
function f(a, b, c) end
function f2(a) end
]], { a = true, b = true, c = true }, 'a, b, c',
       'a ${1:any}\n---@param b ${2:any}\n---@param c ${3:any}' },
    { [[
local function outer()
    ---@param <??>
    function f(a, b, c)
    end
end
]], { a = true, b = true, c = true }, 'a, b, c',
       'a ${1:any}\n---@param b ${2:any}\n---@param c ${3:any}' },
    { [[
---@param <??>
function mt:f(a, b, c, ...)
end
]], { self = true, a = true, b = true, c = true, ['...'] = true }, 'a, b, c, ...',
       'a ${1:any}\n---@param b ${2:any}\n---@param c ${3:any}\n---@param ... ${4:any}' },
    { [[
---@param aa<??>
function f(aaa, bbb, ccc)
end
]], { aaa = true } },
} do
    TEST_FRAME(case[1], function (marks, uri)
        local names = {}
        local snippet
        local items = ls.feature.completion(uri, marks['?'][1][1])
        for _, item in ipairs(items) do
            if item.kind == ls.spec.CompletionItemKind.Interface then
                assert(not names[item.label])
                names[item.label] = true
            else
                lt.assertEquals(item.kind, ls.spec.CompletionItemKind.Snippet)
                assert(not snippet)
                snippet = item
            end
        end
        lt.assertEquals(names, case[2])
        if case[3] then
            assert(snippet)
            lt.assertEquals(snippet.label, case[3])
            lt.assertEquals(snippet.insertText, case[4])
        else
            assert(not snippet)
        end
    end, { ['Lua.completion.callSnippet'] = 'Both' })
end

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

for _, declaration in ipairs {
    'function f(x<??>)',
    'function f(<??>',
    'function f(<??>)',
} do
    local code = [[
---@param xyz Class
---@param xxx Class
]] .. declaration
    TEST_FRAME(code, function (marks, uri)
        local found = {}
        local items = ls.feature.completion(uri, marks['?'][1][1])
        lt.assertEquals(#items, 3)
        for _, item in ipairs(items) do
            found[item.label] = item.kind
        end
        lt.assertEquals(found, {
            ['xyz, xxx'] = ls.spec.CompletionItemKind.Snippet,
            xyz = ls.spec.CompletionItemKind.Interface,
            xxx = ls.spec.CompletionItemKind.Interface,
        })
    end, { ['Lua.completion.callSnippet'] = 'Both' })
end

TEST_FRAME([[
local outer = 1
function f(<??>)
end
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'outer' then
            found = true
        end
    end
    assert(found)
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
    lt.assertEquals(#results, 2)
    for _, item in ipairs(results) do
        if item.kind == ls.spec.CompletionItemKind.Field then
            found[item.label] = true
        end
    end
    assert(found.name and found.id)
end)

for _, case in ipairs {
    { 'number', '.', { GGG = ls.spec.CompletionItemKind.Field, ['GGG()'] = ls.spec.CompletionItemKind.Function } },
    { 'string', '.', { GGG = ls.spec.CompletionItemKind.Field, ['GGG()'] = ls.spec.CompletionItemKind.Function } },
    { 'number', ':', { ['GGG()'] = ls.spec.CompletionItemKind.Method } },
    { 'function', '.', { ['GGG()'] = ls.spec.CompletionItemKind.Function } },
    { 'fun()', '.', { ['GGG()'] = ls.spec.CompletionItemKind.Function } },
    { 'any', '.', { ['GGG()'] = ls.spec.CompletionItemKind.Function } },
    { 'Alias', '.', { GGG = ls.spec.CompletionItemKind.Field, ['GGG()'] = ls.spec.CompletionItemKind.Function } },
} do
    local code = ([[
---@alias Alias number
---@class C
---@field GGG FIELD_TYPE
---@field unrelated number
local t = {}
t.GGG = function () end
tTRIGGERGGG<??>
]]):gsub('FIELD_TYPE', case[1]):gsub('TRIGGER', case[2])
    TEST_FRAME(code, function (marks, uri)
        local found = {}
        local snippetFound = false
        local items = ls.feature.completion(uri, marks['?'][1][1])
        for _, item in ipairs(items) do
            if item.kind == ls.spec.CompletionItemKind.Snippet then
                assert(not snippetFound and item.label == 'GGG()')
                snippetFound = true
            else
                assert(not found[item.label])
                found[item.label] = item.kind
            end
        end
        assert(snippetFound)
        lt.assertEquals(found, case[3])
    end, { ['Lua.completion.callSnippet'] = 'Both' })
end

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
---@class Element
---@field world integer
local Element = {}
---@type Element
local direct
---@type Element[]
local array
local b = direct
local c = array[1].<??>
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'world' and item.kind == ls.spec.CompletionItemKind.Field then
            found = true
        end
    end
    assert(found)
end, { ['Lua.completion.callSnippet'] = 'Both' })

for _, case in ipairs {
    { ':', '', 'method1(input)', ls.spec.CompletionItemKind.Method },
    { '.', '', 'method1(self, input)', ls.spec.CompletionItemKind.Method },
    { ':', 'function InheritedCompletionChild:method1(other) end', 'method1(other)', ls.spec.CompletionItemKind.Method },
} do
    local code = ([[
---@class InheritedCompletionParent
InheritedCompletionParent = {}
function InheritedCompletionParent:method1(input) end
---@class InheritedCompletionChild: InheritedCompletionParent
InheritedCompletionChild = {}
OVERRIDE
---@class InheritedCompletionUnrelated
InheritedCompletionUnrelated = {}
function InheritedCompletionUnrelated:extra() end
InheritedCompletionChildTRIGGER<??>
]]):gsub('OVERRIDE', case[2]):gsub('TRIGGER', case[1])
    TEST_FRAME(code, function (marks, uri)
        local found = {}
        local snippetFound = false
        local items = ls.feature.completion(uri, marks['?'][1][1])
        for _, item in ipairs(items) do
            if item.kind == ls.spec.CompletionItemKind.Snippet then
                assert(not snippetFound and item.label == case[3], ls.inspect(items))
                snippetFound = true
            else
                assert(not found[item.label], ls.inspect(items))
                found[item.label] = item.kind
            end
        end
        assert(snippetFound)
        lt.assertEquals(found, { [case[3]] = case[4] })
    end, { ['Lua.completion.callSnippet'] = 'Both' })
end

TEST_FRAME([[
---@class LocalParent
local parent = {}
function parent:method1(input) end
---@class LocalChild: LocalParent
local child = {}
child:<??>
]], function (marks, uri)
    local items = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#items, 1)
    lt.assertEquals(items[1].label, 'method1(input)')
    lt.assertEquals(items[1].kind, ls.spec.CompletionItemKind.Method)
end)

TEST_FRAME([[
---@class DeclaredParent
---@field method1 number
local parent = {}
function parent:method1(input) end
---@class DeclaredChild: DeclaredParent
local child = {}
child.<??>
]], function (marks, uri)
    local kinds = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        kinds[item.label] = item.kind
    end
    lt.assertEquals(kinds, {
        method1 = ls.spec.CompletionItemKind.Field,
        ['method1(self, input)'] = ls.spec.CompletionItemKind.Method,
    })
end)

-- 同一函数同时来自类方法与模块返回记录时只显示一次。
TEST_FRAME([[
local api = require 'demo'
api.<??>
]], function (marks, uri, scope)
    scope:buildRoots({})
    local root, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local packageUri = meta.uri / 'package.lua'
    local moduleUri = root.uri / 'demo.lua'
    root.uriSet[moduleUri] = true
    local library <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    local file <close> = ls.file.setServerText(moduleUri, [[
---@class Demo
local api = {}
function api.run(input) end
return api
]])
    assert(scope:awaitSnapshot(packageUri))
    assert(scope:awaitSnapshot(moduleUri))
    local items = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#items, 1)
    lt.assertEquals(items[1].label, 'run(input)')
    scope.vm:publish(moduleUri, nil)
    scope.vm:publish(packageUri, nil)
end)

TEST_FRAME([[
logger.deb<??>
]], function (marks, uri, scope)
    local declaration <close> = ls.file.setServerText(scope.uri / 'logger.lua', [[
---@class Logger
logger = {}
]])
    local members <close> = ls.file.setServerText(scope.uri / 'members.lua', [[
---@class Logger
---@field debug fun(...): string
local Logger = Class 'Logger'
]])
    local factory <close> = ls.file.setServerText(scope.uri / 'factory.lua', "logger = new 'Logger' {}")
    for _, file in ipairs { declaration, members, factory } do
        assert(scope:awaitSnapshot(file.uri))
    end
    local items = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#items, 1)
    lt.assertEquals(items[1].label, 'debug(...)')
end)

for _, annotation in ipairs {
    '---@return self',
    '---@overload fun(self: Parent, value: string): self',
} do
    TEST_FRAME([[
---@class Parent
local parent = {}
]] .. annotation .. '\n' .. [[
function parent:chain(value) end
---@class Child: Parent
---@field childOnly integer
local child = {}
child:chain('x').<??>
]], function (marks, uri)
        local kinds = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            kinds[item.label] = item.kind
        end
        lt.assertEquals(kinds, {
            childOnly = ls.spec.CompletionItemKind.Field,
            ['chain(self, value)'] = ls.spec.CompletionItemKind.Method,
        })
    end)
end

TEST_FRAME([[
---@class OverloadCompletionParent
OverloadCompletionParent = {}
---@overload fun(self: OverloadCompletionParent, input: string)
---@overload fun(self: OverloadCompletionParent, input: number)
function OverloadCompletionParent:method1(input) end
---@class OverloadCompletionChild: OverloadCompletionParent
OverloadCompletionChild = {}
OverloadCompletionChild:<??>
]], function (marks, uri)
    local items = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#items, 1)
    lt.assertEquals(items[1].label, 'method1(input)')
    assert(items[1].detail:find('input: string', 1, true), items[1].detail)
    assert(items[1].detail:find('input: number', 1, true), items[1].detail)
end)

for _, case in ipairs {
    { ':', 'bind(obj)', 'bind(${1:obj})' },
    { '.', 'bind(self, obj)', 'bind(${1:self}, ${2:obj})' },
} do
    TEST_FRAME(([[
---@class Host
local host = {}
---@param obj table
---@overload fun(self, obj: function)
---@overload fun(obj: string)
---@overload fun(self: Host, obj: integer)
function host:bind(obj) end
host%sbi<??>
]]):format(case[1]), function (marks, uri)
        local items = ls.feature.completion(uri, marks['?'][1][1], { snippetSupport = true })
        lt.assertEquals(#items, 1)
        lt.assertEquals(items[1].label, case[2])
        lt.assertEquals(items[1].insertText, case[3])
        lt.assertEquals(items[1].textEdit?.newText, case[3])
    end, { ['Lua.completion.callSnippet'] = 'Replace' })
end

TEST_FRAME([[
---@class UpdatedCompletionChild: UpdatedCompletionParent
UpdatedCompletionChild = {}
UpdatedCompletionChild:<??>
]], function (marks, uri, scope)
    local parentUri = scope.uri / 'completion-parent.lua'
    local parent <close> = ls.file.setServerText(parentUri, [[
---@class UpdatedCompletionParent
UpdatedCompletionParent = {}
function UpdatedCompletionParent:first() end
]])
    assert(scope:awaitSnapshot(parentUri))
    ---@async
    local function getNames()
        local names = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            names[item.label] = item.kind
        end
        return names
    end
    lt.assertEquals(getNames(), { ['first()'] = ls.spec.CompletionItemKind.Method })
    parent:setServerText([[
---@class UpdatedCompletionParent
UpdatedCompletionParent = {}
function UpdatedCompletionParent:second() end
]])
    assert(scope:awaitSnapshot(parentUri))
    lt.assertEquals(getNames(), { ['second()'] = ls.spec.CompletionItemKind.Method })
    scope.vm:publish(parentUri, nil)
    scope.vm:flushPublications()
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

for _, case in ipairs {
    { 'f({aaa <??>})', 0 },
    { 'f({ { <??> } })', 0 },
} do
    TEST_FRAME(([[
---@class TableArgumentFieldPositions
---@field aaa number
---@field bbb number
---@param x TableArgumentFieldPositions
local function f(x) end
EXPRESSION
]]):gsub('EXPRESSION', case[1]), function (marks, uri)
        local items = ls.feature.completion(uri, marks['?'][1][1])
        lt.assertEquals(#items, case[2], ls.inspect(items))
    end)
end

for _, expression in ipairs {
    'f({aaa + <??>})',
    'f({aaa = <??>})',
} do
    TEST_FRAME(([[
---@class TableArgumentExpressionPositions
---@field aaa number
---@param x TableArgumentExpressionPositions
local function f(x) end
EXPRESSION
]]):gsub('EXPRESSION', expression), function (marks, uri)
        local found = false
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            found = found or item.filterText == 'f'
        end
        assert(found, expression)
    end)
end

TEST_FRAME([[
local function f(x) end
f({aaa <??>})
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found = found or item.filterText == 'f'
    end
    assert(found)
end)

for _, case in ipairs {
    { 'string[][]', 'f({ { <??> } })' },
    { 'table<integer, table>', 'f({ { <??> } })' },
    { 'TableArgumentNestedFields', 'f({ nested = { <??> } })' },
} do
    TEST_FRAME(([[
---@class TableArgumentNestedFields
---@field nested table
---@param x TYPE
local function f(x) end
EXPRESSION
]]):gsub('TYPE', case[1]):gsub('EXPRESSION', case[2]), function (marks, uri)
        local found = false
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            found = found or item.filterText == 'f'
        end
        assert(found, case[1])
    end)
end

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
--!include stringmethods
---@return string
local function f() end
local s = f()
s.<??>
]], function (marks, uri)
    local found = false
    local items = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(items) do
        found = found or item.label == 'sub(self, start)'
    end
    assert(found, ls.inspect(items))
end)

TEST_FRAME([[
--!include stringmethods
---@type string
local s
s.<??>
]], function (marks, uri)
    assert(#ls.feature.completion(uri, marks['?'][1][1]) > 0)
end)

TEST_FRAME([[
--!include stringmethods
local value = ('text').<??>
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found = found or item.label == 'sub(self, start)'
    end
    assert(found)
end)

TEST_FRAME([[
---@class integer: number
---@class number
---@field marker boolean
local value = (1).<??>
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found = found or item.label == 'marker'
    end
    assert(found)
end)

TEST_FRAME([[
---@class table
---@field marker integer
local value = {}
value.<??>
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found = found or item.label == 'marker'
    end
    assert(found)
end)

TEST_FRAME([[
---@class function
---@field marker integer
local function value() end
value.<??>
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found = found or item.label == 'marker'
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

for _, declaration in ipairs { 'local function', 'function' } do
    TEST_FRAME(([[
---@overload fun(x: number)
---@overload fun(x: number, y: number)
DECLARATION fff(...) end
fff<??>
]]):gsub('DECLARATION', declaration), function (marks, uri)
        local found = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.kind == ls.spec.CompletionItemKind.Function
            and (item.label == 'fff(x)' or item.label == 'fff(x, y)') then
                found[item.label] = true
            end
        end
        lt.assertEquals(found, { ['fff(x)'] = true, ['fff(x, y)'] = true })
    end, { ['Lua.completion.callSnippet'] = 'Both' })
end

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

for _, case in ipairs {
    { 'a', 'foo(${1:a}, ${2:b?}, ${3:c?}, ${4:...})' },
    { 'a?', 'foo(${1:a?}, ${2:b?}, ${3:c?}, ${4:...})' },
} do
    local code = ([[
---@param FIRST any
---@param b? any
---@param c? any
---@vararg any
local function foo(a, b, c, ...) end
foo<??>
]]):gsub('FIRST', case[1])
    TEST_FRAME(code, function (marks, uri)
        local found = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.label == 'foo(a, b, c, ...)' then
                found[item.kind] = item.insertText
            end
        end
        lt.assertEquals(found[ls.spec.CompletionItemKind.Function], 'foo')
        lt.assertEquals(found[ls.spec.CompletionItemKind.Snippet], case[2])
    end, { ['Lua.completion.callSnippet'] = 'Both' })
end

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
    lt.assertEquals(#results, 4)
    for _, item in ipairs(results) do
        found[item.label] = found[item.label] or {}
        found[item.label][item.kind] = item.insertText
    end
    lt.assertEquals(found['compute(first)'][ls.spec.CompletionItemKind.Function], 'compute')
    lt.assertEquals(found['compute(first)'][ls.spec.CompletionItemKind.Snippet], 'compute(${1:first})')
    lt.assertEquals(found['compute(first, second)'][ls.spec.CompletionItemKind.Function], 'compute')
    lt.assertEquals(found['compute(first, second)'][ls.spec.CompletionItemKind.Snippet], 'compute(${1:first}, ${2:second})')
end, { ['Lua.completion.callSnippet'] = 'Both' })

TEST_FRAME([[
---@param f fun(a: any, b: any)
local function foo(f) end
foo<??>
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'foo(f)' then
            found[item.kind] = item.insertText
        end
    end
    lt.assertEquals(found[ls.spec.CompletionItemKind.Function], 'foo')
    lt.assertEquals(found[ls.spec.CompletionItemKind.Snippet], 'foo(${1:f})')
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

for _, case in ipairs {
    { 'use({ <??> })', { alpha = true, beta = true }, true },
    { 'use({\n    alpha = 1,\n    <??>\n})', { beta = true }, true },
    { 'use({alpha = 1,<??>})', { beta = true }, true },
    { 'use({alpha = 1, beta = 2, <??>})', {}, true },
    { 'use({zzz<??>})', {}, true },
    { 'use({ alpha <??> })', {}, false },
    { 'use({ { <??> } })', {}, false },
} do
    local code = ([[
---@class OptionsFields
---@field alpha number # first
---@field beta number # second
---@param options OptionsFields
local function use(options) end
CALL
]]):gsub('CALL', case[1])
    TEST_FRAME(code, function (marks, uri)
        local found = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if case[3] then
                lt.assertEquals(item.kind, ls.spec.CompletionItemKind.Property)
            end
            if item.kind == ls.spec.CompletionItemKind.Property then
                assert(not found[item.label])
                found[item.label] = true
            end
        end
        lt.assertEquals(found, case[2])
    end, { ['Lua.completion.callSnippet'] = 'Both' })
end

for _, code in ipairs {
    [[
---@param options number[]
local function use(options) end
use({ u<??> })
]],
    [[
local function use(options) end
use({ u<??> })
]],
    [[
---@param options { alpha: number } | number[]
local function use(options) end
use({ u<??> })
]],
    [[
---@param options { alpha: number }
local function use(options) end
use({ alpha = u<??> })
]],
} do
    TEST_FRAME(code, function (marks, uri)
        local found = false
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.filterText == 'use' then
                found = true
            end
        end
        assert(found, code)
    end)
end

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
---@param x {damage: integer, count: integer, health: integer}
local function f(x) end
f {<??>}
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = true
        end
    end
    lt.assertEquals(found, { damage = true, count = true, health = true })
end)

TEST_FRAME([[
---@class A
---@field x number
---@field y? number
---@field z number
---@type A
local t = { <??> }
]], function (marks, uri)
    local found = {}
    local labels = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = assert(item.textEdit).newText
            labels[#labels+1] = item.label
        end
    end
    lt.assertEquals(found, { x = 'x', ['y?'] = 'y', z = 'z' })
    lt.assertEquals(labels, { 'x', 'y?', 'z' })
end)

TEST_FRAME([[
---@param x { required: integer, optional?: integer }
local function f(x) end
f {<??>}
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = assert(item.textEdit).newText
        end
    end
    lt.assertEquals(found, { required = 'required', ['optional?'] = 'optional' })
end)

TEST_FRAME([[
---@alias Foo Foo[]
---@type Foo
local foo
foo = {"<??>"}
]], function (marks, uri)
    lt.assertEquals(#ls.feature.completion(uri, marks['?'][1][1]), 0)
end)

for _, case in ipairs {
    { '\n', '' },
    { '', '---comment 3\n---comment 3\n---| 3\n' },
} do
    local code = [[
---this is
---a multi line
---comment
---@alias XXXX
---comment 1
---comment 1
---| 1
---comment 2
---comment 2
---| 2
]] .. case[1] .. [[
---@param x XXXX
local function f(x) end
]] .. case[2] .. [[
f(<??>)
]]
    TEST_FRAME(code, function (marks, uri)
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            assert(item.kind ~= ls.spec.CompletionItemKind.EnumMember)
        end
    end)
end

TEST_FRAME([[
---@class A
---@field x number
---@field y? number
---@field z number
---@param t A
local function f(t) end
f {<??>}
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = assert(item.textEdit).newText
        end
    end
    lt.assertEquals(found, { x = 'x', ['y?'] = 'y', z = 'z' })
end)

for _, case in ipairs {
    { '.', '', { length = ls.spec.CompletionItemKind.Field, ['push(self)'] = ls.spec.CompletionItemKind.Method } },
    { ':', '', { ['push()'] = ls.spec.CompletionItemKind.Method } },
    { '.', 'value', { length = ls.spec.CompletionItemKind.Field, ['push(self, value)'] = ls.spec.CompletionItemKind.Method } },
    { ':', 'value', { ['push(value)'] = ls.spec.CompletionItemKind.Method } },
} do
    local code = ([[
---@class Array<T>: { [integer]: T }
---@field length integer
local Array
function Array:push(PARAM) end
---@type Array<string>
local a
local function consume(value) end
consume(aTRIGGER<??>)
]]):gsub('PARAM', case[2]):gsub('TRIGGER', case[1])
    TEST_FRAME(code, function (marks, uri)
        local found = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            found[item.label] = item.kind
        end
        lt.assertEquals(found, case[3])
    end)
end

for _, trigger in ipairs { '.', ':' } do
    local code = ([[
---@class Array<T>: { [integer]: T }
---@field length integer
local Array
function Array:push(value) end
---@type Array<string>
local a
local function consume(value) end
consume(aTRIGGERpu<??>sh)
]]):gsub('TRIGGER', trigger)
    TEST_FRAME(code, function (marks, uri)
        local results = ls.feature.completion(uri, marks['?'][1][1])
        lt.assertEquals(#results, 1)
        lt.assertEquals(results[1].textEdit, {
            start = marks['?'][1][1] - 2,
            finish = marks['?'][1][1] + 2,
            newText = 'push',
        })
    end)
end

TEST_FRAME([[
---@class Box<T>
local Box
---@overload fun(text: string)
---@param number integer
function Box:push(number) end
---@type Box<number>
local box
local function consume(value) end
consume(box:<??>)
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        found[item.label] = item.kind
    end
    lt.assertEquals(found, {
        ['push(number)'] = ls.spec.CompletionItemKind.Method,
        ['push(text)'] = ls.spec.CompletionItemKind.Method,
    })
end)

TEST_FRAME([[
---@class Array<T>: { [integer]: T }
---Array length documentation.
---@field length integer
---@type Array<string>
local a
local function consume(value) end
consume(a.len<??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].detail, 'integer')
    local documentation = results[1].documentation
    assert(type(documentation) == 'string'
        and documentation:find('---Array length documentation.', 1, true))
end)

for _, case in ipairs {
    { '.', {
        value = ls.spec.CompletionItemKind.Field,
        ['method(self, first, second)'] = ls.spec.CompletionItemKind.Method,
        ['static(first, second)'] = ls.spec.CompletionItemKind.Function,
    } },
    { ':', {
        ['method(first, second)'] = ls.spec.CompletionItemKind.Method,
        ['static(second)'] = ls.spec.CompletionItemKind.Function,
    } },
} do
    local code = ([[
---@class Box<T>
---@field value T
local Box
function Box:method(first, second) end
function Box.static(first, second) end
---@class Other<T>
local Other
function Other:unrelated() end
---@type Box<string>
local box
local function consume(value) end
consume(boxTRIGGER<??>)
]]):gsub('TRIGGER', case[1])
    TEST_FRAME(code, function (marks, uri)
        local found = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            found[item.label] = item.kind
        end
        lt.assertEquals(found, case[2])
    end)
end

for _, case in ipairs {
    { '.', {
        ['method1(self)'] = ls.spec.CompletionItemKind.Method,
        ['method2(self)'] = ls.spec.CompletionItemKind.Method,
        ['static1(tt)'] = ls.spec.CompletionItemKind.Function,
        ['static2(tt)'] = ls.spec.CompletionItemKind.Function,
    } },
    { ':', {
        ['method1()'] = ls.spec.CompletionItemKind.Method,
        ['method2()'] = ls.spec.CompletionItemKind.Method,
        ['static1()'] = ls.spec.CompletionItemKind.Function,
        ['static2()'] = ls.spec.CompletionItemKind.Function,
    } },
} do
    local code = ([[
---@class A
local M = {}
function M:method1() end
function M.static1(tt) end
function M:method2() end
function M.static2(tt) end
---@type A
local a
aTRIGGER<??>
]]):gsub('TRIGGER', case[1])
    TEST_FRAME(code, function (marks, uri)
        local found = {}
        local items = ls.feature.completion(uri, marks['?'][1][1])
        lt.assertEquals(#items, 4)
        for _, item in ipairs(items) do
            found[item.label] = item.kind
        end
        lt.assertEquals(found, case[2])
    end)
end

TEST_FRAME([[
---@class A
---@field one number
---@field optional? number
---@type A
local t = { one = 1, opt<??>ional }
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = item.textEdit
        end
    end
    lt.assertEquals(found, {
        ['optional?'] = {
            start = marks['?'][1][1] - 3,
            finish = marks['?'][1][1] + 5,
            newText = 'optional',
        },
    })
end)

TEST_FRAME([[
---@param x { value?: integer } | { value: integer }
local function f(x) end
f {<??>}
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property then
            found[item.label] = assert(item.textEdit).newText
        end
    end
    lt.assertEquals(found, { value = 'value' })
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
---@class Options
---@field iffff number
---@param x Options
local function f(x) end
f({if<??>})
]], function (marks, uri)
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property and item.label == 'iffff' then
            found = true
        end
    end
    assert(found)
end, { ['Lua.completion.callSnippet'] = 'Both' })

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

for _, call in ipairs {
    '---@param x A\nlocal function f(x) end\nf({zzz<??>})',
    '---@param y A\nlocal function f(x, y) end\nf(1, {<??>})',
} do
    local code = [[
---@class A
---@field zzzz number
]] .. call
    TEST_FRAME(code, function (marks, uri)
        local items = ls.feature.completion(uri, marks['?'][1][1])
        lt.assertEquals(#items, 1)
        lt.assertEquals(items[1].label, 'zzzz')
        lt.assertEquals(items[1].kind, ls.spec.CompletionItemKind.Property)
    end, { ['Lua.completion.callSnippet'] = 'Both' })
end

TEST_FRAME([[
---@class Namespace.Item
---@type Namespace.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    local found
    for _, item in ipairs(results) do
        if item.label == 'Namespace.Item' then
            found = item
        end
    end
    assert(found)
    lt.assertEquals(found.kind, ls.spec.CompletionItemKind.Class)
    lt.assertEquals(found.textEdit, {
        start = marks['?'][1][1] - #'Namespace.',
        finish = marks['?'][1][1],
        newText = 'Namespace.Item',
    })
end)

for _, case in ipairs {
    { initializer = '', signature = 'fun()' },
    { initializer = ' = {}', signature = 'fun(value: string)' },
} do
    TEST_FRAME(([[
---@class DeclaredCallbackField
---@field on SIGNATURE
---@field value number
local cINITIALIZER
c:<??>
]]):gsub('INITIALIZER', case.initializer):gsub('SIGNATURE', case.signature), function (marks, uri)
        local results = ls.feature.completion(uri, marks['?'][1][1])
        lt.assertEquals(#results, 1)
        lt.assertEquals(results[1].label, 'on')
        lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Field)
        lt.assertEquals(results[1].textEdit.newText, 'on')
    end)
end

TEST_FRAME([[
---@class DeclaredCallbackInstance
---@field on fun(value: string)
---@type DeclaredCallbackInstance
local c
c:<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, 'on()')
    lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Function)
end)

TEST_FRAME([[
---@class DeclaredCallbackMethod
local c = {}
function c:on(value) end
c:<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, 'on(value)')
    lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Method)
end)

TEST_FRAME([[
---@class DeclaredCallbackMethodWithType
---@field on fun()
local c = {}
function c:on(value) end
c:<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, 'on()')
end)

TEST_FRAME([[
---@class c
---@field abc fun()
---@field abc2 fun()

---@param p c
local function f(p) end

f({
    abc = function(s)
        local abc3
        abc<??>
    end,
})
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    for _, item in ipairs(results) do
        if item.label == 'abc3' and item.kind == ls.spec.CompletionItemKind.Variable then
            return
        end
    end
    error('local variable completion missing')
end)

TEST_FRAME([[
---@class Options
---@field page number
---@field active boolean
---@param opts Options
local function acceptOptions(opts) end
acceptOptions({
<??>
})
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
end)

for _, case in ipairs {
    { [[
---@class A
---@field private x number
---@field y number
---@type A
local t
]], 'y' },
    { [[
---@class A
---@field private x number
---@field protected y number
---@field z number
---@class B: A
local t
]], 'z' },
    { [[
---@class A
---@field private x number
---@field protected y number
---@field z number
---@class B: A
---@type B
local t
]], 'z' },
} do
    TEST_FRAME(case[1] .. '\nt.<??>', function (marks, uri)
        local count = 0
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.label == case[2] and item.kind == ls.spec.CompletionItemKind.Field then
                count = count + 1
            end
        end
        lt.assertEquals(count, 1)
    end)
end

TEST_FRAME([[
---@type { [1]: number }
local values
values.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    local found
    for _, item in ipairs(results) do
        if item.label == '1' and item.kind == ls.spec.CompletionItemKind.Field then
            found = item
        end
    end
    assert(found)
    lt.assertEquals(found.textEdit?.newText, '[1]')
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
    lt.assertEquals(found.kind, ls.spec.CompletionItemKind.Field)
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
---@class BoundIndexed
---@field [1] string
---@field size integer
local values = {}
values.<??>
]], function (marks, uri)
    local offset = marks['?'][1][1]
    local edits = {}
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        edits[item.label] = item.textEdit
    end
    lt.assertEquals(edits['1'], { start = offset - 1, finish = offset, newText = '[1]' })
    lt.assertEquals(edits.size, { start = offset, finish = offset, newText = 'size' })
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
_ENV = {}
---@class Options
---@field x number
---@field y number
---@type Options
local options = { <??> }
]], function (marks, uri)
    local found = {}
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    for _, item in ipairs(results) do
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
local options = { x<??> }
]], function (marks, uri)
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property and item.label == 'x' then
            return
        end
    end
    error('table field completion missing')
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

---@async
local function checkCallbackLabel(uri, offset, expected)
    local labels = {}
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        if item.kind == ls.spec.CompletionItemKind.Function and item.label:sub(1, 4) == 'fun(' then
            labels[#labels+1] = item.label
        end
    end
    lt.assertEquals(labels, { expected })
end

-- 泛型回调只从已填写的实参推断，各调用点独立，支持前缀和在已有实参前插入。
TEST_FRAME([[
---@class User
---@field id integer
---@type User[]
local users
---@type string[]
local names
---@generic T, R
---@param list T[]
---@param callback fun(v: T, k: integer): R
local function map(list, callback) end
map(names, fun<??>)
map(users, <??>)
---@generic T
---@param callback fun(v: T)
---@param list T[]
local function each(callback, list) end
each(fun<??>, users)
]], function (marks, uri)
    local expected = {
        'fun(v: string, k: integer):any',
        'fun(v: User, k: integer):any',
        'fun(v: User)',
    }
    for _, index in ipairs { 1, 2, 3, 1 } do
        checkCallbackLabel(uri, marks['?'][index][1], expected[index])
    end
end)

TEST_FRAME([[
---@class Source
local source = {}
---@overload fun<T>(tag: 'each', list: T[], callback: fun(item: T))
---@overload fun<T>(self, tag: 'find', list: T[], callback: fun(test: T): boolean)
function source:run(...) end
---@type integer[]
local ids
source:run('each', ids, fun<??>)
source.run(source, 'find', ids, fun<??>)
---@generic T: string
---@param callback fun(key: T)
---@param fallback T
local function withDefault(callback, fallback) end
withDefault(fun<??>)
]], function (marks, uri)
    for i, expected in ipairs {
        'fun(item: integer)',
        'fun(test: integer):boolean',
        'fun(key: string)',
    } do
        checkCallbackLabel(uri, marks['?'][i][1], expected)
    end
end)

TEST_FRAME([[
---@type ('start' | 'stop')[]
local events
---@generic T
---@param options T[]
---@param value T
local function pick(options, value) end
pick(events, '<??>')
---@generic T
---@param options T[]
---@param config { event: T }
local function listen(options, config) end
listen(events, { event = 'st<??>' })
]], function (marks, uri)
    for i = 1, 2 do
        local results = ls.feature.completion(uri, marks['?'][i][1])
        lt.assertEquals(#results, 2)
        lt.assertEquals(results[1].label, "'start'")
        lt.assertEquals(results[2].label, "'stop'")
    end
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
    lt.assertEquals(found.textEdit?.newText, 'function (${1:first}, ...)\n\t$0\nend')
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

for _, case in ipairs {
    { '---@type CallbackOptions\n', 'local options = { run = <??> }' },
    { '---@type CallbackOptions\n', 'local options = { run = fun<??> }' },
    { '---@type CallbackOptions\n', 'local options = { run = function<??> }' },
    { '---@type CallbackOptions\n', 'local options = { ["run"] = <??> }' },
    { '---@param options CallbackOptions\n', 'local function use(options) end\nuse({ run = <??> })' },
} do
    TEST_FRAME([[
---@class CallbackOptions
---@field run fun(value: string): string
]] .. case[1] .. case[2], function (marks, uri)
        local results = ls.feature.completion(uri, marks['?'][1][1])
        lt.assertEquals(#results, 1)
        lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Function)
        lt.assertEquals(results[1].label, 'fun(value: string):string')
        lt.assertEquals(results[1].textEdit.newText, 'function (${1:value})\n\t$0\nend')
    end)
end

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

for _, case in ipairs {
    { 'for _, period in iter() do\n    local legacy = period\n    le<??>\nend', 'legacy' },
    { 'if ok then\n    local legacy = 1\n    local value = le<??>\nelse\nend', 'legacy' },
    { 'if ok then elseif other then\n    local legacy = 1\n    le<??>\nend', 'legacy' },
    { 'if ok then else\n    local legacy = 1\n    le<??>\nend', 'legacy' },
    { 'for _, period in iter() do\n    print(per<??>)\nend', 'period' },
    { 'for index = 1, 10 do\n    ind<??>\nend', 'index' },
} do
    TEST_FRAME(case[1], function (marks, uri)
        local found = false
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.kind == ls.spec.CompletionItemKind.Variable and item.label == case[2] then
                found = true
            end
        end
        assert(found, case[1])
    end, { ['Lua.completion.showWord'] = 'Disable' })
end

TEST_FRAME([[
local period
for index, period in iter(<??>) do
    if ok then
        local legacy = period
        <??>
    elseif check(<??>) then
        <??>
    else
        <??>
    end
    local period = period
    <??>
end
<??>
]], function (marks, uri)
    local scope = assert(ls.scope.find(uri))
    local ast = assert(scope.vm.files[uri])
    local function at(i)
        return scope.vm:getVisibleLocals(uri, marks['?'][i][1])
    end
    local outer = at(1)
    local body, sources = at(2)
    assert(outer.period and not outer.index)
    assert(body.legacy and body.index and body.period and body.period ~= outer.period)
    lt.assertEquals(ast.kind[sources.period], 'for-in')
    for i = 3, 5 do
        local branch = at(i)
        assert(not branch.legacy and branch.index and branch.period == body.period)
    end
    local inner = at(6)
    assert(inner.period and inner.period ~= body.period and inner.period ~= outer.period)
    local after = at(7)
    assert(not after.index and not after.legacy and after.period == outer.period)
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
    local text = assert(scope:getDocument(uri)).text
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
---@type fun(id: integer)
local callback = function<??>
]], function (marks, uri)
    local callback
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'fun(id: integer)' then
            callback = item
        end
    end
    assert(callback and callback.textEdit)
    lt.assertEquals(callback.filterText, 'function')
    lt.assertEquals(callback.textEdit.start, marks['?'][1][1] - 8)
end)

TEST_FRAME([[
---@param callback fun(first: string, second: number): boolean
local function use(callback) end
use(fun<??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 3)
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
    lt.assertEquals(foundFunction.filterText, 'function')
    lt.assertEquals(foundFunction.textEdit, {
        start = marks['?'][1][1] - 3,
        finish = marks['?'][1][1],
        newText = 'function (${1:first}, ${2:second})\n\t$0\nend',
    })
end, { ['Lua.completion.callSnippet'] = 'Both' })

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
---@class EmitDirect
---@field on fun(eventName: string, cb: function)
---@field on fun(eventName: '"died"', cb: fun(i: integer))
---@field on fun(eventName: '"won"', cb: fun(s: string))
local emit = {}
emit.on('"died"', <??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Function)
    lt.assertEquals(results[1].label, 'fun(i: integer)')
end)

TEST_FRAME([[
---@class EmitMethod
---@field on fun(self: EmitMethod, eventName: string, cb: function)
---@field on fun(self: EmitMethod, eventName: '"won"', cb: fun(s: string))
---@field on fun(self: EmitMethod, eventName: '"died"', cb: fun(i: integer))
local emit = {}
emit:on('"won"', <??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Function)
    lt.assertEquals(results[1].label, 'fun(s: string)')
end)

TEST_FRAME([[
---@class EmitExplicitSelf
---@field on fun(self: EmitExplicitSelf, eventName: string, cb: function)
---@field on fun(self: EmitExplicitSelf, eventName: '"won"', cb: fun(s: string))
---@field on fun(self: EmitExplicitSelf, eventName: '"died"', cb: fun(i: integer))
local emit = {}
emit.on(emit, '"won"', <??>)
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Function)
    lt.assertEquals(results[1].label, 'fun(s: string)')
end)

TEST_FRAME([[
---@class EmitQuotedEnum
---@field on fun(self: EmitQuotedEnum, eventName: string, cb: function)
---@field on fun(self: EmitQuotedEnum, eventName: '"died"', cb: fun(i: integer))
---@field on fun(self: EmitQuotedEnum, eventName: '"won"', cb: fun(s: string))
local emit = {}
emit:on('<??>')
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = assert(item.textEdit).newText
        end
    end
    lt.assertEquals(found, {
        ["'\"died\"'"] = '"died"',
        ["'\"won\"'"] = '"won"',
    })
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
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.label == 'fun(value: integer)' then
            found = true
        end
    end
    assert(found)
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
    ---@async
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

do
    local kind = ls.spec.CompletionItemKind.Event
    expectCompletion('---@m<??>', { 'meta' }, kind)
    expectCompletion('---@mo<??>', {}, kind)
    local heads = { '@@@alias', '@@@const', '@@@definition', '@@@diagnostic', '@@@function', '@@@hover' }
    for _, marker in ipairs { '@', '@@', '@@@' } do
        expectCompletion('--[[' .. marker .. '<??>', heads, kind)
    end
    expectCompletion('--[[@@@d<??>]]', { '@@@definition', '@@@diagnostic' }, kind)
    expectCompletion('--[[@@@ al<??>]]', { '@@@alias' }, kind)
    expectCompletion('--[[text @<??>]]', {}, kind)
    expectCompletion('--[[--[[@<??>]]', {}, kind)
    expectCompletion('local s = "--[[@<??>"', {}, kind)
    expectCompletion('@@@di<??>', {}, kind)

    for _, script in ipairs {
        '--[[<!@di<??>!>',
        '--[=[<!@@di<??>agnostic!> name]=]',
        'local x --[[<!@<??>@@diagnostic!> name]]',
        '--[[<!@@@ di<??>agnostic!> name]]',
    } do
        TEST_FRAME(script, function (marks, uri)
            local found = false
            for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
                if item.label == '@@@diagnostic' then
                    lt.assertEquals(item.textEdit, {
                        start = marks['!'][1][1],
                        finish = marks['!'][1][2],
                        newText = '@@@diagnostic',
                    })
                    found = true
                end
            end
            assert(found, script)
        end)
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

do
    local function checkContinue(script, labelText, config)
        TEST_FRAME(script, function (marks, uri)
            local found
            for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
                if item.label == 'goto continue ..' then
                    assert(not found)
                    found = item
                end
            end
            if labelText == nil then
                assert(not found, script)
                return
            end
            assert(found, script)
            lt.assertEquals(found.textEdit, {
                start = marks['!'][1][1], finish = marks['!'][1][2], newText = 'continue',
            })
            if labelText == '' then
                assert(not found.additionalTextEdits)
            else
                local pos = marks['!'][2][1]
                lt.assertEquals(found.additionalTextEdits, { { start = pos, finish = pos, newText = labelText } })
            end
        end, config)
    end

    checkContinue('for k, v in pairs(t) do\n\tif v then\n\t\tgoto <!continu!><??>\n\tend\n<!!>end', '\t::continue::\n')
    checkContinue('while a do\r\n  for i = 1, 2 do\r\n    goto <!co!><??>\r\n<!!>  end\r\nend', '    ::continue::\r\n')
    checkContinue('repeat\n  goto <!con!><??>\n<!!>until done', '  ::continue::\n')
    checkContinue('while a do\n  goto <!cont!><??>\n  ::continue::\nend', '')
    checkContinue('while a do\n  goto cont<??>\nend', nil, { ['Lua.runtime.version'] = 'Lua 5.1' })
    checkContinue('while a do\n  goto cont<??>\nend', nil, { ['Lua.runtime.nonstandardSymbol'] = { 'continue' } })
    checkContinue('while a do\n  goto cont<??>\nend', nil, { ['Lua.completion.keywordSnippet'] = 'Disable' })
    checkContinue('while a do\n  local function f()\n    goto cont<??>\n  end\nend')
    checkContinue('while a do\n  goto cont<??>')
    checkContinue('while a do\n  ::continue::\n  goto cont<??>\nend')
    checkContinue('repeat\n  goto cont<??>\n  local x = 1\nuntil x')
    checkContinue('while a do\n  goto cont<??>\n  return 1\nend')
    checkContinue('while a do\n  local cont = 42\n  print(cont<??>)\nend')
    checkContinue('goto cont<??>')
    checkContinue('while a do\n  goto cont<??>ainer\nend')
    checkContinue('while a do\n  goto cont<??>\n  if a then end\n  ::continue::\n  f()\nend')
end

local keywordSnippetConfig = { ['Lua.completion.keywordSnippet'] = 'Both' }
for _, case in ipairs {
    { '<!do!><??>', 'do', 'do .. end', 'do\n\t$0\nend' },
    { '<!do!><??>\nend', 'do' },
    { 'do\n    <!do!><??>\nend', 'do', 'do .. end', 'do\n    \t$0\n    end' },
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
        lt.assertEquals(items[1]?.label, keyword, script)
        lt.assertEquals(items[1]?.kind, ls.spec.CompletionItemKind.Keyword, script)
        if label then
            lt.assertEquals(items[2]?.label, label, script)
            lt.assertEquals(items[2]?.kind, ls.spec.CompletionItemKind.Snippet, script)
            lt.assertEquals(items[2]?.insertTextFormat, 2, script)
            lt.assertEquals(items[2]?.textEdit, {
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
---<??>
local function echo(x)
    return x
end
]], function (marks, uri)
    local items = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#items, 1)
    lt.assertEquals(items[1].textEdit.newText, '${1:comment}\n---@generic T\n---@param x ${2:T}\n---@return ${3:T}')
end)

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
    assert(found['valid()'] and not found['with space'] and not found['with space()'])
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
        if item.kind == ls.spec.CompletionItemKind.Function and item.label == 'method()' then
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
]], { 'arg', 'f(x)' }, ls.spec.CompletionItemKind.Variable)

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

-- 类声明 @overload（含泛型类名捕获与父类继承）
for _, case in ipairs {
    {
        [[
local _ENV = {}
---@class A
---@overload fun(x: {id: string})

---@generic T
---@param t `T`
---@return T
local function new(t) end

new 'A' {
    <??>
}
]],
        'id',
    },
    {
        [[
local _ENV = {}
---@class namespace.A
---@overload fun(x: {id: string})

---@generic T
---@param t namespace.`T`
---@return T
local function new(t) end

new 'A' {
    <??>
}
]],
        'id',
    },
    {
        [[
local _ENV = {}
---@class CallableParent
---@overload fun(x: { inherited: number })
---@class CallableChild : CallableParent
---@type CallableChild
local child
child {
    <??>
}
]],
        'inherited',
    },
} do
    local results = TEST_FRAME(case[1], function (catched, uri)
        return ls.feature.completion(uri, catched['?'][1][1])
    end)
    lt.assertEquals(#results, 1, case[1])
    lt.assertEquals(results[1].label, case[2], case[1])
    lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Property, case[1])
end

do
    local code = [[
---@class A.B.C
local m

function m.f()
end

m.f<??>
]]
    local both = TEST_FRAME(code, function (catched, uri)
        return ls.feature.completion(uri, catched['?'][1][1])
    end, legacyCompletionConfig)
    lt.assertEquals(#both, 2)
    lt.assertEquals(both[1].label, 'f()')
    lt.assertEquals(both[1].kind, ls.spec.CompletionItemKind.Function)
    assert(both[1].insertText ~= nil)
    lt.assertEquals(both[2].label, 'f()')
    lt.assertEquals(both[2].kind, ls.spec.CompletionItemKind.Snippet)
    lt.assertEquals(both[2].insertText, 'f()')

    local replaced = TEST_FRAME(code, function (catched, uri)
        return ls.feature.completion(uri, catched['?'][1][1])
    end, { ['Lua.completion.callSnippet'] = 'Replace' })
    lt.assertEquals(#replaced, 1)
    lt.assertEquals(replaced[1].label, 'f()')
    lt.assertEquals(replaced[1].kind, ls.spec.CompletionItemKind.Snippet)
    lt.assertEquals(replaced[1].insertText, 'f()')

    local disabled = TEST_FRAME(code, function (catched, uri)
        return ls.feature.completion(uri, catched['?'][1][1])
    end, { ['Lua.completion.callSnippet'] = 'Disable' })
    lt.assertEquals(#disabled, 1)
    lt.assertEquals(disabled[1].label, 'f()')
    lt.assertEquals(disabled[1].kind, ls.spec.CompletionItemKind.Function)
end

expectCompletion([[
---@overload fun(x: number)
---@overload fun(x: number, y: number)
function t.fff(...)
end

t.fff<??>
]], { 'fff(x)', 'fff(x, y)' }, ls.spec.CompletionItemKind.Function)

-- 类型化数组嵌套表、空位置、回调体与 @vararg 表实参（按主人确认不输出 `...` Variable 候选）
expectCompletion([[
local _ENV = {}
---@class OptionObj
---@field a boolean
---@field b boolean

---@type OptionObj[]
local l = { {<??>} }
]], { 'a', 'b' }, ls.spec.CompletionItemKind.Property)

expectCompletion([[
local _ENV = {}
---@class OptionObj
---@field a boolean
---@field b boolean
---@field children OptionObj[]

---@type OptionObj[]
local l = {
    {
        a = true,
        children = { {<??>} }
    }
}
]], { 'a', 'b', 'children' }, ls.spec.CompletionItemKind.Property)

do
    local items = TEST_FRAME([[
local _ENV = {}
---@class OptionObj
---@field a boolean
---@field b boolean
---@param x OptionObj[]
local function f(x)
end

f({ {<??>} })
]], function (catched, uri)
        return ls.feature.completion(uri, catched['?'][1][1])
    end)
    local fields = {}
    for _, item in ipairs(items) do
        assert(item.label ~= '...')
        if item.kind == ls.spec.CompletionItemKind.Property then
            fields[#fields+1] = item.label
        end
    end
    table.sort(fields)
    lt.assertEquals(fields, { 'a', 'b' })
end

for _, script in ipairs {
    [[
local _ENV = {}
---@class OptionObj
---@field a boolean
---@field b boolean

---@type OptionObj[]
local l = { <??> }
]],
    [[
local _ENV = {}
---@class OptionObj
---@field a boolean
---@field b boolean

---@type OptionObj[]
local l = <??>
]],
    [[
local _ENV = {}
---@class OptionObj
---@field a boolean
---@field b boolean
---@field children OptionObj[]

---@type OptionObj[]
local l = {
    {
        children = {<??>}
    }
}
]],
    [[
local _ENV = {}
---@class OptionObj
---@field a boolean
---@field b boolean
---@field children OptionObj[]

---@type OptionObj[]
local l = {
    {
        children = <??>
    }
}
]],
    [[
local _ENV = {}
---@class OptionObj
---@field a boolean
---@field b boolean
---@param x OptionObj[]
local function f(x)
end

f({<??>})
]],
    [[
local _ENV = {}
---@class OptionObj
---@field a boolean
---@field b boolean
---@param x OptionObj[]
local function f(x)
end

f(<??>)
]],
} do
    local results = TEST_FRAME(script, function (catched, uri)
        return ls.feature.completion(uri, catched['?'][1][1])
    end)
    for _, item in ipairs(results) do
        assert(item.kind ~= ls.spec.CompletionItemKind.Property, script)
        assert(item.label ~= '...', script)
    end
end

do
    local results = TEST_FRAME([[
---@param x function | 'function () end'
function f(x)
end

f(function ()
    <??>
end)
]], function (catched, uri)
        return ls.feature.completion(uri, catched['?'][1][1])
    end, legacyCompletionConfig)
    local hasField, hasFunction, hasSnippet = false, false, false
    for _, item in ipairs(results) do
        assert(item.label ~= '...')
        if item.label == 'f' then
            hasField = true
        elseif item.label == 'f(x)' and item.insertText == 'f' then
            hasFunction = true
        elseif item.label == 'f(x)' and item.insertText == 'f(${1:x})' then
            hasSnippet = true
        end
    end
    assert(hasField and hasFunction and hasSnippet)
end

for _, script in ipairs {
    [[
local _ENV = {}
---@class C
---@field x number
---@field y number

---@vararg C
local function f(x, ...)
end

f(1, {
    <??>
})
]],
    [[
local _ENV = {}
---@class C
---@field x number
---@field y number

---@vararg C
local function f(x, ...)
end

f(1, {}, {}, {
    <??>
})
]],
} do
    local results = TEST_FRAME(script, function (catched, uri)
        return ls.feature.completion(uri, catched['?'][1][1])
    end, legacyCompletionConfig)
    local props = {}
    for _, item in ipairs(results) do
        assert(item.label ~= '...', script)
        if item.kind == ls.spec.CompletionItemKind.Property then
            props[#props+1] = item.label
        end
    end
    table.sort(props)
    lt.assertEquals(props, { 'x', 'y' }, script)
end

-- 上下文词（showWord）与关键字剩余用例
expectCompletion([[
print(ff2)
local f<??>
]], {}, ls.spec.CompletionItemKind.Text, { ['Lua.completion.showWord'] = 'Enable' })

expectCompletion([[
print(ff2)
local ff<??>
]], { 'ff2' }, ls.spec.CompletionItemKind.Text, { ['Lua.completion.showWord'] = 'Enable' })

for _, setting in ipairs { 'Enable', 'Fallback' } do
    TEST_FRAME([[
local zetaName = 1
-- zetaNoise
return zeta<??>
]], function (marks, uri)
        local items = ls.feature.completion(uri, marks['?'][1][1])
        lt.assertEquals(#items, 1)
        lt.assertEquals(items[1].label, 'zetaName')
    end, { ['Lua.completion.showWord'] = setting })
end

expectCompletion('do<??>', { 'do' }, ls.spec.CompletionItemKind.Keyword, {
    ['Lua.completion.keywordSnippet'] = 'Disable',
})
expectCompletion('els<??>', { 'else', 'elseif' }, ls.spec.CompletionItemKind.Keyword)
expectCompletion([[
local function f()
    if a then
    else<??>
end
]], { 'else', 'elseif' }, ls.spec.CompletionItemKind.Keyword)

TEST_FRAME([[
local _ENV = {}
local elseaaa
ELSE = 1
if a then
else<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        found[item.label] = item.kind
    end
    lt.assertEquals(found['else'], ls.spec.CompletionItemKind.Keyword)
    lt.assertEquals(found['elseif'], ls.spec.CompletionItemKind.Keyword)
    lt.assertEquals(found['elseaaa'], ls.spec.CompletionItemKind.Variable)
end)

-- string.lua 剩余等价枚举用例
expectCompletion([[
---@param x string | "AAA" | "BBB" | "CCC"
local function f(y, x)
end

f(1,<??>)
]], { '"AAA"', '"BBB"', '"CCC"' }, ls.spec.CompletionItemKind.EnumMember)

for _, script in ipairs {
    [[
---@alias Option string | "AAA" | "BBB" | "CCC"
---@param x Option[]
local function f(x)
end

f(<??>)
]],
    [[
---@alias Option string | "AAA" | "BBB" | "CCC"
---@type Option[]
local l = <??>
]],
} do
    expectCompletion(script, {}, ls.spec.CompletionItemKind.EnumMember)
end

for _, script in ipairs {
    [[
---@type table<string, "a"|"b"|"c">
local t

t.foo = <??>
]],
    [[
---@type table<string, "a"|"b"|"c">
local t = { foo = <??> }
]],
} do
    expectCompletion(script, { '"a"', '"b"', '"c"' }, ls.spec.CompletionItemKind.EnumMember)
end

expectCompletion([[
---@type ["a", "b", "c"]
local t = { <??> }
]], { '"a"' }, ls.spec.CompletionItemKind.EnumMember)

expectCompletion([[
---@type ["a", "b", "c"]
local t = { x, <??> }
]], { '"b"' }, ls.spec.CompletionItemKind.EnumMember)

expectCompletion([[
---@type ["a", "b", "c"]
local t = { x, y, <??> }
]], { '"c"' }, ls.spec.CompletionItemKind.EnumMember)

TEST_FRAME([[
---@alias ModName "mod-a" | "mod-b"

---@generic T: ModName
---@param modname T
---@return unknown
local function req(modname) end

req '<??>'
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, "'mod-a'")
    lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.EnumMember)
    assert(results[1].textEdit ~= nil)
    lt.assertEquals(results[2].label, "'mod-b'")
    lt.assertEquals(results[2].kind, ls.spec.CompletionItemKind.EnumMember)
    assert(results[2].textEdit ~= nil)
end)

expectCompletion([[
---@class StrFieldApi
---@field a '"hello"'|'"world"'

---@param t StrFieldApi
local function api(t) end

api({<??>})
]], { 'a' }, ls.spec.CompletionItemKind.Property)

expectCompletion([[
---@class StrFieldApi
---@field a '"hello"'|'"world"'

local m = {}
---@param t StrFieldApi
function m:api(t) end

m:api({<??>})
]], { 'a' }, ls.spec.CompletionItemKind.Property)

-- word.lua 与 field.lua 有效用例迁移
TEST_FRAME([[
ZABC = x
local zabc
zac<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        found[item.label] = item.kind
    end
    lt.assertEquals(found.zabc, ls.spec.CompletionItemKind.Variable)
    lt.assertEquals(found.ZABC, ls.spec.CompletionItemKind.Field)
end)

expectCompletion([[
return function ()
    local function fff(xxx)
        for f in xx<??>
    end
end
]], { 'xxx' }, ls.spec.CompletionItemKind.Variable)

TEST_FRAME([[
--- JustTest
---@param list table
---@param sep string
---@param i number
---@param j number
---@return string
local function zzzzz(list, sep, i, j) end

zzz<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, 'zzzzz(list, sep, i, j)')
    lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Function)
    assert(results[1].insertText ~= nil)
    lt.assertEquals(results[2].label, 'zzzzz(list, sep, i, j)')
    lt.assertEquals(results[2].kind, ls.spec.CompletionItemKind.Snippet)
    assert(results[2].insertText ~= nil)
end, legacyCompletionConfig)

for _, version in ipairs { 'Lua 5.4', 'Lua 5.1' } do
    TEST_FRAME([[
--!include globalenvironment
_G['z.b.c'] = {}

z<??>
]], function (marks, uri)
        local offset = marks['?'][1][1]
        local results = ls.feature.completion(uri, offset)
        lt.assertEquals(#results, 1, version)
        local item = results[1]
        lt.assertEquals(item.kind, ls.spec.CompletionItemKind.Field)
        lt.assertEquals(item.label, "'z.b.c'")
        lt.assertEquals(item.filterText, 'z.b.c')
        lt.assertEquals(item.textEdit, {
            start = offset - 1,
            finish = offset,
            newText = (version == 'Lua 5.1' and '_G' or '_ENV') .. "['z.b.c']",
        })
    end, { ['Lua.runtime.version'] = version })
end

for _, unicodeName in ipairs { true, false } do
    TEST_FRAME([[
中文字段 = 1

中文<??>字段
]], function (marks, uri)
        local offset = marks['?'][1][1]
        local results = ls.feature.completion(uri, offset)
        lt.assertEquals(#results, 1)
        local item = results[1]
        lt.assertEquals(item.kind, ls.spec.CompletionItemKind.Field)
        lt.assertEquals(item.label, unicodeName and '中文字段' or "'中文字段'")
        lt.assertEquals(item.textEdit, {
            start = offset - #'中文',
            finish = offset + #'字段',
            newText = unicodeName and '中文字段' or "_ENV['中文字段']",
        })
    end, { ['Lua.runtime.unicodeName'] = unicodeName })
end

for _, code in ipairs {
    [[
--!include globalenvironment
_G['z.b.c'] = {}
local _G = {}
return z<??>
]],
    [[
--!include globalenvironment
_G['z.b.c'] = {}
if condition then _G = {} end
return z<??>
]],
    [[
local object = {}
object['z.b.c'] = {}
return z<??>
]],
} do
    TEST_FRAME(code, function (marks, uri)
        local results = ls.feature.completion(uri, marks['?'][1][1])
        for _, item in ipairs(results) do
            assert(item.label ~= "'z.b.c'")
        end
    end, { ['Lua.runtime.version'] = 'Lua 5.1' })
end

TEST_FRAME([[
_ENV['z.b.c'] = {}
local _ENV = {}
return z<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 0)
end, { ['Lua.runtime.version'] = 'Lua 5.4' })

TEST_FRAME([[
GGG = 1
GGG = function ()
end

GGG<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    local found = {}
    for _, item in ipairs(results) do
        found[item.label] = item
    end
    lt.assertEquals(found.GGG?.kind, ls.spec.CompletionItemKind.Field)
    lt.assertEquals(found['GGG()']?.kind, ls.spec.CompletionItemKind.Function)
    lt.assertEquals(found['GGG()']?.insertText, 'GGG')
end, { ['Lua.completion.callSnippet'] = 'Disable' })

expectCompletion([[
local t = {}
function t.myfunc() end
t.my<??>
]], { 'myfunc()' }, ls.spec.CompletionItemKind.Function)

TEST_FRAME([[
local t = {}
function t:mymethod() end
t:my<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, 'mymethod()')
    lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Method)
end)

TEST_FRAME([[
local mt = {}
function mt:f(a, b, c)
end
mt:f<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].label, 'f(a, b, c)')
    lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Method)
    assert(results[1].insertText ~= nil)
    lt.assertEquals(results[2].label, 'f(a, b, c)')
    lt.assertEquals(results[2].kind, ls.spec.CompletionItemKind.Snippet)
    lt.assertEquals(results[2].insertText, 'f(${1:a}, ${2:b}, ${3:c})')
end, legacyCompletionConfig)

TEST_FRAME([[
local GG = {}
function GG.ff()
end

GG.<??>
]], function (marks, uri)
    local results = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, 'ff()')
    lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Function)
    lt.assertEquals(results[1].insertText, 'ff')
end)

TEST_FRAME('', function (_, _, scope)
    scope:buildRoots({})
    local workspace, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local packageUri = meta.uri / 'package.lua'
    local packageFile <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    assert(scope:awaitSnapshot(packageUri))
    local target = workspace.uri / 'modadd.lua'
    local targetFile <close> = ls.file.setServerText(target, [[
local M = {}

---@param x integer
function M.add(x)
    return x + 1
end

return M
]])
    workspace.uriSet[target] = true
    assert(scope:awaitSnapshot(target))
    local caller = workspace.uri / 'modadd-caller.lua'
    local callerCode = 'local a = require "modadd"\na.add(1)\na.\n'
    local callerFile <close> = ls.file.setServerText(caller, callerCode)
    workspace.uriSet[caller] = true
    assert(scope:awaitSnapshot(caller))
    for _, offset in ipairs {
        assert(callerCode:find('a.add', 1, true)) + 1,
        assert(callerCode:find('a.\n', 1, true)) + 1,
    } do
        local items = ls.feature.completion(caller, offset)
        lt.assertEquals(#items, 1)
        lt.assertEquals(items[1].label, 'add(x)')
        lt.assertEquals(items[1].kind, ls.spec.CompletionItemKind.Function)
    end
    -- 另一个文件给共享表添加无法求值的字段，保留来源唯一的模块成员。
    targetFile:setServerText('---@class Arithmetic\n' .. assert(targetFile.serverText))
    assert(scope:awaitSnapshot(target))
    local owner = workspace.uri / 'owner.lua'
    local ownerFile <close> = ls.file.setServerText(owner, [[
---@class Application
app = {}
app.math = require 'modadd'
]])
    workspace.uriSet[owner] = true
    assert(scope:awaitSnapshot(owner))
    local extension = workspace.uri / 'extension.lua'
    local extensionFile <close> = ls.file.setServerText(extension, 'app.extra = unknown()')
    workspace.uriSet[extension] = true
    assert(scope:awaitSnapshot(extension))
    for _, code in ipairs { 'app.math.add(1)', 'app.math.' } do
        callerFile:setServerText(code)
        assert(scope:awaitSnapshot(caller))
        local items = ls.feature.completion(caller, #'app.math.')
        lt.assertEquals(#items, 1, code)
        lt.assertEquals(items[1].label, 'add(x)', code)
    end
    extensionFile:setServerText("app.extra = unknown()\napp.math = require 'modadd'")
    assert(scope:awaitSnapshot(extension))
    local shared = ls.feature.completion(caller, #'app.math.')
    lt.assertEquals(#shared, 1)
    lt.assertEquals(shared[1].label, 'add(x)')
    -- 两处写入的值不同，不能选择其中一个模块。
    extensionFile:setServerText('app.extra = unknown()\napp.math = {}')
    assert(scope:awaitSnapshot(extension))
    lt.assertEquals(#ls.feature.completion(caller, #'app.math.'), 0)
    workspace.uriSet[extension] = nil
    workspace.uriSet[owner] = nil
    workspace.uriSet[target] = nil
    workspace.uriSet[caller] = nil
    for _, published in ipairs { packageUri, target, caller, owner, extension } do
        scope.vm:publish(published, nil)
    end
    scope.roots = {}
end)

TEST_FRAME([=[
--[[@@@hover meta_hidden]]
--[[@@@diagnostic meta_used]]
---@diagnostic disable-next-line: meta_used, <!meta_<??>old!>
]=], function (marks, uri, scope)
    local source = scope.uri / 'rules.lua'
    local file <close> = ls.file.setServerText(source, [=[
--[[@@@diagnostic meta_bad-id(unavailable())]]
--[[@@@diagnostic meta_bad-id]]
]=])
    assert(scope:awaitSnapshot(source))
    local offset = marks['?'][1][1]
    local items = ls.feature.completion(uri, offset)
    lt.assertEquals(#items, 1)
    lt.assertEquals(items[1].label, 'meta_bad-id')
    lt.assertEquals(items[1].textEdit, {
        start = marks['!'][1][1],
        finish = marks['!'][1][2],
        newText = 'meta_bad-id',
    })
    scope.vm:publish(source, nil)
    lt.assertEquals(#ls.feature.completion(uri, offset), 0)
end)

TEST_FRAME([[
---@diagnostic disable: no-unknown, code-after-break, <??>
]], function (marks, uri)
    local items = ls.feature.completion(uri, marks['?'][1][1])
    local found = false
    for _, item in ipairs(items) do
        assert(item.label ~= 'no-unknown' and item.label ~= 'cannot-infer-type')
        assert(item.label ~= 'code-after-break' and item.label ~= 'unreachable-code')
        assert(item.label ~= 'redundant-return')
        if item.label == 'unused-local' then
            found = true
        end
    end
    assert(found)
end)

TEST_FRAME([[
---@diagnostic disable-next-line: cannot-in<??>
local function f(x) end
]], function (marks, uri)
    local found
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        assert(item.label ~= 'no-unknown')
        if item.label == 'cannot-infer-type' then
            found = assert(item.textEdit).newText
        end
    end
    lt.assertEquals(found, 'cannot-infer-type')
end)

TEST_FRAME([[
---@class Access
---@field private secret integer
---@field(protected, package) shared string
---@field public name string
local Access = {}
---@private
function Access:hidden() end
---@type Access
local other
function Access:run()
    return other.<??>name
end
return other.<??>name
]], function (marks, uri)
    for index, mark in ipairs(marks['?']) do
        local found = {}
        for _, item in ipairs(ls.feature.completion(uri, mark[1])) do
            found[assert(item.textEdit).newText] = true
        end
        lt.assertEquals(found.secret or false, index == 1)
        lt.assertEquals(found.hidden or false, index == 1)
        assert(found.name and found.shared)
    end
end)

TEST_FRAME([[
---@alias Flags
---| 0x10
---| 0.125
---| -0x20
---@param flag Flags
local function set(flag) end
set(<??>)
]], function (marks, uri)
    local found = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.EnumMember then
            found[item.label] = assert(item.textEdit).newText
        end
    end
    lt.assertEquals(found, { ['0x10'] = '0x10', ['0.125'] = '0.125', ['-0x20'] = '-0x20' })
end)
