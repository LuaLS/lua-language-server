local harness = require 'test.lsp.harness'
require 'language-server.progress'

require 'language-server.capability.document-synchronization.did-open-text-document'
require 'language-server.capability.document-synchronization.did-close-text-document'
require 'language-server.capability.document-synchronization.did-change-text-document'
require 'language-server.capability.language-features.go-to-type-definition'
require 'language-server.capability.language-features.go-to-definition'
require 'language-server.capability.language-features.go-to-declaration'
require 'language-server.capability.language-features.go-to-implementation'
require 'language-server.capability.language-features.go-to-references'
require 'language-server.capability.language-features.actions'
require 'language-server.capability.language-features.document-highlight'

assert(ls.capability.serverCapabilities.typeDefinitionProvider)
assert(ls.capability.serverCapabilities.documentHighlightProvider)

---@type Encoder.Encoding[]
local encodings = { 'utf-16', 'utf-8' }
for _, encoding in ipairs(encodings) do
    local root = test.rootUri / ('navigation-' .. encoding)
    local scope <close> = ls.scope.create('navigation-' .. encoding, root)
    local kinds = ls.spec.DocumentHighlightKind

    ---@async
    local function open(uri, text)
        harness.invoke('textDocument/didOpen', {
            textDocument = { uri = uri, languageId = 'lua', version = 1, text = text },
        }, encoding)
        assert(scope:awaitSnapshot(uri))
        return assert(scope:getDocument(uri)):makeLSPConverter(encoding)
    end

    ---@async
    local function close(uri)
        harness.invoke('textDocument/didClose', { textDocument = { uri = uri } }, encoding)
    end

    do
        local uri = root / 'forward.lua'
        local text, marks = test.catch([[
local f = 1
do
    local unused, <!f!>
    local function run(<!arg!>)
        return "中文😀", <?f?>(<?arg?>)
    end
    <~f~> = <~function(n) return n end~>
end
local t = {}
t.run = function(<!self!>) return <?self?> end
]], '!?~')
        local converter = open(uri, text)
        local declared = converter:location(marks['!'][1])
        local implemented = converter:location(marks['~'][1])
        local params = {
            textDocument = { uri = uri },
            position = converter:position(marks['?'][1][1]),
        }
        lt.assertEquals(harness.invoke('textDocument/declaration', params, encoding), { declared })
        lt.assertEquals(harness.invoke('textDocument/implementation', params, encoding), { implemented })
        lt.assertEquals(harness.invoke('textDocument/definition', params, encoding), {
            declared, converter:location(marks['~'][2]),
        })
        params.position = implemented.range.start
        lt.assertEquals(harness.invoke('textDocument/declaration', params, encoding), { declared })
        for index = 2, 3 do
            params.position = converter:position(marks['?'][index][1])
            lt.assertEquals(harness.invoke('textDocument/declaration', params, encoding), {
                converter:location(marks['!'][index]),
            })
        end
        close(uri)
    end

    do
        local define = root / 'shared-name.lua'
        local read = root / 'read-name.lua'
        local name = 'NavigationGlobal'
        local assignment = open(define, name .. ' = true')
        local prefix = 'return "中文😀", '
        local source = open(read, prefix .. name)
        local reference = source:location { #prefix, #prefix + #name }
        for _, include in ipairs { true, false } do
            local results = harness.invoke('textDocument/references', {
                textDocument = { uri = read },
                position = reference.range.start,
                context = { includeDeclaration = include },
            }, encoding)
            if include then
                lt.assertEquals(results, { assignment:location { 0, #name }, reference })
            else
                lt.assertEquals(results, { reference })
            end
        end
        -- 在语义收集与坐标转换之间修改另一个文件。此时旧图尚未重新发布。
        local version = 1
        ---@async
        local function stale(method, params)
            local hook <close> = ls.gc.node(ls.feature.provider.references(function (param)
                if param.uri ~= read then return end
                version = version + 1
                ls.file.setClientText(define, (' '):rep(version) .. name .. ' = true', version)
            end))
            local ok, err = pcall(harness.invoke, method, params, encoding)
            assert(not ok and err.code == ls.spec.ErrorCodes.ContentModified)
            assert(scope:awaitSnapshot(define))
        end
        stale('textDocument/references', {
            textDocument = { uri = read },
            position = reference.range.start,
            context = { includeDeclaration = false },
        })
        local doc = assert(scope.documents[read])
        stale('codeLens/resolve', {
            range = reference.range,
            data = { uri = read, at = #prefix, version = doc.version, session = doc.file.clientSession },
        })
        close(read)
        close(define)
    end

    local index = 0
    ---@async
    local function highlights(code)
        index = index + 1
        local uri = root / ('highlights-{}.lua' % { index })
        local text, marks = test.catch(code, '!?~')
        local converter = open(uri, text)
        local expected = {}
        for _, tag in ipairs { '!', '?', '~' } do
            for _, range in ipairs(marks[tag]) do
                expected[#expected+1] = {
                    range = converter:range(range),
                    kind = tag == '!' and kinds.Write or tag == '?' and kinds.Read or kinds.Text,
                }
            end
        end
        table.sort(expected, function (a, b)
            local left, right = a.range.start, b.range.start
            if left.line == right.line then
                return left.character < right.character
            end
            return left.line < right.line
        end)
        for _, item in ipairs(expected) do
            local result = harness.invoke('textDocument/documentHighlight', {
                textDocument = { uri = uri },
                position = item.range.start,
            }, encoding)
            lt.assertEquals(result, expected, text)
        end
        close(uri)
    end

    highlights [=[
local <!value!> = 1
do
    local value = <?value?>
    value = 2
end
--[[中文😀]] <!value!> = <?value?> + 1
return function () return <?value?> end
]=]
    highlights [[
local function take(<!item!>)
    <!item!> = <?item?> + 1
    return <?item?>
end
local item = 0
]]
    highlights [[
local a = { <!key!> = 1 }
do
    local a = { key = 2 }
    print(a.key)
end
a.<!key!> = a.<?key?>
print(a.sub.key, a.<?key?>)
]]
    highlights [[
local <!obj!> = {}
<?obj?>.key = 4
print(<?obj?>.key)
]]
    highlights [[
global <!Shared!> = 1
<!Shared!> = <?Shared?> + 1
]]
    highlights [[
<!Global!> = true
do local Global = false end
return <?Global?>
]]
    highlights [[
local function pack(<!...!>)
    local function inner(...) return ... end
    return <?...?>
end
]]
    highlights [[
local record = { [<!'name'!>] = 1 }
local alias = record
alias.<!name!> = record.<?name?>
]]
    highlights [[
local t = {}
t.child.<!x!> = 1
local alias = t.child
local other = alias
print(other.<?x?>, t.x)
local replaced = t.child
replaced = {}
print(replaced.x)
]]
    highlights [[
local record = {}
record[<!'name'!>] = 1
print(record.<?name?>)
]]
    highlights [[
local x = {}
function x:<!go!>() end
x:<?go?>()
]]
    highlights [[
local function <!work!>() return 1 end
return <?work?>()
]]

    highlights [[
do ::done:: goto done end
do ::<!done!>:: do goto <?done?> end end
local function task() ::done:: goto done end
]]
    highlights [[
<~if~> x <~then~>
    if y then print('end') end
<~elseif~> z <~then~>
    run()
<~else~>
    stop()
<~end~>
]]
    highlights [[local <~function~> f() return function () end <~end~>]]
    highlights [[<~for~> k, v <~in~> pairs(t) <~do~> print(k, v) <~end~>]]
    highlights [[<~do~> do end]]
    highlights [[<~if~> test <~then~> do end]]
    highlights [[<~while~> a <~do~> do end <~end~>]]
    highlights [[<~repeat~> f() -- until
<~until~> done]]
    highlights [[<~-- #region outer
--region inner
--endregion
-- #endregion~>]]
    local labelUri = root / 'labels.lua'
    local labelText, labels = test.catch([[
do ::<!done!>:: goto <?done?> end
do ::done:: end
goto <?done?>
]], '!?')
    local labelConverter = open(labelUri, labelText)
    for i, range in ipairs(labels['?']) do
        local result = harness.invoke('textDocument/definition', {
            textDocument = { uri = labelUri },
            position = labelConverter:position(range[1]),
        }, encoding)
        lt.assertEquals(result, i == 1 and { {
            uri = labelUri, range = labelConverter:range(labels['!'][1]),
        } } or nil)
    end
    close(labelUri)

    local typesUri = root / 'types.lua'
    local typesText, types = test.catch([=[
---@class <!Box!>
---@field item Entry
local box = {}
---@class <!Entry!>
local entry = {}
---@alias <!Label!> string
---@class <!GlobalService!>
Service = {}
return box, entry
]=], '!')
    local targets = open(typesUri, typesText)
    local uri = root / 'caller.lua'
    local text, marks = test.catch([=[
---@type <?Box?>
local <?box?>
---@type Label
local label
---@type Box|Entry
local both
--[[中文😀]] print(<?box?>.<?item?>, <?label?>, <?both?>)
local plain = 1
local tab
if not tab then
    <?tab?> = Service
    print(<?tab?>)
end
local other = box
<?other?> = <?other?>.item
return <?plain?>, <?Service?>
]=], '?')
    local converter = open(uri, text)
    local server = {
        positionEncoding = encoding,
        client = { capabilities = { textDocument = {
            definition = { linkSupport = false },
            typeDefinition = { linkSupport = true },
        } } },
    }
    ---@cast server LanguageServer
    for i, indices in ipairs { { 1 }, { 1 }, { 1 }, { 2 }, { 3 }, { 1, 2 }, { 4 }, { 4 }, { 2 }, { 1 }, {}, { 4 } } do
        local origin = converter:range(marks['?'][i])
        local params = { textDocument = { uri = uri }, position = origin.start }
        local locations, links = {}, {}
        for _, target in ipairs(indices) do
            local range = targets:range(types['!'][target])
            locations[#locations+1] = { uri = typesUri, range = range }
            links[#links+1] = {
                targetUri = typesUri,
                targetRange = range,
                targetSelectionRange = range,
                originSelectionRange = origin,
            }
        end
        local plain = harness.invoke('textDocument/typeDefinition', params, encoding)
        local linked = harness.invoke('textDocument/typeDefinition', params, encoding, server)
        lt.assertEquals(plain, #locations > 0 and locations or nil, i)
        lt.assertEquals(linked, #links > 0 and links or nil, i)
    end
    local revised, changed = test.catch([=[
---@type Entry
local <!box!>
--[[中文😀]] return <?box?>
]=], '!?')
    harness.invoke('textDocument/didChange', {
        textDocument = { uri = uri, version = 2 },
        contentChanges = { { text = revised } },
    }, encoding)
    local document = assert(scope:getDocument(uri))
    local updated = document:makeLSPConverter(encoding)
    local params = {
        textDocument = { uri = uri },
        position = updated:position(changed['?'][1][1]),
    }
    lt.assertEquals(params.position, { line = 2, character = encoding == 'utf-16' and 18 or 24 })
    lt.assertEquals(harness.invoke('textDocument/documentHighlight', params, encoding), {
        { range = updated:range(changed['!'][1]), kind = kinds.Write },
        { range = updated:range(changed['?'][1]), kind = kinds.Read },
    })
    lt.assertEquals(harness.invoke('textDocument/typeDefinition', params, encoding), {
        { uri = typesUri, range = targets:range(types['!'][2]) },
    })
    close(uri)
    close(typesUri)
end
