---@async
local function check(body, expected)
    TEST_FRAME([[
---@param raw any
local function example(raw)
]] .. body .. [[

end
return example(1)
]], function (_, uri, scope)
        local doc = assert(scope:getDocument(uri))
        local ast = assert(doc.ast)
        local text = doc.text
        local offset = assert(text:find('example(1)', 1, true))
        local callee
        for node, kind in ipairs(ast.kind) do
            if kind == 'read' and ast.data[node] == 'example' then
                callee = node
            end
        end
        local value, complete = scope.vm:evaluate(uri, assert(callee))
        assert(complete and ls.vm.isSignature(value))
        local before = ls.vm.viewSignature(value)
        local result, known = scope.vm:getMainReturn(uri)
        local hover = assert(ls.feature.hover(uri, offset))
        local help = assert(ls.feature.calls.help(scope, uri, ast, text, offset + 7))
        for _, label in ipairs { hover.value, help.signatures[1].label } do
            assert(label:find('function example(raw: any)' .. expected, 1, true), label)
            if expected == '' then
                assert(not label:find('->', 1, true), label)
            end
        end
        lt.assertEquals(ls.vm.viewSignature(value), before)
        local after, resolved = scope.vm:getMainReturn(uri)
        lt.assertEquals(resolved, known)
        lt.assertEquals(after, result)
    end)
end
TEST_FRAME([[
---@param value integer | nil~
---@param ... string?~
---@return boolean?~
local function example(value, ...) end
return example(1)
]], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local offset = assert(doc.text:find('example(1)', 1, true))
    local hover = assert(ls.feature.hover(uri, offset))
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, offset + 7))
    for _, label in ipairs { hover.value, help.signatures[1].label } do
        assert(label:find('function example(value: integer?~, ...: string?~)\n  -> boolean?~', 1, true), label)
    end
end)

check("return 1, missing(), 'ok', raw", "\n  -> 1\n  2. unknown?\n  3. 'ok'\n  4. any")
check('return 1, missing()', '\n  -> 1\n  2. unknown?')
check('return missing()', '\n  -> unknown?')
check("if raw then return 1, missing(), false end return 1, 2, false", "\n  -> 1\n  2. unknown?\n  3. false")
check('return', '')
check('return nil, false', '\n  -> nil\n  2. false')

TEST_FRAME([[
---@param t table
local function inspect(t) end
<?inspect?>({})
]], function (marks, uri)
    local _, level = ls.feature.helper.hoverAtLevel(uri, marks['?'][1][1], 1)
    assert(level < 2)
end)

TEST_FRAME([[
---@param (readonly) t table
---@param (readonly, deferred) ... any
local function inspect(t, ...) end
<?inspect?>({}, 1)
]], function (marks, uri, scope)
    local offset = marks['?'][1][1]
    local doc = assert(scope:getDocument(uri))
    local hover = assert(ls.feature.hover(uri, offset))
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, offset + 8))
    for _, label in ipairs { hover.value, help.signatures[1].label } do
        assert(label:find('function inspect(t: table, ...: any)', 1, true), label)
    end
    local compact = assert(ls.feature.helper.hoverAtLevel(uri, offset, 0))
    assert(not compact.value:find('(readonly', 1, true) and not compact.value:find('(deferred', 1, true))
    local _, level = ls.feature.helper.hoverAtLevel(uri, offset, 1)
    lt.assertEquals(level, 2)
    local expanded = assert(ls.feature.helper.hoverAtLevel(uri, offset, 2))
    assert(expanded.value:find('function inspect((readonly) t: table, (readonly, deferred) ...: any)', 1, true), expanded.value)
end)

TEST_FRAME([[
---@param (deferred) f fun()
local function schedule(f) end
<?schedule?>(function () end)
]], function (marks, uri, scope)
    local offset = marks['?'][1][1]
    local doc = assert(scope:getDocument(uri))
    local hover = assert(ls.feature.hover(uri, offset))
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, offset + 9))
    for _, label in ipairs { hover.value, help.signatures[1].label } do
        assert(label:find('function schedule(f: ', 1, true), label)
    end
    local compact = assert(ls.feature.helper.hoverAtLevel(uri, offset, 0))
    assert(not compact.value:find('(readonly', 1, true) and not compact.value:find('(deferred', 1, true))
    local _, level = ls.feature.helper.hoverAtLevel(uri, offset, 1)
    lt.assertEquals(level, 2)
    local expanded = assert(ls.feature.helper.hoverAtLevel(uri, offset, 2))
    assert(expanded.value:find('function schedule((deferred) f: ', 1, true), expanded.value)
end)

TEST_FRAME([[
local result = Catalog.<?lookup?>('vm', Catalog.path)
local wrong = Catalog.lookup(42, '?.lua')
return result, wrong
]], function (marks, uri, scope)
    local lib = scope.uri / 'catalog.lua'
    local left = scope.uri / 'left.lua'
    local right = scope.uri / 'right.lua'
    local library <close> = ls.file.setServerText(lib, [[
---@class CatalogLib
---@field path string
Catalog = {}
---@param name string
---@param path string
---@return string?
function Catalog.lookup(name, path) end
]])
    local first <close> = ls.file.setServerText(left, "Catalog.path = Catalog.path .. 'a'")
    local second <close> = ls.file.setServerText(right, "Catalog.path = Catalog.path .. 'b'")
    assert(scope:awaitSnapshot(lib))
    assert(scope:awaitSnapshot(left))
    assert(scope:awaitSnapshot(right))
    local offset = marks['?'][1][1]
    local doc = assert(scope:getDocument(uri))
    local path = assert(doc.text:find('path', 1, true))
    local pathHover = assert(ls.feature.hover(uri, path)).value
    assert(pathHover:find('Catalog.path: string', 1, true), pathHover)
    local hover = assert(ls.feature.hover(uri, offset)).value
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, offset + 7))
    for _, label in ipairs { hover, help.signatures[1].label } do
        assert(label:find('Catalog.lookup(name: string, path: string)', 1, true), label)
        assert(not label:find('[candidate]', 1, true) and not label:find('unresolved', 1, true), label)
    end
    local result, known = scope.vm:getMainReturn(uri)
    assert(known)
    lt.assertEquals(ls.vm.viewValue(result), 'string | nil')
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri) or {}) do
        if diag.code == 'type-param-mismatch' then
            errors[#errors+1] = doc.text:sub(diag.start + 1, diag.finish)
        end
    end
    lt.assertEquals(errors, { '42' })
    scope.vm:publish(lib, nil)
    scope.vm:publish(left, nil)
    scope.vm:publish(right, nil)
    scope.vm:flushPublications()
end, { ['Lua.diagnostics.neededFileStatus'] = { ['type-param-mismatch'] = 'Any' } })

TEST_FRAME('return Registry.<?create?>(42)', function (marks, uri, scope)
    local lib = scope.uri / 'factory.lua'
    local file <close> = ls.file.setServerText(lib, [[
Registry = {
    [missing()] = true,
    create = function (name) return 1, missing(), false end,
}
]])
    assert(scope:awaitSnapshot(lib))
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    local offset = marks['?'][1][1]
    ---@async
    local function query()
        local hover = assert(ls.feature.hover(uri, offset))
        local help = ls.feature.calls.help(scope, uri, ast, doc.text, offset + 7)
        return hover.value, help?.signatures[1].label
    end
    ---@async
    local function diagnostics()
        local list = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri) or {}) do
            list[#list+1] = { diag.code, diag.start, diag.finish }
        end
        return list
    end
    local vm = scope.vm
    local result, known = vm:getMainReturn(uri)
    local before = diagnostics()
    local hover, help = query()
    assert(help, hover)
    for _, label in ipairs { hover, help } do
        assert(not label:find('[candidate]', 1, true), label)
        assert(label:find('name: any) -- unresolved\n', 1, true), label)
        assert(label:find('2. unknown?', 1, true), label)
        assert(label:find('3. false', 1, true), label)
    end
    local after, resolved = vm:getMainReturn(uri)
    lt.assertEquals(resolved, known)
    lt.assertEquals(after, result)
    lt.assertEquals(diagnostics(), before)
    local other = scope.uri / 'other-factory.lua'
    local conflict <close> = ls.file.setServerText(other, 'function Registry.create(count) end')
    assert(scope:awaitSnapshot(other))
    hover, help = query()
    assert(not hover:find('function (name', 1, true), hover)
    assert(not hover:find('unresolved', 1, true), hover)
    assert(not help, help)
    conflict:setServerText('')
    file:setServerText('Registry = { other = missing(), create = function (name) return true end }')
    assert(scope:awaitSnapshot(other))
    assert(scope:awaitSnapshot(lib))
    hover, help = query()
    assert(help and not help:find('unresolved', 1, true), hover)
    assert(not hover:find('unresolved', 1, true), hover)
    lt.assertEquals(scope.vm:getMainReturn(uri), true)
    vm:publish(lib, nil)
    vm:publish(other, nil)
    vm:flushPublications()
end)

-- 相邻注解可以跳过，正文和符号链接仍按每个声明的位置渲染。
TEST_FRAME([[
local function helper() end
--- [帮助](lua://helper)
---@class Events
---@field on fun(kind: 'start')
---@field on fun(kind: 'gain')
--- 扩展说明
---@field on fun(kind: 'end')
local events = {}
--- 不相邻的说明

---@param value integer # 参数说明
---@return integer
local function echo(value) return value end
return <?echo?>
]], function (marks, uri, scope)
    local docs = require 'feature.documentation'
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    local runs = {}
    for i = #ast.comments, 1, -1 do
        local node = ast.comments[i]
        local raw = assert(docs.raw(scope, uri, node))
        local expected = docs.description(scope, uri, node, raw)
        lt.assertEquals(docs.markdown(scope, uri, node, runs), expected)
    end
    local first = assert(docs.markdown(scope, uri, ast.comments[3], runs))
    assert(first:find('[帮助](' .. uri .. '#1)', 1, true), first)
    assert(not first:find('扩展说明', 1, true), first)
    local extended = assert(docs.markdown(scope, uri, ast.comments[6], runs))
    assert(extended:find('扩展说明', 1, true), extended)
    assert(not docs.markdown(scope, uri, ast.comments[#ast.comments], runs))
    local name = assert(doc:findSnapshotNode(marks['?'][1][1] + 1, 'read'))
    local signature = scope.vm:evaluate(uri, name)
    assert(ls.vm.isSignature(signature))
    local description, params = docs.signature(scope, signature, true, runs)
    assert(not description)
    lt.assertEquals(assert(params).value, '参数说明')
end)

-- 未闭合的调用不能让下一行语句覆盖光标之前已经确定的字面量。
for _, call in ipairs { "game:event('gain',", "game.event(game, 'gain'," } do
    TEST_FRAME([[
---@class EventHost
---@field event fun(self: self, kind: 'start', cb: fun())
---@field event fun(self: self, kind: 'gain', cb: fun())
local game = {}
]] .. call .. [[

missing.flag = true
]], function (_, uri, scope)
        local doc = assert(scope:getDocument(uri))
        local _, finish = doc.text:find(call, 1, true)
        local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, assert(finish)))
        lt.assertEquals(#help.signatures, 2)
        lt.assertEquals(help.activeParameter, call:find(':', 1, true) and 1 or 2)
        lt.assertEquals(help.activeSignature, 1)
    end)
end

-- 下一行不算多传的参数，保留按当前实参数量匹配的声明。
TEST_FRAME([[
---@overload fun(kind: 'start')
---@overload fun(kind: 'gain')
local function trigger(...) end
trigger('gain',
missing.flag = true
]], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local _, finish = doc.text:find("trigger('gain',", 1, true)
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, assert(finish)))
    lt.assertEquals(help.activeSignature, 1)
end)

-- 完整多行调用仍用光标之后的参数选择重载。
TEST_FRAME([[
---@overload fun(kind: 'gain', mode: 'all')
---@overload fun(kind: 'gain', mode: 'one')
local function listen(...) end
listen('gain',
    'one')
]], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local _, finish = doc.text:find("listen('gain',", 1, true)
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, assert(finish)))
    lt.assertEquals(help.activeParameter, 1)
    lt.assertEquals(help.activeSignature, 1)
end)

-- 冒号方法重载可以省略接收者，也可以只写 self。点号调用保留它，冒号调用只展示书写实参。
TEST_FRAME([[
---@class Host
---@field attach fun(self, count: number)
local host = {}
---@overload fun(self, obj: function): boolean
---@overload fun(text: string): integer
---@overload fun(self: any, count: number): string
function host:bind(...) end
host.bind(host, 'text')
host:bind('text')
host.attach(host, 1)
local saved = host.<?bind?>
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    ---@async
    local function help(call)
        local _, finish = doc.text:find(call, 1, true)
        return assert(ls.feature.calls.help(scope, uri, ast, doc.text, assert(finish) - 1))
    end
    local dot = help("host.bind(host, 'text')")
    local colon = help("host:bind('text')")
    lt.assertEquals(#dot.signatures, 3)
    lt.assertEquals(dot.activeSignature, 1)
    lt.assertEquals(colon.activeSignature, 1)
    for i, name in ipairs { 'obj', 'text', 'count' } do
        local full = dot.signatures[i]
        local method = colon.signatures[i]
        lt.assertEquals(#full.parameters, 2)
        lt.assertEquals(full.parameters[1].label, 'self')
        lt.assertEquals(full.parameters[2].label, name)
        lt.assertEquals(full.activeParameter, 1)
        lt.assertEquals(#method.parameters, 1)
        lt.assertEquals(method.parameters[1].label, name)
        lt.assertEquals(method.activeParameter, 0)
    end
    assert(dot.signatures[1].label:find('self: Host', 1, true), dot.signatures[1].label)
    assert(dot.signatures[3].label:find('self: any', 1, true), dot.signatures[3].label)
    local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
    assert(hover.value:find('self: Host', 1, true), hover.value)
    local field = help('host.attach(host, 1)').signatures[1]
    assert(field.label:find('self: Host', 1, true), field.label)
end)

TEST_FRAME([[
---@overload fun(kind: '物品-获得', mode: false)
---@overload fun(kind: '物品-失去', mode: 0)
---@overload fun(kind: string, mode: boolean)
local function listen(...) end
listen('物品-获得', <?false?>)
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, marks['?'][1][1]))
    lt.assertEquals(help.activeSignature, 0)
    lt.assertEquals(help.activeParameter, 1)
    lt.assertEquals(#help.signatures, 3)
    for i, params in ipairs {
        "kind: '物品-获得', mode: false",
        "kind: '物品-失去', mode: 0",
        'kind: string, mode: boolean',
    } do
        local label = help.signatures[i].label
        assert(label:find(params, 1, true), label)
    end
end)

TEST_FRAME([[
---@declareclass name
---@param name string
local function Class(name) end
local host = Class('CreatedHost')
---@overload fun(self, obj: function)
function host:bind(...) end
host.bind(host, print)
]], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, assert(doc.text:find('print)', 1, true))))
    local label = help.signatures[1].label
    assert(label:find('self: CreatedHost', 1, true), label)
end)

---@async
local function expectTupleHelp(code, expected, active)
    TEST_FRAME(code, function (marks, uri, scope)
        local doc = assert(scope:getDocument(uri))
        local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, marks['?'][1][1]), code)
        local signature = help.signatures[help.activeSignature + 1]
        lt.assertEquals(signature.activeParameter, active, code)
        lt.assertEquals(help.activeParameter, active, code)
        lt.assertEquals(signature.label, expected, code)
    end)
end

expectTupleHelp([[
---@param a [any, any]
---@param b any
function X(a, b) end
X({ 1, 2 }, <?3?>)
]], 'function X(a: [any, any], b: any)', 1)

expectTupleHelp([[
---@param a any
---@param b [any, any]
---@param c any
function X(a, b, c) end
X(1, { 2, 3 }<??>, 4)
]], 'function X(a: any, b: [any, any], c: any)', 1)

expectTupleHelp([[
---@param a [table<any>, {[1]:any,[2]:any}]
function X(a) end
X({ { 1 }, { 2, 3 } }<??>)
]], 'function X(a: [table<any>, {[1]:any,[2]:any}]) -- unresolved', 0)

expectTupleHelp([=[
---@param pair [string, [integer, nil]]
local function nested(pair) end
nested(<??>)
]=], 'function nested(pair: [string, [integer, nil]])', 0)

TEST_FRAME([[
---@param pair [table<any>, string]
---@return integer
local function legacy(pair) end
return legacy(<??>)
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local _, before = scope.vm:getMainReturn(uri)
    assert(not before)
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, marks['?'][1][1]))
    lt.assertEquals(help.signatures[1].label, 'function legacy(pair: [table<any>, string]) -- unresolved\n  -> integer')
    local _, after = scope.vm:getMainReturn(uri)
    assert(not after)
end)

TEST_FRAME([[
---@param pair [table<any>, string]
local function legacy(pair) end
legacy = missing
legacy(<??>)
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    assert(not ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, marks['?'][1][1]))
end)

TEST_FRAME([[
---@param pair [table<any>, integer]
function legacy(pair) end
---@param pair [table<any>, string]
function legacy(pair) end
legacy(<??>)
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    assert(not ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, marks['?'][1][1]))
end)

---@async
local function checkHints(source, expected, arrayMode, semicolonMode, paramMode)
    TEST_FRAME(source, function (marks, uri, scope)
        local doc = assert(scope:getDocument(uri))
        local task <close> = ls.task.create()
        local first = marks['?']?[1]?[1] or 0
        local last = marks['?']?[1]?[2] or #doc.text
        local hints = ls.feature.calls.hints(scope, uri, assert(doc.ast), first, last, task)
        lt.assertEquals(#hints, #expected, source)
        for i, label in ipairs(expected) do
            lt.assertEquals(hints[i].offset, marks['!'][i][1], source)
            lt.assertEquals(hints[i].text, label, source)
        end
    end, {
        ['Lua.hint.enable'] = true,
        ['Lua.hint.paramName'] = paramMode,
        ['Lua.hint.arrayIndex'] = arrayMode,
        ['Lua.hint.semicolon'] = semicolonMode,
    })
end

checkHints([[
local function send(id, count, label, enabled, extra, options) end
<?send(<!!>42, <!!>-1.5, <!!>('ok'), <!!>false, <!!>nil, <!!>{})?>
]], { 'id:', 'count:', 'label:', 'enabled:', 'extra:', 'options:' })

local mixedArguments = [[
local function send(a, b, c, d, e, f, g, h) end
<?send(value, obj.field, <!!>true, obj[key], get(), value + 1, (value), <!!>1.5)?>
]]
checkHints(mixedArguments, { 'c:', 'h:' })
checkHints(mixedArguments, { 'c:', 'h:' }, nil, nil, 'Literal')
checkHints([[
local function send(a, b, c, d, e) end
<?send(<!!>value, <!!>obj.field, <!!>get(), <!!>1, e)?>
]], { 'a:', 'b:', 'c:', 'd:' }, nil, nil, 'All')
checkHints([[
local function send(a, b) end
<?send(1, obj.field)?>
]], {}, nil, nil, 'Disable')

checkHints('return {1,2,3}', {})
checkHints('return {<!!>1,<!!>2,<!!>3,<!!>4}', { '[1]', '[2]', '[3]', '[4]' })
checkHints('return {<!!>1,x=2,<!!>3}', { '[1]', '[2]' })
checkHints('return {[4]=1,<!!>2}', { '[1]' })
checkHints('return {1,<?<!!>2,?>3,4,5,6,7,8,9,10}', { '[02]' })
checkHints('return {<!!>1}', { '[1]' }, 'Enable')
checkHints('a={1,2,3,4} b()', {}, 'Disable', 'Disable')
checkHints('a()<!!> --[[;]] b(); c()\nd()', { ';' })
checkHints('do a()<!!> b() end<!!> c()', { ';', ';' })
checkHints('a()<!!> -- ;\n---@type number\nlocal x=1 --[[text]] ;\nb()<!!>', { ';', ';' }, nil, 'All')
checkHints('a() <?b()<!!> c()?> d();', { ';' }, nil, 'All')
checkHints('if a then b()<!!> else c(); end<!!>', { ';', ';' }, nil, 'All')
checkHints('a(); -- text', {}, nil, 'All')
checkHints('a()<??>', {}, nil, 'All')

TEST_FRAME('a={"😀",1} b()', function (_, uri, scope)
    local harness = require 'test.lsp.harness'
    require 'language-server.capability.language-features.calls'
    local params = {
        textDocument = { uri = uri },
        range = { start = { line = 0, character = 7 }, ['end'] = { line = 0, character = 14 } },
    }
    assert(not harness.invoke('textDocument/inlayHint', params, 'utf-16'))
    assert(not harness.invoke('$/requestHint', params, 'utf-16'))
    scope.config:set(scope.uri, 'Lua.hint.enable', true)
    local hints = harness.invoke('textDocument/inlayHint', params, 'utf-16')
    lt.assertEquals(#hints, 2)
    lt.assertEquals(hints[1].label, '[2]')
    lt.assertEquals(hints[1].position, { line = 0, character = 8 })
    lt.assertEquals(hints[1].paddingRight, true)
    lt.assertEquals(hints[2].label, ';')
    lt.assertEquals(hints[2].position, { line = 0, character = 10 })
    lt.assertEquals(hints[2].paddingRight, false)
    lt.assertEquals(harness.invoke('$/requestHint', params, 'utf-16'), {
        { pos = hints[1].position, kind = 0, text = '[2] ' },
        { pos = hints[2].position, kind = 0, text = ';' },
    })
end, { ['Lua.hint.enable'] = false, ['Lua.hint.arrayIndex'] = 'Enable' })

TEST_FRAME([[
---@generic T
---@param id T
---@param options table
---@return T
local function first(id, options) return id end
---@type any
local data
local options = { duration = data.duration }
return first(1121, options)
]], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local offset = assert(doc.text:find('first(1121', 1, true))
    local hover = assert(ls.feature.hover(uri, offset))
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, offset + 6))
    for _, label in ipairs { hover.value, help.signatures[1].label } do
        assert(label:find('id: 1121', 1, true), label)
        assert(label:find('-> 1121', 1, true), label)
    end
    local value, complete = scope.vm:getMainReturn(uri)
    lt.assertEquals(complete, true)
    lt.assertEquals(value, 1121)
end)
