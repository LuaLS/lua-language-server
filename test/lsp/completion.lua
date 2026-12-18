local harness = require 'test.lsp.harness'
local languageServer = require 'language-server.language-server'
require 'language-server.capability.language-features.completion'
require 'language-server.capability.language-features.document-highlight'

local scope <close> = ls.scope.create('lsp-resolve', test.rootUri / 'lsp-resolve')
local uri = scope.uri / 'main.lua'
local code = '---Variable docs.\nlocal selection = 42\nsel'
local file <close> = ls.file.setServerText(uri, code)
file:setClientText(code, 7)

require 'language-server.capability.lifecycle-messages.initialize'

---@async
local function client(properties, markdown, labels)
    local server = languageServer.create()
    local result = harness.invoke('initialize', {
        capabilities = { textDocument = { completion = { completionItem = {
            resolveSupport = properties and { properties = properties },
            labelDetailsSupport = labels,
            documentationFormat = markdown and { 'markdown', 'plaintext' } or { 'plaintext' },
        } } } },
    }, 'utf-16', server)
    local provider = assert(result.capabilities.completionProvider)
    assert(provider.resolveProvider and ls.util.arrayHas(provider.triggerCharacters, '@'))
    assert(ls.util.arrayHas(provider.triggerCharacters, '/'))
    return server
end

---@async
local function complete(server, context)
    return harness.invoke('textDocument/completion', {
        textDocument = { uri = uri },
        position = { line = 2, character = 3 },
        context = context,
    }, 'utf-16', server)
end

---@async
local function candidate(server)
    for _, item in ipairs(complete(server) or {}) do
        if item.label == 'selection' then
            return item
        end
    end
    return nil
end

---@async
local function resolve(server, item)
    return harness.invoke('completionItem/resolve', ls.util.tableMerge({}, item), 'utf-16', server)
end

local eager = assert(candidate(client()))
lt.assertEquals(eager.detail, '42')
lt.assertEquals(eager.documentation, '---Variable docs.')
lt.assertEquals(eager.data, nil)
lt.assertEquals(eager.labelDetails, nil)
assert(eager.sortText)
for _, fields in ipairs { { 'documentation' }, { 'detail' }, { 'detail', 'documentation' } } do
    local server = client(fields, true, true)
    local item = assert(candidate(server))
    lt.assertEquals(item.labelDetails, { description = '42' })
    assert(item.data and not item.metadata)
    lt.assertEquals(item.detail == nil, ls.util.arrayHas(fields, 'detail'))
    lt.assertEquals(item.documentation == nil, ls.util.arrayHas(fields, 'documentation'))
    local resolved = resolve(server, item)
    lt.assertEquals(resolved.documentation, { kind = 'markdown', value = 'Variable docs.' })
    lt.assertEquals(resolved.labelDetails, item.labelDetails)
    lt.assertEquals(resolved.detail, eager.detail)
    lt.assertEquals(resolved.sortText, eager.sortText)
    lt.assertEquals(resolved.textEdit, eager.textEdit)
    lt.assertEquals(resolve(server, item), resolved)
    lt.assertEquals(resolve(client(fields), item), item)
end

local server = client({ 'detail', 'documentation' })
local item = assert(candidate(server))
file:removeByClient()
file:setClientText(code, 7)
lt.assertEquals(resolve(server, item), item)
item = assert(candidate(server))
local other <close> = ls.file.setServerText(scope.uri / 'other.lua', 'return 1')
assert(scope:awaitSnapshot(other.uri))
lt.assertEquals(resolve(server, item), item)
item = assert(candidate(server))
file:setClientText(code .. 'e', 8)
lt.assertEquals(resolve(server, item), item)
file:setClientText(code, 9)
item = assert(candidate(server))
for _ = 1, 4 do
    assert(candidate(server))
end
lt.assertEquals(resolve(server, item), item)
lt.assertEquals(resolve(server, { label = 'external', data = 'opaque' }), { label = 'external', data = 'opaque' })
local observed
local removeProvider = ls.feature.provider.completion(function (param)
    observed = param.context
end, 1)
assert(complete(server, { triggerKind = 3 }))
lt.assertEquals(observed, { triggerKind = 3 })
removeProvider()

file:setClientText('local selection = 42\n\nx@p', 10)
for _, result in ipairs(complete(server) or {}) do
    assert(result.insertTextFormat ~= 2)
end
server.client.capabilities.textDocument.completion.completionItem.snippetSupport = true
local snippets = assert(complete(server, { triggerKind = 1 }))
lt.assertEquals(#snippets, 2)
lt.assertEquals(snippets[1].label, 'pairs')
lt.assertEquals(snippets[2].label, 'pcall')
assert(snippets[1].sortText < snippets[2].sortText)
lt.assertEquals(snippets[2].additionalTextEdits[1], {
    range = { start = { line = 2, character = 0 }, ['end'] = { line = 2, character = 1 } },
    newText = '',
})
-- 点号触发后继续键入。原请求只替换点号后的空范围，客户端自行跟踪新增前缀。
local prefix = 'local t = { getName = 42 }\n--[[😀]] return t.'
local function startCompletion()
    ---@async
    return ls.task.create():executeSync(function ()
        return harness.invoke('textDocument/completion', {
            textDocument = { uri = uri },
            position = { line = 1, character = 18 },
            context = { triggerKind = 2, triggerCharacter = '.' },
        }, 'utf-16', server)
    end)
end

file:setClientText(prefix, 11)
local growing = startCompletion()
assert(scope.activeCompletions == 1)
file:setClientText(prefix .. 'g', 12)
file:setClientText(prefix .. 'get', 13)
local results = assert(growing:await())
lt.assertEquals(results[1].label, 'getName')
lt.assertEquals(results[1].textEdit.range, {
    start = { line = 1, character = 18 },
    ['end'] = { line = 1, character = 18 },
})
lt.assertEquals(scope.activeCompletions, 0)
file:setClientText(prefix, 14)
local replaced = startCompletion()
file:setClientText(prefix:gsub('return t', 'return other'), 15)
lt.assertEquals(replaced:await(), nil)
local canceled = startCompletion()
canceled:cancel()
lt.assertEquals(scope.activeCompletions, 0)

-- 同一版本并发请求复用 worker。取消等待者不会撤销共享解析。
file:setClientText(prefix, 16)
---@async
local function waitSnapshot()
    return scope:awaitSnapshot(uri)
end
local waiting = ls.task.create():executeSync(waitSnapshot)
local parse = assert(scope.vm.parseRequests[uri])
local second = ls.task.create():executeSync(waitSnapshot)
assert(scope.vm.parseRequests[uri] == parse)
waiting:cancel()
assert(second:await() == scope.vm:getCurrentSnapshot(uri))
assert(scope.vm:getCurrentSnapshot(uri))

-- 第一个版本还在解析时，后续版本仅保留最新的，其他文件不受阻塞。
local generation = scope.vm.generation
file:setClientText(prefix .. 'g', 17)
local first = ls.task.create():executeSync(waitSnapshot)
assert(scope.vm.parseRequests[uri])
file:setClientText(prefix .. 'ge', 18)
local middle = ls.task.create():executeSync(waitSnapshot)
file:setClientText(prefix .. 'getName', 19)
local latest = ls.task.create():executeSync(waitSnapshot)
assert(not scope.vm.parseRequests[uri], 'newer versions must wait for the current parse')
other:setServerText('return 2')
---@async
local parallel = ls.task.create():executeSync(function ()
    return scope:awaitSnapshot(other.uri)
end)
assert(scope.vm.parseRequests[other.uri])
assert(not first:await() and not middle:await())
assert(latest:await() == scope.vm:getCurrentSnapshot(uri))
assert(parallel:await())
lt.assertEquals(scope.vm.generation, generation + 2)

-- 连续输入使用点号前的语义。最新文本仍决定前缀、UTF-16 编辑范围和候选详情。
do
    local document = assert(scope:getDocument(uri))
    local version = 20
    local function edit(line, first, last, text)
        version = version + 1
        file:applyClientChanges({ {
            range = { start = { line = line, character = first }, ['end'] = { line = line, character = last } },
            text = text,
        } }, version, 'utf-16')
    end
    ---@async
    ---@param line integer
    ---@param character integer
    ---@param trigger? string
    ---@return table<string, LSP.CompletionItem>
    local function query(line, character, trigger)
        local results = harness.invoke('textDocument/completion', {
            textDocument = { uri = uri },
            position = { line = line, character = character },
            context = trigger and { triggerKind = 2, triggerCharacter = trigger } or { triggerKind = 1 },
        }, 'utf-16', server)
        ---@type table<string, LSP.CompletionItem>
        local byName = {}
        for _, result in ipairs(results or {}) do
            byName[result.label] = result
        end
        return byName
    end
    ---@async
    local function base(text)
        version = version + 1
        file:setClientText(text, version)
        local ast = assert(scope:awaitSnapshot(uri))
        assert(scope.vm:getGraph(uri))
        return ast
    end
    local typed = '---@class T\n---@field getName integer\nlocal t = {}\n--[[😀]] return t'
    local ast = base(typed)
    local graph = scope.vm.graphs[uri]
    local before = scope.vm.generation
    edit(3, 17, 17, '.')
    local initial = assert(query(3, 18, '.').getName)
    assert(initial.data)
    assert(document.completionView and not document.ast)
    edit(3, 18, 18, 'get')
    lt.assertEquals(resolve(server, initial).detail, 'integer')
    local filtered = assert(query(3, 21).getName)
    lt.assertEquals(filtered.textEdit?.range, {
        start = { line = 3, character = 18 },
        ['end'] = { line = 3, character = 21 },
    })
    edit(3, 19, 21, '')
    assert(query(3, 19).getName)
    assert(scope.vm.files[uri] == ast and scope.vm.graphs[uri] == graph)
    lt.assertEquals(scope.vm.generation, before)
    assert(not scope.vm.parseRequests[uri])
    local highlights = harness.invoke('textDocument/documentHighlight', {
        textDocument = { uri = uri },
        position = { line = 3, character = 18 },
    }, 'utf-16', server)
    lt.assertEquals(highlights, { {
        range = {
            start = { line = 3, character = 18 },
            ['end'] = { line = 3, character = 19 },
        },
        kind = ls.spec.DocumentHighlightKind.Read,
    } })
    local syntax = assert(scope:awaitSyntaxSnapshot(uri))
    local bindings = assert(scope.vm:getSyntaxBindings(uri, syntax))
    assert(not bindings.flowReady and bindings ~= graph)
    assert(not scope.vm:getSyntaxBindings(uri, ast))
    assert(query(3, 19).getName)
    assert(syntax ~= ast and document.completionView and not document.ast)
    assert(scope.vm.files[uri] == ast and scope.vm.generation == before)
    assert(scope:awaitSnapshot(uri) == syntax)
    assert(scope.vm:getBindings(uri) == bindings)
    assert(document.ast and not document.completionView)
    lt.assertEquals(resolve(server, initial), initial)

    -- 首字符之后只准备旧快照的词法绑定。切换文档内容后，过期任务不能替新快照建图。
    version = version + 1
    file:setClientText('return ', version)
    assert(scope:awaitSnapshot(uri))
    edit(0, 7, 7, 't')
    version = version + 1
    file:setClientText(typed:sub(1, -2), version)
    ast = assert(scope:awaitSnapshot(uri))
    ls.await.sleep(0.06)
    assert(not scope.vm.graphs[uri])

    -- 在空白位置连打局部类名和点号，只有稳定的类绑定可以充当读取来源。
    edit(3, 16, 16, 't')
    assert(not scope.vm.graphs[uri])
    ls.await.sleep(0.06)
    local prepared = assert(scope.vm.graphs[uri])
    assert(not prepared.flowReady and scope.vm.files[uri] == ast)
    edit(3, 17, 17, '.')
    assert(query(3, 18, '.').getName)
    assert(scope.vm.graphs[uri] == prepared and not prepared.flowReady)

    -- 没有输入间隔时，点号请求仍可立即取得绑定。
    ast = base(typed:sub(1, -2))
    edit(3, 16, 16, 't')
    edit(3, 17, 17, '.')
    local declared = assert(query(3, 18, '.').getName)
    assert(document.completionView and document.completionView.receiverId)
    assert(scope.vm.files[uri] == ast)
    lt.assertEquals(resolve(server, declared).detail, 'integer')
    ast = base('---@class Old\nlocal t = {}\nt = { newValue = true }\nreturn ')
    edit(3, 7, 7, 't')
    edit(3, 8, 8, '.')
    query(3, 9, '.')
    assert(not document.completionView and scope.vm.files[uri] ~= ast)

    ast = base('---Docs.\nlocal ifEnabled = true\n')
    edit(2, 0, 0, 'i')
    edit(2, 1, 1, 'f')
    local words = query(2, 2)
    assert(words['if'] and words.ifEnabled)
    lt.assertEquals(words.ifEnabled.textEdit.range.start.character, 0)
    lt.assertEquals(words.ifEnabled.textEdit.range['end'].character, 2)
    edit(2, 2, 2, 'E')
    lt.assertEquals(resolve(server, words.ifEnabled).documentation, '---Docs.')
    assert(scope.vm.files[uri] == ast)
    edit(2, 3, 3, ' ')
    assert(not document.completionView)
    lt.assertEquals(resolve(server, words.ifEnabled), words.ifEnabled)

    ast = base('local t = {}\nfunction t:run() end\nreturn t')
    edit(2, 8, 8, ':')
    local methods = query(2, 9, ':')
    assert(methods.run or methods['run()'])
    assert(scope.vm.files[uri] == ast)
    edit(2, 7, 8, 'u')
    assert(not document.completionView)
    assert(not query(2, 9).run)
    assert(scope.vm.files[uri] ~= ast)

    -- 后缀片段只依赖新文本，块和函数片段则需要完整的最新语法树。
    ast = base('value@')
    edit(0, 6, 6, 'loc')
    local postfix = assert(query(0, 9)['local'])
    assert(postfix.additionalTextEdits and scope.vm.files[uri] == ast)
    lt.assertEquals(postfix.textEdit?.newText, 'local $1 = value$0')
    base('if true ')
    edit(0, 8, 8, 'then')
    lt.assertEquals(query(0, 12)['then .. end'].textEdit.newText, 'then\n\t$0\nend')
    base('local f = ')
    edit(0, 10, 10, 'function')
    lt.assertEquals(query(0, 18)['function ()'].textEdit.newText, 'function ($1)\n\t$0\nend')

    -- 不同位置的请求、复杂语法和批量修改不能使用不对应当前位置的旧树。
    ast = base(typed)
    edit(3, 17, 17, '.')
    query(3, 15)
    assert(not document.completionView and scope.vm.files[uri] ~= ast)
    for _, text in ipairs { '-- comment', 'return "foo"', 'local t = { value = 1 }' } do
        ast = base(text)
        local position = #text - 1
        edit(0, position, position, '.')
        query(0, position + 1, '.')
        assert(scope.vm.files[uri] ~= ast, text)
    end
    ast = base(typed)
    edit(3, 17, 17, '.')
    local previous = assert(query(3, 18, '.').getName)
    scope.configRevision = scope.configRevision + 1
    lt.assertEquals(resolve(server, previous), previous)
    assert(query(3, 18).getName)
    assert(scope.vm.files[uri] ~= ast)
    version = version + 1
    local pos = { line = 3, character = 18 }
    file:applyClientChanges({
        { range = { start = pos, ['end'] = pos }, text = 'g' },
        { range = { start = pos, ['end'] = pos }, text = 'x' },
    }, version, 'utf-16')
    assert(not document.completionView)

    ast = base(typed)
    edit(3, 17, 17, '.')
    local stale = assert(query(3, 18, '.').getName)
    other:setServerText('return 3')
    assert(scope:awaitSnapshot(other.uri))
    lt.assertEquals(resolve(server, stale), stale)
    assert(query(3, 18).getName)
    assert(scope.vm.files[uri] ~= ast)
end

do
    local editor = client({ 'detail', 'documentation' }, true, true)
    local body = [[
---@class Channel
---@field state integer
local Channel = {}
--- 读取消息。
---@param id integer
---@return string
function Channel.get(id) end
local api = { channel = Channel, version = 1 }
api.version = 'updated'
]]
    ---@async
    local function query(text, trigger, name)
        file:setClientText(body .. text, file.clientVersion + 1)
        local list = harness.invoke('textDocument/completion', {
            textDocument = { uri = uri },
            position = { line = 9, character = #text },
            context = trigger and { triggerKind = 2, triggerCharacter = trigger } or { triggerKind = 3 },
        }, 'utf-16', editor)
        assert(list.isIncomplete)
        for _, item in ipairs(list.items) do
            if item.label == name or item.label == name .. '(id)' then
                assert(item.labelDetails and not item.documentation)
                return resolve(editor, item)
            end
        end
        return nil
    end
    local method = assert(query('return Channel.', '.', 'get'))
    lt.assertEquals(method.labelDetails.description, '→ string')
    lt.assertEquals(method.documentation.value, '读取消息。')
    local filtered = assert(query('return Channel.ge', nil, 'get'))
    lt.assertEquals(filtered.documentation, method.documentation)
    lt.assertEquals(filtered.detail, method.detail)
    local field = assert(query('return api.', '.', 'channel'))
    lt.assertEquals(field.labelDetails.description, 'Channel')
    assert(field.documentation.value:find('state: integer', 1, true))
    local version = assert(query('return api.', '.', 'version'))
    lt.assertEquals(version.labelDetails.description, 'string')
    lt.assertEquals(version.detail, '"updated"')
end

scope.config:set(scope.uri, 'Lua.completion.enable', false)
lt.assertEquals(complete(server), nil)
