require 'test.lsp.harness'
local parser = require 'parser'
local relocate = require 'parser.whitespace'
local returnRead = require 'test.vm.return-read'

-- 对每一个允许重定位的位置做完整解析对照，包含块锚点、行尾、注解与复合词元。
for _, source in ipairs {
    'local x=1; local y = x - -2\nreturn y',
    'local function f(a, b) if a then return b else end end\nreturn f(1, 2)',
    'local x = { a = 1, [2] = "a b" }\r\n\treturn x.a',
    'do end\nwhile true do break end\nrepeat until true',
    'for k, v in pairs(t) do print(k, v) end',
    '---@class A\n---@field x integer\nlocal t = {}\nreturn t.x',
    'local x = [=[a b\n c]=] -- comment\nreturn x',
    'local function f() end\n--[[ block ]]\nreturn f',
    'local v = 1.5e+2\nreturn v >= 4 and v ~= 8',
    '#!/bin/lua\nlocal a = "a\\z  b"\nreturn a',
} do
    local original = parser.parse(source)
    lt.assertEquals(#original.errors, 0, source)
    local function check(first, last, text)
        local moved = relocate(original, source, first, last, text)
        if moved then
            local edited = source:sub(1, first) .. text .. source:sub(last + 1)
            lt.assertEquals(moved, parser.parse(edited), edited)
        end
    end
    for i = 0, #source do
        check(i, i, ' ')
        if source:sub(i + 1, i + 1) == ' ' then
            check(i, i + 1, '')
            check(i, i + 1, '\t')
        end
    end
    lt.assertEquals(original, parser.parse(source))
end

local safeCall = 'return f?()'
local astCall = parser.parse(safeCall, { nonestandardSymbols = { '?(' } })
lt.assertEquals(#astCall.errors, 0)
assert(not relocate(astCall, safeCall, 9, 9, ' '))
assert(not relocate(parser.parse('a()\r\nb()'), 'a()\r\nb()', 4, 4, ' '))

local scope <close> = ls.scope.create('whitespace', test.rootUri / 'whitespace')
local uri = scope.uri / 'main.lua'
local source = '--[[😀]] local t = {}\nt.x = 42\nanswer = t.x\nreturn t.x'
local file <close> = ls.file.setServerText(uri, source)
local other <close> = ls.file.setServerText(scope.uri / 'other.lua', 'return answer')
file:setClientText(source, 1)
local vm = scope.vm
local document = assert(scope:getDocument(uri))
local ast = assert(scope:awaitSnapshot(uri))
local external = assert(scope:awaitSnapshot(other.uri))
local graph = assert(vm:getGraph(uri))
local generation = vm.generation
local declarations = vm.fileDeclarations[uri]
local result = returnRead(ast)
local read = returnRead(external)
lt.assertEquals(vm:evaluate(uri, result), 42)
lt.assertEquals(vm:evaluate(other.uri, read), 42)
local values = vm.values
local tables = vm.tableSources
local externalValues = assert(vm.values[other.uri])
assert(externalValues[read] == 42)
vm:withEvaluation(function ()
    assert(not vm:tryWhitespaceEdit(uri, document.version + 1, scope.configRevision, source, 0, 0, ' '))
end)
assert(not vm:tryWhitespaceEdit(uri, document.version + 1, scope.configRevision + 1, source, 0, 0, ' '))
assert(document.ast == ast)
local version = 1
local function edit(line, start, finish, text)
    version = version + 1
    file:applyClientChanges({ {
        range = { start = { line = line, character = start }, ['end'] = { line = line, character = finish } },
        text = text,
    } }, version, 'utf-16')
end

---@async
local function checkCurrent()
    local current = assert(document.ast)
    assert(current ~= ast and current.kind == ast.kind)
    assert(vm.graphs[uri] == graph and graph.flowReady)
    assert(vm.fileDeclarations[uri] == declarations)
    assert(vm.values == values and vm.tableSources == tables)
    assert(vm.values[other.uri] == externalValues and externalValues[read] == 42)
    assert(vm.generation == generation and not vm.parseRequests[uri])
    local fresh = parser.parse(document.text)
    lt.assertEquals(current, fresh)
    local reference = ls.vm.create()
    reference:publish(uri, fresh)
    local expected = assert(reference:getGraph(uri))
    lt.assertEquals(graph.fieldWrites, expected.fieldWrites)
    lt.assertEquals(graph.globalWrites, expected.globalWrites)
    lt.assertEquals(graph.globalFieldWrites, expected.globalFieldWrites)
    lt.assertEquals(vm:evaluate(uri, result), 42)
    lt.assertEquals(vm:evaluate(other.uri, read), 42)
end

edit(0, 9, 9, '  ')
checkCurrent()
edit(1, 0, 0, '\t')
checkCurrent()
edit(1, 0, 1, '')
checkCurrent()
edit(0, 9, 11, '')
checkCurrent()
lt.assertEquals(ast, parser.parse(source))

-- 真正改变写入值后，其他文件也必须读到新值。
edit(1, 6, 8, '73')
assert(not document.ast)
assert(scope:awaitSnapshot(uri))
assert(vm.generation > generation and vm.values ~= values)
lt.assertEquals(vm:evaluate(other.uri, read), 73)

-- 删除必要分隔符、改变词元或位于字符串、注释内时，不得保留已发布语义。
edit(0, 14, 15, '')
assert(not document.ast)
assert(scope:awaitSnapshot(uri))
for _, case in ipairs {
    { 'return "a b"', 9 },
    { '-- name', 3 },
    { 'return 1 - -2', 10 },
    { 'local t =', 0 },
} do
    local code, offset = case[1], case[2]
    version = version + 1
    file:setClientText(code, version)
    assert(scope:awaitSnapshot(uri))
    if code == 'return 1 - -2' then
        edit(0, offset, offset + 1, '')
    else
        edit(0, offset, offset, '  ')
    end
    assert(not document.ast, code)
    assert(scope:awaitSnapshot(uri))
end

-- 从局部方法调用转移到根作用域的写入，与共享环境字段的流副本都要重定位。
version = version + 1
file:setClientText([[
local M = {}
function M.init()
    M.ready = true
end
M.init()
_ENV.result = M.ready
return _ENV.result
]], version)
assert(scope:awaitSnapshot(uri))
local before = assert(vm:getGraph(uri))
assert(before.rootFieldCallWrites and #before.rootFieldCallWrites > 0)
local global = assert(next(before.globalWrites))
assert(before.globalWrites[global].flowWrite)
edit(0, 0, 0, '   ')
assert(document.ast and vm:getGraph(uri) == before)
local reference = ls.vm.create()
reference:publish(uri, parser.parse(document.text))
local expected = assert(reference:getGraph(uri))
lt.assertEquals(before.rootFieldCallWrites, expected.rootFieldCallWrites)
lt.assertEquals(before.globalWrites, expected.globalWrites)
lt.assertEquals(before.globalFieldWrites, expected.globalFieldWrites)
