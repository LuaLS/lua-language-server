require 'config'
require 'scope'

local snapshot = require 'parser.snapshot'
local returnRead = require 'test.vm.snapshot.return-read'

local scope <close> = ls.scope.create('snapshot-test-scope', test.rootUri)
local syncParser = {
    awaitRequest = function (_, _, input)
        return snapshot.parse(input.text, input.options)
    end,
}

local function publishSnapshot(uri)
    local document = assert(scope:getDocument(uri))
    scope.vm:setParseState(uri, document.version, scope.configRevision)
    assert(scope.vm:parseSnapshot(syncParser, uri, {
        text = document.text,
        version = document.version,
        configRevision = scope.configRevision,
        options = scope:makeCompileOptions(uri),
    }))
    return assert(document.ast)
end

local visiblePaths = scope.visiblePathCache
scope:invalidateVisiblePaths()
assert(scope.visiblePathCache ~= visiblePaths)
ls.file.setServerText(test.fileUri, 'return 1')
local document = assert(scope:getDocument(test.fileUri))
local firstDocument = publishSnapshot(test.fileUri)
assert(document.ast == firstDocument and scope.vm:evaluate(test.fileUri, returnRead(firstDocument)) == 1)
ls.file.setServerText(test.fileUri, 'return 2')
assert(document.ast == nil)
local secondDocument = publishSnapshot(test.fileUri)
assert(document.ast == secondDocument and scope.vm:evaluate(test.fileUri, returnRead(secondDocument)) == 2)

require 'feature'
local modelUri = test.rootUri / 'model.lua'
scope.roots[1] = { uri = test.rootUri, uriSet = { [test.fileUri] = true, [modelUri] = true } }
ls.file.setServerText(test.fileUri, [[
local value = require 'model'
return value]])
publishSnapshot(test.fileUri)

---@async
local function checkHover(text, expected)
    ls.file.setServerText(modelUri, text)
    publishSnapshot(modelUri)
    local hover = assert(ls.feature.hover(test.fileUri, 38))
    lt.assertEquals(hover.value, expected)
    lt.assertEquals(hover.start, 37)
    lt.assertEquals(hover.finish, 42)
end

checkHover('return 21', '```lua\n21\n```')
checkHover('return 22', '```lua\n22\n```')
checkHover([[return 'loaded']], '```lua\n"loaded"\n```')

local location = assert(ls.feature.definition(test.fileUri, 38)[1])
lt.assertEquals(location.uri, test.fileUri)
lt.assertEquals(location.range, { 6, 11 })
lt.assertEquals(location.originRange, { 37, 42 })

ls.file.setServerText(test.fileUri, 'local value = 1; do local vacant = 2 end; return va')
publishSnapshot(test.fileUri)
local suggestions = ls.feature.completion(test.fileUri, 50)
lt.assertEquals(#suggestions, 1)
lt.assertEquals(suggestions[1].label, 'value')
lt.assertEquals(suggestions[1].textEdit, { start = 49, finish = 51, newText = 'value' })
