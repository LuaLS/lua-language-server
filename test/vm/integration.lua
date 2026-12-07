require 'config'
require 'scope'
require 'feature'

local snapshot = require 'parser'
local returnRead = require 'test.vm.return-read'

local scope <close> = ls.scope.create('snapshot-test-scope', test.rootUri)
local syncParser = {
    awaitRequest = function (_, _, input)
        return snapshot.parse(input.text, input.options)
    end,
}

---@async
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

-- 清除工作区可见路径缓存后，下次读取重新构建。
do
    local visiblePaths = scope.visiblePathCache
    scope:invalidateVisiblePaths()
    assert(scope.visiblePathCache ~= visiblePaths)
end

-- 文档改动后，旧快照不可见；发布新快照后才能求新值。
do
    ls.file.setServerText(test.fileUri, [[return 1]])
    local document = assert(scope:getDocument(test.fileUri))
    local firstSnapshot = publishSnapshot(test.fileUri)
    assert(document.ast == firstSnapshot)
    lt.assertEquals(scope.vm:evaluate(test.fileUri, returnRead(firstSnapshot)), 1)

    ls.file.setServerText(test.fileUri, [[return 2]])
    lt.assertEquals(document.ast, nil)

    local secondSnapshot = publishSnapshot(test.fileUri)
    assert(document.ast == secondSnapshot)
    lt.assertEquals(scope.vm:evaluate(test.fileUri, returnRead(secondSnapshot)), 2)
end

-- 依赖文件更新后，悬浮读取新值，定义仍指向本文件的声明。
do
    local modelUri = test.rootUri / 'model.lua'
    scope.roots[1] = { uri = test.rootUri, uriSet = { [test.fileUri] = true, [modelUri] = true } }
    local code = [[
local value = model
return value
]]
    ls.file.setServerText(test.fileUri, code)
    local ast = publishSnapshot(test.fileUri)

    local declarationRange = { 6, 11 }
    local readRange = { 27, 32 }
    local readOffset = readRange[1] + 1

    ---@async
    local function expectHover(text, expected, hoverExpected)
        ls.file.setServerText(modelUri, text)
        publishSnapshot(modelUri)
        local hover = assert(ls.feature.hover(test.fileUri, readOffset))
        lt.assertEquals(hover.value, '```lua\nlocal value: {}\n```' % { hoverExpected or expected })
        lt.assertEquals({ hover.start, hover.finish }, readRange)
        local value, complete = scope.vm:evaluate(test.fileUri, returnRead(ast))
        lt.assertEquals(complete, true)
        lt.assertEquals(ls.vm.viewValue(value), expected)
    end

    expectHover([[model = 21]], '21')
    expectHover([[model = false]], 'false')
    expectHover([[model = 'loaded']], '"loaded"', "'loaded'")

    local location = assert(ls.feature.definition(test.fileUri, readOffset)[1])
    lt.assertEquals(location.uri, test.fileUri)
    lt.assertEquals(location.range, declarationRange)
    lt.assertEquals(location.originRange, readRange)
end

-- 在 va 的两个字母之间触发补全，只返回当前作用域可见的名称。
do
    local code = [[
local value = 1
do
    local vacant = 2
end
return va]]
    ls.file.setServerText(test.fileUri, code)
    publishSnapshot(test.fileUri)

    local prefixStart = #code - #'va'
    local suggestions = ls.feature.completion(test.fileUri, prefixStart + 1)
    lt.assertEquals(#suggestions, 1)
    lt.assertEquals(suggestions[1].label, 'value')
    lt.assertEquals(suggestions[1].textEdit, { start = prefixStart, finish = #code, newText = 'value' })
end

-- 字段补全枚举接收者已知的具名字段。
do
    local code = [[
local t = {}
t.abc = 1
t.abd = 2
return t.ab]]
    ls.file.setServerText(test.fileUri, code)
    publishSnapshot(test.fileUri)

    local suggestions = ls.feature.completion(test.fileUri, #code)
    local labels = {}
    for _, item in ipairs(suggestions) do
        labels[item.label] = true
    end
    lt.assertEquals(labels.abc, true)
    lt.assertEquals(labels.abd, true)
end
