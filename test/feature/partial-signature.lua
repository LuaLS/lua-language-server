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
---@generic T
---@param user { name: string }
---@param extra T
---@reads user['name']
local function readName(user, extra) end
]], function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local hover = assert(ls.feature.hover(uri, assert(text:find('readName', 1, true))))
    assert(hover.value:find('-> string', 1, true), hover.value)
end)
TEST_FRAME([[
---@generic K
---@param key K
---@reads t[K]
local function fetch(t, key) end
---@type { id: integer, name: string }
local user
local id = fetch(user, 'id')
local name = fetch(user, 'name')
]], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    for _, key in ipairs { 'id', 'name', 'id' } do
        local offset = assert(doc.text:find("fetch(user, '" .. key .. "')", 1, true))
        local hover = assert(ls.feature.hover(uri, offset))
        local help = assert(ls.feature.calls.help(scope, uri, ast, doc.text, offset + 5))
        for _, label in ipairs { hover.value, help.signatures[1].label } do
            assert(label:find('-> ' .. (key == 'id' and 'integer' or 'string'), 1, true), label)
        end
    end
end)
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
    assert(level and level < 2)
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

---@async
local function expectOverload(code, active, parameter)
    TEST_FRAME(code, function (marks, uri, scope)
        local doc = assert(scope:getDocument(uri))
        local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, marks['?'][1][1]), code)
        lt.assertEquals(#help.signatures, 2, code)
        lt.assertEquals(help.activeSignature, active, code)
        lt.assertEquals(help.activeParameter, parameter, code)
        lt.assertEquals(help.signatures[active + 1].activeParameter, parameter, code)
    end)
end

local duplicateCalls = [[
---@class Builder
---@overload fun(): Builder
---@operator call(): Builder
---@overload fun(name: string, index: integer): Builder
---@type Builder
local builder
]]
expectOverload(duplicateCalls .. 'builder(<??>)', 0, 0)
expectOverload(duplicateCalls .. "builder('key', 2<??>)", 1, 1)

TEST_FRAME([[
---@meta
---Build
---@param x integer original
---@return number
function make(x) end
---Build
---@param x integer alternative
---@return number
function make(x) end
---Build
---@param x integer original
---@return number
function make(x) end
make(1<??>)
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, marks['?'][1][1]))
    lt.assertEquals(#help.signatures, 2)
    lt.assertEquals(help.signatures[1].parameters[1].documentation, 'original')
    lt.assertEquals(help.signatures[2].parameters[1].documentation, 'alternative')
end)

local font = [[
---@alias Hinting 'normal' | 'mono'
---@overload fun(size: number, mode?: Hinting, scale?: number): integer
---@param file string
---@return string
local function font(file) end
]]
expectOverload(font .. "font(14, '<??>')", 1, 1)
expectOverload(font .. "font(14, 'mo<??>')", 1, 1)
expectOverload(font .. "font(14, 'mo<??>", 1, 1)
expectOverload(font .. "font(14, 'mono<??>')", 1, 1)
expectOverload(font .. "font(14, '<??>', 2)", 1, 1)
expectOverload(font .. "font('face<??>')", 0, 0)

local byType = [[
---@overload fun(path: string, mode: 'save', extra?: boolean)
---@overload fun(id: integer, mode: 'load', extra?: number)
local function open(...) end
]]
expectOverload(byType .. "open(1, '<??>')", 1, 1)
expectOverload(byType .. "open(1, 'lo<??>')", 1, 1)
expectOverload(byType .. "open(1, '<??>', 5)", 1, 1)
expectOverload(byType .. "open('file', '<??>')", 0, 1)
expectOverload(byType .. "open(1<??>)", 1, 0)

expectOverload([[
local api = {}
---@param path string
---@overload fun(self, id: integer, mode: 'normal' | 'mono')
function api:font(path) end
api:font(14, 'mo<??>')
]], 1, 1)

local byVerb = [[
---@overload fun(mode: 'small', count: number)
---@overload fun(mode: 'large', enabled: boolean)
local function launch(...) end
]]
expectOverload(byVerb .. "launch('<??>', true)", 1, 0)
expectOverload(byVerb .. "launch('small<??>', true)", 0, 0)
expectOverload(byVerb .. "launch('large<??>', 2)", 1, 0)
expectOverload(byVerb .. "launch('small', true<??>)", 0, 1)
expectOverload(byVerb .. "launch('large', 2<??>)", 1, 1)

local emptyOverload = [[
---@overload fun(x: integer, y: integer, z: integer)
local function f() end
]]
expectOverload(emptyOverload .. 'f(<??>)', 0, 0)
expectOverload(emptyOverload .. 'f(1<??>)', 1, 0)

local overload = [[
---@param x integer
---@overload fun(x: integer, y: integer, z: integer)
local function f(x) end
]]
expectOverload(overload .. 'f(1<??>)', 0, 0)
expectOverload(overload .. 'f(1,<??>', 1, 1)
expectOverload(overload .. 'f(1, 2<??>', 1, 1)
expectOverload(overload .. 'f(1, unknown.<??>)', 1, 1)
expectOverload(overload .. 'f(1, missing(), <??>)', 1, 2)
expectOverload(overload .. 'f(1, 2,<??>', 1, 2)
expectOverload(overload .. 'f(1, 2, 3<??>)', 1, 2)

expectOverload([[
---@overload fun(x: any, kind: 'gain', n: integer)
---@overload fun(x: any, kind: 'start', n: integer)
local function f(...) end
f(missing(), 'start', <??>)
]], 1, 2)

expectOverload([[
local obj = {}
---@overload fun(self, x: integer, y: integer)
function obj:f() end
obj:f(1,<??>
]], 1, 1)

expectOverload([[
---@param x integer
---@param ... integer
---@overload fun(x: integer, y: integer, z: integer, w: integer)
local function f(x, ...) end
f(1, 2,<??>
]], 0, 1)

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
]], 'function X(a: any)', 0)

expectTupleHelp([[
---@alias IntOnly<T: integer> T
---@param a [IntOnly<string>, {[1]:any,[2]:any}]
function X(a) end
X({ { 1 }, { 2, 3 } }<??>)
]], 'function X(a: [IntOnly<string>, {[1]:any,[2]:any}]) -- unresolved', 0)

expectTupleHelp([=[
---@param pair [string, [integer, nil]]
local function nested(pair) end
nested(<??>)
]=], 'function nested(pair: [string, [integer, nil]])', 0)

TEST_FRAME([[
---@alias IntOnly<T: integer> T
---@param pair [IntOnly<string>, string]
---@return integer
local function legacy(pair) end
return legacy(<??>)
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local _, before = scope.vm:getMainReturn(uri)
    assert(not before)
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, marks['?'][1][1]))
    lt.assertEquals(help.signatures[1].label, 'function legacy(pair: [IntOnly<string>, string]) -- unresolved\n  -> integer')
    local _, after = scope.vm:getMainReturn(uri)
    assert(not after)
end)

TEST_FRAME([[
---@alias IntOnly<T: integer> T
---@param pair [IntOnly<string>, string]
local function legacy(pair) end
legacy = missing
legacy(<??>)
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    assert(not ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, marks['?'][1][1]))
end)

TEST_FRAME([[
---@alias IntOnly<T: integer> T
---@param pair [IntOnly<string>, integer]
function legacy(pair) end
---@param pair [IntOnly<string>, string]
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

---@async
local function sharedInstance(left, right, expected, target)
    local code = [=[
---@overload fun(): {}
---@overload fun(): {}
local function read() end
---@generic T
---@param value {}
---@return T
local function choose(value) end
return choose(read())
]=] % { left, right, target or 'T' }
    TEST_FRAME(code, function (_, uri, scope)
        local doc = assert(scope:getDocument(uri))
        local offset = assert(doc.text:find('choose(read', 1, true))
        local hover = assert(ls.feature.hover(uri, offset))
        local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, offset + 7))
        lt.assertEquals(#help.signatures, 1)
        lt.assertEquals(help.activeSignature, 0)
        lt.assertEquals(help.activeParameter, 0)
        lt.assertEquals(help.signatures[1].label, expected)
        assert(hover.value:find(expected, 1, true), hover.value)
    end)
end

sharedInstance('integer', 'integer', 'function choose(value: integer)\n  -> integer')
sharedInstance('integer, string', 'integer, boolean', 'function choose(value: integer)\n  -> integer')
sharedInstance('integer[]', 'integer[]', 'function choose(value: integer[])\n  -> integer[]')
sharedInstance('nil', 'nil', 'function choose(value: nil)\n  -> nil')
sharedInstance('false', 'false', 'function choose(value: false)\n  -> false')
sharedInstance('fun(): string', 'fun(): string', 'function choose(value: function)\n  -> string', 'fun(): T')
sharedInstance('integer', 'string', 'function choose<T>(value: T)\n  -> T')
sharedInstance('string', 'integer', 'function choose<T>(value: T)\n  -> T')
sharedInstance('fun(): integer', 'fun(): string', 'function choose<T>(value: fun(): T)\n  -> T', 'fun(): T')

TEST_FRAME([[
---@overload fun(): 7
---@overload fun(): 7
local function same() end
---@overload fun(): integer
---@overload fun(): string
local function mixed() end
---@class Container
local box = {}
---@generic T
---@param item (T) # the item
---@return T # the result
function box:store(item) return item end
box:store(same())
box.store(box, same())
box:store(mixed())
]], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    local function checkArgument(call, active, label) ---@async
        local offset = assert(doc.text:find(call, 1, true))
        local help = assert(ls.feature.calls.help(scope, uri, ast, doc.text, offset + (active == 1 and 15 or 10)))
        local signature = help.signatures[1]
        lt.assertEquals(signature.label, label)
        lt.assertEquals(help.activeParameter, active)
        lt.assertEquals(signature.parameters[active+1].documentation, 'the item')
    end
    checkArgument('box:store(same())', 0, 'function box:store(item: 7)\n  -> 7')
    checkArgument('box.store(box, same())', 1, 'function box:store(self: any, item: 7)\n  -> 7')
    checkArgument('box:store(mixed())', 0, 'function box:store<T>(item: T)\n  -> T')
end)

TEST_FRAME([=[
---@generic T: number
---@param input T
---|> "#id" # special
---| false # disabled
---@param data {
--- first: T,
--- second: integer
---} # fields
---@param convert fun(x: T): T # callback
---@return T[] # values
local function collect(input, data, convert) end
]=], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local offset = assert(doc.text:find('collect(', 1, true))
    local hover = assert(ls.feature.hover(uri, offset))
    local label = 'function collect<T: number>(input: T | "#id" | false, data: { first: T, second: integer }, convert: fun(x: T): T)\n  -> T[]'
    assert(hover.value:find(label, 1, true), hover.value)
end)

TEST_FRAME([[
---@class Target
local object = {}
---@class Child: Target
local child = {}
---@class Host
local host = {}
---@param self Target
---@param id integer
function host:send(id) end
---@generic T
---@param self Target
---@param item T
---@return T
function host:echo(item) end
---@generic T: Target
---@param self T
---@return T
function host:identity() end
---@param self any
---@param id integer
function host:use(id) end
---@type fun<...P, ...R>(fn: fun(...P): (...R)): fun(...P): (...R)
local wrap
local saved = host.send
local wrapped = wrap(host.send)
local loose = wrap(host.use)
---@class Vector<T>
local Vector = {}
---@generic T
---@param self Vector<T>
---@param value T
function Vector:push(value) end
---@type Vector<string>
local vector
vector.push(vector, 'ok')
host.send(object, 1)
saved(object, 2)
wrapped(object, 3)
host:send(4)
host.echo(child, 5)
host.identity(child)
loose(false, 6)
]], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    local function check(call, parameters, active) ---@async
        local offset = assert(doc.text:find(call, 1, true)) + #call - 2
        local help = assert(ls.feature.calls.help(scope, uri, ast, doc.text, offset))
        local signature = help.signatures[help.activeSignature+1]
        assert(signature.label:find(parameters, 1, true), signature.label)
        lt.assertEquals(help.activeParameter, active, call)
    end
    check('host.send(object, 1)', '(self: Target, id: integer)', 1)
    check('saved(object, 2)', '(self: Target, id: integer)', 1)
    check('wrapped(object, 3)', '(self: Target, id: integer)', 1)
    check('host:send(4)', '(id: integer)', 0)
    check('host.echo(child, 5)', '(self: Target, item: 5)', 1)
    check('host.identity(child)', '(self: Child)', 0)
    check('loose(false, 6)', '(self: any, id: integer)', 1)
    check("vector.push(vector, 'ok')", '(self: Vector<string>, value: string)', 1)
end)

TEST_FRAME([[
---@class Session
---@field [string] string
local Session = {}
local before = Session.keys
---@param sorted boolean
---@return string[]
function Session:keys(sorted) end
---@type Session
local current
local after = Session:keys(true)
local result = current:keys(false)
local unknown = current.unknown
]], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    for name, expected in pairs { before = 'string', after = 'string[]', result = 'string[]', unknown = 'string' } do
        local offset = assert(doc.text:find('local ' .. name, 1, true)) + 6
        local hover = assert(ls.feature.hover(uri, offset))
        assert(hover.value:find(name .. ': ' .. expected, 1, true), hover.value)
    end
    local offset = assert(doc.text:find('current:keys(', 1, true)) + 13
    local help = assert(ls.feature.calls.help(scope, uri, ast, doc.text, offset))
    local label = help.signatures[help.activeSignature+1].label
    assert(label:find('keys(sorted: boolean)', 1, true), label)
end)

TEST_FRAME([[
---@class Bag<T>
local Bag = {}
---@alias Groups<T> Bag<T[]>
local lib = {}
---@param names Bag<string>
---@param nested Groups<Bag<integer>>
---@param values? string[]
---@param options { scale: number, id?: string }
---@param tags { [string]: boolean }
---@param ... Bag<integer[]>
function lib.send(names, nested, values, options, tags, ...) end
---@vararg string[]
function lib.sendMore(...) end
---@type fun(input: Bag<integer>, labels: string[], ...: Bag<integer>): Bag<boolean>
local run
---@overload fun(data: Bag<string>): string
---@overload fun(data: Bag<integer>): string
local function pick(data) end
---@type Bag<integer>
local ints
---@type Bag<string>
local strings
lib.send(strings, nil, {}, {}, {})
lib.sendMore()
run()
pick(ints)
pick(strings)
]], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    local function check(call, prefix, expected, index, count) ---@async
        local offset = assert(doc.text:find(call, 1, true))
        local help = assert(ls.feature.calls.help(scope, uri, ast, doc.text, offset + #prefix - 1))
        lt.assertEquals(#help.signatures, count, call)
        lt.assertEquals(help.activeParameter, index, call)
        local label = help.signatures[help.activeSignature+1].label
        assert(label:find(expected, 1, true), label)
        local hover = assert(ls.feature.hover(uri, offset + (call:sub(1, 4) == 'lib.' and 4 or 0)))
        assert(hover.value:find(expected, 1, true), hover.value)
    end
    check('pick(ints)', 'pick(', '(data: Bag<integer>)', 0, 2)
    check('pick(strings)', 'pick(', '(data: Bag<string>)', 0, 2)
    check('lib.send(strings', 'lib.send(strings, nil, ',
        '(names: Bag<string>, nested: Groups<Bag<integer>>, values?: string[], options: { scale: number, id?: string }, tags: { [string]: boolean }, ...: Bag<integer[]>)', 2, 1)
    check('lib.sendMore()', 'lib.sendMore(', '(...: string[])', 0, 1)
    check('run()', 'run(', '(input: Bag<integer>, labels: string[], ...: Bag<integer>)', 0, 1)
end)

TEST_FRAME([[
---@generic T, U
---@param a T
---@param b U
---@return T, U
local function pair(a, b) end
---@generic T
---@param a T
---@param b T
---@return T
local function twice(a, b) end
---@class Holder<T>
local holder = {}
---@class Match<K, V>
local Match = {}
---@generic K
---@param key K
---@param cb Match<K, T>
---@return K
function holder:find(key, cb) end
---@type Holder<string>
local obj
---@generic T, U
---@param arg T
---@param f fun<T>(x: T): U
---@param cb fun(T: T[], u: U): { T: T, V: "T" }
---@return T[], U
local function apply(arg, f, cb) end
---@type integer | string
local key
---@generic T, U = T
---@param a T
---@param b U
---@return U
local function fallback(a, b) end
apply(key, )
fallback(false, )
pair()
pair(1, )
pair(false, nil)
twice(1, )
obj:find()
obj:find(nil)
return pair()
]], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    local function check(call, expected, active) ---@async
        local _, last = doc.text:find(call, 1, true)
        local help = assert(ls.feature.calls.help(scope, uri, ast, doc.text, assert(last) - 1))
        lt.assertEquals(help.activeParameter, active, call)
        lt.assertEquals(help.signatures[1].label, 'function ' .. expected, call)
    end
    check('apply(key, )', 'apply<U>(arg: integer | string, f: fun<T>(x: T): U, cb: fun(T: (integer | string)[], u: U): { T: (integer | string), V: "T" })\n  -> (integer | string)[]\n  2. U', 1)
    check('fallback(false, )', 'fallback(a: false, b: false)\n  -> false', 1)
    check('pair()', 'pair<T, U>(a: T, b: U)\n  -> T\n  2. U', 0)
    check('pair(1, )', 'pair<U>(a: 1, b: U)\n  -> 1\n  2. U', 1)
    check('pair(false, nil)', 'pair(a: false, b: nil)\n  -> false\n  2. nil', 1)
    check('twice(1, )', 'twice(a: 1, b: 1)\n  -> 1', 1)
    check('obj:find()', 'holder:find<K>(key: K, cb: Match<K, string>)\n  -> K', 0)
    check('obj:find(nil)', 'holder:find(key: nil, cb: Match<nil, string>)\n  -> nil', 0)
    local value, complete = scope.vm:getMainReturn(uri)
    lt.assertEquals(complete, true)
    lt.assertEquals(value, nil)
end)
