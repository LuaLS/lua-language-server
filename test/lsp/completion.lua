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
    lt.assertEquals(resolved.documentation, { kind = 'markdown', value = '```lua\nlocal selection: 42\n```\nVariable docs.' })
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
lt.assertEquals(resolve(server, item).detail, '42')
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
    do
        local head = [[local FLAG_A, FLAG_B = 1, 2
---@alias Flags
---| `FLAG_A`
---| `FLAG_B` # second
---@param flags Flags|integer
local function set(flags) end
]]
        for _, prefix in ipairs { 'set(', 'set(FLAG_A | ', 'set(FLAG_A & ', 'set(FLAG_A ~ ' } do
            local snapshot = base(head .. prefix .. ')')
            local col = #prefix
            edit(6, col, col, 'F')
            local item = assert(query(6, col + 1).FLAG_B)
            lt.assertEquals(item.kind, ls.spec.CompletionItemKind.EnumMember)
            edit(6, col + 1, col + 1, 'LAG_')
            item = assert(query(6, col + 5).FLAG_B)
            assert(scope.vm.files[uri] == snapshot)
            lt.assertEquals(item.kind, ls.spec.CompletionItemKind.EnumMember)
            lt.assertEquals(item.textEdit?.range, {
                start = { line = 6, character = col },
                ['end'] = { line = 6, character = col + 5 },
            })
            assert(scope:awaitSnapshot(uri))
            lt.assertEquals(query(6, col + 5).FLAG_B.textEdit, item.textEdit)
        end
    end
    do
        local snapshot = base('for _, period in iter() do\n    local legacy = period\n    \nend')
        edit(2, 4, 4, 'l')
        assert(query(2, 5).legacy)
        edit(2, 5, 5, 'e')
        local item = assert(query(2, 6).legacy)
        assert(scope.vm.files[uri] == snapshot)
        assert(scope:awaitSnapshot(uri))
        lt.assertEquals(query(2, 6).legacy.textEdit, item.textEdit)
    end
    for _, source in ipairs { 't', 'make()' } do
        for _, trigger in ipairs { '.', ':' } do
            local snapshot = base([[
local t = { speed = 9 }
function t:run() end
local function make() return t end
local obj = ]] .. source .. '\nreturn obj')
            edit(4, 10, 10, trigger)
            local list = query(4, 11, trigger)
            local label = trigger == '.' and 'run(self)' or 'run()'
            local item = assert(list.run or list[label], source .. trigger)
            assert(scope.vm.files[uri] == snapshot)
            if trigger == '.' then
                assert(list.speed)
                lt.assertEquals(resolve(server, list.speed).detail, '9')
            else
                assert(not list.speed)
                lt.assertEquals(item.kind, ls.spec.CompletionItemKind.Method)
            end
            assert(scope:awaitSnapshot(uri))
            local fresh = query(4, 11, trigger)
            assert(fresh.run or fresh[label])
        end
    end
    -- 客户端保留首字母的全局候选，快照可能在继续输入之前或之后发布。
    for _, publish in ipairs { 'beforeList', 'beforeEdit', 'afterEdit' } do
        base('---Module docs.\n---@class ModuleRoot\ny3 = {}\nreturn ')
        edit(3, 7, 7, 'y')
        if publish == 'beforeList' then assert(scope:awaitSnapshot(uri)) end
        local first = assert(query(3, 8).y3)
        assert(first.data and not first.detail)
        if publish == 'beforeEdit' then assert(scope:awaitSnapshot(uri)) end
        edit(3, 8, 8, '3')
        if publish ~= 'beforeEdit' then assert(scope:awaitSnapshot(uri)) end
        local selected = resolve(server, first)
        lt.assertEquals(selected.detail, 'ModuleRoot')
        lt.assertEquals(selected.documentation, '---Module docs.\n---@class ModuleRoot')
        lt.assertEquals(selected.textEdit, first.textEdit)
        lt.assertEquals(resolve(server, first), selected)
        edit(3, 9, 9, '.')
        lt.assertEquals(resolve(server, first), first)
    end
    other:setServerText('---@class OldRoot\ny3 = {}')
    assert(scope:awaitSnapshot(other.uri))
    base('return ')
    edit(0, 7, 7, 'y')
    local original = assert(query(0, 8).y3)
    lt.assertEquals(resolve(server, original).detail, 'OldRoot')
    edit(0, 8, 8, '3')
    assert(scope:awaitSnapshot(uri))
    other:setServerText('---@class UpdatedRoot\ny3 = {}')
    assert(scope:awaitSnapshot(other.uri))
    lt.assertEquals(resolve(server, original).detail, 'UpdatedRoot')
    other:setServerText('return 1')
    assert(scope:awaitSnapshot(other.uri))
    lt.assertEquals(resolve(server, original), original)
    -- 移动选中项时编辑器沿用同一批候选。后台发布快照后仍能取到未选过的项和之前的项。
    base('local api = { alpha = 10, beta = 20, gamma = 30 }\nreturn api')
    edit(1, 10, 10, '.')
    local choices = query(1, 11, '.')
    lt.assertEquals(resolve(server, choices.alpha).detail, '10')
    assert(scope:awaitSnapshot(uri))
    lt.assertEquals(resolve(server, choices.beta).detail, '20')
    lt.assertEquals(resolve(server, choices.gamma).detail, '30')
    lt.assertEquals(resolve(server, choices.alpha).detail, '10')
    edit(1, 7, 10, 'other')
    lt.assertEquals(resolve(server, choices.beta), choices.beta)
    base('local recentAlpha, recentBeta = 42, 63\nreturn ')
    edit(1, 7, 7, 'recent')
    local nearby = query(1, 13)
    lt.assertEquals(resolve(server, nearby.recentAlpha).detail, '42')
    assert(scope:awaitSnapshot(uri))
    lt.assertEquals(resolve(server, nearby.recentBeta).detail, '63')
    lt.assertEquals(resolve(server, nearby.recentAlpha).detail, '42')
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

    -- 删掉已有成员名后可以在原来的读点上继续输入。只保留成员来源，编辑范围和详情独立生成。
    ast = base(typed .. '.getName')
    local generation = scope.vm.generation
    local original = scope.vm.graphs[uri]
    edit(3, 18, 25, '')
    local removed = assert(query(3, 18, '.').getName)
    assert(scope.vm.files[uri] == ast and not document.ast)
    local members = assert(document.completionView?.members)
    lt.assertEquals(removed.textEdit?.range['end'].character, 18)
    edit(3, 18, 18, 'ge')
    local shorter = assert(query(3, 20).getName)
    assert(scope.vm.files[uri] == ast)
    assert(document.completionView?.members == members)
    lt.assertEquals(shorter.textEdit?.range['end'].character, 20)
    lt.assertEquals(resolve(server, removed).detail, 'integer')
    lt.assertEquals(resolve(server, shorter).detail, 'integer')
    edit(3, 18, 20, 'getName')
    local restored = assert(query(3, 18).getName)
    assert(document.completionView?.members == members)
    lt.assertEquals(restored.textEdit?.range, {
        start = { line = 3, character = 18 },
        ['end'] = { line = 3, character = 25 },
    })
    assert(document.ast == ast)
    query(3, 15)
    assert(not document.completionView and document.ast == ast)
    assert(scope.vm.graphs[uri] == original and scope.vm.generation == generation)
    lt.assertEquals(resolve(server, restored).detail, 'integer')
    lt.assertEquals(resolve(server, shorter), shorter)

    -- 输入不完整的成员并等待语法预览，撤销后不能发布中间版本。
    ast = base(typed)
    generation = scope.vm.generation
    edit(3, 17, 17, '.')
    local incomplete = assert(scope:awaitSyntaxSnapshot(uri))
    assert(incomplete ~= ast and #incomplete.errors > 0)
    edit(3, 17, 18, '')
    assert(scope:awaitSyntaxSnapshot(uri) == ast)
    assert(scope:awaitSnapshot(uri) == ast and scope.vm.generation == generation)

    -- 撤销时旧解析仍在队列里，迟到的回包不得覆盖原文。
    edit(3, 17, 17, '.')
    ---@async
    local pending = ls.task.create():executeSync(function ()
        return scope:awaitSyntaxSnapshot(uri)
    end)
    assert(scope.vm.parseRequests[uri])
    edit(3, 17, 18, '')
    assert(not pending:await() and not scope.vm.parseRequests[uri])
    assert(scope:awaitSnapshot(uri) == ast and scope.vm.generation == generation)

    -- 内容相同才复用，长度相同的另一成员仍需重新求值。
    ast = base('local t = { one = 1, two = 2 }\nreturn t.one')
    edit(1, 9, 12, 'two')
    assert(assert(scope:awaitSnapshot(uri)) ~= ast)
    lt.assertEquals(scope.vm:getMainReturn(uri), 2)

    ast = base('---@class Editing\nlocal t = {}\nfunction t.load() end\nfunction t.save() end\nreturn t.')
    edit(4, 9, 9, 'l')
    assert(query(4, 10)['load()'])
    edit(4, 10, 10, 'o')
    assert(query(4, 11)['load()'])
    edit(4, 9, 11, 's')
    assert(query(4, 10)['save()'])
    edit(4, 9, 10, '')
    local restored = query(4, 9, '.')
    assert(restored['load()'] and restored['save()'])
    assert(scope.vm.files[uri] == ast)

    -- 数字键和字符串键共用同一份来源，两个方向的过滤都不能污染下一次请求。
    ast = base('---@class NumericCompletion\n---@field [123] boolean\n---@field alpha integer\nlocal t = {}\nreturn t.alpha')
    edit(4, 9, 14, '')
    local numbers = query(4, 9, '.')
    assert(numbers['123'] and numbers.alpha)
    edit(4, 9, 9, '12')
    local digits = query(4, 11)
    lt.assertEquals(digits['123']?.textEdit?.newText, '[123]')
    assert(not digits.alpha)
    edit(4, 9, 11, 'a')
    assert(query(4, 10).alpha)
    lt.assertEquals(query(4, 9)['123']?.textEdit?.range, {
        start = { line = 4, character = 8 },
        ['end'] = { line = 4, character = 10 },
    })
    assert(scope.vm.files[uri] == ast)

    -- 旧树中有准确的成员读点，即使外层是表构造，也能确认补全对象。
    ast = base('local t = { alpha = 1, beta = 2 }\nreturn { t.alpha }')
    edit(1, 11, 16, 'b')
    local changedField = query(1, 12)
    assert(changedField.beta and not changedField.alpha)
    assert(scope.vm.files[uri] == ast)
    edit(1, 11, 12, 'a')
    assert(query(1, 12).alpha)
    assert(scope.vm.files[uri] == ast)

    -- 方法调用可以复用，写入、函数声明、字符串、注释和改到其他接收者时必须重新解析。
    ast = base('local t = {}\nfunction t:run() end\nreturn t:run()')
    edit(2, 9, 12, '')
    local called = query(2, 9, ':')
    assert(called.run or called['run()'])
    assert(scope.vm.files[uri] == ast)
    for _, row in ipairs {
        { 't.alpha = 1', 2 },
        { 'function t.alpha() end', 11 },
        { 'function t:alpha() end', 11 },
        { '_ENV.alpha = 1', 5 },
        { 'return "t.alpha"', 10 },
        { '-- t.alpha', 5 },
    } do
        ast = base('local t = { beta = 1 }\n' .. row[1])
        edit(1, row[2], row[2] + 5, 'b')
        query(1, row[2] + 1)
        assert(not document.completionView and scope.vm.files[uri] ~= ast, row[1])
    end
    ast = base('local a, b = { one = 1 }, { two = 2 }\nreturn a.one')
    edit(1, 9, 12, '')
    assert(query(1, 9, '.').one)
    edit(1, 7, 8, 'b')
    local otherReceiver = query(1, 9, '.')
    assert(otherReceiver.two and not otherReceiver.one)
    assert(scope.vm.files[uri] ~= ast)

    -- 其他文件已发布新声明时，原接收者不变也不能再用旧成员。
    other:setServerText('---@class CompletionPeer\n---@field alpha integer\nlocal t = {}')
    assert(scope:awaitSnapshot(other.uri))
    ast = base('---@type CompletionPeer\nlocal t\nreturn t.alpha')
    edit(2, 9, 14, '')
    local oldList = assert(query(2, 9, '.').alpha)
    assert(scope.vm.files[uri] == ast)
    other:setServerText('---@class CompletionPeer\n---@field bravo integer\nlocal t = {}')
    assert(scope:awaitSnapshot(other.uri))
    local newList = query(2, 9, '.')
    assert(newList.bravo and not newList.alpha)
    lt.assertEquals(resolve(server, oldList), oldList)
    other:setServerText('return 2')
    assert(scope:awaitSnapshot(other.uri))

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
    ast = base('local data = 1\nreturn ')
    edit(1, 7, 7, 'd')
    assert(query(1, 8).data and scope.vm.files[uri] == ast)
    base('if true ')
    edit(0, 8, 8, 'then')
    lt.assertEquals(query(0, 12)['then .. end'].textEdit.newText, 'then\n\t$0\nend')
    for _, suffix in ipairs { '', '\nend' } do
        base('local dofile = 1\nwhile ready ' .. suffix)
        for index, letter in ipairs { 'd', 'o' } do
            edit(1, 11 + index, 11 + index, letter)
            local candidates = query(1, 12 + index)
            local label = suffix == '' and 'do .. end' or 'do'
            local replacement = assert(candidates[label]?.textEdit)
            lt.assertEquals(replacement.newText, suffix == '' and 'do\n\t$0\nend' or 'do')
            local range = assert(replacement.range)
            lt.assertEquals(range.start.character, 12)
            lt.assertEquals(range['end'].character, 12 + index)
            for name in pairs(candidates) do lt.assertEquals(name, label) end
        end
    end
    base('local helper = 1\nlocal function ping() end\nping')
    edit(2, 4, 4, '()')
    lt.assertEquals(query(2, 5, '('), {})
    assert(query(2, 5).helper)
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
    lt.assertEquals(resolve(server, stale).detail, 'integer')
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
    lt.assertEquals(method.labelDetails.description, 'function')
    lt.assertEquals(method.detail, 'function Channel.get(id: integer)')
    assert(method.documentation.value:find('-> string', 1, true))
    assert(method.documentation.value:find('Channel.get: function', 1, true))
    assert(method.documentation.value:find('function Channel.get(id: integer)', 1, true))
    assert(method.documentation.value:find('读取消息。', 1, true))
    local filtered = assert(query('return Channel.ge', nil, 'get'))
    lt.assertEquals(filtered.labelDetails, method.labelDetails)
    lt.assertEquals(filtered.documentation, method.documentation)
    lt.assertEquals(filtered.detail, method.detail)
    local game = [[
---@class Game
---@field event fun(self: self, event: 'start', callback: fun())
---@field event fun(self: self, event: 'stop', callback: fun())
local game = {}
function game:event(event, callback) end
]]
    file:setClientText(game .. 'game:ev', file.clientVersion + 1)
    local events = harness.invoke('textDocument/completion', {
        textDocument = { uri = uri },
        position = { line = 5, character = 7 },
        context = { triggerKind = 3 },
    }, 'utf-16', editor)
    lt.assertEquals(#events.items, 1)
    lt.assertEquals(events.items[1].label, 'event(event, callback)')
    local event = resolve(editor, events.items[1])
    file:setClientText(game .. "game:event('')", file.clientVersion + 1)
    local literals = harness.invoke('textDocument/completion', {
        textDocument = { uri = uri },
        position = { line = 5, character = 12 },
        context = { triggerKind = 1 },
    }, 'utf-16', editor)
    local seen = {}
    for _, item in ipairs(literals or {}) do seen[item.label] = true end
    lt.assertEquals(seen, { ["'start'"] = true, ["'stop'"] = true })
    local _, count = event.documentation.value:gsub('function %(', '')
    lt.assertEquals(count, 1)
    scope.config:set(scope.uri, 'Lua.completion.displayContext', 1)
    scope.config:set(scope.uri, 'Lua.completion.showParams', false)
    local preview = assert(query('return Channel.ge', nil, 'get'))
    lt.assertEquals(preview.label, 'get')
    lt.assertEquals(preview.filterText, 'get')
    lt.assertEquals(preview.textEdit.newText, 'get')
    lt.assertEquals(preview.documentation.value, method.documentation.value .. '\n\n```lua\nfunction Channel.get(id) end\n```')
    local field = assert(query('return api.', '.', 'channel'))
    lt.assertEquals(field.labelDetails.description, 'Channel')
    assert(field.documentation.value:find('state: integer', 1, true))
    local version = assert(query('return api.', '.', 'version'))
    lt.assertEquals(version.labelDetails.description, 'string')
    lt.assertEquals(version.detail, '"updated"')
end

do
    scope.config:set(scope.uri, 'Lua.completion.callSnippet', 'Both')
    for _, declaration in ipairs { 'local function', 'function' } do
        file:setClientText(declaration .. ' compute(value) end\n\ncomOld', file.clientVersion + 1)
        local items = assert(complete(server))
        lt.assertEquals(#items, 2)
        local edits = {}
        for _, result in ipairs(items) do
            lt.assertEquals(result.textEdit.range, {
                start = { line = 2, character = 0 },
                ['end'] = { line = 2, character = 6 },
            })
            edits[result.textEdit.newText] = true
        end
        assert(edits.compute and edits['compute(${1:value})'])
    end
end

do
    local editor = client({ 'detail', 'documentation' }, true, true)
    other:setServerText([[
--- 模型说明。
---@class Model
---@field active boolean
model = {}
function register(modelUnused)
    local modelLocal = 1
    modelLocal = modelUnused
    modelUnused = 2
end
-- zephyrRemote
]])
    assert(scope:awaitSnapshot(other.uri))
    ---@async
    local function query(prefix)
        file:setClientText('-- zephyrLocal\nreturn ' .. prefix, file.clientVersion + 1)
        local list = harness.invoke('textDocument/completion', {
            textDocument = { uri = uri },
            position = { line = 1, character = 7 + #prefix },
        }, 'utf-16', editor)
        ---@type table<string, LSP.CompletionItem>
        local items = {}
        for _, entry in ipairs(list or {}) do
            items[entry.label] = entry
        end
        return items
    end
    file:setClientText([[
---@class Settings
---@field debug boolean | 'auto'
local settings = {}
settings.debug = true
]], file.clientVersion + 1)
    local fields = harness.invoke('textDocument/completion', {
        textDocument = { uri = uri },
        position = { line = 3, character = 11 },
    }, 'utf-16', editor)
    lt.assertEquals(fields[1].label, 'debug')
    lt.assertEquals(fields[1].labelDetails.description, 'true')
    local write = resolve(editor, fields[1])
    local offset = assert(assert(file:getText()):find('settings.debug', 1, true)) + 10
    lt.assertEquals(write.documentation.value, assert(ls.feature.hover(uri, offset)).value)
    local items = query('model')
    assert(not items.modelLocal and not items.modelUnused)
    lt.assertEquals(assert(items.model.labelDetails).description, 'Model')
    local result = resolve(editor, items.model)
    assert(result.documentation.value:find('模型说明。', 1, true))
    lt.assertEquals(result.documentation.value, assert(ls.feature.hover(uri, #'-- zephyrLocal\nreturn m')).value)
    local words = query('zephyr')
    assert(words.zephyrLocal and words.zephyrRemote and not words.zephyr)
    lt.assertEquals(query('zephyrR').zephyrRemote.label, 'zephyrRemote')
    assert(not query('zephyrLocal').zephyrLocal)
    lt.assertEquals(words.zephyrRemote.kind, ls.spec.CompletionItemKind.Text)
    other:setServerText('-- zephyrChanged')
    assert(scope:awaitSnapshot(other.uri))
    words = query('zephyr')
    assert(words.zephyrChanged and not words.zephyrRemote)
    scope.config:set(scope.uri, 'Lua.completion.workspaceWord', false)
    words = query('zephyr')
    assert(words.zephyrLocal and not words.zephyrChanged)
    scope.config:set(scope.uri, 'Lua.completion.showWord', 'Disable')
    lt.assertEquals(query('zephyr'), {})
end

do
    local editor = client({ 'detail', 'documentation' }, true, true)
    editor.client.capabilities.textDocument.completion.completionItem.snippetSupport = true
    scope.config:set(scope.uri, 'Lua.completion.showParams', true)
    scope.config:set(scope.uri, 'Lua.completion.callSnippet', 'Both')
    local api = [[
---@class DeferredAPI
Remote = {}
--- 按编号读取。
---@param id? integer
---@return string
function Remote.lookup(id, ...) end
function Remote:send(message) end
function Remote.clear() end
]]
    other:setServerText(api)
    assert(scope:awaitSnapshot(other.uri))
    file:setClientText('return Remote.', file.clientVersion + 1)
    ---@async
    ---@return table<string, LSP.CompletionItem>
    local function query()
        local list = harness.invoke('textDocument/completion', {
            textDocument = { uri = uri },
            position = { line = 0, character = #'return Remote.' },
            context = { triggerKind = 2, triggerCharacter = '.' },
        }, 'utf-16', editor)
        ---@type table<string, LSP.CompletionItem>
        local items = {}
        for _, entry in ipairs(list.items) do items[entry.textEdit.newText] = entry end
        return items
    end
    local items = query()
    lt.assertEquals(items.lookup.label, 'lookup(id, ...)')
    lt.assertEquals(assert(items.lookup.labelDetails).description, 'function')
    assert(items['lookup(${1:id?}, ${2:...})'] and items['send(${1:self}, ${2:message})'])
    local lookup = resolve(editor, items.lookup)
    lt.assertEquals(lookup.detail, 'function Remote.lookup(id?: integer, ...: any)')
    assert(lookup.documentation.value:find('按编号读取。', 1, true))
    assert(lookup.documentation.value:find('-> string', 1, true))
    scope.config:set(scope.uri, 'Lua.completion.callSnippet', 'Disable')
    local plain = query()
    lt.assertEquals(plain.lookup.label, items.lookup.label)
    assert(not plain['lookup(${1:id?}, ${2:...})'])
    lt.assertEquals(resolve(editor, plain.lookup).documentation, lookup.documentation)
    scope.config:set(scope.uri, 'Lua.completion.showParams', false)
    scope.config:set(scope.uri, 'Lua.completion.callSnippet', 'Replace')
    local snippets = query()
    assert(not snippets.lookup)
    lt.assertEquals(snippets['lookup(${1:id?}, ${2:...})'].label, 'lookup')
    scope.config:set(scope.uri, 'Lua.completion.showParams', true)
    scope.config:set(scope.uri, 'Lua.completion.callSnippet', 'Both')
    local pending = query()
    other:setServerText((api:gsub('integer', 'number')))
    assert(scope:awaitSnapshot(other.uri))
    lt.assertEquals(resolve(editor, pending.lookup).detail, 'function Remote.lookup(id?: number, ...: any)')
    assert(resolve(editor, pending.send).detail:find('message', 1, true))
    other:setServerText((api:gsub('function Remote.clear%(%) end', '')))
    assert(scope:awaitSnapshot(other.uri))
    lt.assertEquals(resolve(editor, pending.clear), pending.clear)
end

do
    local thread = require 'bee.thread'
    local vm = scope.vm
    local source = 'GlobalSliceA = 1\nGlobalSliceB = 2\nGlobalSliceC = 3'
    other:setServerText(source)
    assert(scope:awaitSnapshot(other.uri))
    local prefix = 'GlobalSlice'
    local params = {
        textDocument = { uri = uri },
        position = { line = 0, character = #prefix },
        context = { triggerKind = 1 },
    }

    ---@async
    ---@param interrupt? fun(task: Task)
    ---@param stable? boolean
    ---@return LSP.CompletionItem[]?
    ---@return any err
    local function query(interrupt, stable)
        file:setClientText(stable and '' or prefix, file.clientVersion + 1)
        assert(scope:awaitSnapshot(uri))
        if stable then
            local start = { line = 0, character = 0 }
            file:applyClientChanges({ {
                range = { start = start, ['end'] = start },
                text = prefix,
            } }, file.clientVersion + 1, 'utf-16')
            assert(scope:getDocument(uri)?.completionView)
        end
        local request = ls.task.create()
        local reads = 0
        local lookup = vm.getGlobalCompletionInfo
        local previous = rawget(vm, 'getGlobalCompletionInfo')
        local restore <close> = ls.gc.node(function ()
            rawset(vm, 'getGlobalCompletionInfo', previous)
        end)
        rawset(vm, 'getGlobalCompletionInfo', function (self, path, offset, name) ---@async
            local candidates = lookup(self, path, offset, name)
            reads = reads + 1
            if reads == 1 then
                -- 让第一项查询跨过时间片，下一轮调度时处理编辑或取消。
                thread.sleep(12)
                if interrupt then
                    ls.task.wake(function () interrupt(request) end)
                end
            end
            return candidates
        end)
        request:executeSync(function (task) ---@async
            ls.capability.registered['textDocument/completion'].callback(server, params, task)
        end)
        local result, err = request:await()
        ls.await.sleep(0)
        lt.assertEquals(scope.activeCompletions, 0)
        lt.assertEquals(reads, interrupt and 1 or 3)
        return result, err
    end

    local list = assert(query())
    lt.assertEquals(#list, 3)
    lt.assertEquals(list[1].label, 'GlobalSliceA')
    lt.assertEquals(list[3].label, 'GlobalSliceC')
    local canceled, err = query(function (task) task:cancel() end)
    lt.assertEquals(canceled, nil)
    lt.assertEquals(err, ls.task.CANCELED)
    lt.assertEquals(query(function ()
        file:setClientText(prefix .. 'A', file.clientVersion + 1)
    end), nil)
    lt.assertEquals(query(function ()
        local version = assert(file.clientVersion)
        file:removeByClient()
        file:setClientText(prefix, version)
    end), nil)
    lt.assertEquals(query(function ()
        scope.configRevision = scope.configRevision + 1
    end), nil)
    lt.assertEquals(query(function ()
        other:setServerText(source .. '\nGlobalSliceD = 4')
    end, true), nil)
end

do
    local editor = client({ 'detail', 'documentation' }, true, true)
    local source = [[
GlobalEventName = 'started'
local localEvent = 'stopped'
---@param name 'started'|'stopped'
local function event(name) end
]]
    ---@async
    local function query(target, prefix, kind)
        local text = 'event(' .. prefix
        file:setClientText(source .. text .. ')', file.clientVersion + 1)
        return harness.invoke('textDocument/completion', {
            textDocument = { uri = uri },
            position = { line = 4, character = #text },
            context = { triggerKind = kind },
        }, 'utf-16', target)
    end
    local function find(list, name)
        for _, item in ipairs(list.items or list) do
            if item.label == name then return item end
        end
    end
    local initial = query(editor, '', 1)
    assert(find(initial, '"started"') and find(initial, '"stopped"'))
    assert(initial.isIncomplete and not find(initial, 'GlobalEventName'))
    assert(find(initial, 'localEvent'))
    local nextList = query(editor, 'GlobalEv', 3)
    local global = assert(find(nextList, 'GlobalEventName'))
    assert(global.labelDetails and resolve(editor, global).documentation)
    local full = query(client(), '', 1)
    assert(not full.isIncomplete and find(full, 'GlobalEventName') and find(full, '"started"'))
end

do
    local editor = client({ 'detail', 'documentation' }, true, true)
    file:setClientText([[
---@param mode string
---| "a"
---|> "z"
local function choose(mode) end
choose()
---@param flags string
---|+ "a"
---|+ "b"
local function set(flags) end
set("ax")
]], file.clientVersion + 1)
    ---@async
    local function query(position)
        return harness.invoke('textDocument/completion', {
            textDocument = { uri = uri },
            position = position,
            context = { triggerKind = 1 },
        }, 'utf-16', editor)
    end
    local options = query({ line = 4, character = #'choose(' }).items
    lt.assertEquals(options[1].label, '"z"')
    lt.assertEquals(options[1].preselect, true)
    local found = false
    for i = 2, #options do
        assert(not options[i].preselect)
        assert(options[1].sortText < options[i].sortText)
        if options[i].label == '"a"' then found = true end
    end
    assert(found)

    local cursor = { line = 9, character = #'set("a' }
    local flags = query(cursor)
    lt.assertEquals(flags.isIncomplete, true)
    lt.assertEquals(#flags.items, 1)
    lt.assertEquals(flags.items[1].label, '"b"')
    lt.assertEquals(flags.items[1].textEdit, {
        range = { start = cursor, ['end'] = cursor },
        newText = 'b',
    })
end

scope.config:set(scope.uri, 'Lua.completion.enable', false)
lt.assertEquals(complete(server), nil)
