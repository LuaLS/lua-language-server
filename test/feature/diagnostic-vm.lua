---@diagnostic disable: await-in-sync

---@param script string
---@param expected string[]
---@param config? table<string, any>
---@param focusCode? string
---@param exactRange? boolean
---@return Feature.Diagnostic[]?
---@return string? errorMessage
local function expectDiagnostics(script, expected, config, focusCode, exactRange)
    script = script:gsub('\n$', '')
    local results, catched = TEST_FRAME(script, function (catched, uri, scope)
        local globalsUri = scope.uri / 'diagnostic-globals.lua'
        local globalsFile <close> = ls.file.setServerText(globalsUri, [[
function Consume(...) end
]])
        assert(scope:awaitSnapshot(globalsUri), '解析失败')
        local file = ls.file.get(uri)
        if file then
            ls.file.setClientText(uri, assert(file.serverText), file.clientVersion + 1)
        end
        local diagnostics = ls.feature.diagnostic(uri)
        scope.vm:publish(globalsUri, nil)
        scope.vm:flushPublications()
        return diagnostics
    end, config)
    if type(catched) == 'string' then
        return nil, catched
    end
    results = results or {}
    if focusCode then
        local focused = {}
        for _, result in ipairs(results) do
            if result.code == focusCode then
                focused[#focused+1] = result
            end
        end
        results = focused
    end
    local details = {}
    for index, diag in ipairs(results) do
        details[index] = '{} [{%d}, {%d}]: {}' % { diag.code, diag.start, diag.finish, diag.message }
    end
    lt.assertEquals(#results, #expected, script .. '\n' .. table.concat(details, '\n'))
    for index, code in ipairs(expected) do
        lt.assertEquals(results[index].code, code, script)
    end
    for _, mark in ipairs(catched?['?'] or {}) do
        local found = false
        for _, diag in ipairs(results) do
            if exactRange and diag.start == mark[1] and diag.finish == mark[2]
            or not exactRange and diag.start <= mark[1] and diag.finish >= mark[2] then
                found = true
                break
            end
        end
        assert(found, 'no {} diagnostic for [{%d}, {%d}]\n{}\n{}' % {
            exactRange and 'exact-range' or 'covering',
            mark[1],
            mark[2],
            script,
            table.concat(details, '\n'),
        })
    end
    return results
end

do
    local code = 'type-assign-mismatch'
    expectDiagnostics([[
---@param (readonly) t table
local function change(t, key)
    t.<?name?> = 'new'
    t[<?key?>] = nil
    local alias = t
    alias.<?added?> = true
    local function nested()
        t.<?nested?> = true
    end
    function t:<?run?>() end
    t.child.ok = 1
    do
        local t = {}
        t.other = 1
    end
end
]], { code, code, code, code, code }, nil, code, true)

    expectDiagnostics([[
---@param (readonly) t table
local function replace(t)
    local alias = t
    t.<?old?> = true
    t = {}
    t.new = true
    alias.<?old?> = false
end
]], { code, code }, nil, code, true)

    expectDiagnostics([[
---@type fun((readonly) input: table)
local function edit(t)
    t.<?id?> = 1
end
---@param (readonly) ... table
local function variadic(...)
    local first, second = ...
    first.<?value?> = 3
    second.<?value?> = 4
end
]], { code, code, code }, nil, code, true)

    expectDiagnostics([[
local object = {}
---@param (readonly) self table
function object:edit()
    self.<?name?> = 'new'
end

---@overload fun((readonly) input: table, mode: 'a')
---@overload fun((readonly) input: table, mode: 'b')
local function both(t, mode)
    t.<?name?> = mode
end

---@overload fun((readonly) input: table, mode: 'view')
---@overload fun(input: table, mode: 'edit')
local function mixed(t, mode)
    if mode == 'edit' then
        t.name = mode
    end
end
]], { code, code }, nil, code, true)

    expectDiagnostics([[
---@class ReadonlyRecord
---@field (readonly) id integer

---@param (readonly) t ReadonlyRecord
local function update(t)
    local x = 0
    t.<?id?>, x = 1, 2
end
]], { code }, nil, code, true)

    expectDiagnostics([[
---@type fun((readonly) ...: table)
local function change(...)
    local t = ...
    t.<?key?> = true
end
---@type fun(first: table, (readonly) second: table)
local function pair(...)
    local first, second = ...
    first.a = 1
    second.<?b?> = 2
end
]], { code, code }, nil, code, true)

    expectDiagnostics([[
---@class Store
local Store = {}
---@generic K, V
---@param k K
---@param v V
---@writes self: { [K]: V }
function Store.put(self, k, v) end
---@generic K, V
---@param k K
---@param v V
---@writes t: { [K]: V }
function Store:save(t, k, v) end

---@param (readonly) t Store
local function edit(t)
    <?t?>:put('key', 1)
    Store:save(<?t?>, 'key', 1)
    Store:save({}, 'key', t)
end
]], { code, code }, nil, code, true)

    expectDiagnostics([[
---@generic Src: any[]
---@overload fun(dest: table, (readonly) src: Src)
---@param dest table
---@param pos integer
---@param (readonly) src Src
---@writes dest[]: Src[integer] - nil
local function copy(dest, pos, src) end
---@writes dest[]: never
---@writes dest: { changed: boolean }
local function mark(dest) end
---@param (readonly) t integer[]
---@param source integer[]
local function edit(t, source)
    copy(t, {})
    copy(t, 1, {})
    copy(<?t?>, { 1 })
    copy(<?t?>, 1, { 1 })
    copy(<?t?>, source)
    mark(<?t?>)
end
]], { code, code, code, code }, nil, code, true)

    expectDiagnostics([[
--!include tableinsert
---@generic K, V
---@param k K
---@param v V
---@writes t: { [K]: V }
local function store(t, k, v) end
---@param (readonly) t table
local function edit(t)
    local other = {}
    store(<?t?>, 'key', 1)
    store(other, 'key', t)
    table.insert(<?t?>, 1)
    table.insert(<?t?>, 1, 2)
    table.insert(other, t)
    Consume(t)
end
]], { code, code, code }, nil, code, true)
end

expectDiagnostics([[
--!include tableinsert
---@return integer[]
local function original()
    local items = { 'x' }
    table.insert(items, 1)
    return <?items?>
end
---@return integer[]
local function appended()
    local items = { 1 }
    table.insert(items, 'x')
    return <?items?>
end
---@return integer[]
local function valid()
    local items = { 1 }
    table.insert(items, 2)
    return items
end
]], { 'type-return-mismatch', 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
---@param (readonly) source any[]
---@param target? any[]
local function query(source, target) end
local source, out = {}, {}
local before = out[1]
Consume(<?before?>.id)
query(source, out)
local read = source[1]
Consume(<?read?>.id)
local first = out[1]
Consume(first.id)
for i = 1, 10 do
    local item = out[i]
    Consume(item.id)
end
out[1] = nil
local removed = out[1]
Consume(<?removed?>.id)
local empty = {}
UnknownFunction(empty)
local missing = empty[1]
Consume(<?missing?>.id)
]], { 'type-need-check-nil', 'type-need-check-nil', 'type-need-check-nil', 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

do
    local code = 'type-assign-mismatch'
    expectDiagnostics([[
---@param (mutable) t table
local function change(t) t.x = true end
local lib = {}
---@param (mutable) v table
function lib:modify(v) end
---@param (readonly) t table
local function read(t)
    change(<?t?>)
    lib:modify(<?t?>)
    unknown(t)
end
]], { code, code }, nil, code, true)
end

do
    local code = 'type-undefined-field'
    expectDiagnostics([[
local function fill(i, t)
    if i > 0 then
        t.n = fill(i - 1, t)
    end
    return i
end
local t = {}
local before = t.<?n?>
for _ = 1, 10 do fill(8, t) end
local after = t.n
local t = {}
local shadow = t.<?n?>
local function wrap(f)
    return function (...) return f(...) end
end
fill = wrap(fill)
fill(8, t)
local indirect = t.n
]], { code, code }, nil, code, true)

    expectDiagnostics([[
---@param (readonly) source table
---@param target table
local function copy(source, target) end
local a, b = {}, {}
copy(a, b)
local x, y = a.<?missing?>, b.missing
copy(a, a)
local z = a.missing
local c = {}
if flag then
    copy(a, c)
else
    local early = c.<?missing?>
end
local late = c.missing
local d = {}
d.id = 42
copy(d, d)
d.removed = nil
local deleted = d.<?removed?>
---@type { id?: integer }
local typed = {}
copy(d, typed)
local bad = typed.<?missing?>
]], { code, code, code, code }, nil, code, true)

    expectDiagnostics([[
local lib = {}
---@overload fun(mode: 'view', (readonly) t: table)
---@overload fun(mode: 'edit', t: table)
function lib:run(mode, t) end
local a, b = {}, {}
lib:run('view', a)
lib:run('edit', b)
local x, y = a.<?missing?>, b.missing
---@type fun((readonly) ...: any)
local observe
local c = {}
observe(1, (c))
local z = c.<?missing?>
]], { code, code }, nil, code, true)

    expectDiagnostics([[
--!include print
local t = {}
local observe = print
observe(t)
local x = t.<?missing?>
local function print(arg) arg.missing = true end
print(t)
local y = t.missing
]], { code }, nil, code, true)

    expectDiagnostics([[
---@param cb function
---@param (readonly) source table
---@param target table
local function request(cb, source, target) end
local a, b, c = {}, {}, {}
local before = b.<?missing?>
request(function ()
    local x, y, z = a.<?missing?>, b.result, c.<?missing?>
    local b = {}
    return b.<?missing?>
end, a, b)
local function elsewhere() return c.<?missing?> end
request(elsewhere, a, b)
]], { code, code, code, code, code }, nil, code, true)

    expectDiagnostics([[
local lib = {}
---@overload fun(mode: 'view', (readonly) t: table, cb: function)
---@overload fun(mode: 'edit', t: table, cb: function)
function lib:run(mode, t, cb) end
local a, b = {}, {}
lib:run('view', a, function () return a.<?missing?> end)
lib:run('edit', b, function () return b.changed end)
]], { code }, nil, code, true)

    expectDiagnostics([[
---@type { id?: integer }
local typed = {}
local known = { id = 1 }
local shared = {}
local function usedTwice() return shared.<?missing?> end
usedTwice()
request(usedTwice, shared)
request(function () return typed.<?missing?>, known.<?missing?> end, typed, known)
local replaced = {}
request(function ()
    replaced = {}
    return replaced.<?missing?>
end, replaced)
]], { code, code, code, code }, nil, code, true)

    local repeated = ([[
---@param (readonly) t table
local function inspect(t) end
local t = {}
]]) .. ('inspect(t)\n'):rep(65)
    expectDiagnostics(repeated .. [[
local x = t.<?unknown?>
Consume(t)
local y = t.unknown
]], { code }, nil, code, true)
    expectDiagnostics([[
local t = {}
local function change(x) x.id = 42 end
change(t)
local read = t.id
local other = { known = true }
change(other)
local added = other.unknown
---@param (readonly) t table
local function inspect(t) end
local fresh = { known = true }
inspect(fresh)
local typo = fresh.<?unknown?>
---@param (mutable) t table
local function modify(t) end
modify(fresh)
local added = fresh.unknown
---@type { known: boolean }
local typed = { known = true }
modify(typed)
local typo = typed.<?unknown?>
]], { code, code }, nil, code, true)

    TEST_FRAME([[
local t = {}
inspect(t, function () return t.<?missing?> end)
return t.<?missing?>
]], function (marks, uri, scope)
        local target = scope.uri / 'inspect.lua'
        local source <close> = ls.file.setServerText(target, '')
        for _, attr in ipairs { '(readonly) ', '', '(readonly) ' } do
            source:setServerText('---@param ' .. attr .. 't table\nfunction inspect(t, cb) end')
            assert(scope:awaitSnapshot(target))
            local expected = attr == '' and 'any' or 'nil'
            for _, mark in ipairs(marks['?']) do
                local item = assert(ls.feature.hover(uri, mark[1])).items[1]
                lt.assertEquals(item.label, '(field) t.missing: ' .. expected)
            end
        end
        scope.vm:publish(target, nil)
    end)
end

do
    local prefix = [[
---@class Exported
---@field x integer
---@field y? boolean
---@field z string?
local t = {}
]]
    local function check(body, expected)
        return expectDiagnostics(prefix .. body, expected or {}, nil, 'type-missing-fields', true)
    end
    check('return <?t?>', { 'type-missing-fields' })
    expectDiagnostics('---@meta\n' .. prefix .. 'return t', {}, nil, 'type-missing-fields')
    expectDiagnostics(prefix .. 't.x = <?nil?>\nreturn <?t.x?>', {
        'type-missing-fields', 'type-assign-mismatch',
    }, nil, nil, true)
    check('local a = t\nreturn <?a.x?>', { 'type-missing-fields' })
    check('t.x = 3\nreturn t')
    check('t.x = nil\nt.x = 3\nreturn t')
    check('return t.y')
    check('return t.z')
    check('return t.extra')
    check('if flag then t.x = 3 end\nreturn t')
    check('init(t)\nreturn t')
    check('t = {}\nreturn t')
    check('local function read() return t.x end')
    expectDiagnostics([[
---@class ExportDictionary
---@field [string] integer
local t = {}
return t.entry
]], {}, nil, 'type-missing-fields')
    local results = expectDiagnostics([[
---@class ExportPair
---@field second string
---@field first integer
local t = {}
return <?t?>
]], { 'type-missing-fields' }, nil, 'type-missing-fields', true)
    assert(results and results[1].message:find('first, second', 1, true))
end

-- 两份快照中第二个字段的节点号相同，弃用标记只能在定义所属快照内匹配。
TEST_FRAME([[
---@class LocalRecord
---@field first integer
---@deprecated
---@field second integer
local own = {}
---@type OtherRecord
local other
return other.<?second?>
]], function (marks, uri, scope)
    local source = scope.uri / 'other-record.lua'
    local file <close> = ls.file.setServerText(source, '')
    local function check(code, expected)
        file:setServerText(code)
        assert(scope:awaitSnapshot(source))
        local count = 0
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'deprecated' then
                count = count + 1
                lt.assertEquals({ diag.start, diag.finish }, marks['?'][1])
            end
        end
        lt.assertEquals(count, expected)
    end
    local active = [[
---@class OtherRecord
---@deprecated
---@field first integer
---@field second integer
local other = {}
]]
    check(active, 0)
    check([[
---@class OtherRecord
---@field first integer
---@deprecated
---@field second integer
local other = {}
]], 1)
    check((active:gsub('%-%-%-@deprecated', '')), 0)
    check(active, 0)
    scope.vm:publish(source, nil)
end)

TEST_FRAME([[
--!include collectgarbage
collectgarbage('param', 'pause', 200)
collectgarbage('incremental', 200, 200)
collectgarbage('stop')
collectgarbage('not-an-opt')
]], function (_, uri, scope)
    local aliasUri = scope.uri / 'gcoptions-check.lua'
    local aliasFile <close> = ls.file.setServerText(aliasUri, [[
---@type gcoptions
local options
return options
]])
    assert(scope:awaitSnapshot(aliasUri))
    local alias, complete = scope.vm:getMainReturn(aliasUri)
    lt.assertEquals(complete, true)
    local expanded, expandedComplete = ls.vm.expandAliases(alias)
    lt.assertEquals(expandedComplete, true)
    local options = ls.vm.viewValue(expanded)
    assert(options:find('"param"', 1, true))
    assert(options:find('"collect"', 1, true))

    local file = assert(ls.file.get(uri))
    local serverText = assert(file.serverText)
    ls.file.setClientText(uri, serverText, file.clientVersion + 1)
    assert(scope:awaitSnapshot(uri), '解析更新后的诊断用例失败')
    local mismatches = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-param-mismatch' then
            mismatches[#mismatches+1] = diag
        end
    end
    lt.assertEquals(#mismatches, 1)
    local mismatch = assert(mismatches[1])
    assert(serverText:sub(mismatch.start, mismatch.finish):find('not-an-opt', 1, true))

    scope.vm:publish(aliasUri, nil)
    scope.vm:flushPublications()
end, { ['Lua.runtime.version'] = 'Lua 5.5' })

TEST_FRAME([[
--!include packagesearchpath
--!include ioopen
local function search(name)
    local filename, err = package.searchpath(name, package.path)
    if not filename then
        return err
    end
    io.open(filename)
end

local function unguarded(name)
    local filename = package.searchpath(name, package.path)
    io.open(<?filename?>)
end

package.searchpath(<?42?>, package.path)
io.open(<?42?>)
]], function (catched, uri, scope)
    local file = assert(ls.file.get(uri))
    local serverText = assert(file.serverText)
    ls.file.setClientText(uri, serverText, file.clientVersion + 1)
    assert(scope:awaitSnapshot(uri), '解析更新后的诊断用例失败')
    local ast = assert(scope.vm.files[uri])
    ---@async
    local function assertCallSignature(name)
        for node, kind in ipairs(ast.kind) do
            if kind == 'call' then
                local callee = assert(ast.first[node])
                local receiver = callee and ast.kind[callee] == 'field' and ast.first[callee]
                local key = receiver and ast.next[receiver]
                if key and ast.data[key] == name then
                    local value, complete = scope.vm:evaluate(uri, callee)
                    assert(complete and ls.vm.isFunctionSignature(value),
                        '{} signature was not resolved' % { name })
                    return
                end
            end
        end
        error('{} call not found' % { name })
    end
    assertCallSignature('open')
    assertCallSignature('searchpath')

    local mismatches = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-param-mismatch' then
            mismatches[#mismatches+1] = diag
        end
    end
    local mismatchDetails = {}
    for index, diag in ipairs(mismatches) do
        mismatchDetails[index] = '{}: {}' % {
            serverText:sub(diag.start, diag.finish),
            diag.message,
        }
    end
    lt.assertEquals(#mismatches, 3, table.concat(mismatchDetails, '\n'))
    for _, mark in ipairs(catched['?'] or {}) do
        local found = false
        for _, diag in ipairs(mismatches) do
            if diag.start == mark[1] and diag.finish == mark[2] then
                found = true
                break
            end
        end
        assert(found, 'no param-type-mismatch for marked argument')
    end
end)

local breakDiagnostics = expectDiagnostics([[
<?break?>
]], { 'syntax-break-outside-loop' }, nil, nil, true)
lt.assertEquals(breakDiagnostics?[1]?.level, ls.spec.DiagnosticSeverity.Error)
lt.assertEquals(breakDiagnostics?[1]?.data, 'syntax')

do
    local locals = {}
    for i = 1, 200 do
        locals[i] = 'local x{}' % { i }
    end
    local limit = table.concat(locals, '\n')
    expectDiagnostics(limit, {}, nil, 'syntax-local-limit')
    expectDiagnostics(limit .. '\nlocal <?extra?>', { 'syntax-local-limit' }, nil, 'syntax-local-limit', true)
end

do
    local names = {}
    for i = 1, 60 do names[i] = 'v' .. i end
    local used = table.concat(names, ', ')
    local source = 'local ' .. used .. ', over\nreturn function() print(' .. used .. ', <?over?>) end'
    local code = 'syntax-upvalue-limit'
    for _, version in ipairs { 'Lua 5.1', 'LuaJIT' } do
        local report = assert(expectDiagnostics(source, { code }, { ['Lua.runtime.version'] = version }, code, true))
        lt.assertEquals(report[1].level, ls.spec.DiagnosticSeverity.Error)
        lt.assertEquals(report[1].message, ~'This function has more than {} upvalues.' % { 60 })
    end
    expectDiagnostics(source:gsub('<%?over%?>', 'over'), {}, { ['Lua.runtime.version'] = 'Lua 5.2' }, code)
end

expectDiagnostics([[
---@diagnostic disable
::again::
::<?again?>::
goto <?missing?>
<?goto done?>
local crossed = 1
::done::
return crossed
]], { 'syntax-redefined-label', 'syntax-no-visible-label', 'syntax-jump-local-scope' }, nil, nil, true)

expectDiagnostics([[
goto done
<?local _ = 1?>
::done::
]], { 'unreachable-code' }, nil, nil, true)

expectDiagnostics([[
---@diagnostic disable: syntax-local-limit, syntax-redefined-label, syntax-no-visible-label, syntax-jump-local-scope, syntax-set-const, syntax-global-not-declared
goto missing
]], {})

expectDiagnostics([[
local x <const> = 1
---@diagnostic disable-next-line: syntax-set-const
x = 2
<?x?> = 3
---@diagnostic disable: syntax-set-const
x = 4
---@diagnostic enable: syntax-set-const
<?x?> = 5
return x
]], { 'syntax-set-const', 'syntax-set-const' }, nil, nil, true)

expectDiagnostics([[
local i = 1
i += 1
return i
]], {}, { ['Lua.runtime.nonstandardSymbol'] = { '+=' } }, 'undefined-global')

expectDiagnostics([[
local i <const> = 1
<?i?> += 1
return i
]], { 'syntax-set-const' }, { ['Lua.runtime.nonstandardSymbol'] = { '+=' } }, 'syntax-set-const', true)

do
    local config = { ['Lua.runtime.version'] = 'LuaJIT', ['Lua.runtime.enableLuaJITExtensions'] = true }
    expectDiagnostics('const x = 1; local function f() <?x?> = 2 end', { 'syntax-set-const' }, config, 'syntax-set-const', true)
    expectDiagnostics('const function f() end; <?f?> = nil', { 'syntax-set-const' }, config, 'syntax-set-const', true)
    for _, declaration in ipairs {
        'local <?x?> = 2', 'local function <?x?>() end', 'local function f(<?x?>) end',
        'for <?x?> = 1, 2 do end', 'do const <?x?> = 2 end',
    } do
        expectDiagnostics('const x = 1; ' .. declaration, { 'syntax-declare-const' }, config, 'syntax-declare-const', true)
    end
    expectDiagnostics('do const x = 1 end; local x = 2', {}, config, 'syntax-declare-const')
    expectDiagnostics('local x <const> = 1; do local x = 2 end', {}, nil, 'syntax-declare-const')
end

expectDiagnostics('goto missing', {}, { ['Lua.diagnostics.disable'] = { 'syntax-no-visible-label' } })

do
    local labels = expectDiagnostics([=[
---@diagnostic disable
--[[😀]] ::first::
--[[😀]] ::<?first?>::
]=], { 'syntax-redefined-label' }, nil, nil, true)
    local related = assert(labels?[1]?.related?[1])
    lt.assertEquals(related.start, #'---@diagnostic disable\n--[[😀]] ::')
    lt.assertEquals(related.finish, related.start + #'first')
end

expectDiagnostics([[
---@diagnostic disable
global known
known = 1
return known, <?missing?>
]], { 'syntax-global-not-declared' }, { ['Lua.runtime.version'] = 'Lua 5.5' }, nil, true)

expectDiagnostics([[
break
]], {}, { ['Lua.diagnostics.disable'] = { 'syntax-break-outside-loop' } })

expectDiagnostics([[
break
local x =
]], {}, { ['Lua.diagnostics.enable'] = false })

TEST_FRAME([[
<?break?>
]], function (catched, uri, scope)
    local file = ls.file.get(uri)
    if file then
        ls.file.setClientText(uri, assert(file.serverText), file.clientVersion + 1)
    end
    local root = New 'Scope.Root' (scope, 'workspace', scope.uri, scope.fs, scope.config)
    root:initGlob { ignores = { '*.lua' } }
    scope.roots[#scope.roots+1] = root
    assert(scope:isIgnored(uri))

    scope.config:set(scope.uri, 'Lua.diagnostics.ignoredFiles', 'Disable')
    lt.assertEquals(#ls.feature.diagnostic(uri), 0)

    scope.config:set(scope.uri, 'Lua.diagnostics.ignoredFiles', 'Enable')
    local diagnostics = ls.feature.diagnostic(uri)
    lt.assertEquals(#diagnostics, 1)
    lt.assertEquals(diagnostics[1].code, 'syntax-break-outside-loop')
    lt.assertEquals(diagnostics[1].start, catched['?'][1][1])
    lt.assertEquals(diagnostics[1].finish, catched['?'][1][2])

    root.kind = 'library'
    scope.config:set(scope.uri, 'Lua.diagnostics.libraryFiles', 'Disable')
    lt.assertEquals(#ls.feature.diagnostic(uri), 0)

    scope.config:set(scope.uri, 'Lua.diagnostics.ignoredFiles', nil)
    scope.config:set(scope.uri, 'Lua.diagnostics.libraryFiles', nil)
    table.remove(scope.roots)
end)

expectDiagnostics([[
<?break?>
]], { 'syntax-break-outside-loop' }, nil, nil, true)

local converter = require 'feature.diagnostic.converter'

TEST_FRAME([[
break
]], function (_, uri)
    local document = ls.scope.findDocument(uri)
    assert(document)
    local diagnostics = ls.feature.diagnostic(uri)
    local items = converter.convert(document, diagnostics, 'utf-8')
    lt.assertEquals(#items, 1)
    lt.assertEquals(items[1].code, 'syntax-break-outside-loop')
    lt.assertEquals(items[1].severity, ls.spec.DiagnosticSeverity.Error)
    lt.assertEquals(items[1].source, 'Lua')
    lt.assertEquals(items[1].range.start.line, 0)
    lt.assertEquals(items[1].range.start.character, 0)
    lt.assertEquals(items[1].range['end'].line, 0)
    lt.assertEquals(items[1].range['end'].character, 5)
end)

TEST_FRAME([[if true then
    local x = 1]], function (_, uri)
    local document = ls.scope.findDocument(uri)
    assert(document)
    local diagnostics = ls.feature.diagnostic(uri)
    local items = converter.convert(document, diagnostics, 'utf-8')
    local missingEnd
    local missingEndCount = 0
    for _, item in ipairs(items) do
        if item.code == 'syntax-expected-end' then
            missingEnd = item
            missingEndCount = missingEndCount + 1
        end
        assert(item.code ~= 'syntax-expected-then')
    end
    assert(missingEndCount == 1)
    assert(missingEnd)
    lt.assertEquals(missingEnd.range.start.line, 1)
    lt.assertEquals(missingEnd.range.start.character, 15)
    lt.assertEquals(missingEnd.range['end'].line, 1)
    lt.assertEquals(missingEnd.range['end'].character, 15)

    local related = missingEnd.relatedInformation
    assert(related)
    lt.assertEquals(#related, 1)
    lt.assertEquals(related[1].location.uri, uri)
    lt.assertEquals(related[1].location.range.start.line, 0)
    lt.assertEquals(related[1].location.range.start.character, 0)
    lt.assertEquals(related[1].location.range['end'].line, 0)
    lt.assertEquals(related[1].location.range['end'].character, 2)
end)

expectDiagnostics([[
local _ = 1
]], {})

expectDiagnostics([[
local _ =<??>
]], { 'syntax-expected-expression' }, nil, nil, true)

expectDiagnostics([[
---@class Pending
local item = {
    ---@type number?
    value = nil,
}
---@param n number
local function use(n) end
if item and item.value then
    local n = item.value
    use(n)
end
use(<?item.value?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param key string
---@return string
local function lookup(
    key ---@type integer
)
    return key
end
Consume(lookup('ok'), lookup(<?1?>))
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@class Item
---@field id integer
local Item = {}
---@generic T
---@param name `T` | table
---@return T
local function create(name) end

---@param n integer
local function take(n) end
create(Item)
take(create('Item').id)
create(<?true?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
local L = {}
L.FOO = 'one'<?,?>
L.BAR = 'two'
Consume(L.FOO, L.BAR)
]], { 'syntax-unexpected-comma' }, nil, nil, true)

local expectedThenDiagnostics = expectDiagnostics([[
if true do
end
]], { 'syntax-expected-then' }, nil, 'syntax-expected-then')
lt.assertEquals(expectedThenDiagnostics?[1]?.message, 'Expected `then`.')

local expectedDoDiagnostics = expectDiagnostics([[
local winner
while not winner <?then?>
    winner = true
end
return winner
]], { 'syntax-expected-do' }, nil, nil, true)
lt.assertEquals(expectedDoDiagnostics?[1]?.message, 'Expected `do`.')

expectDiagnostics([[
if true then
    x = 1
]], { 'syntax-expected-end' }, nil, 'syntax-expected-end')

expectDiagnostics([[
local x = 1
x = 2
return x
]], {})

expectDiagnostics([[
local _ =
]], { 'syntax-expected-expression' })

expectDiagnostics([[
local _ = "a\qb"
]], { 'syntax-invalid-string-escape' })

expectDiagnostics([[
if true then
    X = 1
]], { 'syntax-expected-end' })

do
    local results = TEST_FRAME([[
--!include print
if true then
    x = 1
]], function (_, uri)
        local file = ls.file.get(uri)
        if file then
            ls.file.setClientText(uri, assert(file.serverText), file.clientVersion + 1)
        end
        return ls.feature.diagnostic(uri)
    end)
    local seen = {}
    for _, diag in ipairs(results) do
        local key = '{}:{}' % { diag.start, diag.finish }
        assert(not seen[key], 'duplicate position: ' .. key)
        seen[key] = true
    end
end

expectDiagnostics([[
<?while true do
end?>
]], { 'empty-block' }, nil, nil, true)

expectDiagnostics([[
<?repeat
until true?>
]], { 'empty-block' }, nil, nil, true)

expectDiagnostics([[
<?for i = 1, 10 do
end?>
]], { 'empty-block' }, nil, nil, true)

expectDiagnostics([[
for i = 1, 2 do
end
]], { 'empty-block' })

expectDiagnostics([[
--!include pairs
<?for k, v in pairs({}) do
end?>
]], { 'empty-block' }, nil, nil, true)

expectDiagnostics([[
local function pairs(t)
    return function () end, t
end
<?for k, v in pairs({}) do
end?>
]], { 'empty-block' })

expectDiagnostics([[
<?if true then
end?>
]], { 'empty-block' }, nil, nil, true)

expectDiagnostics([[
<?if true then
else
end?>
]], { 'empty-block' }, nil, nil, true)

expectDiagnostics([[
while true do
    local _ = 1
end
]], {})

expectDiagnostics([[
if true then
    local _ = 1
end
]], {})

expectDiagnostics([[
if true then
    local _ = 1
else
end
]], {})

expectDiagnostics([[
local function _()
end
]], {})

expectDiagnostics([[
do
end
]], {})

expectDiagnostics([[
while true do
    ---@type number
end
]], { 'empty-block' })

expectDiagnostics([[
while true do
    ---@type number
    local x = 1
end
]], { 'unused-local' })

expectDiagnostics('local x = 1 \n', { 'trailing-space', 'unused-local' })

expectDiagnostics('local x = 1\n', { 'unused-local' })

expectDiagnostics([[
local <?xx?>
local ll_1, ll_2
local <?ll?>
local reserved
]], { 'unused-local', 'unused-local' }, {
    ['Lua.diagnostics.unusedLocalExclude'] = { 'll_*', 'reserved' },
}, 'unused-local', true)

expectDiagnostics('-- comment \n', {})

expectDiagnostics('--!include print\nlocal x = 1 \nprint(x)', { 'trailing-space' })

expectDiagnostics([[
local <?x?> = 1
x = 2
]], { 'unused-local' }, nil, nil, true)

expectDiagnostics([[
local <?x?> = 1
]], { 'unused-local' }, nil, nil, true)

expectDiagnostics([[
for i = 1, 10 do
    local _ = 1
end
]], {})

expectDiagnostics([[
local x = 1
x = x
]], {})

expectDiagnostics([[
local _ = 1
]], {})

expectDiagnostics([[
local x = 1
local <?y?> = x
]], { 'unused-local' }, nil, nil, true)

expectDiagnostics([[
local t = {}
t.x = 1
]], {})

expectDiagnostics([[
local function _()
    return
end
]], {})

expectDiagnostics([[
local function _()
    return 1
end
]], {})

expectDiagnostics([[
local function _()
    if true then
        return
    end
end
]], {})

expectDiagnostics([[
local function _()
    if true then
        return 1
    end
end
]], {})

expectDiagnostics([[
--!include print
while true do
    break
    <?print('x')?>
end
]], { 'unreachable-code' }, nil, nil, true)

expectDiagnostics([[
while true do
    break
end
]], {})

expectDiagnostics([[
while true do
    break
    <?Consume(1)
    break
    Consume(2)?>
end
]], { 'unreachable-code' }, nil, 'unreachable-code', true)

expectDiagnostics([[
--!include print
while true do
    if true then
        break
        <?print('x')?>
    end
end
]], { 'unreachable-code' }, nil, nil, true)

expectDiagnostics([[
while true do
    if true then
        break
    end
end
]], {})

local loopAfterBreak = [[
for i = 1, 10 do
    break
    <?i = i + 1?>
end
]]
expectDiagnostics(loopAfterBreak, { 'unreachable-code' }, { ['Lua.runtime.version'] = 'Lua 5.4' }, nil, true)
expectDiagnostics(loopAfterBreak, { 'syntax-set-const', 'unreachable-code' }, nil, nil, true)

expectDiagnostics([[
---@diagnostic disable: unknown-rule-xyz
local x = 1
Consume(x)
]], { 'unknown-diag-code' })

expectDiagnostics([[
--!include print
---@diagnostic disable: <?unknown-rule-xyz?>
local x = 1
print(x)
]], { 'unknown-diag-code' }, nil, nil, true)

expectDiagnostics([[
--!include print
---@diagnostic disable: unused-local
local x = 1
]], {})

expectDiagnostics([[
--!include print
---@diagnostic disable: syntax-break-outside-loop
break
]], {})

expectDiagnostics([[
--!include print
---@diagnostic disable: syntax-expected-then
local _ = 1
]], {})

expectDiagnostics([[
---@diagnostic disable: syntax-expected-then
if true do
end
]], {}, nil, 'syntax-expected-end')

expectDiagnostics([[
--!include print
---@diagnostic disable: typo-rule
local _ =
]], { 'syntax-expected-expression', 'unknown-diag-code' })

expectDiagnostics([[
---@diagnostic disable-next-line: missing-fields
local x = 1
Consume(x)
]], {})

expectDiagnostics([[
--!include print
---@diagnostic disable-next-line: missing-fields
local x = 1
print(x)
]], {})

expectDiagnostics([[
--!include print
---@diagnostic disable: duplicate-set-field
local x = 1
print(x)
]], {})

expectDiagnostics([[
--!include print
---@diagnostic disable: cast-local-type
local x = 1
print(x)
]], {})

expectDiagnostics([[
--!include print
---@diagnostic disable: missing-local-export-doc
local x = 1
print(x)
]], {})

expectDiagnostics([[
Consume(1
    ---@diagnostic disable-next-line: undefined-global
    , MissingArgument
    , <?MissingNext?>)
return {
    value = true
    ---@diagnostic disable-next-line: undefined-global
        and MissingValue,
}
]], { 'undefined-global' }, nil, nil, true)

expectDiagnostics([[
---@diagnostic disable-next-line: syntax-break-outside-loop
break
]], {})

expectDiagnostics([[
---@diagnostic disable-next-line: syntax-expected-expression
<?break?>
]], { 'syntax-break-outside-loop' }, nil, nil, true)

expectDiagnostics([[
---@diagnostic disable: syntax-break-outside-loop
break
break
]], {})

expectDiagnostics([[
---@diagnostic disable
<?break?>
]], { 'syntax-break-outside-loop' }, nil, nil, true)

expectDiagnostics([[
---@diagnostic disable: syntax-break-outside-loop
break
---@diagnostic enable: syntax-break-outside-loop
<?break?>
]], { 'syntax-break-outside-loop' }, nil, nil, true)

expectDiagnostics([[
---@diagnostic disable: syntax-break-outside-loop
break
break
---@diagnostic enable: syntax-break-outside-loop
<?break?>
]], { 'syntax-break-outside-loop' })

expectDiagnostics([[
break ---@diagnostic disable-line: syntax-break-outside-loop
]], {})

expectDiagnostics([[
---@param x number
---@param <?x?> string
local function _(x)
end
]], { 'cats-duplicate-param' }, nil, nil, true)

expectDiagnostics([[
---@param x number
---@return number
---@param <?x?> string
local function _(x)
end
]], { 'cats-duplicate-param' }, nil, 'cats-duplicate-param', true)

expectDiagnostics([[
---@param x number
---@param y string
local function _(x, y)
end
]], {})

expectDiagnostics([[
---@param x number
local function f(x)
end

---@param x number
local function g(x)
end

f(1)
g(1)
]], {})

expectDiagnostics([[
---@alias <?A?> integer
---@alias <?A?> integer
]], { 'cats-duplicate-alias', 'cats-duplicate-alias' }, nil, nil, true)

expectDiagnostics([[
---@class A
---@class B
---@alias <?A?> B
]], { 'cats-duplicate-alias' }, nil, nil, true)

expectDiagnostics([[
---@alias A integer
---@alias(partial) A integer
]], {})

expectDiagnostics([[
---@alias A integer
---@alias B string
]], {})

expectDiagnostics([[
--!include print
---@class A
---@field <?x?> Class
---@field <?x?> Class
]], { 'cats-duplicate-field', 'cats-duplicate-field' }, nil, 'cats-duplicate-field', true)

expectDiagnostics([[
--!include print
---@class Emit
---@field on fun(eventName: string, cb: function)
---@field on fun(eventName: '"died"', cb: fun(i: integer))
]], {}, nil, 'cats-duplicate-field')

expectDiagnostics([[
---@class Bus
---@field <?on?> fun(self: self, event: 'open', f: fun(id: integer))
---@field on fun(self: self, event: 'close', f: fun(id: integer))
---@field <?on?> fun(self: self, name: 'open', cb: fun(index: integer))
]], { 'cats-duplicate-field', 'cats-duplicate-field' }, nil, 'cats-duplicate-field', true)

expectDiagnostics([[
---@class Returns
---@field get fun(): string
---@field get fun(): integer
]], {}, nil, 'cats-duplicate-field')

expectDiagnostics([[
---@class Emit
---@field on fun(eventName: string, cb: function)
---@field <?on?> fun(eventName: '"died"', cb: fun(i: integer))
---@field <?on?> fun(name: '"died"', cb: fun(other: integer))
]], { 'cats-duplicate-field', 'cats-duplicate-field' }, nil, 'cats-duplicate-field', true)

expectDiagnostics([[
--!include print
---@class A
---@class B
---@field [integer] A
---@field [A] true
]], {}, nil, 'cats-duplicate-field')

expectDiagnostics([[
--!include print
---@class A
---@class B
---@field [<?A?>] A
---@field [<?A?>] true
]], { 'cats-duplicate-field', 'cats-duplicate-field' }, nil, 'cats-duplicate-field', true)

expectDiagnostics([[
<?local function f()
end?>
]], { 'unused-function' }, nil, nil, true)

expectDiagnostics([[
local function f()
end
f()
]], {})

expectDiagnostics([[
<?::label::?>
]], { 'unused-label' }, nil, nil, true)

expectDiagnostics([[
::label::
goto label
]], {})

expectDiagnostics([[
local function _(<?...?>)
end
]], { 'unused-vararg' }, nil, nil, true)

expectDiagnostics([[
local function _(...)
    return ...
end
]], {})

expectDiagnostics([[
--!include print
local x = 1
local x = 2
print(x)
]], { 'unused-local', 'redefined-local' })

expectDiagnostics([[
<?local function f()
    local _ = 1
end?>
Consume(1)
]], { 'unused-function' }, nil, nil, true)

expectDiagnostics([[
local function f()
    local _ = 1
end
Consume(f)
]], {})

expectDiagnostics([[
local function _()
    local _ = 1
end
]], {})

expectDiagnostics([[
do
    ::<?continue?>::
end
]], { 'unused-label' })

expectDiagnostics([[
do
    goto continue
    ::continue::
end
]], {})

expectDiagnostics([[
local function f(...)
    local _ = 1
end
Consume(f)
]], { 'unused-vararg' })

expectDiagnostics([[
local function f(...)
    Consume(...)
end
Consume(f)
]], {})

expectDiagnostics([[
local x = 1
Consume(x)
local <?x?> = 2
Consume(x)
]], { 'redefined-local' })

expectDiagnostics([[
local function f(_, _, _arg, <?_arg?>)
    local _, value, _ = 1, 2, 3
    return value, _arg
end
Consume(f)
]], { 'redefined-local' }, nil, 'redefined-local', true)

expectDiagnostics([[
local function f(a, <?a?>)
    return a
end
f(1, 2)
]], { 'redefined-local' })

expectDiagnostics([[
local function f(a)
    local <?a?> = 1
    return a
end
f(1)
]], { 'redefined-local' })

expectDiagnostics([[
local t = {}
function t:m(<?self?>)
    return self
end
t:m()
]], { 'redefined-local' })

expectDiagnostics([[
local function iterate() end
for k, <?k?> in iterate() do
    Consume(k)
end
]], { 'redefined-local' })

expectDiagnostics([[
do
    local x = 1
    Consume(x)
end
local x = 2
Consume(x)
]], {})

expectDiagnostics([[
local _ = {
    <?a?> = 1,
    <?a?> = 2,
}
]], { 'duplicate-index', 'duplicate-index' }, nil, nil, true)

expectDiagnostics([[
local _ = {
    a = 1,
    b = 2,
}
]], {})

expectDiagnostics([[
local _ = {
    [1] = 'a',
    [1] = 'b',
}
]], { 'duplicate-index', 'duplicate-index' })

expectDiagnostics([[
local _ = {
    [1] = 'a',
    'b',
}
]], { 'duplicate-index', 'duplicate-index' })

expectDiagnostics([[
local _ = {
    'a',
    'b',
}
]], {})

TEST_FRAME([[
local _ENV = { Existing = nil }
---@cast Existing integer
]], function (_, uri, scope)
    local file = assert(ls.file.get(uri))
    ls.file.setClientText(uri, assert(file.serverText), file.clientVersion + 1)
    assert(scope:awaitSnapshot(uri))
    local function count()
        local total = 0
        for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
            if diagnostic.code == 'cats-unknown-cast-variable' then
                total = total + 1
            end
        end
        return total
    end
    lt.assertEquals(count(), 0)
    ls.file.setClientText(uri, 'local _ENV = {}\n---@cast Existing integer\n', file.clientVersion + 1)
    assert(scope:awaitSnapshot(uri))
    lt.assertEquals(count(), 1)
    ls.file.setClientText(uri, 'local _ENV = { Existing = nil }\n---@cast Existing integer\n', file.clientVersion + 1)
    assert(scope:awaitSnapshot(uri))
    lt.assertEquals(count(), 0)
end)

expectDiagnostics([[
local _ENV = { Existing = nil }
---@cast Existing integer
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
local env = { Existing = nil }
local _ENV = env
---@cast Existing integer
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
---@type { Existing: integer? }
local _ENV = {}
---@cast Existing.field integer
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
local _ENV = {}
---@cast <?Future?> integer
Future = nil
]], { 'cats-unknown-cast-variable' }, nil, 'cats-unknown-cast-variable', true)

expectDiagnostics([[
local _ENV = {}
if condition then
    Existing = nil
end
---@cast Existing integer
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
local key = 'Existing'
local _ENV = {}
_ENV[key] = nil
---@cast Existing integer
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
local _ENV = {}
_ENV.Existing = nil
---@cast Existing integer
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
local _ENV = {}
Existing = nil
---@cast Existing integer
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
---@type { Existing: integer? }
local _ENV = {}
---@cast Existing integer
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
---@type table
local _ENV
---@cast Unknown integer
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
local _ENV = { Existing = false }
---@cast Existing integer
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
local _ENV = { Existing = nil }
_ENV = {}
---@cast <?Existing?> integer
]], { 'cats-unknown-cast-variable' }, nil, 'cats-unknown-cast-variable', true)

expectDiagnostics([[
Existing = nil
---@cast Existing integer
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
local _ENV = { Existing = nil }
---@cast Existing.field integer
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
local _ENV = { Existing = { field = 1 } }
---@cast Existing.field integer
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
Existing = {}
local _ENV = {}
---@cast <?Existing?>.field integer
]], { 'cats-unknown-cast-variable' }, nil, 'cats-unknown-cast-variable', true)

expectDiagnostics([[
local _ENV = {}
---@cast <?missing?>.field integer
]], { 'cats-unknown-cast-variable' }, nil, 'cats-unknown-cast-variable', true)

expectDiagnostics([[
---@cast <?missing?>.field integer
]], { 'cats-unknown-cast-variable' }, nil, 'cats-unknown-cast-variable', true)

expectDiagnostics([[
Existing = { field = 1 }
---@cast Existing.field integer
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
---@cast <?x?> integer
]], { 'cats-unknown-cast-variable' }, nil, nil, true)

expectDiagnostics([[
local x, y
---@cast y number
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
local x, y
Consume(x, y)
---@cast y <?number?>
]], { 'type-cast-mismatch' }, nil, nil, true)

expectDiagnostics([[
local x = 1
Consume(x)
---@cast x integer
]], {})

expectDiagnostics([[
global x
---@cast x integer
]], {}, {
    ['Lua.runtime.version'] = 'Lua 5.5',
})

expectDiagnostics([[
--!include type
---@param obj table
local function consume(obj) end
---@param n integer
local function number(n) end

---@generic T: table
---@param obj T
local function plain(obj)
    consume(obj)
    number(<?obj?>)
end

---@generic T: table
---@param obj T
---@overload fun(obj: function)
local function overloaded(obj)
    consume(<?obj?>)
    if type(obj) == 'table' then
        consume(obj)
        number(<?obj?>)
    end
end
]], { 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@alias Queue<T> T[]
---@param list Queue<integer>
local function useItems(list) end
---@param list integer[]
---@param names string[]
local function test(list, names)
    if #names > 0 then useItems(<?names?>) end
    useItems(list)
    if #list > 0 then
        useItems(list)
        useItems(list)
        ---@type fun((mutable) queue: integer[])
        local clear
        clear(list)
        useItems(list)
    end
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@return integer?
local function read() end
---@param n integer
local function number(n) end
---@return integer
local function add() end
---@param first boolean
---@param bypass boolean
local function check(first, bypass)
    local value
    if first then
        value = add()
    else
        value = read()
        if not value then return end
    end
    number(value)
    if first then
        value = read()
        if not bypass and not value then return end
    else
        value = 1
    end
    number(<?value?>)
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@class Actor
local Actor = {}
---@class Summon: Actor
---@field configId integer
---@field abilityId integer
---@overload fun(self: Summon): true
---@overload fun(self: Actor): false
function Actor:isSummon() end
local function isMercenary(unit)
    return unit and unit.isSummon and unit:isSummon() and unit.abilityId == 5
end
---@param unit Actor
local function config(unit)
    if not isMercenary(unit) then return unit.<?configId?> end
    return unit.configId
end
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local M = {}
function M:check()
    if type(self) ~= 'table' or self.__index ~= M then return end
    return self.ready, self.<?typo?>
end
M.__index = M
M.ready = true
return M:check()
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local M = {}
function M:check() return self.<?ready?> end
function M:early() return self:check() end
M:early()
local before = M.<?ready?>
M.ready = true
]], { 'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local M = {}
function M:dispatch() return M:check() end
M.run = M.dispatch
function M:check()
    if type(self) ~= 'table' or self.marker ~= M then return end
end
M.marker = M
return M:run()
]], {}, nil, 'type-undefined-field', true)

expectDiagnostics([[
local M = {}
function M:check() return self.<?ready?> end
M.run = M.check
M:run()
M.ready = true
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local M = {}
function M:check() return self.<?ready?> end
local callback = M.check
M.ready = true
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local M = {}
function M:check() return self.<?ready?> end
Consume(M)
M.ready = true
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local M = {}
function M:check() return self.<?ready?> end
M = {}
M.ready = true
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@class Catalog
---@field Tools integer
Catalog = {}
Catalog.Tools = <?{}?>
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
Catalog.Tools.Writer = {}
Catalog.Tools.<?Extra?>.Reader = {}
function Catalog.Tools.Extra.Reader.load() end
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
Catalog.Tools.Reader = {}
---@cast Catalog.Tools { Writer: integer }
return Catalog.Tools.Writer
]], {}, nil, 'type-undefined-field', true)

expectDiagnostics([[
Catalog.Tools.run = function () end
Catalog.Tools.run.extra = {}
return Catalog.Tools.missing
]], {}, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@meta
Catalog.Tools.Writer = {}
Catalog.Tools.<?Extra?>.Reader = {}
function Catalog.Tools.Extra.Reader.load() end
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@meta
---@class Catalog
---@field Tools integer
Catalog = {}
Catalog.Tools = <?{}?>
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
local function active(item)
    return not item.done and not item.cancelled
end
local state = { pending = {} }
local function connect(id)
    local request = { done = false }
    local before = request.<?cancelled?>
    state.pending[id] = request
    local function done()
        if active(request) then return request.cancelled end
    end
    return done
end
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@type { done: boolean }
local request = { done = false }
pending[id] = request
local function check() return request.<?cancelled?> end
---@class KnownRequest
local other = { done = false }
pending[id] = other
return other.<?cancelled?>
]], { 'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local m = {}
local duringLoad = m.<?watch?>
local function read()
    local watch = m.watch
    if watch then watch() end
end
return m
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@class Callbacks
local m = {}
local function read() return m.<?watch?> end
return m
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@type { enabled: boolean }
local m = { enabled = true }
local function read() return m.<?watch?> end
return m
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

TEST_FRAME([[
--!include require
local m = require 'callbacks'
m.watch = function () end
local function run()
    m.enable()
    m.<?enabel?>()
end
]], function (marks, uri, scope)
    scope:buildRoots({})
    local root = scope.roots[1]
    local tools <close> = test.openBuiltin(scope, scope.roots[2].uri / 'tools-lua.lua')
    local target = assert(ls.file.get(uri))
    ls.file.setClientText(uri, assert(target.serverText), target.clientVersion + 1)
    local source = root.uri / 'callbacks.lua'
    root.uriSet[source] = true
    root.uriSet[uri] = true
    local code = [[
local m = {}
function m.enable()
    local watch = m.watch
    if watch then watch() end
end
return m
]]
    local file <close> = ls.file.setServerText(source, code)
    assert(scope:awaitSnapshot(source))
    local found = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-undefined-field' then
            found[#found+1] = { diag.start, diag.finish }
        end
    end
    local ast = assert(scope.vm.files[uri])
    local graph = assert(scope.vm:getGraph(uri))
    local statuses = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'field' and not graph.fieldWritesByNode[node] then
            local name = ast.data[ast.next[ast.first[node]]]
            statuses[name] = scope.vm:getFieldStatus(uri, node)
        end
    end
    lt.assertEquals(statuses, { enable = 'found', enabel = 'missing' })
    lt.assertEquals(found, { marks['?'][1] })
    local hover = assert(ls.feature.hover(source, assert(code:find('m.watch', 1, true)) + 2))
    assert(hover.value:find('m.watch: any', 1, true), hover.value)
    root.uriSet[source] = nil
    root.uriSet[uri] = nil
    scope.vm:publish(source, nil)
    scope.roots = {}
end)

TEST_FRAME([[
--!include require
local info = require 'info'
---@type integer
local bad = <?info.name?>
info.name = <?false?>
]], function (marks, uri, scope)
    scope:buildRoots({})
    local root = scope.roots[1]
    local globals <close> = test.openBuiltin(scope, scope.roots[2].uri / 'tools.lua')
    local tools <close> = test.openBuiltin(scope, scope.roots[2].uri / 'tools-lua.lua')
    local target = assert(ls.file.get(uri))
    ls.file.setClientText(uri, assert(target.serverText), target.clientVersion + 1)
    local source = root.uri / 'info.lua'
    root.uriSet[source] = true
    root.uriSet[uri] = true
    local file <close> = ls.file.setServerText(source, [[
return {
    ---@type string
    name = ...,
}
]])
    assert(scope:awaitSnapshot(source))
    local found = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-assign-mismatch' then
            found[#found+1] = { diag.start, diag.finish }
        end
    end
    lt.assertEquals(found, marks['?'])
    root.uriSet[source] = nil
    root.uriSet[uri] = nil
    scope.vm:publish(source, nil)
    scope.roots = {}
end)

TEST_FRAME([[
---@type Lua.Module<'info'>
local info
local ns = {}
---@type Lua.Module<'info'>
ns.core = {}
---@type string
local first = info.name
---@type string
local second = ns.core.name
---@type integer
local bad = <?info.name?>
---@type integer
local other = <?ns.core.name?>
return info.<!naem!>, ns.core.<!naem!>
]], function (marks, uri, scope)
    scope:buildRoots({})
    local root = scope.roots[1]
    local globals <close> = test.openBuiltin(scope, scope.roots[2].uri / 'tools.lua')
    local tools <close> = test.openBuiltin(scope, scope.roots[2].uri / 'tools-lua.lua')
    local target = assert(ls.file.get(uri))
    ls.file.setClientText(uri, assert(target.serverText), target.clientVersion + 1)
    local source = root.uri / 'info.lua'
    root.uriSet[source] = true
    root.uriSet[uri] = true
    local file <close> = ls.file.setServerText(source, [[
return {
    ---@type string
    name = ...,
}
]])
    assert(scope:awaitSnapshot(source))
    local mismatches, missing = {}, {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-assign-mismatch' then
            mismatches[#mismatches+1] = { diag.start, diag.finish }
        elseif diag.code == 'type-undefined-field' then
            missing[#missing+1] = { diag.start, diag.finish }
        end
    end
    lt.assertEquals({ mismatches, missing }, { marks['?'], marks['!'] })
    root.uriSet[source] = nil
    root.uriSet[uri] = nil
    scope.vm:publish(source, nil)
    scope.roots = {}
end)

TEST_FRAME([[
--!include require
local cfg = require 'lookup'
---@param key string
---@return string
local function read(key)
    return <?cfg.paths[key]?>
end
return read
]], function (marks, uri, scope)
    scope:buildRoots({})
    local root = scope.roots[1]
    local globals <close> = test.openBuiltin(scope, scope.roots[2].uri / 'tools.lua')
    local tools <close> = test.openBuiltin(scope, scope.roots[2].uri / 'tools-lua.lua')
    local target = assert(ls.file.get(uri))
    ls.file.setClientText(uri, assert(target.serverText), target.clientVersion + 1)
    local source = root.uri / 'lookup.lua'
    root.uriSet[source] = true
    root.uriSet[uri] = true
    local file <close> = ls.file.setServerText(source, '')
    local function check(valueType, count)
        file:setServerText([[
---@class PathConfig
local cfg = {}
---@type table<string, ]] .. valueType .. [[>
cfg.paths = {}
return cfg
]])
        assert(scope:awaitSnapshot(source))
        local found = 0
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'type-return-mismatch' then
                lt.assertEquals({ diag.start, diag.finish }, marks['?'][1])
                found = found + 1
            end
        end
        lt.assertEquals(found, count, valueType)
    end
    check('string', 0)
    check('integer', 1)
    check('string', 0)
    root.uriSet[source] = nil
    root.uriSet[uri] = nil
    scope.vm:publish(source, nil)
    scope.roots = {}
end)

expectDiagnostics([[
local cfg = {}
---@type table<string, string>
cfg.paths = {}
---@param key string
---@return string
local function read(key)
    return cfg.paths[key]
end
cfg.paths = 42
---@return string
local function after()
    return <?cfg.paths?>
end
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
---@class LazyFields
local fields = {}
---@type { value: integer }
fields.cache = nil
---@param instance LazyFields
local function read(instance)
    return instance.cache.value
end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
---@class Receiver
---@field accept fun(self: Receiver, count: integer)
local receiver = {}
---@overload fun(self, count: integer)
---@overload fun(self, count: integer, extra: string)
function receiver:overloaded(...) end
---@param instance Receiver
local function check(instance)
    instance:accept(1)
    instance:overloaded(1)
    <?instance:accept()?>
    <?instance:overloaded()?>
end
]], { 'missing-parameter', 'missing-parameter' }, nil, 'missing-parameter', true)

expectDiagnostics([[
---@param n integer
local function number(n) end
local receiver = {}
---@overload fun(self, text: string, count: integer)
function receiver:check(...)
    local text, count = ...
    number(count)
    number(<?text?>)
end
---@overload fun(self, text: string, count: integer)
function receiver:named(...args)
    number(args[2])
    number(<?args[1]?>)
end
---@overload fun(self: string, count: integer)
function receiver.plain(...)
    local text, count = ...
    number(count)
    number(<?text?>)
end
]], { 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

-- 省略 self 的重载在点号调用时仍占用一个接收者槽。
local receiverCalls = [[
local receiver = {}
---@overload fun(count: integer)
---@overload fun(self, count: number)
function receiver:accept(count) end
receiver.accept(receiver, 1)
receiver:accept(1)
]]
expectDiagnostics(receiverCalls .. [[
<?receiver.accept(receiver)?>
]], { 'missing-parameter' }, nil, 'missing-parameter', true)
expectDiagnostics(receiverCalls .. [[
receiver.accept(receiver, 1, <?2?>)
]], { 'redundant-parameter' }, nil, 'redundant-parameter', true)
expectDiagnostics(receiverCalls .. [[
receiver.accept(receiver, <?'wrong'?>)
receiver:accept(<?'wrong'?>)
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

-- 变参不含 self 或已绑定的固定参数，转发时仅检查确定存在的槽位。
expectDiagnostics([[
---@param n integer
local function number(n) end
---@type fun<T: any[]>(...T): ...T
local function forward(...) end
---@class VariadicReceiver
local receiver = {}
---@overload fun(self, tag: string, n: integer)
---@overload fun(tag: boolean, n: integer)
function receiver:pass(tag, ...)
    number(...)
end
---@param ... string
local function send(...)
    number(forward(...))
    number(<?forward((...))?>)
    number(<?forward('wrong', ...)?>)
end
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param value integer
local function number(value) end

---@param value integer?
local function check(value)
    number(<?value?>)
    ---@cast value -nil
    number(value)
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param flag boolean
---@return string, boolean, string
local function lookup(flag)
    local value, resolved, status
    if flag then
        value, resolved, status = 'hit', true, 'found'
    end
    if status ~= 'found' then
        value, resolved, status = 'miss', false, 'missing'
    end
    return value, resolved, status
end

---@param flag boolean
---@return string
local function separate(flag)
    local value, status
    if flag then
        status = 'found'
    end
    if status ~= 'found' then
        value = 'miss'
    end
    return <?value?>
end
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
---@return boolean, integer?
local function locate() end

---@param value integer
local function number(value) end

---@param fallback integer
---@param optional integer?
---@param flag boolean
local function check(fallback, optional, flag)
    local _, finish = locate()
    if not finish then
        finish = fallback
    end
    number(finish)

    local _, bypass = locate()
    if not bypass and flag then
        bypass = fallback
    end
    number(<?bypass?>)

    local _, nullable = locate()
    if nullable == nil then
        nullable = optional
    end
    number(<?nullable?>)
end
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@overload fun(value: string): 'text'
---@overload fun(value: table): 'record'
local function classify(value) end
local kind = classify

---@param value string
local function text(value) end
---@param value table
local function record(value) end
---@param value string|table
local function check(value)
    if kind(value) == 'record' then
        Consume()
        record(value)
        text(<?value?>)
    else
        text(value)
        record(<?value?>)
    end
    text(<?value?>)
    if kind(value) == 'record' then
        value = ''
        record(<?value?>)
    end
end

---@param value string|table|boolean
local function incompleteCoverage(value)
    if kind(<?value?>) == 'record' then
        record(<?value?>)
    end
end

local function kind(value) return 'record' end
---@param value string|table
local function shadowed(value)
    if kind(value) == 'record' then
        record(<?value?>)
    end
end
]], {
    'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch',
    'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch',
}, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@overload fun(value: string): 'text'
---@overload fun(value: table): 'record'
local function kind(value) end
---@param value table
local function record(value) end
---@param value string|table
local function check(value)
    if kind(value) ~= 'record' or Skip() then
        return
    end
    record(value)
    local function read()
        return function ()
            record(value)
        end
    end
    read()()
end

---@param value string|table
local function unsafe(value)
    local function early()
        record(<?value?>)
    end
    if kind(value) == 'record' then
        early()
    end
end

---@param value string|table
local function rebound(value)
    if kind(value) == 'record' then
        local function read()
            record(<?value?>)
        end
        value = ''
        read()
    end
end

---@param value string|table
local function bypass(value)
    if kind(value) == 'record' or Skip() then
        Consume(function ()
            record(<?value?>)
        end)
    end
end
]], {
    'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch',
}, nil, 'type-param-mismatch', true)

expectDiagnostics([[
local function f(x)
    return { y = 1 }
end
local _ = f
({ y = 1 }).y
]], { 'newline-call' })

expectDiagnostics([[
local function f(x)
    return { y = 1 }
end
local _ = f({ y = 1 }).y
]], {})

expectDiagnostics([[
local function f(x)
    return { y = 1 }
end
local _ = f
({ y = 1 })
]], {})

expectDiagnostics([[
local Foo = 1
local Bar = 1
local _ = {
    Foo
    (Bar)
}
]], { 'newfield-call', 'type-not-callable' })

expectDiagnostics([[
local Foo = 1
local Bar = 1
local _ = {
    Foo(Bar)
}
]], { 'type-not-callable' })

expectDiagnostics([[
local Foo = 1
local Bar = 1
local _ = {
    Foo,
    (Bar)
}
]], {})

expectDiagnostics([[
---@type <?A?>
]], { 'cats-undefined-name' }, nil, nil, true)

expectDiagnostics([[
---@class A
---@type A|<?B?>|<?C?>
]], { 'cats-undefined-name', 'cats-undefined-name' }, nil, nil, true)

expectDiagnostics([[
---@class AAA
---@alias B AAA
---@type B
]], {})

expectDiagnostics([[
---@class Map<K, V>
---@type Map<string, <?Unknown?>>
]], { 'cats-undefined-name' }, nil, 'cats-undefined-name', true)

expectDiagnostics([[
---@meta
local data = {
    ---@type string
    name = ...,
    ---@type boolean
    ['enabled'] = <?42?>,
}
---@type integer
local wrong = <?data.name?>
data.name = <?false?>
data.enabled = <?42?>
]], { 'type-assign-mismatch', 'type-assign-mismatch', 'type-assign-mismatch', 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
---@class PlayerInfo
local Info = {
    ---@type string
    name = ...,
}
---@param data PlayerInfo
local function update(data)
    ---@type integer
    local wrong = <?data.name?>
    data.name = <?false?>
end
]], { 'type-assign-mismatch', 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
local callbacks = {
    ---@type fun(value: string): integer
    convert = function(value) return <?false?> end,
}
callbacks.convert(<?1?>)
]], { 'type-param-mismatch', 'type-return-mismatch' }, nil, nil, true)

expectDiagnostics([[
local data = {
    ---@type table<string, string>
    tags = {},
}
---@return string
local function get(key)
    return data.tags[key]
end
---@return integer
local function wrong(key)
    return <?data.tags[key]?>
end
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

do
    local code = 'cats-undefined-name'
    expectDiagnostics([[
---@type <?Pending.Box?><integer>
local ids
---@type <?Pending.Box?><string>
local words
---@type <?Pending.Other?><integer>
local other
---@type fun(value: <?Pending.Box?><integer>)
local take
take(ids)
take(words)
take(<?other?>)
take(<?1?>)
]], { code, code, code, code, 'type-param-mismatch', 'type-param-mismatch' }, nil, nil, true)

    expectDiagnostics([[
---@class Box<T>
---@field items <?MissingItem?>[]
---@field nested Box<<?MissingValue?>>
---@field callback fun(input: T): <?MissingResult?>
]], { code, code, code }, nil, code, true)

    expectDiagnostics([[
---@class Child : <?MissingBase?><<?MissingArg?>>
]], { code, 'cats-undefined-class' }, nil, nil, true)

    expectDiagnostics([[
---@class Pair<A: T, T, B: <?Typo?>>
---@field value T

---@alias Select<A: U, U, B: <?Wrong?>> U
]], { code, code }, nil, code, true)

    expectDiagnostics([[
---@generic T
---@param value T
local function identity(value)
    ---@type T
    local copy = value
    return copy
end

---@param value <?T?>
local function unrelated(value) end
]], { code }, nil, code, true)

    expectDiagnostics([[
---@class Box<T>
local Box = {}

---@param value T
function Box:set(value)
    ---@type T
    local copy = value
end

---@class Other
---@field value <?T?>
local Other = {}

---@param value <?T?>
function Other:set(value) end
]], { code, code }, nil, code, true)

    expectDiagnostics([[
---@class Spatial<T>
---@overload fun(): Spatial<T>
local Spatial = {}

---@param value T
Spatial.set = function(value)
    local function child()
        ---@type T
        local copy = value
    end
end

---@type <?T?>
local outside
]], { code }, nil, code, true)

    expectDiagnostics([[
---@class Channel<T>
local Channel = {
    ---@type T
    value = ...,
}

---@generic U
local function run()
    ---@type U
    local value
end
---@type <?U?>
local outside
]], { code }, nil, code, true)

    expectDiagnostics([[
---@alias Identity fun<T>(value: T): T
---@alias Outside <?T?>
]], { code }, nil, code, true)
end

do
    local code = 'cats-type-argument-mismatch'
    expectDiagnostics([[
---@alias Wrong<T: 'open' = <?'bad'?>> true
]], { code }, nil, code, true)
    expectDiagnostics([[
---@alias Invalid<T: number = <?string?>> T
---@alias Valid<T: number = 42, U: number = T> U
---@type Invalid | Valid
]], { code }, nil, code, true)
    expectDiagnostics([[
---@alias Mode 'find'|'match'
---@alias Capture<P: string|number, M: Mode, B: boolean = false> P
---@type Capture<'text', 'match'> | Capture<42, 'find', true>
---@type Capture<<?false?>, 'find'>
---@type Capture<string, <?'typo'?>>
---@type Capture<string, 'match', <?1?>>
---@type Capture<any, any> | Capture<Missing, 'match'> | Capture<string>
---@generic T
---@param arg Capture<T, 'find'>
]], { code, code, code }, nil, code, true)
    expectDiagnostics([[
---@alias Choose<T: number> T
---@alias Choose<T: boolean> T
---@type Choose<1> | Choose<false> | Choose<<?string?>>
---@alias Same<T, U: T = T> U
---@type Same<string> | Same<string, 'ok'> | Same<integer, <?false?>>
]], { code, code }, nil, code, true)
end

do
    local code = 'cats-type-argument-count'
    local function checkTypes(source, count)
        local expected = {}
        for i = 1, count do expected[i] = code end
        return expectDiagnostics(source, expected, nil, code, true)
    end
    checkTypes([[
---@class Plain
---@class Box<T>
---@type <?Plain?><string>
---@type <?Box?>
---@type <?Box?><string, integer>
---@type Box<integer>
---@type Box<<?Box?>>
]], 4)
    checkTypes([[
---@class Map<K, V = K>
---@alias Pair<A, B = string> { first: A, second: B }
---@alias Default<T = integer> T
---@type Map<string> | Map<integer, string> | Pair<boolean> | Default
---@type <?Map?> | <?Pair?><integer, string, string>
---@class Derived: <?Map?>
---@field item <?Pair?>
]], 4)
    checkTypes([[
---@type table | table<string, integer> | <?table?><integer>
---@type <?table?><string, integer, boolean>
---@type Unknown<string>
]], 2)
    checkTypes([[
---@class Box<T>
---@operator add(Box): T
---@operator sub(Box<T>): T
local box
---@generic Box
---@param x Box
---@return Box
local function identity(x) return x end
]], 0)
    checkTypes([[
---@class Box<T, V>
---@type Box<string
]], 0)
    checkTypes([[
---@alias(partial) Choice<T> T
---@alias(partial) Choice<T, U, V> [T, U, V]
---@type Choice<string> | Choice<boolean, integer, nil> | <?Choice?><string, number>
]], 1)
    checkTypes([[
---@alias Invoke<T> fun(x: integer): integer
---@type Invoke(1)
]], 0)
    checkTypes([[
---@class Box<T>
---@diagnostic disable: cats-undefined-name
---@type <?Box?>
---@diagnostic disable: cats-type-argument-count
---@type Box
]], 1)
end

expectDiagnostics([[
---@name Example
---@param n integer (default: 1)
---@param s string - Text value
---@param item <?Missing?> [More info](https://example.com)
function example(n, s, item) end
]], { 'cats-undefined-name' }, nil, 'cats-undefined-name', true)

expectDiagnostics([[
---@alias Access
--- Read only
---| "r"
--- Write only
---| "w"
---@param mode Access
local function open(mode) end
open("r")
open("w")
open(<?"x"?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@alias Family
---| "inet" IPv4
---| "inet6" IPv6
---@param family Family
---@param mode @说明
---|> 1 Automatic
---| 2 Manual
local function connect(family, mode) end
connect("inet", 1)
connect("inet6", 2)
connect(<?"other"?>, <?3?>)
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param callback @说明
---|`function(data) end`
---@param value string (<?Missing?>, integer)
local function use(callback, value) end
]], { 'cats-undefined-name' }, nil, 'cats-undefined-name', true)

expectDiagnostics([[
---@alias B <?AAA?>
]], { 'cats-undefined-name' }, nil, nil, true)

expectDiagnostics([[
---@alias legacy-result.item integer
---@type legacy-result.item[]
local value

---@alias legacy-other string
---@type <?legacy?> - <?other?>
local spaced
]], { 'cats-undefined-name', 'cats-undefined-name' }, nil, 'cats-undefined-name', true)

for _, case in ipairs {
    { '---@return string', true },
    { '---@return string, boolean', true },
    { '---@return string | integer', true },
    { '---@return string?', false },
    { '---@return boolean', false },
    { '---@return false | string', false },
    { '---@return any', false },
    { '---@return string~', false },
    { '---@return unknown', false },
    { '---@return false', false },
    { '---@return ...: string', false },
    { '---@generic T\n---@return T', false },
    { '---@overload fun(x: boolean): integer\n---@return string', true },
    { '---@overload fun(x: boolean): nil\n---@return string', false },
    { '', false },
} do
    expectDiagnostics([[
--!include type
]] .. case[1] .. '\n' .. [[
local function convert(x) end
---@param s string
local function consume(s) end
---@param x boolean|string
local function f(x)
    local result = type(x) == 'boolean' and convert(x) or consume(]] .. (case[2] and 'x' or '<?x?>') .. [[)
    consume(<?x?>)
end
]], case[2] and { 'type-param-mismatch' } or { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)
end

expectDiagnostics([[
--!include type
---@return string
local function convert(x) end
---@param s string
local function consume(s) end
---@param x boolean|string
local function f(x)
    local result = ('string' ~= type(x) and convert(x)) or consume(x)
    consume(<?x?>)
end
---@param x boolean|string
local function captured(x)
    local function change() x = false end
    local result = type(x) == 'boolean' and convert(change) or consume(<?x?>)
end
---@param x boolean|string
local function inferred(x)
    local function format(v) return 'ok' end
    local result = type(x) == 'boolean' and format(x) or consume(<?x?>)
end
]], { 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include type
--!include pairslib
---@type string[] | string
local paths = provided
if type(paths) == 'string' then
    paths = { paths }
end
for _ in ipairs(paths) do end
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include type
--!include pairslib
---@type string[] | string
local paths = provided
if type(paths) == 'string' and condition then
    paths = { paths }
end
for _ in ipairs(<?paths?>) do end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include type
--!include pairslib
---@type string[] | string
local paths = provided
if type(paths) == 'string' then
    paths = false
end
for _ in ipairs(<?paths?>) do end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include type
--!include pairslib
---@param items string | string[]
local function makeReader(items)
    if type(items) == 'string' then
        items = { items }
    end
    return function ()
        return function ()
            for _ in ipairs(items) do end
        end
    end
end
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include type
--!include pairslib
---@param items string | string[]
local function makeReader(items)
    if type(items) == 'string' and condition then
        items = { items }
    end
    return function ()
        for _ in ipairs(<?items?>) do end
    end
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include type
--!include pairslib
---@param items string | string[]
---@param fallback string
local function makeReader(items, fallback)
    if type(items) == 'string' then
        items = { items }
    end
    local function read()
        for _ in ipairs(<?items?>) do end
    end
    items = fallback
    return read
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include type
--!include pairslib
---@param items string | string[]
local function makeReader(items)
    local function read()
        for _ in ipairs(<?items?>) do end
    end
    read()
    if type(items) == 'string' then
        items = { items }
    end
    return read
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@type number
]], {})

expectDiagnostics([[
---@param info { slot: table? }
---@param key string
local function f(info, key)
    local output = {}
    if info.slot then
        output[key] = true
        ---@param value table
        local function consume(value) end
        consume(info.slot)
    end
    expose(output)
end
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
---@param info { slot: table? }
---@param key string
local function f(info, key)
    local output = info
    if info.slot then
        output[key] = nil
        ---@param value table
        local function consume(value) end
        consume(<?info.slot?>)
    end
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param info { slot: table? }
---@param key string
local function f(info, key)
    local output = {}
    expose(output, info)
    if info.slot then
        output[key] = true
        ---@param value table
        local function consume(value) end
        consume(info.slot)
    end
end
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
---@param progress { intent: table? }
---@param other table
---@param id integer
local function update(progress, other, id)
    progress.intent = {}
    other.events[id] = {}
    progress.intent.status = 'committed'
end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
---@param value table
local function consume(value) end
local cache
local function init()
    cache = {}
    unknown()
    consume(cache)
end
init()
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
---@param value table
local function consume(value) end
local cache
local function reset()
    cache = nil
end
local function init()
    cache = {}
    unknown(reset)
    consume(<?cache?>)
end
init()
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param value table
local function consume(value) end
local cache
local function init(flag)
    if flag then
        cache = {}
    end
    unknown()
    consume(<?cache?>)
end
init(false)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
local cache
local function init(flag)
    if flag then
        cache = { item = 1 }
        return
    end
    cache = { item = 2 }
end
local function read(flag)
    consume(<?cache?>.item, init(flag), cache.item)
    unknown()
    return cache.item
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@class CharacterStats
---@field snapshot fun(): integer
---@class Character
---@field stats CharacterStats?
---@param actor any
---@return Character?
local function get(actor)
    if not actor or actor.stats == nil then return nil end
    return actor
end
---@param other Character
local function use(other)
    local actor = get(other)
    if not actor then return end
    actor.stats.snapshot()
    <?other.stats?>.snapshot()
    actor.stats = nil
    <?actor.stats?>.snapshot()
end
]], { 'type-need-check-nil', 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@class Actor
---@field tag string?
---@param actor Actor & { tag: string, id: integer }
local function edit(actor)
    actor.tag = 'new'
    actor.id = 2
    actor.tag = <?42?>
    actor.id = <?false?>
end
]], { 'type-assign-mismatch', 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
---@param entry { id: integer }?
local function find(entry)
    local key, item
    if entry then
        key = entry.id
        item = entry
    end
    print(<?item?>.id)
    if not key then return end
    print(item.id)
    return function () return function () return item.id end end
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@param levels { slot: integer }?
local function compare(levels, other)
    local changed = other or levels == nil
    if not changed then
        for i = 1, 3 do
            if levels.slot ~= i then
                changed = true
                break
            end
        end
        print(levels.slot)
    end
    return <?levels?>.slot
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@param data { id: integer }?
local function read(data, other)
    while other() do
        data = other()
        local valid = data ~= nil
        if valid then
            print(data.id)
            valid = false
            print(data.id)
            data = nil
            print(<?data?>.id)
        end
    end
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@param data { id: integer }?
local function read(data, other)
    local active = data ~= nil
    while other do
        if active then print(<?data?>.id) end
        active = true
    end
end
---@param data { id: integer }?
local function capture(data)
    local valid = data ~= nil
    local function clear() data = nil end
    clear()
    if valid then print(<?data?>.id) end
end
]], { 'type-need-check-nil', 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@param target { id: integer }?
local function attack(target, crystal, distance, limit)
    local attackTarget = target ~= nil
    if crystal then
        if target then
            attackTarget = distance < limit
        else
            attackTarget = false
        end
    end
    if attackTarget then
        print(target.id)
    else
        print(<?target?>.id)
    end
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@param data { id: integer }?
local function check(data, other)
    local present = data ~= nil
    if other then present = true end
    if present then print(<?data?>.id) end
    local valid = data ~= nil
    if other then data = nil end
    if valid then print(<?data?>.id) end
    local ready = data ~= nil
    while ready do
        print(<?data?>.id)
        data = nil
    end
end
]], { 'type-need-check-nil', 'type-need-check-nil', 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local cache
local function init(flag)
    if flag then
        return
    end
    cache = { item = 1 }
end
local function read(flag)
    init(flag)
    return <?cache?>.item
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local cache
local function init()
    cache = { item = 1 }
end
local function read(flag)
    if flag then
        init = function () end
    end
    init()
    return <?cache?>.item
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local cache
local function init()
    cache = { item = 1 }
end
local function clear()
    cache = nil
end
local function read()
    init()
    unknown(clear)
    return <?cache?>.item
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local cache
local function init()
    cache = { item = 1 }
end
local function read(depth)
    if depth > 0 then
        return read(depth - 1)
    end
    return cache.item
end
local function forward()
    return read(1)
end
return function ()
    init()
    return forward()
end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
local cache
local function init()
    cache = { item = 1 }
end
local function read()
    return <?cache?>.item
end
local function forward()
    return read()
end
return function (skip)
    if not skip then
        init()
    end
    return forward()
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local cache
local function init()
    cache = { item = 1 }
end
local function read()
    return <?cache?>.item
end
register(read)
return function ()
    init()
    return read()
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local cache
local run
local function init()
    cache = { item = 1 }
end
local function read()
    return cache.item
end
function run()
    return read()
end
return function ()
    init()
    register(run)
    return run()
end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
local cache
local run
local function init()
    cache = { item = 1 }
end
function run()
    return <?cache?>.item
end
if flag then
    run()
end
return function ()
    init()
    return run()
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local cache
local run
local function init()
    cache = { item = 1 }
end
function run()
    return <?cache?>.item
end
register(run)
return function ()
    init()
    return run()
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local cache
local run
local function init()
    cache = { item = 1 }
end
function run()
    return <?cache?>.item
end
return {
    start = function ()
        init()
        register(run)
    end,
    clear = function ()
        cache = nil
    end,
}
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local cache
local init
if flag then
    function init()
        cache = { item = 1 }
    end
end
return function ()
    init?()
    return <?cache?>.item
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local cache
local handlers = {}
local function init()
    cache = { item = 1 }
end
function handlers.read()
    return cache.item
end
return function (key)
    init()
    return handlers[key]()
end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
local cache
local handlers = {
    ['read'] = function ()
        return cache.item
    end,
}
local function init()
    cache = { item = 1 }
end
return function ()
    init()
    register(handlers)
end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
local cache
local handlers = {}
local function init()
    cache = { item = 1 }
end
function handlers.read()
    return <?cache?>.item
end
register(handlers)
return function (key)
    init()
    return handlers[key]()
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

do
    local wake = [[
---@return never
local function stop() end
---@type fun()?
local waker
local function sleep()
    if not waker then stop() end
    Consume()
    waker()
end
---@param f fun()
local function set(f) waker = f end
]]
    expectDiagnostics(wake, {}, nil, 'type-need-check-nil')
    expectDiagnostics(wake .. 'local function clear() waker = nil end', {}, nil, 'type-need-check-nil')
    expectDiagnostics([[
---@return never
local function stop() end
---@type fun()?
local waker
local function clear() waker = nil end
local function sleep()
    if not waker then stop() end
    Consume()
    waker()
    clear()
    <?waker?>()
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)
end

expectDiagnostics([[
---@param flag integer?
---@param enabled boolean
---@return integer
local function choose(flag, enabled)
    if flag == nil then
        flag = enabled and 1 or 0
    end
    return flag
end
]], {}, nil, 'type-return-mismatch')

expectDiagnostics([[
local module = {}
function module.init()
    module.value = 1
end
module.init()
---@return integer
local function value()
    return module.value
end
return value
]], {}, nil, 'type-return-mismatch')

do
    local keys = [[
---@class Key: string
---@class ResourceKey: Key
---@class SkillKey: Key
---@class ItemId: integer
---@class Options
---@field key ResourceKey
---@param key ResourceKey
local function take(key) end
---@param id ItemId
local function byId(id) end
---@param options Options
local function add(options) end
]]
    expectDiagnostics(keys .. [=[
local empty <const> = ''
---@type string
local typed <const> = ('金币')
local stored = 'gold'
local computed <const> = 'go' .. 'ld'
local ref <const> = empty
---@type SkillKey
local skill <const> = 'gold'
---@param key ResourceKey?
---@param text string
---@param other SkillKey?
local function check(key, text, other)
    take('')
    take(('金币'))
    take([[gold]])
    take(empty)
    take(typed)
    take(key or '')
    take((key or typed))
    take(false or 'gold')
    add { key = 'gold' }
    add { key = key or empty }
    take(<?text?>)
    take(<?stored?>)
    take(<?stored or 'gold'?>)
    take(<?computed?>)
    take(<?ref?>)
    take(<?skill?>)
    take(<?other or ''?>)
    take(<?key or stored?>)
    take(<?key or 'go' .. 'ld'?>)
    take(<?0?>)
    byId(<?'1'?>)
    add { key = <?other or ''?> }
end
]=], { 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch',
    'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch',
    'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch' },
        nil, 'type-param-mismatch', true)
    expectDiagnostics(keys .. [[
---@type ResourceKey
local key = 'gold'
---@type ResourceKey | boolean
local optional = ''
local text = 'gold'
key = <?text?>
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)
    expectDiagnostics(keys .. [[
---@return ResourceKey?
local function find() end
---@return ResourceKey
local function get() return find() or '' end
]], {}, nil, 'type-return-mismatch')
end

do
    local ids = [[
---@class EntityId: integer
---@class PlayerId: EntityId
---@class ItemId: EntityId
---@class Options
---@field key PlayerId
---@field time? number

---@param id PlayerId
local function take(id) end
---@param data Options
local function add(data) end
]]
    expectDiagnostics(ids .. [[
---@param id integer
---@param item ItemId
local function check(id, item)
    take(123)
    take((-1))
    take(0xff)
    take(<?1.0?>)
    take(<?id?>)
    take(<?item?>)
    local saved = 123
    take(<?saved?>)
    add { key = 123 }
    add { key = -1 }
end
]], { 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch' },
        nil, 'type-param-mismatch', true)
    expectDiagnostics(ids .. [[
local id <const> = 123
---@type integer
local typed <const> = 123
local n, hex <const> = 1, 0xff
local <const> left, right = 10, (-2)
take(id)
take(typed)
take((hex))
take(left)
take(right)
add { key = id }
local function use()
    take(id)
end
do
    local id = 123
    take(<?id?>)
end
take(<?n?>)
local alias <const> = id
local computed <const> = 1 + 2
local float <const> = 1.0
take(<?alias?>)
take(<?computed?>)
take(<?float?>)
---@type ItemId
local item <const> = 123
take(<?item?>)
]], { 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch',
    'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch' },
        { ['Lua.runtime.version'] = 'Lua 5.5' }, 'type-param-mismatch', true)
    expectDiagnostics(ids .. [[
local id <const> = -1
---@type PlayerId
local target = id
---@type Options
local data = { key = id }
]], {}, nil, 'type-assign-mismatch')
    expectDiagnostics(ids .. [[
local id <const> = 123
---@return PlayerId
local function getId() return id end
]], {}, nil, 'type-return-mismatch')
    expectDiagnostics(ids .. [[
---@param id PlayerId?
---@param other ItemId?
---@param numberId integer?
local function use(id, other, numberId)
    local fallback <const> = -1
    local saved = 0
    take(id or 0)
    take((id or (-1)))
    take(id or fallback)
    take(nil or 1)
    take(false or 1)
    add { key = id or 0xff }
    take(<?other or 0?>)
    take(<?numberId or 0?>)
    take(<?id or saved?>)
    take(<?saved or 0?>)
    take(<?id or 0.0?>)
    take(<?id or 1 + 2?>)
    add { key = <?other or 0?> }
end
]], { 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch',
    'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch' },
        nil, 'type-param-mismatch', true)
    expectDiagnostics(ids .. [[
---@param id PlayerId?
local function use(id)
    ---@type PlayerId
    local selected = id or 0
end
]], {}, nil, 'type-assign-mismatch')
    expectDiagnostics(ids .. [[
---@return PlayerId?
local function findPlayer() end
---@return ItemId?
local function findItem() end
local id = findPlayer() or 0
local item = findItem() or 0
local saved = 0
local fromVariable = findPlayer() or saved
take(id)
take(<?item?>)
take(<?fromVariable?>)
take(<?saved?>)
]], { 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch' },
        nil, 'type-param-mismatch', true)
    expectDiagnostics(ids .. [[
---@return PlayerId?
local function find() end
---@return PlayerId
local function selectId() return find() or 0 end
]], {}, nil, 'type-return-mismatch')
    local fields = assert(expectDiagnostics(ids .. [[
---@param id integer
local function check(id)
    add { key = <?id?>, time = 1 }
    add { ['key'] = <?id?> }
    add { key = 1, time = <?false?> }
end
]], { 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true))
    for _, word in ipairs { 'key', 'PlayerId', 'integer' } do
        assert(fields[1].message:find(word, 1, true), fields[1].message)
    end
    local nested = assert(expectDiagnostics(ids .. [[
---@type PlayerId
local id = 1
---@type PlayerId[]
local list = { 1, 2 }
---@type [PlayerId, ItemId]
local pair = { 1, 2 }
---@type Options
local data = { key = 1 }
---@param n integer
local function check(n)
    ---@type { data: Options }
    local t = { data = { key = <?n?> } }
    data.key = 2
    data.key = n
end
]], { 'type-assign-mismatch', 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true))
    assert(nested[1].message:match('data.-Options.-\n.-key.-PlayerId.-integer'), nested[1].message)
    expectDiagnostics(ids .. [[
---@return PlayerId
local function literal() return 1 end
---@return Options
local function good() return { key = 1 } end
---@param n integer
---@return Options
local function bad(n) return { key = <?n?> } end
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)
    local sparse = assert(expectDiagnostics(ids .. [[
---@param id integer
local function check(id)
    ---@type PlayerId[]
    local ids = { [300] = <?id?>, [1] = id }
end
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true))
    assert(sparse[1].message:match('300.-PlayerId.-integer'), sparse[1].message)
    local optional = assert(expectDiagnostics(ids .. [[
---@class Wrapped
---@field data? Options
---@param n integer
local function check(n)
    ---@type Wrapped
    local t = { data = { key = <?n?> } }
end
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true))
    assert(optional[1].message:match('Wrapped.-\n.-data.-Options.-\n.-key.-PlayerId.-integer'), optional[1].message)
    local overload = assert(expectDiagnostics(ids .. [[
---@overload fun(data: string)
---@overload fun(data: Options)
local function single(data) end
---@overload fun(data: { key: PlayerId })
---@overload fun(data: { time: number })
local function ambiguous(data) end
---@param n integer
local function check(n)
    single { key = <?n?> }
    ambiguous(<?{ key = n, time = false }?>)
end
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true))
    assert(overload[1].message:match('Options.-\n.-key.-PlayerId.-integer'), overload[1].message)
    assert(not overload[2].message:find('\n'), overload[2].message)
    local repeated = assert(expectDiagnostics(ids .. [[
---@class Wrapper
---@field data Options
---@overload fun(v: Wrapper): integer
---@param v Wrapper
---@return boolean
local function both(v) end
---@overload fun(v: { key: string }): integer
---@param v { key: number }
---@return boolean
local function conflict(v) end
---@param n integer
local function check(n)
    both { data = { key = <?n?> } }
    conflict(<?{ key = false }?>)
end
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true))
    assert(repeated[1].message:match('Wrapper.-\n.-data.-Options.-\n.-key.-PlayerId.-integer'), repeated[1].message)
    assert(not repeated[2].message:find('\n'), repeated[2].message)
    local union = assert(expectDiagnostics(ids .. [[
---@class MoreOptions
---@field key PlayerId
---@param n integer
local function check(n)
    ---@type Options | MoreOptions
    local value = { key = <?n?> }
    ---@type Options | { key: string }
    local other = <?{ key = false }?>
end
]], { 'type-assign-mismatch', 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true))
    assert(union[1].message:match('key.-PlayerId.-integer'), union[1].message)
    assert(not union[2].message:find('\n'), union[2].message)
    local returns = assert(expectDiagnostics(ids .. [[
---@overload fun(n: integer): Options
---@param n integer
---@return Options
local function both(n)
    return { key = <?n?> }
end
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true))
    assert(returns[1].message:match('key.-PlayerId.-integer'), returns[1].message)
    local callbacks = assert(expectDiagnostics([[
---@overload fun(v: { list: (fun(i: integer): boolean)[] }): integer
---@param v { list: (fun(i: integer): boolean)[] }
---@return boolean
local function identical(v) end
---@overload fun(v: { f: fun(i: integer): boolean }): integer
---@overload fun(v: { f: fun(i: integer): string }): boolean
---@param v { f: fun(i: integer): boolean }
---@return string
local function mixed(v) end
identical { list = { <?false?> } }
mixed(<?{ f = false }?>)
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true))
    assert(callbacks[1].message:match('list.-\n.-1.-integer.-boolean.-false'), callbacks[1].message)
    assert(not callbacks[2].message:find('\n'), callbacks[2].message)
    expectDiagnostics(ids .. [[
local data = { key = 1 }
add(<?data?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)
end

do
    local prefix = [[
---@class DragState
---@field ui? string
---@field icon? string
Drag = {}
---@param value string
local function use(value) end
---@param cb fun()
local function run(cb) end
---@param (deferred) cb fun()
local function save(cb) end
]]
    expectDiagnostics(prefix .. [[
local function enter()
    if Drag.ui then
        run(function()
            use(Drag.ui)
            use(<?Drag.icon?>)
        end)
        save(function() use(<?Drag.ui?>) end)
    end
end
---@param icon string
local function start(icon)
    Drag.ui = 'UI'
    Drag.icon = icon
    update()
    run(function()
        use(Drag.ui)
        use(Drag.icon)
    end)
end
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

    expectDiagnostics(prefix .. [[
---@param state DragState
---@param value string
---@param maybe string?
local function start(state, value, maybe)
    state.ui = value
    run(function() use(state.ui) end)
    save(function() use(<?state.ui?>) end)
    state.ui = maybe
    run(function() use(<?state.ui?>) end)
    if enabled then state.icon = value end
    run(function() use(<?state.icon?>) end)
    Drag.ui = value
    Drag.ui = nil
    run(function() use(<?Drag.ui?>) end)
    Drag.icon = value
    run(function()
        Drag.icon = nil
        use(<?Drag.icon?>)
    end)
end
]], { 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch' },
    nil, 'type-param-mismatch', true)

    expectDiagnostics(prefix .. [[
---@param other DragState
local function replace(other)
    Drag.ui = 'new'
    save(function() use(<?Drag.ui?>) end)
    run(function() use(<?other.ui?>) end)
    local function clear() Drag = other end
    clear()
    run(function() use(<?Drag.ui?>) end)
    Drag.ui = 'new'
    run(function()
        Drag = other
        use(<?Drag.ui?>)
    end)
end
]], { 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch' },
    nil, 'type-param-mismatch', true)
end

do
    local create = [[
---@class Ability
---@field level integer
---@field acquire? fun(self: Ability)
---@return Ability?
local function create() end
local ability = create()
]]
    expectDiagnostics(create .. [[
if ability then
    ---@cast ability Ability
    ability.level = 1
    if ability.acquire then
        register(function () ability:acquire() end)
        ---@param (deferred) callback fun()
        local function schedule(callback) end
        schedule(function () <?ability:acquire?>() end)
    end
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)
    expectDiagnostics(create .. [[
---@cast ability Ability
register(function () <?ability:acquire?>() end)
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)
    expectDiagnostics(create .. [[
---@cast ability Ability
register(function () if ability.acquire then ability:acquire() end end)
]], {}, nil, 'type-need-check-nil')
    expectDiagnostics(create .. [[
---@cast ability Ability
register(function () <?ability?>:acquire() end)
ability = nil
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)
end

do
    local code = 'type-param-mismatch'
    local sig = [[
---@overload fun(name: 'start')
---@overload fun(name: 'stop')
---@overload fun(name: 'pause')
---@overload fun(name: 'resume')
local function event(name) end
---@param name string
local function run(name)
    event('start')
    event(<?'typo'?>)
    event(<?name?>)
end
]]
    local diags = assert(expectDiagnostics(sig, { code, code }, nil, code, true))
    for _, diag in ipairs(diags) do
        assert(diag.message:find('overload', 1, true) and diag.message:find('4', 1, true), diag.message)
        assert(diag.message:find('start', 1, true) and diag.message:find('stop', 1, true), diag.message)
    end
    local fallback = sig:gsub('local function event', '---@overload fun(name: string)\nlocal function event')
    expectDiagnostics(fallback:gsub('<%?', ''):gsub('%?>', ''), {}, nil, code)
    local callback = assert(expectDiagnostics([[
---@class MoverData
---@field onHit? fun(mover: integer, unit: string)
---@param data MoverData
local function bind(data)
    ---@param unitId boolean
    data.onHit = <?function (unitId) end?>
end
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true))
    local message = callback[1].message
    assert(message:find('unitId', 1, true) and message:find('mover: integer', 1, true)
       and message:find('unit: string', 1, true) and message:find('nil', 1, true), message)
end

do
    local prefix = [[
---@param object integer
---@param mode string
---@return boolean
local function convert(object, mode) return true end
]]
    local function check(code, text)
        local diagnostics = assert(expectDiagnostics(prefix .. text, { code }, nil, code, true))
        local message = diagnostics[1].message
        assert(message:find('object: integer', 1, true) and message:find('mode: string', 1, true)
           and message:find('value: integer', 1, true) and message:find('boolean', 1, true), message)
    end
    check('type-param-mismatch', [[
---@param callback fun(value: integer): boolean
local function register(callback) end
register(<?convert?>)
]])
    check('type-return-mismatch', [[
---@return fun(value: integer): boolean
local function get()
    return <?convert?>
end
]])
    check('type-param-mismatch', [[
---@param options { callback: fun(value: integer): boolean }
local function register(options) end
register { callback = <?convert?> }
]])
end

do
    ---@async
    local function check(code, input, expected)
        local diagnostics = assert(expectDiagnostics(input, { code }, nil, code, true))
        local message = diagnostics[1].message
        assert(message:find(expected, 1, true), message)
    end
    check('type-assign-mismatch', [[
---@type (fun(): string, integer?)?
local callback = <?8?>
]], '(function () -> string 2. integer | nil) | nil')
    check('type-param-mismatch', [[
---@param callback (fun(x: integer): integer?)?
local function register(callback) end
register(<?12?>)
]], '(function (x: integer) -> integer | nil) | nil')
    check('type-return-mismatch', [[
---@return (fun(): boolean)?
local function get() return <?true?> end
]], '(function () -> boolean) | nil')
    check('type-assign-mismatch', [[
---@type { fn: (fun(): boolean?)? }
local options = { fn = <?true?> }
]], '(function () -> boolean | nil) | nil')
    check('type-assign-mismatch', [[
---@type (fun(value: string))?
local callback = <?1?>
]], 'function (value: string) | nil')
    check('type-assign-mismatch', [[
---@type fun(): boolean?
local callback = <?true?>
]], 'function () -> boolean | nil')
end

expectDiagnostics([[
---@type (fun(): nil, boolean) | (fun(): false, integer)
local step
for flag, value in step do
    ---@type false
    local ok = flag
    ---@type integer
    local valid = value
    ---@type boolean
    local wrong = <?value?>
end
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

do
    local code = 'type-assumed-initialized'
    local timer = [[
---@class Timer
---@field remove fun(self: Timer)
---@param callback fun()
---@return Timer
local function createTimer(callback) end
local timer
timer = createTimer(function () timer:remove() end)
]]
    local marked = timer:gsub('local timer', 'local <?timer?>')
    local hints = expectDiagnostics(marked, { code }, nil, code, true)
    assert(hints)
    lt.assertEquals(hints[1].level, ls.spec.DiagnosticSeverity.Hint)
    lt.assertEquals(hints[1].tags, nil)
    expectDiagnostics(timer, {}, nil, 'type-need-check-nil')
    local fields = [[
---@class Base
---@field declared? string
local Base = {}
---@class Derived: Base
local Derived = {}
---@param value string?
function Derived:load(value)
    self.<?cache?> = value
    self.declared = value
    ---@type string?
    self.typed = value
    self.cleared = nil
    self.unknown = unknown
    self.again = value
    self.required = 'ok'
    Derived.static = value
end
function Derived:read()
    return self.cache:sub(1)
end
function Derived:reset()
    ---@type string?
    self.again = nil
end
]]
    local fieldHints = expectDiagnostics(fields, { code }, nil, code, true)
    assert(fieldHints)
    lt.assertEquals(fieldHints[1].level, ls.spec.DiagnosticSeverity.Hint)
    lt.assertEquals(fieldHints[1].tags, nil)
    local plain = fields:gsub('<%?cache%?>', 'cache')
    local muted = plain:gsub('    self.cache =', '    ---@diagnostic disable-next-line: ' .. code .. '\n    self.cache =')
    expectDiagnostics(muted, {}, nil, code)
    expectDiagnostics(muted, {}, nil, 'type-need-check-nil')
    expectDiagnostics([[
---@generic T
---@declareclass name
---@param name `T`
---@return T
local function Class(name) end
---@class Config
local Config = Class('Config')
Config.enabled = false
---@param option { enabled?: boolean }
function Config:init(option)
    self.enabled = option.enabled
    self.<?custom?> = option.enabled
end
]], { code }, nil, code, true)
    local previous = 'type-possible-early-call'
    expectDiagnostics(timer, {}, { ['Lua.diagnostics.disable'] = { code } }, code)
    expectDiagnostics(timer, {}, { ['Lua.diagnostics.disable'] = { previous } }, code)
    local suppressed = timer:gsub('local timer', '---@diagnostic disable-next-line: ' .. code .. '\nlocal timer')
    expectDiagnostics(suppressed, {}, nil, code)
    expectDiagnostics(suppressed, {}, nil, 'type-need-check-nil')
    local legacy = suppressed:gsub('type%-assumed%-initialized', previous)
    expectDiagnostics(legacy, {}, nil, code)
    expectDiagnostics(legacy, {}, nil, 'unknown-diag-code')
    expectDiagnostics([[
local <?run?>
register(function () run() end)
register(function () run() end)
function run() end
]], { code }, nil, code, true)
    expectDiagnostics([[
local later
local function first() later() end
function later() first() end
return first
]], {}, nil, code)
    local immediate = [[
local function run(callback) callback() end
local item
run(function () return item.id end)
item = { id = 1 }
]]
    expectDiagnostics(immediate, {}, nil, code)
    expectDiagnostics(immediate, { 'type-need-check-nil' }, nil, 'type-need-check-nil')
    expectDiagnostics([[
---@return string?
local function find() end
local item
register(function () item:lower() end)
item = find()
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil')
end

expectDiagnostics([[
local run
local entry
register(function ()
    if entry then
        return entry()
    end
end)
local function recurse()
    return run()
end
run = function ()
    return recurse()
end
entry = function ()
    return run()
end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
local run
local function recurse()
    return run()
end
local function entry()
    return run()
end
register(function ()
    return entry()
end)
run = function ()
    return recurse()
end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
local run
local function recurse()
    return <?run?>()
end
if flag then
    run = function ()
        return recurse()
    end
end
local function entry()
    return <?run?>()
end
register(function ()
    return entry()
end)
]], { 'type-need-check-nil', 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@param items table
local function consume(items) end

---@param count integer
local function countItems(count) end

local module = {}
function module.init()
    module.items = {}
end
module.init()

---@param key string
function module.insert(key)
    consume(module.items)
    countItems(<?module.items?>)
    module.items[key] = { value = 1 }
    local item = module.items[key]
    return item.value
end

return module
]], { 'type-param-mismatch' }, nil, nil, true)

expectDiagnostics([[
---@param items table<string, integer>
local function consume(items) end
---@param count integer
local function countItems(count) end

local function createItems()
    return { seed = 1 }
end
local module = {}
function module.init()
    ---@type table<string, integer>
    module.items = createItems()
end
module.init()
---@param key string
function module.insert(key)
    consume(module.items)
    countItems(<?module.items?>)
    module.items[key] = 2
end
return module
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param items table
local function consume(items) end

local function createItems()
    if available then
        return {}
    end
    return nil
end
local module = {}
function module.init()
    ---@type table?
    module.items = createItems()
end
module.init()
---@param key string
function module.insert(key)
    consume(<?module.items?>)
    if module.items then
        module.items[key] = 2
    end
end
return module
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param items table
local function consume(items) end
local module = {}
function module.read()
    consume(module.items)
end
function module.init()
    module.items = {}
end
module.init()
return module
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
---@param items table
local function consume(items) end
local module = {}
function module.read()
    consume(<?module.items?>)
end
function module.forward()
    module.read()
end
function module.init()
    module.forward()
    module.items = {}
end
module.init()
return module
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param items table
local function consume(items) end
local module = {}
function module.read()
    consume(<?module.items?>)
end
function module.init()
    module[choose()]()
    module.items = {}
end
module.init()
return module
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param items table
local function consume(items) end
local module = {}
function module.read()
    consume(<?module.items?>)
end
function module.init()
    module.items = {}
end
register(module.read)
module.init()
return module
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
local module = {}
function module.init()
    if flag then
        module.value = 1
    end
end
module.init()
---@return integer
local function value()
    return <?module.value?>
end
return value
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
local module = {}
function module.init()
    module.value = 1
end
local function replace(target)
    target.init = function () end
end
replace(module)
module.init()
---@return integer
local function value()
    return <?module.value?>
end
return value
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
local module = {}
function module.init()
    module.value = 1
end
module.init()
function module.clear()
    module.value = nil
end
---@return integer
local function value()
    module.clear()
    return <?module.value?>
end
return value
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
local function start()
    local orb = {}
    orb.finish = function()
        if orb.timer then orb.timer:remove() end
        if orb.mover then orb.mover:remove() end
        Consume(orb.<?timer?>)
    end
    Consume(orb.finish)
    orb.timer = {}
    if flag then orb.mover = {} end
end
return start
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local function start()
    local t = {}
    local function stop()
        if nil == (t.timer) then return end
        Consume(t.timer)
        Consume(t.timer)
    end
    t.timer = {}
    return stop
end
return start
]], {}, nil, 'type-undefined-field', true)

expectDiagnostics([[
local function start()
    local t, other = {}, {}
    local function stop()
        if t.<?typo?> then Consume(t.<?typo?>) end
        if t.<?other?> then Consume(t.<?other?>) end
        if t.<?removed?> then Consume(t.<?removed?>) end
        if not t.timer then return end
        Consume(t.timer)
    end
    if t.<?timer?> then Consume(t.<?timer?>) end
    t.timer = {}
    other.other = {}
    t.removed = nil
    return stop
end
return start
]], { 'type-undefined-field', 'type-undefined-field', 'type-undefined-field', 'type-undefined-field',
      'type-undefined-field', 'type-undefined-field', 'type-undefined-field', 'type-undefined-field' },
    nil, 'type-undefined-field', true)

expectDiagnostics([[
local t = {}
local function stop()
    local alias = t
    if alias.timer ~= nil then
        local value = alias.timer
        alias.timer = nil
        Consume(alias.<?timer?>)
    end
end
t.timer = {}
return stop
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local t = {}
local old = t
local function stop()
    if old.<?timer?> then Consume(old.<?timer?>) end
end
t = {}
t.timer = {}
return stop
]], { 'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local module = {}
function module.run()
    return module.step()
end
function module.step()
    return true
end
return module
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
local module = {}
function module.run()
    subscribe(function() module.step() end)
end
function module.step() end
return module
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
local module = {}
function module.run()
    local function attach()
        subscribe(function() module.step(<?false?>) end)
    end
    attach()
end
---@param id integer
function module.step(id) end
return module
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
local module = {}
function module.run()
    local module = {}
    subscribe(function() module.<?step?>() end)
end
function module.step() end
return module
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

for _, use in ipairs { 'module.run()', 'register(module.run)', 'module.forward()' } do
    expectDiagnostics([[
local module = {}
function module.run()
    subscribe(function() module.<?step?>() end)
end
function module.forward()
    subscribe(function() module.run() end)
end
]] .. use .. [[

function module.step() end
return module
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)
end

expectDiagnostics([[
app = {}
local M = {}
function M:login()
    return app.client.current(<?false?>)
end
---@class ClientAPI
app.client = app.client or {}
---@param id integer
function app.client.current(id) end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
app = { client = {} }
local function run()
    return app.client:lookup(<?false?>)
end
---@param id integer
function app.client:lookup(id) end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
local module = {}
module.codes = { ok = 1 }
module.reasons = { [module.codes.ok] = 'ok' }
function module.run()
    return module.step(1)
end
function module.step(id) end
return module
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
local module = { code = 1 }
local code = module['code']
function module.run()
    return module.step(<?false?>)
end
---@param id integer
function module.step(id) end
return module
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

for _, use in ipairs {
    'module.run()',
    'register(module[key])',
    'register(module)',
    'register(module.forward)',
} do
    expectDiagnostics([[
local module = {}
function module.run()
    return module.<?step?>()
end
function module.forward()
    return module.run()
end
]] .. use .. [[

function module.step() end
return module
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)
end

expectDiagnostics([[
local module = {}
function module.run()
    return module.<?step?>()
end
register(module.run)
function module.step()
    return true
end
return module
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local _ENV = {}
function _ENV.run()
    return _ENV.<?step?>()
end
run()
function _ENV.step()
    return true
end
return _ENV
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local module = {}
function module.run()
    return module.<?step?>()
end
if flag then
    function module.step()
        return true
    end
end
return module
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local cache
local function init()
    cache = { item = 1 }
end
init()
return {
    read = function ()
        return cache.item
    end,
    reset = init,
}
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
local cache
local function init()
    cache = { item = 1 }
end
if flag then
    init()
end
return function ()
    return <?cache?>.item
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local cache
local function init()
    cache = { item = 1 }
end
init()
return {
    read = function ()
        return <?cache?>.item
    end,
    clear = function ()
        cache = nil
    end,
}
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@class Container<T>
local Container = {}

---@return T[]
function Container:getAll()
    return {}
end
]], {})

expectDiagnostics([[
---@class Map<K, V>
local Map = {}

---@param key K
---@return V
function Map:get(key)
end
]], { 'missing-return' })

expectDiagnostics([[
---@class Container<T>
local Container = {}

---@return <!UndefinedType!>
function Container:getBad()
    return {}
end
]], { 'cats-undefined-name', 'type-return-mismatch' })

expectDiagnostics([[
---@param x falsy
local function f(x) end
]], {}, nil, 'cats-undefined-name')

expectDiagnostics([[
---@param events integer # Event flags (SELECT_READ | SELECT_WRITE)
local function f(events) end
]], {}, nil, 'cats-undefined-name')

expectDiagnostics([[
---@param options? integer | `fs.copy_options.overwrite_existing`
local function f(options) end
]], {}, nil, 'cats-undefined-name')

expectDiagnostics([[
---@param x falsy
local function f(x)
end
f(1)
]], { 'type-param-mismatch' })

expectDiagnostics([[
--!include type
---@param v number|string
local function convert(v) end
local function compare(a)
    if type(a) ~= 'table' then convert(a) end
end
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include type
local type = type
_ENV = nil

local function read(value)
    if value == nil then
        return nil
    end
    if type(value) == 'string' then
        return value
    else
        value = value.name or value
        return value
    end
end

local function unchecked(value)
    if type(value) ~= 'string' then
        value = value.name or value
    end
    return value
end

local function recast(value)
    if value == nil then
        return nil
    end
    ---@cast value any
    if type(value) ~= 'string' then
        return value.name
    end
    return value
end

---@param value string|{name: string}|nil
local function declared(value)
    if type(value) ~= 'string' then
        return <?value?>.name
    end
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
--!include type
---@param part string
local function send(part) end
---@param data {part?: string}?
local function check(data)
    if type(data and data.part) == 'string' then
        send(data.part)
    end
    if type(data and data.part) == 'nil' then
        send(<?data?>.part)
    end
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
--!include type
---@param part table
local function send(part) end
---@param data {part?: table, other?: table}
local function check(data)
    if type(data and data.part) == 'table' then
        send(data.part)
        send(<?data.other?>)
    end
    if 'table' == type(data.part) then
        send(data['part'])
    end
    if type(data.part) ~= 'nil' then
        send(data.part)
    end
    send(<?data.part?>)
end
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include type
---@param part table
local function send(part) end
---@param data {part?: table}
---@param other {part?: table}
local function check(data, other)
    if type(data.part) == 'table' then
        Consume()
        send(data.part)
    end
    if type(data.part) == 'table' then
        data.part = nil
        send(<?data.part?>)
    end
    if type(data.part) == 'table' then
        data = other
        send(<?data.part?>)
    end
    if type(data or data.part) == 'table' then
        send(<?data.part?>)
    end
end
---@param data {part?: table|string}
local function mixed(data)
    if type(data.part) ~= 'table' then return end
    send(data.part)
    Consume()
    send(<?data.part?>)
end
]], { 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch' },
    nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@overload fun(x: table): 'object'
---@overload fun(x: nil): 'missing'
---@overload fun(x: boolean): 'object'
local function classify(x) end
---@param part table
local function send(part) end
---@param data {part?: table}|false
local function test(data)
    if classify(data and data.part) == 'object' then
        if not data then return end
        send(<?data.part?>)
    end
end
---@param data {part?: table}
local function direct(data)
    if classify(data.part) == 'object' then
        send(data.part)
    end
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include type
---@class Sentinel
local marker = {}

---@param value string
local function consume(value) end

---@param value string|Sentinel
local function check(value)
    consume(<?value?>)
    if value ~= marker then
        if type(value) ~= 'string' then
            return
        end
        consume(value)
    end
end

---@param value string|Sentinel
local function checkTable(value)
    if type(value) == 'table' then
        consume(<?value?>)
    end
end
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include type
---@class DiskPath
local disk = {}
---@return string
function disk:string() end

---@class MemoryPath
local memory = { path = '' }
function memory:string() return self.path end

---@alias Path string|DiskPath|MemoryPath
---@param value string
local function consume(value) end

---@param path Path
local function open(path)
    consume(<?path?>)
    if type(path) ~= 'string' then
        path = path:string()
    end
    consume(path)
end

---@class NumericPath
local numeric = {}
function numeric:string() return 1 end

---@param path string|DiskPath|NumericPath
local function invalid(path)
    if type(path) ~= 'string' then
        path = path:string()
    end
    consume(<?path?>)
end
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include type
---@param value string
local function consume(value) end

---@param value string|integer
local function normalize(value)
    if type(value) ~= 'string' then
        value = ''
    end
    consume(value)
end

---@param value string|integer
local function conditional(value)
    if type(value) ~= 'string' and flag then
        value = ''
    end
    consume(<?value?>)
end

---@param value string|integer
local function incompatible(value)
    if type(value) ~= 'string' then
        value = {}
    end
    consume(<?value?>)
end
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param events integer # Event flags (SELECT_READ | SELECT_WRITE)
local function f(events)
end
f(1)
]], {})

expectDiagnostics([[
---@param options? integer | `fs.copy_options.overwrite_existing`
local function f(options)
end
f(1)
]], {})

expectDiagnostics([[
---@class A : <?B?>
]], { 'cats-undefined-class' }, nil, nil, true)

expectDiagnostics([[
---@class A
---@class B : A
]], {})

expectDiagnostics([[
---@class Base
---@field id integer
---@class Extra
---@class Wrapped<T: Base>: Extra, T
---@field own boolean
---@class (exact) Direct<U>: (U)
---@class Adjacent: <?T?>, <?U?>
---@type Wrapped<Base>
local x
---@type string
local wrong = <?x.id?>
Consume(wrong, x.own)
]], { 'cats-undefined-class', 'cats-undefined-class', 'type-assign-mismatch' }, nil, nil, true)

expectDiagnostics([[
---@class Container<T>
---@class A : Container<<?T?>>
]], { 'cats-undefined-name' }, nil, nil, true)

expectDiagnostics([[
---@class Container<T>
---@class A<T> : Container<T>
]], {})

expectDiagnostics([[
---@type number
---@class A : number
]], {})

expectDiagnostics([[
---@generic T
---@param arg T
---@return fun(): fun(): T
local function pool(arg) return function() return function() return arg end end end
local result = pool(5.2)()()
print(result)
]], {}, nil, 'cats-undefined-param')

expectDiagnostics([[
---@param x integer
local function f(x) end local function g(y) end
]], {}, nil, 'cats-undefined-param')

expectDiagnostics([[
---@param <?typo?> integer
local function f(x) return function(typo) return x + typo end end
]], { 'cats-undefined-param' }, nil, 'cats-undefined-param', true)

expectDiagnostics([[
local function take(cb) end
take(
    ---@param <?missing?> integer
    function(x) end
)
]], { 'cats-undefined-param' }, nil, 'cats-undefined-param', true)

-- 注解和函数之间的单独 CR 也算一次换行。
expectDiagnostics('--- 前缀\r\n---@param <?y?> number\rlocal function f(x) end\r\nf(1)',
    { 'cats-undefined-param' }, nil, nil, true)

expectDiagnostics([[
---@param <?y?> number
local function f(x)
end
f(1)
]], { 'cats-undefined-param' }, nil, nil, true)

expectDiagnostics([[
---@param x number
local function f(x)
end
f(1)
]], {})

expectDiagnostics([[
---@param y number
local function f(x)
    return x
end
f(1)
]], { 'cats-undefined-param' })

expectDiagnostics([[
---@param x number
local function f(x)
    return x
end
f(1)
]], {})

expectDiagnostics([[
---@param <?x?> number
local function f()
end
f()
]], { 'cats-undefined-param' }, nil, nil, true)

expectDiagnostics([[
---@param self table
---@param x number
T = {}
function T.m(self, x)
end
T.m({}, 1)
]], {})

expectDiagnostics([[
---@<?field x Class?>
]], { 'cats-field-no-class' }, nil, 'cats-field-no-class', true)

expectDiagnostics([[
---@class Class

---@<?field x Class?>
]], { 'cats-field-no-class' }, nil, 'cats-field-no-class', true)

expectDiagnostics([[
--!include print
---@class Class
---@field x Class
]], {}, nil, 'cats-field-no-class')

expectDiagnostics([[
--!include print
---@class Class
---@field x Class
---@field y Class
]], {})

expectDiagnostics([[
--!include print
---@class Class
---doc
---doc
---@field x Class
]], {})

expectDiagnostics([[
---@class <?A?> : B
---@class <?B?> : C
---@class <?C?> : D
---@class <?D?> : A
]], { 'cats-circle-class', 'cats-circle-class', 'cats-circle-class', 'cats-circle-class' },
    nil, 'cats-circle-class', true)

expectDiagnostics([[
---@class A
---@class B : A
]], {}, nil, 'cats-circle-class')

expectDiagnostics([[
--!include print
---@class A : B
---@class B : C
---@class C : D
---@class D
]], {})

expectDiagnostics([[
--!include print
---@class A : B
---@class B
]], {})

local anyStatus = { ['Lua.diagnostics.neededFileStatus'] = { ['cats-incomplete-signature'] = 'Any' } }

expectDiagnostics([[
---@param x integer
---@return fun(y: integer): integer
local function f(x) return function(y) return x + y end end
]], {}, anyStatus, 'cats-incomplete-signature')

expectDiagnostics([[
---@param x integer
local function f(x, <?missing?>) end local function g(y) end
]], { 'cats-incomplete-signature' }, anyStatus, 'cats-incomplete-signature', true)

expectDiagnostics([[
---@param p0 any
function f(p0, <?p1?>)
end
]], { 'cats-incomplete-signature' }, anyStatus, 'cats-incomplete-signature', true)

expectDiagnostics([[
---@param p0 any
---@param p1 any
function f(p0, p1)
end
]], {}, anyStatus, 'cats-incomplete-signature')

expectDiagnostics([[
---@return integer
function f()
    return 0, <?1?>
end
]], { 'cats-incomplete-signature' }, anyStatus, 'cats-incomplete-signature', true)

expectDiagnostics([[
---@return integer
---@return integer
function f()
    return 0, 1
end
]], {}, anyStatus, 'cats-incomplete-signature')

expectDiagnostics([[
---@param p any
function f(p)
    return <?0?>
end
]], { 'cats-incomplete-signature' }, anyStatus, 'cats-incomplete-signature', true)

expectDiagnostics([[
function f(p)
    return 0
end
]], {}, anyStatus, 'cats-incomplete-signature')

expectDiagnostics([[
---@param p0 any
function f(p0, p1)
end
f(1, 2)
]], { 'cats-incomplete-signature' }, anyStatus)

expectDiagnostics([[
---@param p0 any
---@param p1 any
function f(p0, p1)
end
f(1, 2)
]], {}, anyStatus)

expectDiagnostics([[
---@return integer
function f()
    return 0, 1
end
f()
]], { 'cats-incomplete-signature', 'type-redundant-return-value' }, anyStatus)

expectDiagnostics([[
---@return ...[integer, string] | nil
function f()
    return 1, 'ok'
end
f()
]], {}, anyStatus, 'cats-incomplete-signature')

expectDiagnostics([[
---@return ...([integer, string] | [nil])
function f()
    return 1, 'ok', <?false?>
end
f()
]], { 'cats-incomplete-signature' }, anyStatus, 'cats-incomplete-signature', true)

expectDiagnostics([[
---@return integer
---@return integer
function f()
    return 0, 1
end
f()
]], {}, anyStatus)

expectDiagnostics([[
---@param p any
function f(p)
    return p
end
f(1)
]], { 'cats-incomplete-signature' }, anyStatus)

expectDiagnostics([[
function f(p)
    return p
end
f(1)
]], {}, anyStatus)

expectDiagnostics([[
--!include print
local x, <?y?> = 1
print(x, y)
]], { 'unbalanced-assignments' }, nil, nil, true)

expectDiagnostics([[
--!include print
local x, y = 1, 2
print(x, y)
]], {})

expectDiagnostics([[
--!include print
local function f() end
local x, y = f()
print(x, y)
]], {})

expectDiagnostics([[
--!include print
local x, <?y?>, <?z?> = 1
print(x, y, z)
]], { 'unbalanced-assignments', 'unbalanced-assignments' }, nil, nil, true)

expectDiagnostics([[
--!include print
local a, b
a, <?b?> = 1
print(a, b)
]], { 'unbalanced-assignments' }, nil, nil, true)

expectDiagnostics([[
--!include print
local t = {}
t.a, <?t.b?> = 1
print(t.a, t.<?b?>)
]], { 'unbalanced-assignments', 'type-undefined-field' }, nil, nil, true)

expectDiagnostics([[
local x, y = 1
Consume(x, y)
]], { 'unbalanced-assignments' })

expectDiagnostics([[
local x, y = 1, 2
Consume(x, y)
]], {})

expectDiagnostics([[
local function f()
    local _ = 1
end
local x, y = f()
Consume(x, y)
]], {})

expectDiagnostics([[
local x, y, z = 1
Consume(x, y, z)
]], { 'unbalanced-assignments', 'unbalanced-assignments' })

expectDiagnostics([[
local a, b
a, b = 1
Consume(a, b)
]], { 'unbalanced-assignments' })

expectDiagnostics([[
local t = { foo = 1 }
Consume(t.foo)
]], {})

expectDiagnostics([[
local t = { foo = 1 }
Consume(t.<?bar?>)
]], { 'type-undefined-field' })

expectDiagnostics([[
---@type {}
local value
Consume(value.<?missing?>)
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@type table
local value
Consume(value.missing)
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
local t = {}
t.bar = 1
Consume(t.bar)
]], {})

expectDiagnostics([[
local t = { foo = 1 }
t.bar = 2
]], {})

expectDiagnostics([[
local t = {}
Consume(t.<?bar?>)
]], { 'type-undefined-field' })

expectDiagnostics([[
---@param t table
local function f(t)
    Consume(t.bar)
end
f({})
]], {})

expectDiagnostics([[
local function f(k)
    local t = {}
    t[k] = 1
    Consume(t.<?foo?>)
end
f('a')
]], { 'type-undefined-field' })

expectDiagnostics([[
local function f(k)
    local t = {}
    t[k] = 1
    Consume(t.foo)
end
f('a')
f('foo')
]], {})

expectDiagnostics([[
local t = {}
Consume(t:m())
]], {})

expectDiagnostics([[
local t = {}
function t:m()
end
Consume(t:m())
]], {})

expectDiagnostics([[
local t = {}
t.a, t.b = 1
Consume(t.a, t.b)
]], { 'unbalanced-assignments', 'type-undefined-field' })

expectDiagnostics([[
---@class C
---@field foo number
local C = {}

---@param c C
local function f(c)
    Consume(c.foo)
end
f(C)
]], {})

expectDiagnostics([[
---@class C
---@field foo number
local C = {}

---@param c C
local function f(c)
    Consume(c.bar)
end
f(C)
]], { 'type-undefined-field' })

expectDiagnostics([[
---@class C
---@field name string

---@type C
local c
Consume(c.age)
]], { 'type-undefined-field' })

expectDiagnostics([[
local t = nil
Consume(t.bar)
]], { 'type-need-check-nil' })

expectDiagnostics([[
---@type fun(...): table & { n: integer }
local pack

local t = pack(1, 2)
Consume(t.n)
]], {})

expectDiagnostics([[
--!include print
--!include setmetatable
local lang = setmetatable({ id = 'en-us' }, {
    __index = function(self, name)
        return function(key) end
    end,
})
lang.script('CLI_CHECK_PROGRESS')
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
--!include print
--!include setmetatable
local mt = { inherited = 1 }
mt.__index = mt
local obj = setmetatable({}, mt)
---@type string
local value = <?obj.inherited?>
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
--!include print
---@type fun<T, MT>(object: T, metatable: MT): T & MT['__index']
local function setmetatable(object, metatable) end
local mt = { nested = { inherited = 1 } }
mt.__index = mt
local obj = setmetatable({}, mt)
---@type string
local value = <?obj.nested.inherited?>
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
--!include print
local t = { foo = 1 }
print(t.foo)
]], {})

expectDiagnostics([[
--!include print
local t = {}
t.bar = 1
print(t.bar)
]], {})

expectDiagnostics([[
--!include print
---@param t table
local function f(t)
    print(t.bar)
end
f({})
]], {})

expectDiagnostics([[
--!include print
local t = { foo = 1 }
print(t.<?bar?>)
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
--!include print
local t = {}
t.foo = 1
print(t.<?bar?>)
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
--!include print
local t = {}
local function write(key)
    t[key] = { C = 1 }
end
print(t.<?C?>)
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
--!include setmetatable
local t = setmetatable({ a = 1 }, {
    __index = function(self, key) return 42 end,
})
---@type string
local value = <?t.a?>
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
--!include setmetatable
local t = setmetatable({}, {
    __index = function(self, key) return 42 end,
})
---@type string
local value = <?t.anything?>
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
local t = {}
t.a.b = 1
---@type string
local value = t.a.b
]], {}, nil, 'type-assign-mismatch')

expectDiagnostics([[
local t = { a = {} }
t.a.b = 1
---@type string
local value = <?t.a.b?>
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
--!include print
--!include setmetatable
---@class C
local builder = { switch = 1 }

function builder:get()
    print(self.<?extra?>)
end

---@class C
local instance = setmetatable({ extra = true }, { __index = builder })

print(instance.extra)
print(builder:get())
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@class AliasedState
---@field environment string
local state = {}
local alias = state
Consume(alias.environment)
Consume(alias.<?typo?>)
alias = {}
Consume(alias.<?environment?>)
]], { 'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@class Environment
---@field item integer
local env = {}
env.alias = env
Consume(env.alias.item)
Consume(env.alias.<?later?>)
env.later = 1

env.alias = {}
Consume(env.alias.<?item?>)
]], { 'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
--!include setmetatable
local prototype = {}
prototype.__index = prototype
function prototype.new()
    return setmetatable({ items = {} }, prototype)
end
function prototype:first()
    local items = self.items
    return items[1]
end
Consume(prototype.<?items?>)
local plain = {}
function plain:read()
    return self.<?missing?>
end
---@class Declared
local declared = {}
declared.__index = declared
function declared:read()
    return self.<?missing?>
end
]], { 'type-undefined-field', 'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local function collect(n)
    local rows = {}
    for i = 1, n do
        rows[i] = { id = i }
    end
    return rows
end
local function first(n)
    local rows = collect(n)
    local item = rows[n]
    return item.id
end
local empty = {}
local missing = empty[1]
Consume(<?missing?>.id)
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local owner = { methods = {} }
function owner.methods:read()
    return self.value
end
local prototype = {}
prototype.__index = prototype
function prototype:reset()
    self.items = {}
end
function prototype:first()
    local items = self.items
    return items[1]
end
function prototype:clear()
    self.items = nil
    local cleared = self.items
    return <?cleared?>[1]
end
---@class Declared
---@field items? string[]
local declared = {}
declared.__index = declared
function declared:first()
    return <?self.items?>[1]
end
]], { 'type-need-check-nil', 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@class Owner
---@field links table
local prototype = {}

---@return table
function prototype:eachLink()
    return self.links
end

---@return table
function prototype:wrong()
    return <?self.missing?>
end
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
--!include setmetatable
---@class Prototype
local Prototype = {}
Prototype.__index = Prototype

---@class Instance: Prototype
---@field value integer

---@param self Instance
function Prototype.get(self)
    return self.value
end

---@type Instance
local instance = setmetatable({ value = 1 }, Prototype)
instance:get()
Prototype.get(instance)
---@type Prototype
local prototype = Prototype
Prototype.get(<?prototype?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@class Prototype
local Prototype = {}

---@class Instance: Prototype
---@field value integer

---@param self Instance
function Prototype.get(self)
    Consume(self.<?missing?>)
    return self.value
end

Consume(Prototype.<?value?>)
]], { 'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@class Prototype
local prototype = {}

---@class Receiver
---@field callbacks table<string, function>

---@param self Receiver
function prototype:register(name, callback)
    self.callbacks[name] = callback
    self.<?missing?>[name] = callback
end
Consume(prototype.<?callbacks?>)
]], { 'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@class Prototype
local prototype = {}

---@class Receiver
---@field value integer

---@param self Receiver
---@param value string
---@return integer
function prototype:read(value)
    return self.value
end

prototype:read('ok')
prototype:read(<?1?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

local nilFieldOldCase = [[
--!include print
local t = nil
print(t.bar)
]]
expectDiagnostics(nilFieldOldCase, {}, nil, 'type-undefined-field')
expectDiagnostics(nilFieldOldCase, { 'type-need-check-nil' }, nil, 'type-need-check-nil')

expectDiagnostics([[
---@class Entry
---@field name string

---@type fun(): (Entry?, Entry?)
local iterate
for first, second in iterate do
    Consume(first.name, <?second?>.name)
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
--!include pairslib
---@param mark table
---@param key string
local function check(mark, key)
    if mark[key] then
        return
    end
    mark[key] = true
    for _, value in ipairs({ 1, 2 }) do
        if value == 3 then
            mark[key] = nil
            return
        end
    end
    mark[key] = nil
    return mark[key]
end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
--!include print
---@class C
---@field foo number
local C = {}

---@param c C
local function f(c)
    print(c.foo)
end
f(C)
]], {})

expectDiagnostics([[
--!include print
---@class C
---@field foo number
local C = {}

---@param c C
local function f(c)
    print(c.<?bar?>)
end
f(C)
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
--!include print
local t = {}
print(t:m())
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
--!include print
local t = {}
function t:m()
end
print(t:m())
]], {})

expectDiagnostics([[
--!include print
local function f(k)
    local t = {}
    t[k] = 1
    print(t.foo)
end
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
--!include print
---@type fun(...): table & { n: integer }
local pack

local t = pack(1, 2)
print(t.n)
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
--!include print
local function f() return {} end
local t = f()
t.foo = 1
print(t.foo)
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
---@param flag boolean
---@param key string
local function build(flag, key)
    local options = {}
    Consume(options.<?enabled?>)
    if flag then
        options.enabled = true
        options.empty = nil
        options.external = Fetch()
    end
    options.removed = true
    options.removed = nil
    options[#options + 1] = 1
    options[key] = 1
    return options
end

---@type boolean
local flag
---@type string
local key
local options = build(flag, key)
Consume(options.enabled, options.external, options.<?enabeld?>, options.<?removed?>, options.<?empty?>)
options.enabled = nil
Consume(options.<?enabled?>)
]], {
    'type-undefined-field', 'type-undefined-field', 'type-undefined-field', 'type-undefined-field', 'type-undefined-field',
}, nil, 'type-undefined-field', true)

expectDiagnostics([[
--!include print
local function f(k)
    local t = {}
    t[k] = 1
    local u = t
    print(u.foo)
end
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
--!include print
local function f(k, cond)
    local t = {}
    t[k] = { C = 1 }
    local u = cond and t or {}
    print(u.C)
end
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
--!include print
---@generic T
---@param ... T
---@return T & { n: integer }
local function pack(...) end

local t = pack(1, 2)
print(t.n)
print(t.zzz)
]], { 'type-undefined-field' }, nil, 'type-undefined-field')

expectDiagnostics([[
--!include print
local t = {}
local w = t[1]
print(w:match('x'))
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
--!include print
local t = {}
t[1] = 'a'
local w = t[1]
---@type integer
local n = w
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch')

expectDiagnostics([[
--!include print
---@param src any
local function f(src)
    if src.type == 'getfield' and src.field then
        print(src.field)
    elseif src.type == 'getmethod' and src.method then
        print(src.method)
    end
end
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
--!include print
local function f() end

local a, b = f()
print(b.x)
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
--!include print
local mod = require 'unknown_mod'
local a, b = mod.call()
print(b.x)
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
--!include print
---@class C
---@field name string

---@type C
local c
print(c.age)
]], { 'type-undefined-field' }, nil, 'type-undefined-field')

expectDiagnostics([[
---@class ParentEvents
---@field on fun(self: self, name: string)
---@field on fun(self: self, name: string, extra: boolean)
local Parent = {}

---@class ChildEvents: ParentEvents
---@field on fun(self: ChildEvents, name: 'load')
local Child = {}

function Child:on(...)
    Parent.on(self, ...)
end

---@class OtherEvents
local Other = {}
Parent.on(<?Other?>, 'test')
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@class ParentHandler
---@field handle fun(self: self, arg: string)
---@field value string

---@class ChildHandler: ParentHandler
---@field value integer
---@param parent ParentHandler
local function use(parent) end
---@type ChildHandler
local child
use(<?child?>)

---@param callback fun(self: ParentHandler, arg: string)
local function observe(callback) end
---@type fun(self: ChildHandler, arg: string)
local callback
observe(<?callback?>)
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include setmetatable
local data = {}
local function protect(t)
    return setmetatable({}, { __index = t })
end
data.keys = { field = 1 }
local proxy = protect(data)
return proxy.keys.field, proxy.<?typo?>
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
--!include setmetatable
local Methods = {}
local mt = { __index = Methods }
function Methods:read()
    return self.values[1]
end
local obj = setmetatable({ values = { 1 } }, mt)
return obj:read(), Methods.<?values?>
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local Proto = {}
local meta = { ['__index'] = Proto }
function Proto:get()
    return self.data
end
do
    local Proto = {}
    function Proto:get()
        return self.<?data?>
    end
end
---@class NamedProto
local Named = {}
local namedMeta = { __index = Named }
function Named:get()
    return self.<?data?>
end
]], { 'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@class Box<T>
---@field package items table
local Box = {}

function Box:read()
    return self.items, self.<?itmes?>
end
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@class Box
local Box = {}

function Box:init()
    self.item = 1
end

function Box:read()
    return self.item, self.<?itme?>
end
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@generic T
---@param value T
---@return T
local function wrap(value) return value end

---@class Box
local box = wrap {}
box.item = nil

---@class Box
local other = wrap {}
other.extra = true

function box.read()
    return box.item, box.<?itme?>, box.<?extra?>
end

function box.init()
    box.item = 1
end
]], { 'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@class Box
---@field items table
local box = {}
Consume(box.<?other?>)
box = {}
box.other = 2
return box.<?items?>
]], { 'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
--!include print
local function g()
    return 1
end

local i, j = g()
print(j.y)
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
---@generic T: number
---@param first T
---@param ... T
local function consume(first, ...) end

consume(1, 2)
consume(1, <?'bad'?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@class Box<T>
local Box = {}

---@param item T
---@return T
function Box:accept(item)
    return item
end

---@generic T: number
---@param item T
function Box:independent(item) end

---@overload fun(item: T): T
function Box:overloaded(item) end

---@param item string
local function stringOnly(item) end

---@type Box<string>
local strings
---@type Box<integer>
local integers
stringOnly(strings:accept('ok'))
integers:accept(1)
strings:accept(<?1?>)
integers:accept(<?'wrong'?>)
stringOnly(<?integers:accept(1)?>)
strings:independent(2)
strings:independent(<?'wrong'?>)
stringOnly(strings:overloaded('ok'))
strings:overloaded(<?1?>)
]], {
    'type-param-mismatch',
    'type-param-mismatch',
    'type-param-mismatch',
    'type-param-mismatch',
    'type-param-mismatch',
}, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@class Handle*
---@field name string
local Handle = {}

---@type Handle*?
local handle
---@type <?Handle?>
local wrong
]], { 'cats-undefined-name' }, nil, 'cats-undefined-name', true)

expectDiagnostics([[
local config = {}
---@type Settings.Mode
config.mode = 'fast'
---@enum (key) Settings.Mode
config.modes = { fast = 1 }
---@type <?Settings.Mdoe?>
local wrong
]], { 'cats-undefined-name' }, nil, 'cats-undefined-name', true)

expectDiagnostics([[
---@param key string?
local function check(key)
    local target = {}
    target[key:upper()] = true
end
check('a')
]], { 'type-need-check-nil' })

expectDiagnostics([[
--!include print
---@param key string?
local function check(key)
    local target = {}
    target[<?key?>:upper()] = true
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
--!include print
---@class shortCircuitValue
---@field finish integer
---@param x shortCircuitValue?
local function check(x)
    return <?x?>.finish
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@param object { read: fun() }?
---@param callback (fun())?
local function check(object, callback)
    Consume(object?.read, object?['read'])
    object?:read()
    callback?()
    return <?object?>.read
end
]], { 'type-need-check-nil' }, {
    ['Lua.runtime.nonstandardSymbol'] = { '?.', '?:', '?(', '?[' },
}, 'type-need-check-nil', true)

expectDiagnostics([[
---@param object { id: integer }?
local function guarded(object)
    if not object then return end
    Consume(function ()
        return object.id
    end)
    return function ()
        return function ()
            return object.id
        end
    end
end

---@param object { id: integer }?
local function early(object)
    local read = function ()
        return <?object?>.id
    end
    if not object then return end
    return read
end

---@param object { id: integer }?
local function mutable(object)
    if not object then return end
    local read = function ()
        return <?object?>.id
    end
    object = nil
    return read
end

---@param object { id: integer }?
local function casted(object)
    if not object then return end
    return function ()
        ---@cast object +nil
        return <?object?>.id
    end
end
]], {
    'type-need-check-nil', 'type-need-check-nil', 'type-need-check-nil',
}, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local recurse
recurse = function (stop)
    if not stop then
        recurse(true)
    end
end
recurse(false)

local replaceable
replaceable = function ()
    <?replaceable?>()
end
local callback = replaceable
local other
other, replaceable = true
callback()

local later
local function early()
    <?later?>()
end
early()
later = function () end
]], { 'type-need-check-nil', 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@param value { id: integer }?
local function check(value)
    local function clear()
        value = nil
    end
    ---@cast value -nil
    Consume(value.id, clear(), <?value?>.id)
    Consume(<?value?>.id)
end
]], { 'type-need-check-nil', 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local relay
local callback
local function read()
    callback()
end
relay = function()
    read()
end
callback = function () end
Consume(relay)

local early
local function escaped()
    early()
end
Consume(escaped)
early = function () end

local maybe
local function conditional()
    <?maybe?>()
end
if Flag then
    maybe = function () end
end
conditional()

local cleared
local function delayed()
    <?cleared?>()
end
cleared = function () end
Consume(delayed)
cleared = nil

local unknown
local function untracked()
    <?unknown?>()
end
local methods = {}
function methods.run()
    untracked()
end
methods.run()
unknown = function () end
untracked()

local exported
local function helper()
    exported()
end
exported = function () end
function methods.ready()
    helper()
end
methods.ready()

local direct
direct = function () end
Consume(function()
    direct()
end)

local nested
local function make()
    return function()
        <?nested?>()
    end
end
make()()
nested = function () end

local saved
for i = 1, 2 do
    local current
    if i == 1 then
        saved = function()
            <?current?>()
        end
    else
        current = function () end
        if saved then
            saved()
        end
    end
end

local previous
::again::
local fresh
if not previous then
    previous = function()
        <?fresh?>()
    end
    goto again
end
fresh = function () end
previous()
]], {
    'type-need-check-nil', 'type-need-check-nil', 'type-need-check-nil',
    'type-need-check-nil', 'type-need-check-nil', 'type-need-check-nil',
}, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@param value string
local function text(value) end

---@param object { value?: string }?
local function check(object)
    if object?.value then
        text(object.value)
        object.value = nil
        text(<?object.value?>)
    else
        Consume(<?object?>.value)
    end
end
check { value = 'ok' }
]], { 'type-need-check-nil', 'type-param-mismatch' }, {
    ['Lua.runtime.nonstandardSymbol'] = { '?.' },
}, nil, true)

expectDiagnostics([[
--!include print
local function f(name)
    while true do
        local parent, nextPos = name:match '^([^%.]+)()'
        if not parent then
            break
        end
        if nextPos > #name then
            break
        else
            name = name:sub(nextPos + 1)
        end
    end
end
f('a.b')
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
--!include print
---@type number?
local x
print(<?x?>.y)
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
--!include print
local x = nil
print(<?x?>.y)
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
--!include print
---@return number
local x = 1
print(x.y)
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
--!include print
local x = 1
print(x.y)
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
---@param unchecked any
---@param data unknown?
local function inspect(unchecked, data)
    unchecked.run()
    unchecked[1]()
    <?data?>.run()
    <?data?>[1]()
    if data ~= nil then
        data.run()
        data[1]()
    end
end
]], { 'type-need-check-nil', 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
--!include print
---@type any
local lm
if not lm.notest then
    lm.notest = true
end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
--!include print
---@type any
local x
print(x.y)
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
--!include print
---@generic T: table, V
---@param t T
---@return fun<V>(table: V[], i?: integer):integer, V
---@return T
---@return integer i
function ipairs(t) end

local function f(json_data)
    for _, section in ipairs(json_data) do
        return section.DOC
    end
end
f(1)
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
--!include print
---@class A
---@field type string

---@param a A?
local function f(a)
    print(<?a?>.type)
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@param value table?
local function withDefault(value)
    value = value or {}
    Consume(value.field)
    value = nil
    Consume(<?value?>.field)
end

---@param value table?
---@param replacement any
local function replace(value, replacement)
    value = value or replacement
    Consume(<?value?>.field)
end

---@param value table?
local function incompatibleDefault(value)
    value = value or false
    Consume(<?value?>.field)
end

---@param value table?
local function conditional(value)
    if flag then
        value = {}
    end
    Consume(<?value?>.field)
end
]], { 'type-need-check-nil', 'type-need-check-nil', 'type-need-check-nil', 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
--!include print
---@class N
---@field type string
---@field cate? string

---@param list N[]
local function f(list)
    for i = 1, #list do
        local c = list[i]
        if c.type == 'nil'
        or (c.type == 'global' and c.cate == 'type') then
            print(i)
        end
    end
end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
---@param index integer
local function use(index) end
---@param limit number
local function visit(limit)
    for i = 1, limit do use(i) end
    for i = 10, limit, -1 do use(i) end
    for i = 1, limit, 0.5 do use(<?i?>) end
end
return visit
]], { 'type-param-mismatch' }, { ['Lua.type.castNumberToInteger'] = false }, 'type-param-mismatch', true)

expectDiagnostics([[
---@param rows table[]
---@param nextRow? table
local function refresh(rows, nextRow)
    for i = 1, #rows do
        ---@type table?
        local row = rows[i]
        if row == nil then
            if nextRow == nil then break end
            row = nextRow
        end
        Consume(row.name)
        row = nil
        Consume(<?row?>.name)
    end
end
return refresh
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

local anyUpvalueOldCase = [[
--!include print
local param

local function f()
    if param then
        print(param.anything)
        param:anyMethod()
    end
end
]]
expectDiagnostics(anyUpvalueOldCase, {}, nil, 'type-need-check-nil')
expectDiagnostics(anyUpvalueOldCase, {}, nil, 'type-undefined-field')

expectDiagnostics([[
local cache
local function lookup()
    if not cache then
        cache = {}
    end
    Consume(cache.item)
end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
local cache
local function lookup()
    if not cache then
        cache = {}
    end
    Refresh()
    Consume(cache.item)
end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
local cache
local function lookup()
    if not cache then
        cache = {}
    end
    Consume(cache.item, Refresh(), cache.item)
end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
local cache
local function clear() cache = nil end
local function lookup()
    if not cache then
        cache = {}
    end
    Consume(cache.item, Refresh(), cache.item)
    Consume(cache.item, clear(), <?cache?>.item)
    Consume(<?cache?>.item)
end
]], { 'type-need-check-nil', 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local value
if condition then
    value = { item = 1 }
else
    value = { item = 2 }
end
Register(function ()
    Register(function ()
        Consume(value.item)
    end)
end)
]], {}, nil, 'type-need-check-nil')

do
    local nested = [[
local value
Register(function ()
    Register(function ()
        Consume(value.item)
    end)
end)
value = { item = 1 }
]]
    expectDiagnostics(nested, {}, nil, 'type-need-check-nil')
    expectDiagnostics(nested, { 'type-assumed-initialized' }, nil, 'type-assumed-initialized')
end

expectDiagnostics([[
---@class shortCircuitValue
---@field finish integer

---@param x shortCircuitValue?
local function check(x)
    return x.finish
end
check(nil)
]], { 'type-need-check-nil' })

expectDiagnostics([[
---@param x { value: integer }?
local function read(x)
    if not x then
        return
    end
    local _ = x.value
    x = nil
    return <?x?>.value
end
read(nil)
]], { 'type-need-check-nil' })

expectDiagnostics([[
---@param items integer[]?
local function read(items)
    return <?items?>[1]
end
read(nil)
]], { 'type-need-check-nil' })

expectDiagnostics([[
---@param items integer[]?
local function read(items)
    if not items then
        return
    end
    return items[1]
end
read(nil)
]], {})

expectDiagnostics([[
---@class N
---@field type string

---@param list N[]
local function check(list)
    for i = 1, #list do
        local item = list[i]
        Consume(item.type)
    end
end
---@type N[]
local list = {}
check(list)
]], {})

expectDiagnostics([[
---@param items integer[]?
local function read(items)
    if items == nil then
        items = { 1 }
    end
    return items[1]
end
read(nil)
]], {})

expectDiagnostics([[
---@param items integer[]?
---@param default integer[]?
local function read(items, default)
    if items == nil then
        items = default
    end
    return <?items?>[1]
end
read(nil, nil)
]], { 'type-need-check-nil' })

expectDiagnostics([[
---@param item { value: integer }?
local function read(item)
    return item and item.value
end
read(nil)
]], {})

expectDiagnostics([[
---@param item { value: integer }?
local function read(item)
    if item == nil or item.value ~= 1 then
        return
    end
    return item.value
end
read(nil)
]], {})

expectDiagnostics([[
---@param near { type: string }?
local function read(near)
    if not near or near.type ~= 'string' then
        return
    end
    return near.type
end
read(nil)
]], {})

expectDiagnostics([[
---@class GuardedRecord
---@field tag integer
---@field value integer
---@param item GuardedRecord?
local function read(item)
    if not item then
        return
    end
    if item.tag == 1 then
        ---@cast item GuardedRecord
        return item.value
    end
    return
end
read(nil)
]], {})

expectDiagnostics([[
---@param item { a?: boolean, b?: boolean, value: integer }?
local function read(item)
    if not item then
        return
    end
    if item.a then
        return
    end
    if item.b then
        return
    end
    return item.value
end
read(nil)
]], {})

expectDiagnostics([[
---@type { value: integer }?
local item
local function read()
    if not item then
        return
    end
    return item.value
end
read()
]], {})

expectDiagnostics([[
---@type { restart: fun() }?
local delayTimer

local function restartTimer()
    if not delayTimer then
        return
    end
    delayTimer:restart()
end
restartTimer()
]], {})

expectDiagnostics([[
---@param marks table
---@param key string
local function clear(marks, key)
    marks[key] = nil
    return marks[key]
end
clear({}, 'test')
]], {})

expectDiagnostics([[
---@param ready boolean
---@return { value: integer }?, boolean?
local function query(ready)
    if ready then
        return { value = 1 }, true
    end
    return nil, nil
end
local item, flag = query(true)
if flag then
    local _ = <?item?>.value
end
if not item then
    return
end
if flag then
    return item.value
end
return item.value
]], { 'type-need-check-nil' })

expectDiagnostics([[
---@type number?
local x
Consume(x.y)
]], { 'type-need-check-nil', 'type-not-indexable' })

expectDiagnostics([[
local x = nil
Consume(x.y)
]], { 'type-need-check-nil' })

expectDiagnostics([[
local x = 1
Consume(x.y)
]], { 'type-not-indexable' })

expectDiagnostics([[
local value
local result = <?value?>.field
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@type any
local x
Consume(x.y)
]], {})

expectDiagnostics([[
---@class A
---@field type string

---@param a A?
local function f(a)
    Consume(a.type)
end
f(nil)
]], { 'type-need-check-nil' })

expectDiagnostics([[
local param

local function f()
    if param then
        Consume(param.anything)
        param:anyMethod()
    end
end
f()
]], {})

expectDiagnostics([[
local function f(name)
    while true do
        local parent, nextPos = name:match '^([^%.]+)()'
        if not parent then
            break
        end
        if nextPos > #name then
            break
        else
            name = name:sub(nextPos + 1)
        end
    end
end
f('a.b')
]], {})

expectDiagnostics([[
---@type string
local flag = <?not Missing()?>
---@type integer
local compare = <?42 == Missing()?>
Consume(flag, compare)
]], { 'type-assign-mismatch', 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
---@return never
local function terminate() end
---@type string
local left = terminate() == 1
---@type string
local right = 1 < terminate()
Consume(left, right)
]], {}, nil, 'type-assign-mismatch')

local returnLevels = assert(expectDiagnostics([[
---@generic V
---@param items V[]
---@return fun(state: V[], control?: integer): integer, V
---@return V[]
---@return integer
local function iterate(items) <??>end

---@param json_data { DOC: string }[]
local function f(json_data)
    for _, section in iterate(json_data) do
        return section.DOC
    end<??>
end
f({})
]], { 'missing-return', 'implicit-return' }, nil, nil, true))
lt.assertEquals(returnLevels[1].level, ls.spec.DiagnosticSeverity.Warning)
lt.assertEquals(returnLevels[2].level, ls.spec.DiagnosticSeverity.Hint)

expectDiagnostics([[
---@return number
local function declared()
<??>end
local function inferred(condition)
    if condition then
        return declared()
    end
end
Consume(inferred(true))
]], { 'missing-return' }, { ['Lua.diagnostics.disable'] = { 'implicit-return' } }, nil, true)

expectDiagnostics([[
---@type number
local x = 'str'
Consume(x)
]], { 'type-assign-mismatch' })

local lua55 = { ['Lua.runtime.version'] = 'Lua 5.5' }

expectDiagnostics([[
local function f(...args)
    return function ()
        return args[1]
    end
end
Consume(f)
]], {}, lua55, 'unused-vararg')

do
    local results = expectDiagnostics([[
local function f(<?...args?>)
    args = {}
    do
        local args = { 1 }
        Consume(args)
    end
end
Consume(f)
]], { 'unused-vararg' }, lua55, 'unused-vararg', true)
    lt.assertEquals(results?[1]?.tags, { ls.spec.DiagnosticTag.Unnecessary })
end

expectDiagnostics([[
--!include print
---@type number
local x = <?'str'?>
]], { 'type-assign-mismatch' }, lua55, 'type-assign-mismatch', true)

expectDiagnostics([[
--!include print
---@type number
local x = 1
]], {}, lua55, 'type-assign-mismatch')

expectDiagnostics([[
--!include print
---@type number?
local x = nil
]], {}, lua55, 'type-assign-mismatch')

expectDiagnostics([[
--!include print
---@type string
X = 1
]], { 'type-assign-mismatch' }, lua55, 'type-assign-mismatch')

expectDiagnostics([[
--!include print
---@type integer
local x = <?1.5?>
]], { 'type-assign-mismatch' }, lua55, 'type-assign-mismatch', true)

expectDiagnostics([[
--!include print
---@type number
local x
x = <?'str'?>
]], { 'type-assign-mismatch' }, lua55, 'type-assign-mismatch', true)

expectDiagnostics([[
--!include print
---@type { a: integer }
local t = <?1?>
]], { 'type-assign-mismatch' }, lua55, 'type-assign-mismatch', true)

expectDiagnostics([[
--!include print
---@param ... string
local function f(...args)
    ---@type integer
    local s = <?args[1]?>
end
]], { 'type-assign-mismatch' }, lua55, 'type-assign-mismatch', true)

expectDiagnostics([[
--!include print
---@param ... string
local function f(...args)
    ---@type string
    local ok = args[1]
end
]], {}, lua55, 'type-assign-mismatch')

expectDiagnostics([[
--!include print
---@param ... string
local function f(...args)
    ---@type string
    local n = <?args.n?>
end
]], { 'type-assign-mismatch' }, lua55, 'type-assign-mismatch', true)

expectDiagnostics([[
--!include print
---@vararg integer
local function f(...args)
    ---@type string
    local s = <?args[1]?>
end
]], { 'type-assign-mismatch' }, lua55, 'type-assign-mismatch', true)

expectDiagnostics([[
--!include print
---@class UnionAny
---@field k integer

---@type UnionAny | any
local v

---@type string
local s = v
]], {}, lua55, 'type-assign-mismatch')

expectDiagnostics([[
--!include print
---@param v string
local function strToBool(v)
    return v == 'true'
end

---@type { name: string, key: string, converter?: fun(value: string): any }[]
local vars = {
    { name = 'A', key = 'B' },
    { name = 'C', key = 'D', converter = strToBool },
}
]], {}, lua55, 'type-assign-mismatch')

expectDiagnostics([[
--!include print
---@type { a: integer, b?: integer }[]
local vars = {
    { a = 1 },
    { a = 2, b = 3 },
}
]], {}, lua55, 'type-assign-mismatch')

expectDiagnostics([[
--!include print
---@type { a: integer }[]
local vars = {
    { a = <?'str'?> },
}
]], { 'type-assign-mismatch' }, lua55, 'type-assign-mismatch', true)

expectDiagnostics([[
--!include print
---@type { a: integer, b: integer }[]
local vars = {
    <?{ a = 1 }?>,
    { a = 2, b = 3 },
}
]], { 'type-assign-mismatch' }, lua55, 'type-assign-mismatch', true)

expectDiagnostics([[
---@class Dup2
local d = <?1?>
]], { 'type-assign-mismatch' }, lua55, 'type-assign-mismatch', true)

expectDiagnostics([[
--!include print
---@class Dup
local d1 = { a = 1 }

---@class Dup
local d2 = { b = 2 }

print(d1.a, d2.b)
]], {}, lua55, 'type-assign-mismatch')

expectDiagnostics([[
---@type number
local x = 1
Consume(x)
]], {})

expectDiagnostics([[
---@type number?
local x = nil
Consume(x)
]], {})

expectDiagnostics([[
---@type string
X = 1
]], { 'type-assign-mismatch' })

expectDiagnostics([[
---@type integer
local x = 1.5
Consume(x)
]], { 'type-assign-mismatch' })

expectDiagnostics([[
---@param ... string
local function f(...args)
    ---@type integer
    local value = args[1]
    Consume(value)
end
f('text')
]], { 'type-assign-mismatch' }, {
    ['Lua.runtime.version'] = 'Lua 5.5',
}, 'type-assign-mismatch')

expectDiagnostics([[
---@param ... string
local function f(...args)
    ---@type string
    local value = args[1]
    Consume(value)
end
f('text')
]], {}, {
    ['Lua.runtime.version'] = 'Lua 5.5',
}, 'type-assign-mismatch')

expectDiagnostics([[
---@param ... string
local function f(...args)
    ---@type string
    local value = args.n
    Consume(value)
end
f('text')
]], { 'type-assign-mismatch' }, {
    ['Lua.runtime.version'] = 'Lua 5.5',
}, 'type-assign-mismatch')

expectDiagnostics([[
---@vararg integer
local function f(...args)
    ---@type string
    local value = args[1]
    Consume(value)
end
f(1)
]], { 'type-assign-mismatch' }, {
    ['Lua.runtime.version'] = 'Lua 5.5',
}, 'type-assign-mismatch')

expectDiagnostics([[
---@type number
local x
x = 'str'
Consume(x)
]], { 'type-assign-mismatch' })

expectDiagnostics([[
---@type { a: integer }
local t = 1
Consume(t)
]], { 'type-assign-mismatch' })

expectDiagnostics([[
---@type { outer: { name: string } }
local t = { outer = { name = <?1?> } }
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
---@type [string, integer]
local t = { 'ok', <?'bad'?> }
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
---@type string[]
local t = { 'ok', <?1?> }
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
---@type { [integer]: string, [string]: integer }
local t = { [1] = <?1?>, [2] = 'bad', name = 'bad' }
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
---@type { name: string } | { count: integer }
local t = <?{ name = 1, count = 'bad' }?>
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
---@class Dup
local d1 = { a = 1 }

---@class Dup
local d2 = { b = 2 }

Consume(d1.a, d2.b)
]], {})

expectDiagnostics([[
--!include print
---@overload fun(v: 1): 1
---@overload fun(v: 2): 2
local function f(v)
end
f(<?3?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@overload fun(v: 1): 1
---@overload fun(v: 2): 2
local function f(v) end

---@type 1 | 2
local value
f(value)
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include print
---@overload fun(v: 1): 1
---@overload fun(v: 2): 2
local function f(v)
end
---@type 1 | 3
local x
f(<?x?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include print
---@param s string
local function f(s) end
---@type string
local sp
f(sp == '' and '.' or sp)
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include print
---@overload fun(n: integer): string
local function read(...) end
---@param reader fun(arg: integer): string
local function decode(reader) end
decode(read)
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include print
---@overload fun(n: integer): string
local function read() end
---@param reader fun(arg: integer): string
local function decode(reader) end
decode(read)
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include print
---@type fun(): string | fun(n: number): string
local f
---@param reader fun(arg: integer): string
local function decode(reader) end
decode(f)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch')

expectDiagnostics([[
---@param s string
local function needString(s) end

---@param s? string
local function optionalString(s) end

---@type string?
local maybeString
optionalString(nil)
optionalString(maybeString)
optionalString(<?42?>)
needString(<?nil?>)
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@alias MaybeText string | nil
---@alias MaybeCount integer | nil
---@param s? string
local function optionalString(s) end
---@param text MaybeText
---@param count MaybeCount
local function check(text, count)
    optionalString(text)
    optionalString(<?count?>)
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param s string
local function needString(s) end

---@type integer
local a
needString(a .. 'x')
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
---@param n integer
local function needInt(n) end

---@type integer
local a
---@type integer
local b
needInt(a & b)
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include print
---@param s string
---@return integer
local function len(s) end

---@param v number|string
local function f(v)
    X = len(v)
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch')

expectDiagnostics([[
---@param value integer
local function number(value) end

---@param a any
---@param u unknown
---@param t truly
local function test(a, u, t)
    if a then
        number(a)
    end
    if u then
        number(u)
    end
    number(<?t?>)
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include print
---@class AnyMemberNode
---@field [integer] AnyMemberNode | any

---@param s string
local function f(s)
end

---@param o AnyMemberNode
local function g(o)
    f(o[1])
end
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
---@class NoAnyMemberNode
---@field [integer] NoAnyMemberNode

---@param s string
local function needString(s) end

---@param o NoAnyMemberNode
local function check(o)
    needString(<?o[1]?>)
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@class X
local XValue = {}

---@param x X
local function take(x) end

take(<?'Y'?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@class X
local XValue = {}

---@class Y
local YValue = {}

---@param y Y
local function take(y) end

take(<?'X'?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@class Node
local NodeValue = {}

---@class Node.Value: Node
local Value = {}

---@param n Node?
local function take(n) end

---@type string
local value
take(<?value?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@generic T: table, V
---@param t T
---@return fun<V>(table: V[], i?: integer): (integer, V)
---@return T
function ipairs(t) end

---@class Uri
---@class Item
---@field uri? Uri

---@param uri Uri
local function check(uri) end

---@param items Item[]
local function filter(items)
    for _, item in ipairs(items) do
        check(<?item.uri?>)
    end
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@generic T: table
---@param value T
local function take(value) end

take(<?1?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@generic T: false
---@param value T
local function take(value) end

take(<?true?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@generic T: table, K, V
---@param t T
---@return fun(table: table<K, V>, index?: K): (K, V)
---@return T
local function pairs(t) end

---@generic T: table, V
---@param t T
---@return fun(table: V[], index?: integer): (integer, V)
---@return T
---@return integer index
local function ipairs(t) end

local function decode(flag)
    if flag then
        return {}
    end
    return nil
end
---@type boolean
local flag
local result = decode(flag)
for key, value in pairs(<?result?>) do
    for _, entry in ipairs(value) do
    end
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@type thread
local co
---@param co thread
local function close(co) end
local m = { needClose = {} }
function m.stop()
    m.needClose[#m.needClose+1] = co
end
function m.step()
    for i = #m.needClose, 1, -1 do
        close(<?m.needClose[i]?>)
        m.needClose[i] = nil
    end
end
m.step()
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@type thread
local co
---@param co thread
local function close(co) end
---@type thread[]
local needClose = {}
local m = { needClose = needClose }
function m.stop()
    m.needClose[#m.needClose+1] = co
end
function m.step()
    for i = #m.needClose, 1, -1 do
        close(m.needClose[i])
        m.needClose[i] = nil
    end
end
m.step()
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
---@generic T
---@param value T
local function identity(value) end

identity(1)
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include print
---@return fun(): string?, string?
local function each() end

---@param s string
local function needString(s) end

for k, v in each() do
    needString(v)
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include print
---@param t table
local function need(t) end

---@param t table
---@param key string
local function f(t, key)
    if t[key] then
        return
    end
    local k = key
    need(t[k])
    need(t[key])
end
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include print
---@param t table
local function need(t) end

---@param t table
local function f(t)
    if t.a then
        return
    end
    need(t.b)
end
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include print
---@param s string
local function needString(s) end

---@type string
local s
---@type any
local u
needString(s .. u)
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include print
---@class X
local XX = {}

---@param x X
local function take(x) end

take(<?'X'?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include print
---@class Base
---@field a string
local B = {}

---@class Node: Base
---@field b string
local N = {}

---@class Node.Value: Node
local V = {}

---@param n Node?
local function take(n) end

---@type Node.Value
local v
take(v)
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
---@class Recursive
---@field callback fun(value: Recursive): Recursive

---@param value Recursive
local function consume(value) end

---@type Recursive
local value
consume(value)
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include print
---@alias uri string

---@param uri uri?
---@param key string
---@return boolean
local function check(uri, key) end

---@param u uri
local function needUri(u) end

---@return uri
local function getUri() end

local function f()
    local uri = getUri()
    if not check(uri, 'k') then
        return
    end
    needUri(uri)
end

f()
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include print
---@param x table<integer, any>
local function f(x) end
---@param x any[]
local function check(x)
    f(x)
end
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include print
---@param x table<integer, string>
local function f(x) end
---@param x number[]
local function check(x)
    f(<?x?>)
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include print
---@param x table<string, number>
local function f(x) end
---@param x string[]
local function check(x)
    f(<?x?>)
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param n number
local function wait(n) end
---@return integer
local function normalize(input) end
local function schedule(interval)
    interval = normalize(interval or 3)
    if interval < 2 then interval = 2 end
    local steps = {}
    steps[1] = function() wait(interval) end
    return steps
end
local function clear(interval)
    interval = 3
    queue(function() wait(<?interval?>) end)
    interval = nil
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param value { f: integer }
local function consume(value) end
---@type string
local key
consume(<?{ [key] = 1 }?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param value { f: integer }
local function consume(value) end
---@type any
local key
consume({ [key] = 1 })
]], {})

expectDiagnostics([[
---@param value { f: integer }
local function consume(value) end
---@type table<number, string>
local values
consume(<?values?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param value { f: integer }
local function consume(value) end
---@type table<string, integer>
local values
consume(<?values?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@type table<string, string>
local values
---@type { f: integer }
local target = <?values?>
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
---@return { f: integer }
local function produce()
    ---@type table<string, integer>
    local values
    return <?values?>
end
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
---@param value { f?: integer }
local function consume(value) end
---@type table<string, integer>
local values
consume(values)
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
---@param e string
---@param base? integer
---@return number?
local function tonumber(e, base) end

---@param code boolean|integer|nil
local function osExit(code) end

---@param v string
local function check(v)
    local code = tonumber(v) or 0
    osExit(code)
end
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include pcall
---@param chunk string | function
local function load(chunk) end

---@return string?
local function loadFile(path) end

local buf = loadFile('x')
if not buf then
    return
end
local suc, res = pcall(function ()
    return load(buf, 'name', 't')
end)
]], {}, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param chunk string | function
local function load(chunk) end

---@return string?
local function loadFile(path) end

local buf = loadFile('x')
if not buf then
    return
end
local outer = function ()
    return function ()
        return load(buf, 'name', 't')
    end
end
]], {}, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@generic K
---@param values table<K, number>
local function consume(values) end
---@param values number[]
local function check(values)
    consume(values)
end
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
---@param array number[]
local function consumeArray(array) end
---@generic K
---@param map table<K, number>
local function check(map)
    consumeArray(map)
end
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
---@param x string
local function consume(x) end

local value = 'text'
local function write()
    value = 42
end
local function read()
    consume(<?value?>)
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include print
---@param x string
local function f(x) end
---@param x string?
local function check(x)
    local result = x and f(x)
    f(<?x?>)
    return result
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include print
---@param x string
local function f(x) end
---@param x string?
---@param flag boolean
local function check(x, flag)
    return (x and flag) or f(<?x?>)
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include print
---@param x number
local function f(x) end
---@param x string?
local function check(x)
    return x and f(<?x?>)
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include print
---@param x string
local function f(x) end
---@param t { value: string? }
local function check(t)
    local result = t.value and f(t.value)
    f(<?t.value?>)
    return result
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include print
---@param x number
local function f(x)
end
f(<?'str'?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include print
---@param x number
local function f(x)
end
f(1)
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
--!include print
local t = {}
---@param x number
function t:m(self, x)
end
t:m(t, <?'str'?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
--!include print
local function f(...)
end
f(1, 'str', {})
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
---@param x table<integer, any>
local function f(x)
end
---@param x any[]
local function check(x)
    f(x)
end
check({})
]], {})

expectDiagnostics([[
---@param x number
local function f(x)
end
f('str')
]], { 'type-param-mismatch' })

expectDiagnostics([[
---@param values table<integer, string>
local function consume(values)
end
---@param values number[]
local function check(values)
    consume(<?values?>)
end
check({})
]], { 'type-param-mismatch' })

expectDiagnostics([[
---@param x string
local function f(x)
end
---@param x string?
local function check(x)
    local result = x and f(x)
    f(x)
    return result
end
check('a')
]], { 'type-param-mismatch' })

expectDiagnostics([[
--!include print
---@return number
local function f()
    return <?'str'?>
end
f()
]], { 'type-return-mismatch' }, nil, nil, true)

expectDiagnostics([[
---@return string
local function f()
    return {}
end
f()
]], { 'type-return-mismatch' })

expectDiagnostics([[
---@param branch boolean
---@return string
local function outer(branch)
    local function inner()
        return 42
    end
    if branch then
        return <?false?>
    else
        do
            return <?42?>
        end
    end
end
]], { 'type-return-mismatch', 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
---@param branch boolean
---@return string
local function outer(branch)
    while branch do
        return <?false?>
    end
    local function inner()
        return 42
    end
    return 'ok'
end
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
local guide = {}
---@return (string|number|boolean)?
function guide.getKeyName()
    return true
end
---@return string?
local function wrapper()
    return <?guide.getKeyName()?>
end
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
local function log(msg) end

---@param value integer?
---@return { f: integer }
local function make(value)
    if not value then
        log('miss')
    end
    return { f = <?value?> }
end
make(1)
]], { 'type-return-mismatch' }, nil, nil, true)

expectDiagnostics([[
---@param log any
---@param value integer?
---@return { f: integer }
local function make(value, log)
    if not value then
        log('miss')
    end
    return { f = <?value?> }
end
make(1, nil)
]], { 'type-return-mismatch' }, nil, nil, true)

expectDiagnostics([[
---@return never
local function fatal(msg) end

local function ok(msg) end

---@param callback fun(msg: any)
---@param value integer?
---@return { f: integer }
local function make(value, callback)
    if not value then
        callback('miss')
    end
    return { f = <?value?> }
end
make(1, fatal)
make(1, ok)
]], { 'type-return-mismatch' }, nil, nil, true)

expectDiagnostics([[
---@param value integer
---@return { f: integer }
local function make(value)
    return { f = value, extra = 'value' }
end
make(1)
]], {}, nil, 'type-return-mismatch')

expectDiagnostics([[
---@param value integer?
---@return { f?: integer }
local function make(value)
    return { f = value }
end
]], {}, nil, 'type-return-mismatch')

expectDiagnostics([[
---@param value string?
---@return { f?: integer }
local function make(value)
    return { f = <?value?> }
end
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
---@class A
---@field name string

---@return A | [A] | string | number | boolean | nil
local function g(x)
    return nil
end

---@return A | [A] | string | number | boolean | nil
local function f(source)
    local objs = {}
    objs[1] = g(source)
    return <?objs?>
end
f(1)
]], { 'type-return-mismatch' }, nil, nil, true)

expectDiagnostics([[
---@class A
---@field name string

---@return A | [A] | string | number | boolean | nil
local function g(x)
    return nil
end

---@return A | [A] | string | number | boolean | nil
local function f(source)
    local obj = {
        name = g(source),
    }
    return <?obj?>
end
f(1)
]], { 'type-return-mismatch' }, nil, nil, true)

expectDiagnostics([[
--!include print
---@return number - nil
local function f()
    return 1
end
f()
]], {})

expectDiagnostics([[
--!include print
---@return number - nil
local function f()
    return <?'str'?>
end
f()
]], { 'type-return-mismatch' }, nil, nil, true)

expectDiagnostics([[
--!include print
---@return number
---@return string
local function f()
    return 1, <?{}?>
end
f()
]], { 'type-return-mismatch' }, nil, nil, true)

expectDiagnostics([[
--!include print
---@return number
local function f()
    return 1
end
f()
]], {})

expectDiagnostics([[
---@return number
---@return string
local function f()
    return 1, 2
end
f()
]], { 'type-return-mismatch' })

expectDiagnostics([[
---@return number - nil
local function f()
    return 1
end
f()
]], {})

expectDiagnostics([[
--!include print
---@return number
local function f()
    ---@type string
    local s
    return <?s?>
end
f()
]], { 'type-return-mismatch' }, nil, nil, true)

expectDiagnostics([[
--!include print
---@class AnyMemberNode
---@field n AnyMemberNode | any

---@param o AnyMemberNode
---@return string
local function f(o)
    return o.n
end
f({})
]], {})

expectDiagnostics([[
--!include print
---@class NoAnyMemberNode
---@field n NoAnyMemberNode

---@param o NoAnyMemberNode
---@return string
local function f(o)
    return <?o.n?>
end
f({})
]], { 'type-return-mismatch' }, nil, nil, true)

expectDiagnostics([[
--!include print
---@class A
---@field name string

---@generic T: table
---@param t T
---@return fun<V>(table: V[], i?: integer):integer, V - nil
---@return T
---@return integer i
function ipairs(t) end

---@class D
---@field severity string

local function report(diags)
    for _, d in ipairs(diags) do
        print(d.severity)
    end
end

report({})
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
--!include print
---@class A
---@field name string

---@return A
local function g(x)
    return {
        name = 'x',
    }
end

---@return A[]
local function f(source)
    local objs = {}
    objs[1] = g(source)
    return objs
end
f(1)
]], {}, nil, 'type-return-mismatch')

expectDiagnostics([[
--!include print
---@generic T
---@param v T
---@return T & { x: number }
local function f(v)
    return v
end

---@type string
local s
local r = f(s)
local bad = r.x + 1
print(bad)
]], {}, nil, 'type-return-mismatch')

expectDiagnostics([[
--!include print
local x = 1, <?2?>
print(x)
]], { 'redundant-value' }, nil, nil, true)

expectDiagnostics([[
--!include print
local x = 1
print(x)
]], {})

expectDiagnostics([[
--!include print
local function f() end
local x = f()
print(x)
]], {})

expectDiagnostics([[
--!include print
local x, y = 1, 2
print(x, y)
]], {})

expectDiagnostics([[
local x = 1, 2
Consume(x)
]], { 'redundant-value' })

expectDiagnostics([[
local function f()
    local _ = 1
end
local x = f()
Consume(x)
]], {})

expectDiagnostics([[
local x, y = 1, 2
Consume(x, y)
]], {})

expectDiagnostics([[
<?foo?> = 1
]], { 'lowercase-global' }, nil, nil, true)

expectDiagnostics([[
---@class Engine
engine = {}
---@type Engine
<?other?> = engine
]], { 'lowercase-global' }, nil, nil, true)

expectDiagnostics([[
--!include print
local foo = 1
print(foo)
]], {})

expectDiagnostics([[
--!include print
foo = 1
print(foo)
]], { 'lowercase-global' })

expectDiagnostics([[
--!include print
foo = 1
print(foo)
]], {}, { ['Lua.diagnostics.globals'] = { 'foo' } })

expectDiagnostics([[
--!include print
foo = 1
print(foo)
]], {}, { ['Lua.diagnostics.globalsRegex'] = { '^foo$' } })

expectDiagnostics([[
local foo = 1
Consume(foo)
]], {})

expectDiagnostics([[
---@class Position
---@return Position
local function make() end
local function copy(p) return p and make() or nil end
---@param p Position
local function use(p) end
---@type Position
local a
---@type Position?
local b
use(copy(a))
use(<?copy(b)?>)
use(<?copy(nil)?>)
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@type fun()?
OnReady = create()
---@param f fun()
local function invoke(f) f() end
local function run()
    invoke(<?OnReady?>)
    local result = OnReady and invoke(OnReady)
    if not OnReady then return end
    prepare()
    invoke(OnReady)
    local function later()
        invoke(<?OnReady?>)
    end
    return later
end
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param name string
local function consume(name) return name end
consume(<?HostName?>)
consume(AllowedName)
consume(RuntimeName)
]], { 'undefined-global' }, {
    ['Lua.diagnostics.globals'] = { 'AllowedName' },
    ['Lua.diagnostics.globalsRegex'] = { '^Runtime' },
}, nil, true)

expectDiagnostics([[
---@param name string
local function consume(name) return name end
KnownName = nil
consume(<?KnownName?>)
]], { 'type-param-mismatch' }, nil, nil, true)

expectDiagnostics([[
Foo = 1
]], {})

expectDiagnostics([[
foo = 1
Consume(foo)
]], { 'lowercase-global' })

expectDiagnostics([[
foo = 1
Consume(foo)
]], {}, { ['Lua.diagnostics.globals'] = { 'foo' } })

expectDiagnostics([[
foo = 1
Consume(foo)
]], {}, { ['Lua.diagnostics.globalsRegex'] = { '^foo$' } })

local anyStatusGlobalElement = { ['Lua.diagnostics.neededFileStatus'] = { ['global-element'] = 'Any' } }

expectDiagnostics([[
---@meta _
host_path = ''
local function declaration(...)
    return 1
end
---@param dt number
function host_tick(dt) end
host_tick(<?false?>)
]], { 'type-param-mismatch' }, anyStatusGlobalElement, nil, true)

expectDiagnostics([[
---@meta
local <?unused?> = 1
local function declared(...) end
]], { 'unused-local' }, nil, nil, true)

expectDiagnostics([[
local function declared(...) end
]], { 'unused-function', 'unused-vararg' })

TEST_FRAME([[
host_tick = function(dt) end
host_tock = function(dt) end
]], function (_, uri, scope)
    local source = scope.uri / 'host-api.lua'
    local file <close> = ls.file.setServerText(source, '')
    local function check(code, count)
        if code then
            file:setServerText(code)
            assert(scope:awaitSnapshot(source))
        else
            scope.vm:publish(source, nil)
            scope.vm:flushPublications()
        end
        local found = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'global-element' or diag.code == 'lowercase-global' then
                found[diag.code] = (found[diag.code] or 0) + 1
                if count == 1 then
                    lt.assertEquals(diag.start, #'host_tick = function(dt) end\n')
                end
            end
        end
        lt.assertEquals(found['global-element'], count, code)
        lt.assertEquals(found['lowercase-global'], count, code)
    end
    check('function host_tick(dt) end', 2)
    check('---@meta\n---@param dt number\nfunction host_tick(dt) end', 1)
    check('---@meta host\nfunction host_tick(dt) end', 1)
    check('---@meta host\nlocal host_tick\nhost_tick = 1', 2)
    check('---@meta\nlocal _ENV = {}\nhost_tick = 1', 2)
    check('---@meta\nlocal _ENV = _ENV\nhost_tick = 1', 1)
    check('---@meta\n_ENV = {}\nhost_tick = 1', 2)
    check('---@meta\nhost_tick.method = true', 2)
    check('---@meta\nlocal api = {}\napi.host_tick = 1', 2)
    check('---@meta\n_ENV.host_tick = function(dt) end', 1)
    check('---@meta\nlocal _ENV = {}\n_ENV.host_tick = function(dt) end', 2)
    check('---@meta\n_G = _ENV\n_G.host_tick = function(dt) end', 1)
    check('---@meta\nlocal api = _ENV\napi.host_tick = 1', 1)
    check('---@meta\nlocal _G = {}\n_G.host_tick = function(dt) end', 2)
    check('---@meta\nhost_tick = 1', 1)
    check('host_tick = 1', 2)
    check('---@meta _\n---@type fun(dt: number)\nhost_tick = nil', 1)
    check(nil, 2)
end, anyStatusGlobalElement)

expectDiagnostics([[
--!include print
local x = 123
x = 321
<?Y?> = "global"
<?z?> = "global"
]], { 'global-element', 'global-element' }, anyStatusGlobalElement, 'global-element', true)

expectDiagnostics([[
--!include print
local function test1()
    print()
end
test1()
]], {}, anyStatusGlobalElement)

expectDiagnostics([[
<?global2?> = "not allowed"
<?GLOBAL3?> = "not allowed"
]], { 'global-element', 'global-element' }, anyStatusGlobalElement, 'global-element', true)

expectDiagnostics([[
<?REPEATED?> = 1
<?REPEATED?> = 2
]], { 'global-element', 'global-element' }, anyStatusGlobalElement, 'global-element', true)

expectDiagnostics([[
--!include print
GLOBAL1 = "allowed"
GLOBAL2 = "allowed"
GLOBAL3 = "allowed"
]], {}, {
    ['Lua.diagnostics.neededFileStatus'] = { ['global-element'] = 'Any' },
    ['Lua.diagnostics.globals']           = { 'GLOBAL1', 'GLOBAL2', 'GLOBAL3' },
}, 'global-element')

expectDiagnostics([[
--!include print
FOO_bar = 1
<?bar?> = 2
]], { 'global-element' }, {
    ['Lua.diagnostics.neededFileStatus'] = { ['global-element'] = 'Any' },
    ['Lua.diagnostics.globalsRegex']     = { '^FOO_' },
}, 'global-element', true)

expectDiagnostics([[
--!include print
<?foo?> = 1
]], { 'global-element' }, anyStatusGlobalElement, 'global-element', true)

expectDiagnostics([[
Y = 1
]], { 'global-element' }, anyStatusGlobalElement)

expectDiagnostics([[
local x = 123
Consume(x)
]], {}, anyStatusGlobalElement)

expectDiagnostics([[
GLOBAL1 = 1
GLOBAL2 = 1
]], {}, {
    ['Lua.diagnostics.neededFileStatus'] = { ['global-element'] = 'Any' },
    ['Lua.diagnostics.globals']           = { 'GLOBAL1', 'GLOBAL2' },
})

expectDiagnostics([[
FOO_bar = 1
bar = 2
]], { 'lowercase-global', 'global-element' }, {
    ['Lua.diagnostics.neededFileStatus'] = { ['global-element'] = 'Any' },
    ['Lua.diagnostics.globalsRegex']     = { '^FOO_' },
})

expectDiagnostics([[
local r = 1
local s = -100
for i = -r, 1 do Consume(i) end
for i = s, 1, 1 do Consume(i) end
s = 2
for i = <?s, 1?> do Consume(i) end
for i = <?#items, 1?> do Consume(i) end
for lane = -1, 1 do Consume(lane) end
for lane = (-1), 1, 1 do Consume(lane) end
for lane = -1, -3, -1 do Consume(lane) end
for lane = <?-1, (-3)?> do Consume(lane) end
]], { 'count-down-loop', 'count-down-loop', 'count-down-loop' }, nil, 'count-down-loop', true)

expectDiagnostics([[
--!include print
for i = <?10, 1?> do
    print(i)
end
]], { 'count-down-loop' }, nil, nil, true)

expectDiagnostics([[
--!include print
for i = 1, 10 do
    print(i)
end
]], {})

expectDiagnostics([[
--!include print
for i = <?10, 1, 1?> do
    print(i)
end
]], { 'count-down-loop' }, nil, nil, true)

expectDiagnostics([[
--!include print
for i = 10, 1, -1 do
    print(i)
end
]], {})

expectDiagnostics([[
--!include print
for i = 1, 10, 2 do
    print(i)
end
]], {})

expectDiagnostics([[
local <?x?> <close>
]], { 'close-non-object' }, nil, 'close-non-object', true)

expectDiagnostics([[
--!include print
local x <close> = 1
]], {}, nil, 'close-non-object')

local anyStatusGlobalDoc = { ['Lua.diagnostics.neededFileStatus'] = { ['cats-missing-global'] = 'Any' } }

expectDiagnostics([[
---@meta _
---停止读取
function Stop() end
---带参数和返回值
function Echo(<?arg?>)
    return <?arg?>
end
]], { 'cats-missing-global', 'cats-missing-global' }, anyStatusGlobalDoc, 'cats-missing-global', true)

expectDiagnostics([[
---Description
function Documented() end
---Detached

<?function Detached() end?>
---Actual description
function DocumentedAgain() end ---Trailing
<?function Next() end?>
]], { 'cats-missing-global', 'cats-missing-global' }, anyStatusGlobalDoc, 'cats-missing-global', true)

expectDiagnostics([[
<?function F()
end?>
]], { 'cats-missing-global' }, anyStatusGlobalDoc, 'cats-missing-global', true)

expectDiagnostics([[
--!include print
---@comment
function F()
end
]], { 'cats-missing-global' }, anyStatusGlobalDoc)

expectDiagnostics([[
--!include print
function F(<?p?>)
end
]], { 'cats-missing-global' }, anyStatusGlobalDoc, nil, true)

expectDiagnostics([[
--!include print
---@param p any
function F(p)
end
]], {}, anyStatusGlobalDoc)

expectDiagnostics([[
--!include print
function F()
    return <?0?>
end
]], { 'cats-missing-global' }, anyStatusGlobalDoc, nil, true)

expectDiagnostics([[
--!include print
---@return integer
function F()
    return 0
end
]], {}, anyStatusGlobalDoc)

expectDiagnostics([[
---@return ...[integer, string] | nil
function F()
    return 1, 'ok'
end
]], {}, anyStatusGlobalDoc, 'cats-missing-global')

expectDiagnostics([[
---@return ...[integer, 'spread'] | nil
function F()
    return 1, 'spread', <?false?>
end
]], { 'cats-missing-global' }, anyStatusGlobalDoc, 'cats-missing-global', true)

expectDiagnostics([[
--!include print
---@param p any
---@return integer
function F(p)
    return p
end
]], {}, anyStatusGlobalDoc)

expectDiagnostics([[
--!include print
local function F()
end
F()
]], {}, anyStatusGlobalDoc, 'cats-missing-global')

expectDiagnostics([[
local function F()
    local _ = 1
end
F()
]], {}, anyStatusGlobalDoc)

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

<?f()?>
]], { 'discard-returns' }, nil, nil, true)

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

X = f()
]], {})

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

local x = f()
Consume(x)
]], {})

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

local x = f()
]], {}, nil, 'discard-returns')

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

return f()
]], {})

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

do
    <?f()?>
end
]], { 'discard-returns' }, nil, nil, true)

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

if 1 == 1 then
    <?f()?>
end
]], { 'discard-returns' }, nil, nil, true)

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

if f() then
end
]], {}, nil, 'discard-returns')

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

while f() do
end
]], {}, nil, 'discard-returns')

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

repeat
until f()
]], {}, nil, 'discard-returns')

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

for i = 1, f() do
end
]], {}, nil, 'discard-returns')

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

if f() then
    local _ = 1
end
]], {})

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

while f() do
    local _ = 1
end
]], {})

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

repeat
    local _ = 1
until f()
]], {})

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

for i = 1, f() do
    local _ = 1
end
]], {})

expectDiagnostics([[
---@nodiscard
local function f()
    return 1
end

local function g(cb)
    cb()
end

g(function ()
    <?f()?>
end)
]], { 'discard-returns' }, nil, nil, true)

expectDiagnostics([[
local function f()
    return 1
end

f()
]], {})

expectDiagnostics([[
---@generic T: table
---@param result table
---@param sample T
---@return T
local function copy(result, sample)
    for k, v in pairs(sample) do
        result[k] = v
    end
    return result
end
---@generic T: table
---@param sample T
---@return T
local function wrong(sample, empty)
    if empty then
        return <?nil?>
    end
    return <?123?>
end
---@generic F: function
---@param fn F
---@return F
local function wrap(fn)
    return function (...) return fn(...) end
end
---@param id integer
---@return integer
local function get(id) return id end
local wrapped = wrap(get)
local item = copy({}, { id = 42 })
---@return string
local function checkResult()
    return <?wrapped(item.id)?>
end
---@return string
local function checkField()
    return <?item.id?>
end
]], { 'type-return-mismatch', 'type-return-mismatch', 'type-return-mismatch', 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
---@enum Kind
local kind = { Full = 'full', Unchanged = 'unchanged' }
---@class Report
---@field kind 'full'
---@field resultId? string
---@class RelatedReport: Report
---@field related? string[]
---@return RelatedReport
local function report()
    return { kind = kind.Full, resultId = '1' }
end
---@return RelatedReport
local function wrong()
    return { kind = <?kind.Unchanged?>, resultId = '1' }
end
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

local anyStatusAwait = { ['Lua.diagnostics.neededFileStatus'] = { ['await-in-sync'] = 'Any' } }

expectDiagnostics([[
---@alias OnEvent async fun()
---@param callback OnEvent
local function register(callback) end
---@type async fun()
local wait
register(function ()
    wait()
    local function sync()
        <?wait?>()
    end
end)
]], { 'await-in-sync' }, anyStatusAwait, 'await-in-sync', true)

expectDiagnostics([[
---@type async fun()
local awaitWork
local function syncFunction()
    ---@async
    Register(function ()
        awaitWork()
        Register(function ()
            <?awaitWork?>()
        end)
    end)
end
]], { 'await-in-sync' }, anyStatusAwait, 'await-in-sync', true)

expectDiagnostics([[
---@type async fun()
local awaitWork
local chain = Chain
    ---@async
    : register(function ()
        awaitWork()
    end)
    : register(function ()
        <?awaitWork?>()
    end)
]], { 'await-in-sync' }, anyStatusAwait, 'await-in-sync', true)

expectDiagnostics([[
---@type async fun()
local awaitWork

---@async
return function ()
    awaitWork()
    Register(function ()
        <?awaitWork?>()
    end)
end
]], { 'await-in-sync' }, anyStatusAwait, 'await-in-sync', true)

expectDiagnostics([[
---@async
local function asyncFunction()
    local _ = 1
end

local function syncFunction()
    asyncFunction()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
---@async
local function asyncFunction()
    local _ = 1
end

---@async
local function syncFunction()
    asyncFunction()
end
syncFunction()
]], {}, anyStatusAwait)

expectDiagnostics([[
---@async
function globalAsync()
    local _ = 1
end

local function syncFunction()
    globalAsync()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
---@async
local function asyncFunction()
    local _ = 1
end
asyncFunction()
]], {}, anyStatusAwait)

expectDiagnostics([[
---@type async fun()
local f

local function syncFunction()
    f()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
---@type async fun()
local f

---@async
local function syncFunction()
    f()
end
syncFunction()
]], {}, anyStatusAwait)

expectDiagnostics([[
local t = {}

---@async
function t.method()
end

local function syncFunction()
    t.method()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
local t = {}

---@async
function t:method()
end

local function syncFunction()
    t:method()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
local function f()
    local _ = 1
end

local function syncFunction()
    f()
end
syncFunction()
]], {}, anyStatusAwait)

expectDiagnostics([[
---@async
local function asyncFunction()
    local _ = 1
end

local function syncFunction()
    local x = asyncFunction()
    Consume(x)
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
---@async
local function asyncFunction()
    asyncFunction()
end
]], {}, anyStatusAwait)

expectDiagnostics([[
---@async
local function asyncFunction()
    local _ = 1
end

local function outer()
    local function inner()
        asyncFunction()
    end
    inner()
end
outer()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
---@async
local function asyncFunction()
end

local function syncFunction()
    while true do
        ---@async
        local callback = (function ()
            asyncFunction()
        end)
    end
end
syncFunction()
]], {}, anyStatusAwait, 'await-in-sync')

expectDiagnostics([[
---@async
local function asyncFunction()
end

local parser = (function ()
    while true do
        ---@async
        local callback = (function (len)
            asyncFunction()
        end)
    end
end)
]], {}, anyStatusAwait, 'await-in-sync')

expectDiagnostics([[
---@async
local function asyncFunction()
end

local function syncFunction()
    do
        ---@async
        local f = (function ()
            asyncFunction()
        end)
    end
    if true then
        ---@async
        local g = (function ()
            asyncFunction()
        end)
    end
    repeat
        ---@async
        local h = (function ()
            asyncFunction()
        end)
    until true
end
syncFunction()
]], {}, anyStatusAwait, 'await-in-sync')

expectDiagnostics([[
---@type async fun(ev: string)
local callback

---@param f async fun()
local function call(f)
end

local function trigger()
    call(function ()
        callback('x')
    end)
end
trigger()
]], {}, anyStatusAwait)

expectDiagnostics([[
---@type async fun(ev: string)
local callback

---@param f fun()
local function call(f)
end

local function trigger()
    call(function ()
        callback('x')
    end)
end
trigger()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
---@type async fun(ev: string)
local callback

---@param f async fun()
local function call(f)
end

local function trigger()
    call(function () ---@async
        callback('x')
    end)
end
trigger()
]], {}, anyStatusAwait)

expectDiagnostics([[
local f = function () ---@async
end

local function syncFunction()
    <?f?>()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
local f = function() end ---@async

local function syncFunction()
    <?f?>()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
---@type async fun()
local callback

local f = function () ---@async
    callback()
end

local function syncFunction()
    Consume(f)
end
syncFunction()
]], {}, anyStatusAwait)

expectDiagnostics([[
local function asyncFunction() ---@async
    asyncFunction()
end
asyncFunction()
]], {}, anyStatusAwait)

expectDiagnostics([[
---@type async fun()
local callback

local m = {}

function m.register(name, def)
    Consume(name, def)
end

m.register('initialized') {
    function (params) ---@async
        callback()
    end
}
]], {}, anyStatusAwait)

expectDiagnostics([[
---@async
local function asyncFunction()
end

local function register(options)
    Consume(options)
end

register {
    ---@async
    function ()
        asyncFunction()
    end,
    function ()
        <?asyncFunction?>()
    end
}
]], { 'await-in-sync' }, anyStatusAwait, 'await-in-sync')

expectDiagnostics([[
---@async
local function asyncFunction()
end

local target = {}
---@async
target.callback = function ()
    asyncFunction()
end

local function syncFunction()
    <?target.callback?>()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait, 'await-in-sync')

expectDiagnostics([[
local a = function () ---@async
end
local b = function () end
local c = function () end

local function syncFunction()
    a()
    b()
    c()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
local value = 1 ---@async

local function syncFunction()
    Consume(value)
end
syncFunction()
]], {}, anyStatusAwait)

expectDiagnostics([[
local holder = { run = function () end } ---@async

local function syncFunction()
    holder.run()
end
syncFunction()
]], {}, anyStatusAwait)

expectDiagnostics([[
local holder = {
    run = function () ---@async
    end,
}

local function syncFunction()
    <?holder.run?>()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
local outer = function ()
    return function () end end ---@async

local function syncFunction()
    outer()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
do
    local _ = 1
end ---@async

local function syncFunction()
    Consume(1)
end
syncFunction()
]], {}, anyStatusAwait)

expectDiagnostics([[
local function asyncLike()
    local _ = 1
end ---@async

local function syncFunction()
    <?asyncLike?>()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
local first, second = function () end, function () ---@async
    local _ = 1
end

local function syncFunction()
    first()
    <?second?>()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
local function syncFunction()
    local ignored, first, second
    ---@async
    ignored, first, second = nil, (function () end), function () end
    <?first?>()
    second()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait, 'await-in-sync')

expectDiagnostics([[
local a, b = function () end, function () end ---@async

local function syncFunction()
    a()
    <?b?>()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
local function call(f)
    return f()
end

local f = call(function () end) ---@async

local function syncFunction()
    f()
end
syncFunction()
]], {}, anyStatusAwait)

expectDiagnostics([[
local function outer() ---@async
    local function inner()
    end
    inner()
end

local function syncFunction()
    <?outer?>()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
---@overload fun(): nil
local function base() ---@async
    return nil
end

local function syncFunction()
    <?base?>()
end
syncFunction()
]], { 'await-in-sync' }, anyStatusAwait)

expectDiagnostics([[
--!include print
local _ENV = nil
<?print?>(1)
]], { 'global-in-nil-env' }, nil, nil, true)

expectDiagnostics([[
--!include print
local x = 1
print(x)
]], {})

expectDiagnostics([[
local value = {}
---@param self string
---@param start integer
function value.sub(self, start) end
value:sub(<?'wrong'?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
local _ENV = nil
Consume(1)
]], { 'global-in-nil-env' })

expectDiagnostics([[
local x = 1
Consume(x)
]], {})

expectDiagnostics([[
---@deprecated use bar instead
local function foo()
end

local function f()
    <?foo?>()
end
f()
]], { 'deprecated' }, nil, nil, true)

expectDiagnostics([[
---@deprecated
local function foo()
end

foo()
]], { 'deprecated' })

expectDiagnostics([[
local function foo()
end

foo()
]], {})

expectDiagnostics([[
local mt = {}

---@deprecated
function mt:init() end

mt.<?init?>()
]], { 'deprecated' }, nil, nil, true)

expectDiagnostics([[
--!include deprecatedmeta
---@type DeprecatedMeta
local value
value.<?old?>()
]], { 'deprecated' }, nil, nil, true)

expectDiagnostics([[
--!include deprecatedmeta
---@type DeprecatedMeta
local value
local key = 'old'
value[<?key?>]()
]], { 'deprecated' }, nil, 'deprecated', true)

-- 调用方不变，外部签名新增和撤销后都要重新查询。
TEST_FRAME([[
CheckInput('bad')
]], function (_, uri, scope)
    local file = assert(ls.file.get(uri))
    ls.file.setClientText(uri, assert(file.serverText), file.clientVersion + 1)
    local source = scope.uri / 'input.lua'
    local sourceFile <close> = ls.file.setServerText(source, 'local input = {}')
    local function mismatches()
        assert(scope:awaitSnapshot(source))
        local count = 0
        for _, item in ipairs(ls.feature.diagnostic(uri)) do
            if item.code == 'type-param-mismatch' then
                count = count + 1
            end
        end
        return count
    end
    lt.assertEquals(mismatches(), 0)
    ls.file.setServerText(source, [[
---@param value integer
function CheckInput(value) end
]])
    lt.assertEquals(mismatches(), 1)
    ls.file.setServerText(source, 'local input = {}')
    lt.assertEquals(mismatches(), 0)
end)

TEST_FRAME([[
Legacy.<?old?>()
Legacy.current()
Other.old()
]], function (catched, uri, scope)
    local source = scope.uri / 'legacy-methods.lua'
    local sourceFile <close> = ls.file.setServerText(source, [[
local Legacy = {}
---@deprecated
function Legacy.old() end
function Legacy.current() end
]])
    assert(scope:awaitSnapshot(source))
    local function deprecatedDiagnostics()
        local results = {}
        for _, item in ipairs(ls.feature.diagnostic(uri)) do
            if item.code == 'deprecated' then
                results[#results+1] = item
            end
        end
        return results
    end
    local results = deprecatedDiagnostics()
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].start, catched['?'][1][1])
    lt.assertEquals(results[1].finish, catched['?'][1][2])

    ls.file.setServerText(source, [[
local Legacy = {}
function Legacy.old() end
]])
    assert(scope:awaitSnapshot(source))
    lt.assertEquals(#deprecatedDiagnostics(), 0)
end)

expectDiagnostics([[
---@class DeprecatedField
---@deprecated
---@field old number
---@field current number

---@type DeprecatedField
local value
Consume(value.<?old?>)
Consume(value.current)
]], { 'deprecated' }, nil, nil, true)

expectDiagnostics([[
---@class DeprecatedMethod
---@deprecated
---@field run fun()

---@type DeprecatedMethod
local value
value.<?run?>()
]], { 'deprecated' }, nil, nil, true)

expectDiagnostics([[
---@deprecated
---@field old number
local value = {}
Consume(value.old)
]], {}, nil, 'deprecated')

do
    local diagnostics = expectDiagnostics([[
---@class FirstClass
local first = {}
---@param value string
local function take(value) end
take(<?first?>)
---@type string
local assigned = <?first?>
Consume(assigned)
---@return string
local function read() return <?first?> end
Consume(read)
]], { 'type-assign-mismatch', 'type-param-mismatch', 'type-return-mismatch' }, nil, nil, true)
    assert(diagnostics)
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.message:find('FirstClass', 1, true), diagnostic.message)
    end
end

expectDiagnostics([[
---@meta
---@deprecated
local Old = {}
function Old.run() end
function Old:read()
    Consume(<?Old?>)
end
Old.write = function () end
Old['version'] = 1
<?Old?>[key] = 2
Consume(<?Old?>)
local alias = <?Old?>
return Old
]], { 'deprecated', 'deprecated', 'deprecated', 'deprecated' }, nil, 'deprecated', true)

expectDiagnostics([[
---@meta
---@deprecated
Legacy = {}
function Legacy:run() end
Legacy.read = function () end
<?Legacy?>.run()
return Legacy
]], { 'deprecated' }, nil, 'deprecated', true)

expectDiagnostics([[
---@deprecated
local old = {}
function <?old?>.run() end
return <?old?>
]], { 'deprecated', 'deprecated' }, nil, 'deprecated', true)

expectDiagnostics([[
---@class DeprecatedFieldWrite
---@deprecated
---@field old number
---@field current number

---@type DeprecatedFieldWrite
local value
value.<?old?> = 1
value.current = 1
]], { 'deprecated' }, nil, 'deprecated')

expectDiagnostics([[
--!include deprecatedmeta
---@type DeprecatedMeta
local value
value.<?old?> = function () end
]], { 'deprecated' }, nil, nil, true)

expectDiagnostics([[
--!include print
---@deprecated
local x = 1
local function f()
    print(<?x?>)
end
f()
]], { 'deprecated' }, nil, nil, true)

expectDiagnostics([[
--!include print
---@deprecated
X = 1
local function f()
    print(<?X?>)
end
f()
]], { 'deprecated' }, nil, nil, true)

expectDiagnostics([[
---@deprecated use bar instead
local function foo()
    local _ = 1
end

local function f()
    foo()
end
f()
]], { 'deprecated' })

expectDiagnostics([[
---@deprecated
local function foo()
    local _ = 1
end

foo()
]], { 'deprecated' })

expectDiagnostics([[
local function foo()
    local _ = 1
end

foo()
]], {})

expectDiagnostics([[
---@deprecated
local x = 1
local function f()
    Consume(x)
end
f()
]], { 'deprecated' })

expectDiagnostics([[
---@deprecated
X = 1
local function f()
    Consume(X)
end
f()
]], { 'deprecated' })

expectDiagnostics([[
local function f(x)
end
f(1, <?2?>)
]], { 'redundant-parameter' }, nil, nil, true)

expectDiagnostics([[
local function f(x)
end
f(1)
]], {})

expectDiagnostics([[
local function f(...)
end
f(1, 2, 3)
]], { 'unused-vararg' })

expectDiagnostics([[
local t = {}
function t:m(x)
end
t:m(1, <?2?>)
]], { 'redundant-parameter' }, nil, nil, true)

expectDiagnostics([[
---@overload fun(x: number, y: number)
local function f(x)
end
f(1, 2)
]], {})

expectDiagnostics([[
---@overload fun(f: fun(): string, x: integer)
local function g(f, x)
end
g(function () return '' end, 1)
]], {})

expectDiagnostics([[
---@overload fun(f: fun(): string, x: integer)
local function g(f, x) end
g(function () return '' end, 1)
]], {}, nil, 'redundant-parameter')

expectDiagnostics([[
---@overload fun(f: integer|async fun(...):..., index: integer): string, any
---@param thread thread
---@param f integer|async fun(...):...
---@param index integer
---@return string name
---@return any value
local function getlocal(thread, f, index) end

local n, l = getlocal(1, 2)
]], {}, nil, 'redundant-parameter')

expectDiagnostics([[
local function f(x, y)
end
f(1)
]], {})

expectDiagnostics([[
---@param x number
---@param y? number
local function f(x, y)
end
f(1)
]], {})

expectDiagnostics([[
local t = {}
---@param self table
---@param value string
---@param count? integer
function t.send(self, value, count) end
t:send('ok')
<?t:send()?>
]], { 'missing-parameter' }, nil, 'missing-parameter', true)

expectDiagnostics([[
local t = {}
function t.send(self, value) end
t:send('ok')
t:send('ok', <?2?>)
]], { 'redundant-parameter' }, nil, 'redundant-parameter', true)

expectDiagnostics([[
---@param a any
---@param b boolean
---@param c any
local function f(a, b, c)
end
<?f(1)?>
]], { 'missing-parameter' }, nil, nil, true)

expectDiagnostics([[
---@param a any
---@param b boolean
---@param c any
local function f(a, b, c)
end
f(1, true)
]], {})

expectDiagnostics([[
local t = {}
function t:m(x, y)
end
t:m(1)
]], {})

expectDiagnostics([[
local lines = {}
---@type any
local line
table.insert(lines, line)
]], {}, nil, 'missing-parameter')

expectDiagnostics([[
---@generic X: integer, ...Rest: integer
---@param first X
---@param ...Rest
local function required(first, ...) end

---@generic T: string?
---@param value T
local function nullable(value) end

---@generic T: integer
---@param value? T
local function optional(value) end

---@generic T
---@param value T
local function unconstrained(value) end

---@overload fun()
---@generic T: integer
---@param value T
local function overloaded(value) end

required()
required(1)
required(1, 2)
nullable()
optional()
unconstrained()
overloaded()

---@generic T: string|Missing
---@param x T
local function unresolved(x) end
unresolved()
]], { 'missing-parameter' }, nil, 'missing-parameter', true)

expectDiagnostics([[
---@param errs integer[]?
local function f(a, b, errs) end
f(1, 2)
]], {}, nil, 'missing-parameter')

expectDiagnostics([[
---@return integer, integer
local function pair() return 1, 2 end

---@param a integer
---@param b integer
local function f(a, b) end

f(pair())
]], {}, nil, 'missing-parameter')

expectDiagnostics([[
---@param first integer
---@param second integer
local function takes(first, second) end
---@type any
local source
takes(source())
]], {}, nil, 'missing-parameter')

expectDiagnostics([[
---@return string
---@return any ...
local function spread() end

---@param first string
---@param second any
local function takes(first, second) end
takes(spread())
]], {}, nil, 'missing-parameter')

expectDiagnostics([[
local function noReturn() end

---@param required integer
local function takes(required) end
<?takes(noReturn())?>
]], { 'missing-parameter' }, nil, 'missing-parameter', true)

expectDiagnostics([[
local function noReturn()
    return
end

---@param required integer
local function takes(required) end
<?takes(noReturn())?>
]], { 'missing-parameter' }, nil, 'missing-parameter', true)

expectDiagnostics([[
---@generic T
---@param value T
local function noReturn(value) end

---@param required integer
local function takes(required) end
<?takes(noReturn('value'))?>
]], { 'missing-parameter' }, nil, 'missing-parameter', true)

expectDiagnostics([[
---@overload fun(flag: true): string, string
---@overload fun(flag: false): string
local function values(flag) end

---@param first string
---@param second string
local function consume(first, second) end
consume(values(true))
]], {}, nil, 'missing-parameter')

expectDiagnostics([[
---@overload fun(flag: true): string, string
---@overload fun(flag: false): string
local function values(flag) end

---@param first string
---@param second string
local function consume(first, second) end
<?consume(values(false))?>
]], { 'missing-parameter' }, nil, 'missing-parameter', true)

expectDiagnostics([[
---@overload fun(flag: true): string, string
---@overload fun(flag: false): string
local function values(flag) end

---@type boolean
local flag
---@param first string
---@param second string
local function consume(first, second) end
<?consume(values(flag))?>
]], { 'missing-parameter' }, nil, 'missing-parameter', true)

expectDiagnostics([[
---@overload fun(flag: true): string
---@overload fun(flag: false): string, ... any
local function values(flag) end

---@type boolean
local flag
---@param first string
---@param second any
local function consume(first, second) end
consume(values(flag))
]], {}, nil, 'missing-parameter')

expectDiagnostics([[
---@return string, integer?
local function optional() end

---@param first string
---@param second integer
local function consume(first, second) end
consume(optional())
]], {}, nil, 'missing-parameter')

expectDiagnostics([[
---@param errs integer[]?
local function f(a, b, errs)
end
f(1, 2)
]], {})

expectDiagnostics([[
---@return integer, integer
local function pair()
    return 1, 2
end

---@param a integer
---@param b integer
local function f(a, b)
end

f(pair())
]], {})

expectDiagnostics([[
---@param a string
---@param b number
local function f(a, b)
end
local function g()
    return 'a', 2
end
f(g())
]], {})

expectDiagnostics([[
---@param a string
---@param b number
local function f(a, b)
end
local function g()
    return 'a'
end
f(g())
]], { 'missing-parameter' })

expectDiagnostics([[
---@param a string
---@param b number
local function f(a, b)
end
---@return string, number
local function g()
    return 'a', 2
end
f((g()))
]], { 'missing-parameter' })

expectDiagnostics([[
---@param a string
---@param b number
local function f(a, b)
end
---@return string, string
local function g()
    return 'a', 'b'
end
f(g())
]], { 'type-param-mismatch' })

expectDiagnostics([[
---@param a string
---@param b number
local function f(a, b)
end
---@return string, number
local function g()
    return 'a', 2
end
f(g())
]], {})

expectDiagnostics([[
local function g()
    return 's'
end
---@return number
local function f()
    return g()
end
f()
]], { 'type-return-mismatch' })

expectDiagnostics([[
local function g()
    return 's'
end
---@return number, number
local function f()
    return g(), 1
end
f()
]], { 'type-return-mismatch' })

expectDiagnostics([[
---@return string, string
local function g()
    return 'a', 'b'
end
---@return string, number
local function f()
    return g()
end
f()
]], { 'type-return-mismatch' })

expectDiagnostics([[
---@return string, number
local function g()
    return 'a', 2
end
---@return string, number
local function f()
    return g()
end
f()
]], {})

expectDiagnostics([[
---@return number
local function f()
    <?return?>
end
f()
]], { 'type-missing-return-value' }, nil, 'type-missing-return-value', true)

expectDiagnostics([[
---@return string
local function f(condition)
    if condition then
        <?return?>
    end
    return ''
end
f(true)
]], { 'type-missing-return-value' }, nil, 'type-missing-return-value', true)

expectDiagnostics([[
---@return string
local function outer()
    local function inner()
        return
    end
    return ''
end
outer()
]], {}, nil, 'type-missing-return-value')

expectDiagnostics([[
---@return number
local function f()
    <?return?>
end
f()
]], { 'type-missing-return-value' }, nil, nil, true)

do
    local results = expectDiagnostics([[
---@return number
local function f()
    ---@diagnostic disable-next-line: <?redundant-return?>
    return 1, <?2?>
end
f()
]], { 'unknown-diag-code', 'type-redundant-return-value' }, {
        ['Lua.diagnostics.disable'] = { 'redundant-return' },
        ['Lua.diagnostics.severity'] = { ['redundant-return'] = 'Error' },
        ['Lua.diagnostics.neededFileStatus'] = { ['redundant-return'] = 'Any' },
    }, nil, true)
    lt.assertEquals(results?[1]?.message, 'Diagnostic `redundant-return` has been removed.')
end

expectDiagnostics([[
---@return number, number
local function f()
    <?return?> 1
end
f()
]], { 'type-missing-return-value' }, nil, nil, true)

expectDiagnostics([[
---@return number?
local function f()
    return
end
f()
]], {})

expectDiagnostics([[
---@return number
local function f()
    return 1
end
f()
]], {})

expectDiagnostics([[
---@return ...
local function f()
    return
end
f()
]], {})

expectDiagnostics([[
---@return ...[number, number] | nil
local function position(found)
    if found then return 1, 2 end
    return nil
end
position(true)
]], {})

expectDiagnostics([[
---@return ...[true, table] | ...[false, string]
local function parse(ok)
    if ok then return true, {} end
    return false, 'failed'
end
parse(false)
]], {})

for _, returns in ipairs {
    '...[true, table] | ...[false, string]',
    '...([true, table] | [false, string])',
    '...[true, table] | [false, string]',
} do
    local results = expectDiagnostics([[
---@return {}
local function parse()
    return true, <?'failed'?>
end
parse()
]] % { returns }, { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)
    assert(results and results[1].message:find('`table`', 1, true))
end

expectDiagnostics([[
---@return integer, ...[true, table] | ...[false, string], boolean
local function parse()
    return 1, false, <?{}?>, false
end
parse()
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
---@return ...[number, number] | nil
local function position()
    return nil, <?2?>
end
position()
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
---@return ...[true, table] | ...[false, string]
local function parse()
    return true, <?1?>
end
parse()
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
---@param flag boolean
---@param data any
---@return ...[true, table] | ...[false, string]
local function parse(flag, data)
    if flag then return true, data end
    return false, 'failed'
end

---@param flag boolean
---@return ...[true, table] | ...[false, string]
local function forward(flag)
    if flag then return parse(flag, {}) end
    local ok, data = parse(flag, {})
    return ok, data
end
forward(false)
]], {}, nil, 'type-return-mismatch')

expectDiagnostics([[
---@param flag boolean
---@return ...[true, table] | ...[false, string]
local function parse(flag)
    return flag, 'failed'
end
parse(false)
]], {}, nil, 'type-return-mismatch')

expectDiagnostics([[
---@param data table | string
---@return ...[true, table] | ...[false, string]
local function parse(data)
    return true, data
end
parse({})
]], {}, nil, 'type-return-mismatch')

expectDiagnostics([[
---@param data string
---@return ...[true, table] | ...[false, string]
local function parse(data)
    return true, <?data?>
end
parse('failed')
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
---@return true, string
local function source() return true, 'failed' end
---@return ...[true, table] | ...[false, string]
local function forward()
    return source()
end
forward()
]], {}, nil, 'type-return-mismatch')

expectDiagnostics([[
---@return ...[1, 2]
local function f()
    return 1, 2
end
f()
]], {})

expectDiagnostics([[
---@return ...[1, 2]
local function f()
    return 1, <?3?>
end
f()
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
---@return ...[1, 2]
local function f()
    <?return?> 1
end
f()
]], { 'type-missing-return-value' }, nil, 'type-missing-return-value', true)

expectDiagnostics([[
---@return integer, string ...
local function f()
    return 1, 'ok', <?false?>
end
f()
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
---@return integer, string ...
local function f()
    return 1
end
f()
]], {}, nil, 'type-missing-return-value')

expectDiagnostics([[
---@return ...: 1
local function f()
    return 1, 1, <?2?>
end
f()
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)

expectDiagnostics([[
---@return string
---@return ... any
local function f()
    <?return?>
end
f()
]], { 'type-missing-return-value' }, nil, 'type-missing-return-value', true)

expectDiagnostics([[
---@return ... any
local function f()
    return
end
f()
]], {}, nil, 'type-missing-return-value')

expectDiagnostics([[
---@overload fun(): string, ... any
local function f()
    <?return?>
end
f()
]], { 'type-missing-return-value' }, nil, 'type-missing-return-value', true)

expectDiagnostics([[
---@overload fun(flag: true): string
---@overload fun(flag: false)
local function f(flag)
    return
end
]], {}, nil, 'type-missing-return-value')

expectDiagnostics([[
---@return boolean ok, string[] outputPaths, (string|nil)[]? errs
local function f()
    return true, {}
end
f()
]], {})

expectDiagnostics([[
---@return boolean ok, string[] outputPaths, string[]? errs
local function f()
    return true, {}
end
f()
]], {})

expectDiagnostics([[
---@return boolean ok, string[]? outputPaths, string[] errs
local function f()
    return true
end
f()
]], { 'type-missing-return-value' })

expectDiagnostics([[
---@return number
local function one() end

---@return number, number
local function f()
    return one()
end
f()
]], { 'type-missing-return-value' }, nil, 'type-missing-return-value')

expectDiagnostics([[
---@return number, number
local function two() end

---@return number, number
local function f()
    return two()
end
f()
]], {}, nil, 'type-missing-return-value')

expectDiagnostics([[
---@return ... any
local function spread() end

local function wait(cb)
    return spread()
end

---@return string action
---@return integer index
local function f()
    return wait(function () end)
end
f()
]], {}, nil, 'type-missing-return-value')

expectDiagnostics([[
---@return number
local function one()
    return 1
end

---@return number, number
local function f()
    return one()
end
f()
]], { 'type-missing-return-value' })

expectDiagnostics([[
---@return number, number
local function two()
    return 1, 2
end

---@return number, number
local function f()
    return two()
end
f()
]], {})

expectDiagnostics([[
---@overload fun(mode: true): string
---@param mode boolean
---@return string, integer
local function f(mode)
    return ''
end
]], {}, nil, 'type-missing-return-value')

expectDiagnostics([[
---@return ... any
local function spread()
    return 1
end

local function wait(cb)
    return spread()
end

---@return string action
---@return integer index
local function f()
    return wait(function () end)
end
f()
]], {})

expectDiagnostics([[
---@return number
local function f()
    return 1, <?true?>
end
f()
]], { 'type-redundant-return-value' }, nil, nil, true)

expectDiagnostics([[
---@return number, number?
local function f()
    return 1, 1, <?1?>
end
f()
]], { 'type-redundant-return-value' }, nil, nil, true)

expectDiagnostics([[
---@overload fun(flag: false)
local function f(flag)
    return <?1?>
end
f(false)
]], { 'type-redundant-return-value' }, nil, nil, true)

expectDiagnostics([[
---@return number
local function f(condition)
    if condition then
        return 1, <?true?>
    end
    return 1
end
f(true)
]], { 'type-redundant-return-value' }, nil, nil, true)

expectDiagnostics([[
---@return number
local function outer()
    local function inner()
        return 1, true
    end
    return 1
end
outer()
]], {}, nil, 'type-redundant-return-value')

expectDiagnostics([[
---@return number, number?
local function f()
    return 1, 1
end
f()
]], {})

expectDiagnostics([[
---@return number
local function f()
    return 1
end
f()
]], {})

expectDiagnostics([[
---@type fun():number
local function f()
<??>end
]], { 'missing-return' }, nil, 'missing-return', true)

expectDiagnostics([[
---@meta
---@return number
local function native()
    ---@diagnostic disable-next-line: unused-local
    ---@type number
end

---@return number
local function stub()
    ---@class Inner
    ---@field name string
    ---@alias Count integer
end

---@return number
local function wrapper(obj)
    ---@return number
    function obj:read() end<??>
    ---@diagnostic enable: unused-local
end
]], { 'missing-return' }, nil, 'missing-return', true)

expectDiagnostics([[
---@return number
local function f()
    ---@type number
<??>end

local function g(ok)
    if ok then return 1 end<??>
    ---@diagnostic enable: unused-local
end
Consume(f, g)
]], { 'missing-return', 'implicit-return' }, nil, nil, true)

expectDiagnostics([[
---@meta native
---@return number
local function native() end

---@return number
local function wrapper(condition)
    if condition then
        return native()
    end<??>
end
]], { 'missing-return' }, nil, 'missing-return', true)

expectDiagnostics([[
---@return number
local function f(condition)
    if condition then
        return 1
    end<??>
end
]], { 'missing-return' }, nil, 'missing-return', true)

expectDiagnostics([[
---@return number
local function f(condition)
    if condition then
        return 1
    else
        return 2
    end
end
]], {}, nil, 'missing-return')

expectDiagnostics([[
---@return never
local function terminate() end
---@return number
local function f(condition)
    while condition do
        if condition then
            return 1
        else
            return 2
        end
    end<??>
end
]], { 'missing-return' }, nil, 'missing-return', true)

expectDiagnostics([[
---@return number
local function f()
    while true do
        if condition then
            return 1
        end
    end
end
]], {}, nil, 'missing-return')

expectDiagnostics([[
---@return never
local function terminate() end

---@return number
local function f(condition)
    while condition do
        if condition then
            return 1
        end
    end
    terminate()
end
]], {}, nil, 'missing-return')

expectDiagnostics([[
---@return number?
local function f()
end
]], {}, nil, 'missing-return')

expectDiagnostics([[
local function f(condition)
    if condition then
        return unknown()
    end
end
]], {}, nil, 'implicit-return')

local implicitReturn = [[
---@param condition boolean
local function f(condition)
    if condition then
        return 1
    end<??>
end
Consume(f(true))
]]
local implicitWarning = assert(expectDiagnostics(implicitReturn, { 'implicit-return' }, {
    ['Lua.diagnostics.severity'] = { ['implicit-return'] = 'Warning' },
}, nil, true))
lt.assertEquals(implicitWarning[1].level, ls.spec.DiagnosticSeverity.Warning)
expectDiagnostics(implicitReturn:gsub('<%?%?>', ''), {}, {
    ['Lua.diagnostics.disable'] = { 'implicit-return' },
})

expectDiagnostics([[
---@return number?
local function f(condition)
    if condition then
        return 1
    end
end
]], {}, nil, 'implicit-return')

expectDiagnostics([[
---@return number?
return function (condition)
    if condition then
        return 1
    end
end
]], {}, nil, 'implicit-return')

expectDiagnostics([[
Consume(
    ---@return number?
    function (condition)
        if condition then
            return 1
        end
    end,
    ---@return number?
    ---@return boolean
    function (condition)
        if condition then
            return 1, true
        end<??>
    end
)

Consume(
    ---@return number?

    function (condition)
        if condition then
            return 1
        end<??>
    end
)

Consume(
    ---@return number?
    true,
    function (condition)
        if condition then
            return 1
        end<??>
    end
)

Consume(
    ---@return number?
    function (condition)
        Consume(function ()
            if condition then
                return 1
            end<??>
        end)
        if condition then
            return 1
        end
    end
)

Consume(true, ---@return number?
    function (condition)
        if condition then
            return 1
        end<??>
    end
)
]], { 'missing-return', 'implicit-return', 'implicit-return', 'implicit-return', 'implicit-return' }, nil, nil, true)

expectDiagnostics([[
---@return number
return function (condition)
    if condition then
        return 1
    end<??>
end
]], { 'missing-return' }, nil, 'missing-return', true)

expectDiagnostics([[
local function f(mode)
    if mode == 1 then
        return 1
    elseif mode == 2 then
        return
    elseif mode == 3 then
        return nil
    end<??>
end
]], { 'implicit-return' }, nil, 'implicit-return', true)

expectDiagnostics([[
local function empty() end
---@return never
local function terminate() end

local function onlyEmpty(condition)
    if condition then
        return
    end
    if false then
        return 1
    end
    if condition then
        return empty()
    end
end

local function nested()
    local function inner()
        return 1
    end
end

local function neverFallsThrough(condition)
    if condition then
        return 1
    end
    terminate()
end

local function terminatesInsteadOfReturning(condition)
    if condition then
        return terminate()
    end
end
]], {}, nil, 'implicit-return')

expectDiagnostics([[
---@param condition boolean
local function bare(condition)
    if condition then
        return 1
    end
    return
end
---@param condition boolean
local function explicitNil(condition)
    if condition then
        return 1
    end
    return nil
end
Consume(bare(true), explicitNil(true))
]], {})

expectDiagnostics([[
local opt = { timeout = 1 }
Consume(opt.<?timout?>)
]], { 'type-undefined-field' })

expectDiagnostics([[
local function f() return {} end
local t = f()
Consume(t.<?bar?>)
]], { 'type-undefined-field' })

expectDiagnostics([[
local t = { 1, 2 }
Consume(t.<?bar?>)
]], { 'type-undefined-field' })

expectDiagnostics([[
local t = { foo = 1 }
local u = t
Consume(u.<?bar?>)
]], { 'type-undefined-field' })

expectDiagnostics([[
local t = { foo = 1 }
t.bar = 2
Consume(t.<?baz?>)
]], { 'type-undefined-field' })

expectDiagnostics([[
A = { foo = 1 }
Consume(A.<?bar?>)
]], { 'type-undefined-field' })

expectDiagnostics([[
local t = { a = { b = 1 } }
Consume(t.a.<?c?>)
]], { 'type-undefined-field' })

expectDiagnostics([[
local t = { a = { b = 1 } }
Consume(t.<?zz?>.a)
]], { 'type-undefined-field' })

expectDiagnostics([[
local t = {}
Consume(t.<?n?>)
t.n = 1
Consume(t.n)
]], { 'type-undefined-field' })

expectDiagnostics([[
local t = {}
local cond = ...
if cond then
    t.bar = 1
end
Consume(t.bar)
]], {})

expectDiagnostics([[
local t = { foo = 1 }
Consume(t:bar())
]], {})

expectDiagnostics([[
local t = { foo = 1 }
Consume(t['foo'], t[<?'bar'?>], t[(<?'missing'?>)])
]], { 'type-undefined-field', 'type-undefined-field' }, nil, nil, true)

expectDiagnostics([=[
---@class Player
---@field hp integer
---@field ['max-hp'] integer
---@param p Player
local function read(p)
    Consume(p.hp, p['hp'], p["max-hp"], p['\x68p'])
    Consume(p.<?health?>, p[<?'health'?>], p[<?"max-mp"?>], p[ <?[[max-mp]]?> ])
end
]=], {
    'type-undefined-field', 'type-undefined-field',
    'type-undefined-field', 'type-undefined-field',
}, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@type { data: { count: integer } }
local t
Consume(t['data'].count, t.data[<?'missing'?>], t[<?'other'?>].count)
]], { 'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
---@class Options
---@field [string] integer
---@param options Options
---@param key string
local function read(options, key)
    local t = { ok = true }
    local k = 'absent'
    t['present'] = t.present or 1
    t.extra = t['extra'] or 2
    t.value = t[('value')] or 3
    Consume(t['present'], t['extra'], t[k], t[key], t[1], t[false])
    Consume(options['anything'], options['max-hp'])
end
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
---@class Player
---@field hp integer
---@param p Player
local function read(p)
    Consume(p?['missing'], p?.missing)
end
]], {}, { ['Lua.runtime.nonstandardSymbol'] = { '?.', '?[' } }, 'type-undefined-field')

expectDiagnostics([[
Registry = {}
function Registry.get()
    return Registry['later']()
end
function Registry.later() end
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
---@type table<string, integer>
local t = {}
Consume(t.foo)
]], {})

expectDiagnostics([[
local function f()
    return <?x?>
end
f()
]], { 'undefined-global' }, nil, nil, true)

expectDiagnostics([[
---@type number
X = 1
local function f()
    return X
end
f()
]], {})

expectDiagnostics([[
X = 1
local function f()
    return X
end
f()
]], {})

expectDiagnostics([[
--!include print
local function f()
    print(1)
end
f()
]], {})

expectDiagnostics([[
local function f()
    return <?MissingGlobal?>
end
f()
]], { 'undefined-global' })

expectDiagnostics([[
---@type number
DefinedGlobal = 1
local function f()
    return DefinedGlobal
end
f()
]], {})

expectDiagnostics([[
DefinedGlobal = 1
local function f()
    return DefinedGlobal
end
f()
]], {})

expectDiagnostics([[
function DefinedFunction(value)
    return value
end
local function f()
    return DefinedFunction(1)
end
f()
]], {})

expectDiagnostics([[
local function f()
    return <?MissingGlobal?>
end
f()
]], { 'undefined-global' }, { ['Lua.diagnostics.disable'] = { 'type-undefined-field' } })

expectDiagnostics([[
local function f()
    local MissingGlobal = 1
    MissingGlobal = 2
    return MissingGlobal
end
f()
local _ = <?MissingGlobal?>
]], { 'undefined-global' })

expectDiagnostics([[
local function f()
    local _ENV = {}
    HiddenGlobal = 1
end
f()
local _ = <?HiddenGlobal?>
]], { 'undefined-global' })

expectDiagnostics([[
---@type { present: integer }
local _ENV = {}
local _ = missing
]], {}, nil, 'undefined-global')

expectDiagnostics([[
---@type { present: integer }
local _ENV = {}
local _ = missing
]], {}, { ['Lua.diagnostics.disable'] = { 'undefined-env-child' } }, 'undefined-env-child')

expectDiagnostics([[
---@type { present: integer }
local _ENV = {}
local _ = <?missing?>
local _ = present
]], { 'undefined-env-child' }, nil, 'undefined-env-child', true)

expectDiagnostics([[
---@class EnvironmentClass
---@field present integer
local _ENV = {}
present = 1
local _ = <?missing?>
]], { 'undefined-env-child' }, nil, 'undefined-env-child', true)

expectDiagnostics([[
---@class EnvironmentClass
---@field present integer
local _ENV = {}
local _ = <?missing?>
]], { 'undefined-env-child' }, nil, 'undefined-env-child', true)

expectDiagnostics([[
---@class EnvironmentClass
---@field present integer
---@type EnvironmentClass
local _ENV = {}
local _ = <?missing?>
]], { 'undefined-env-child' }, nil, 'undefined-env-child', true)

expectDiagnostics([[
--!include setmetatable
---@type { present: integer }
local _ENV = setmetatable({}, { __index = { missing = 1 } })
local _ = missing
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
---@type table<string, integer>
local _ENV = {}
local _ = missing
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
---@type { present: integer }
local _ENV = {}
local _ = <?missing?>
_ENV.missing = 1
]], { 'undefined-env-child' }, nil, 'undefined-env-child', true)

expectDiagnostics([[
---@type { present: integer }
local _ENV = {}
_ENV.missing = 1
local _ = missing
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
---@type { present: integer }
local _ENV = {}
local _ = <?missing?>
missing = 1
]], { 'undefined-env-child' }, nil, 'undefined-env-child', true)

expectDiagnostics([[
---@type { present: integer }
local _ENV = {}
if present then
    missing = 1
end
local _ = missing
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
---@type { present: integer }
local _ENV = {}
missing = 1
local _ = missing
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
---@type { present: integer }
local _ENV = {}
missing = 1
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
---@type { present: integer }
local _ENV = {}
---@cast present integer
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
---@type { present: integer }
local _ENV = {}
_ENV = { missing = 1 }
local _ = missing
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
---@type { present: integer }
local _ENV = {}
local _ = present
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
local _ENV = {}
local _ = missing
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
local stack = {}
local function run(n)
    for _ = 1, n do
        local i = #stack
        local missing = stack[i]
        if <?missing?>.st == 0 then return end
        stack[i] = nil
    end
end
return run
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

local stackLoop = [[
local stack = {}
local function push()
    stack[#stack+1] = { st = 0 }
end
local function run(n)
    push()
    for _ = 1, n do
        local i = #stack
        local top = stack[i]
        if top.st == 0 then return end
        if i == 1 then return end
        stack[i] = nil
    end
end
return run
]]
expectDiagnostics(stackLoop, {}, nil, 'type-need-check-nil')
expectDiagnostics('---@type { st: integer }?[]\n' .. stackLoop, { 'type-need-check-nil' }, nil, 'type-need-check-nil')

expectDiagnostics([[
---@param key integer
---@param flag boolean
local function collect(key, flag)
    local seen, missing = {}, {}
    local function add(id, k)
        local bucket = seen[k]
        if bucket[id] then return end
        bucket[id] = true
        local empty = missing[k]
        <?empty?>[id] = true
    end
    if flag then seen[key] = {} end
    add(1, key)
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

for _, initializer in ipairs { '{}', "setmetatable({}, { __mode = 'k' })" } do
    TEST_FRAME('local cache = ' .. initializer .. '\n' .. [[
---@param value table
local function consume(value) return value end
local function read(key)
    local raw = cache[key]
    raw.value = 1
    consume(raw)
    return raw.value
end
local function write(key, value)
    cache[key] = value
end
local function clear(key)
    cache[key] = nil
    local missing = cache[key]
    return missing.value
end
local function pop(n)
    for _ = 1, n do
        local i = #cache
        local top = cache[i]
        if top.value then return end
        cache[i] = nil
        local removed = cache[i]
        consume(removed)
    end
end
return read, write, clear, pop
]], function (_, uri, scope)
        scope:buildRoots({})
        local dir = scope.roots[2].uri
        local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
        local tools <close> = test.openBuiltin(scope, dir / 'tools-lua.lua')
        local source = assert(scope:getDocument(uri)).text
        local found = {}
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code == 'type-need-check-nil' or d.code == 'type-param-mismatch' then
                found[#found+1] = d.code .. '/' .. source:sub(d.start + 1, d.finish)
            end
        end
        table.sort(found)
        lt.assertEquals(found, { 'type-need-check-nil/missing', 'type-param-mismatch/removed' }, initializer)
    end)
end

expectDiagnostics([[
local empty, cleared, numeric, rebound, late = {}, {}, {}, {}, {}
---@type {}
local declared = {}
local function write(k)
    local empty = {}
    empty[k] = {}
    cleared[k] = nil
    numeric[1] = {}
    rebound[k] = {}
    declared[k] = {}
end
rebound = {}
---@param key string
local function read(key)
    local a = empty[key]
    local b = cleared[key]
    local c = numeric[key]
    local d = rebound[key]
    local e = declared[key]
    local f = late[key]
    return <?a?>.x, <?b?>.x, <?c?>.x, <?d?>.x, <?e?>.x, <?f?>.x
end
late.x = {}
return read, write
]], {
    'type-need-check-nil', 'type-need-check-nil', 'type-need-check-nil',
    'type-need-check-nil', 'type-need-check-nil', 'type-need-check-nil',
}, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@declareclass name
---@generic T
---@param name `T`
---@return T
function Define(name) end
local Bucket = Define('Bucket')
function Bucket:reset()
    self.items = {}
end
---@param k number?
function Bucket:lookup(k)
    local item = self.items[k]
    return item.value
end
function Bucket:init()
    self.items = {}
    for i = 1, 5 do
        self.items[i] = { value = true }
    end
end
---@param k integer
function Bucket:get(k)
    local item = self.items[k]
    return item.value
end
function Bucket:first()
    local item = self.items[1]
    return item.value
end
function Bucket:clear()
    self.items[1] = nil
    local missing = self.items[1]
    return <?missing?>.value
end
local Typed = Define('Typed')
function Typed:init()
    self.items = {} ---@type { value: boolean }?[]
    for i = 1, 5 do
        self.items[i] = { value = true }
    end
end
function Typed:first()
    local item = self.items[1]
    return <?item?>.value
end
local Empty = Define('Empty')
function Empty:init()
    self.items = {}
end
---@param k integer
function Empty:get(k)
    local item = self.items[k]
    return item.value
end
function Empty:first()
    local item = self.items[1]
    return item.value
end
]], { 'type-need-check-nil', 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@declareclass name
---@generic T
---@param name `T`
---@return T
function Define(name) end
local Cache = Define('Cache')
function Cache:init()
    self.items = {}
    self.cleared = {}
    self.fresh = {}
    self.separate = {}
    self.unrelated = {}
    self.reserved = {}
    self.typed = {} ---@type table<integer, { value: boolean } | nil>
end
---@param id integer
function Cache:refresh(id)
    local old = self.items[id]
    local changed = old == nil
    if not changed then
        Consume(old.value)
    end
    local snapshot = { value = true }
    self.items[id] = snapshot
end
---@param id integer
function Cache:clear(id)
    self.cleared[id] = nil
    local old = self.cleared[id]
    self.cleared[id] = { value = true }
    return <?old?>.value
end
---@param id integer
function Cache:rebuild(id)
    self.fresh = {}
    local old = self.fresh[id]
    self.fresh[id] = { value = true }
    return <?old?>.value
end
---@param id integer
---@param key string
function Cache:check(id, key)
    local previous = self.separate[id]
    local another = { separate = {} }
    another.separate[id] = { value = true }
    Consume(previous.value)
    local other = self.unrelated[id]
    self.unrelated[key] = { value = true }
    Consume(other.value)
    local empty = self.reserved[id]
    self.reserved[id] = nil
    Consume(empty.value)
    local typed = self.typed[id]
    self.typed[id] = { value = true }
    Consume(<?typed?>.value)
end
]], {
    'type-need-check-nil',
    'type-need-check-nil',
    'type-need-check-nil',
}, nil, 'type-need-check-nil', true)

do
    local diagnostics = expectDiagnostics([[
---@declareclass name
---@generic T
---@param name `T`
---@return T
function Define(name) end
local prototype = Define('Service')
---@type Service
local instance = prototype
---@type fun(value: string)
local callback
---@type fun(value: number)
local wrong = <?callback?>
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)
    assert(diagnostics)
    assert(diagnostics[1].message:find('string', 1, true))
    assert(diagnostics[1].message:find('number', 1, true))
end

TEST_FRAME([[
--!include require
---@type Service
local instance = <?require 'service'?>
]], function (marks, uri, scope)
    scope:buildRoots({})
    local root = scope.roots[1]
    local tools <close> = test.openBuiltin(scope, scope.roots[2].uri / 'tools-lua.lua')
    local source = root.uri / 'service.lua'
    root.uriSet[source] = true
    root.uriSet[uri] = true
    local file <close> = ls.file.setServerText(source, '')
    local function check(export, expected)
        file:setServerText([[
---@declareclass name
---@generic T
---@param name `T`
---@return T
local function Define(name) end
---@class Service
local prototype = Define('Service')
---@type Service
local instance
---@class Unrelated
local unrelated = {}
---@generic T
---@param value T
---@return T
local function forward(value) return value end
return ]] .. export)
        assert(scope:awaitSnapshot(source))
        local messages = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'type-assign-mismatch' then
                lt.assertEquals({ diag.start, diag.finish }, marks['?'][1])
                messages[#messages+1] = diag.message
            end
        end
        lt.assertEquals(#messages, expected, export)
        if expected > 0 then
            local message = assert(messages[1])
            assert(message:find('Service', 1, true), message)
        end
    end
    check('prototype', 0)
    check('instance', 0)
    check('unrelated', 1)
    check('forward(prototype)', 0)
    check('forward(instance)', 0)
    check('forward(unrelated)', 1)
    check('prototype', 0)
    root.uriSet[source] = nil
    root.uriSet[uri] = nil
    scope.vm:publish(source, nil)
    scope.roots = {}
end)

do
    local classes = [[
---@declareclass name
---@param name string
local function define(name) end
---@class Base
---@field (get) id integer
local Base = define('Base')
---@class Service: Base
local Service = define('Service')
---@class Other
local Other = define('Other')
]]
    expectDiagnostics(classes .. [[
---@param target Base
local function take(target) end
take(Base)
take(Service)
take(<?Other?>)
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)
    expectDiagnostics(classes .. [[
---@return Base
local function base() return Service end
---@return Service
local function self() return Service end
---@return Service
local function wrong() return <?Base?> end
]], { 'type-return-mismatch' }, nil, 'type-return-mismatch', true)
end

expectDiagnostics([[
---@class EventBase
---@field on fun(self: EventBase, name: string, callback: fun(data: string))
---@class EventChild: EventBase
---@field on fun(self: EventChild, name: 'ready', callback: fun(data: integer))
---@type EventChild
local events
---@type fun(data: string)
local text
---@type fun(data: integer)
local number
events:on('other', text)
events:on('ready', number)
events:on('ready', <?text?>)
events:on('other', <?number?>)
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@class PopupHolder
---@field popup table?
---@return table
local function create() return {} end
---@param holder PopupHolder
local function open(holder)
    holder.popup = create()
    local popup = holder.popup
    Consume(popup.x)
    holder.popup = create()
    Notify()
    local changed = holder.popup
    Consume(changed.x)
    if enabled then holder.popup = create() end
    local ready = holder.popup
    Consume(ready.x)
    holder.popup = nil
    if enabled then holder.popup = create() end
    local maybe = holder.popup
    Consume(<?maybe?>.x)
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
--!include type
---@return never
function Stop() end
---@param value table?
local function check(value)
    if type(value) ~= 'table' or value.tag ~= 'ok' then
        Stop()
    end
    return value.x
end
---@param value table?
local function warn(value)
    if type(value) ~= 'table' then
        Notify()
    end
    return <?value?>.x
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@type table?
local ability
---@cast ability string?
if ability then
    ability:lower()
end
<?ability?>:lower()
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local env = {}
local other = {}
Consume(env.<?item?>)
env.item = env.item or {}
env.name = env.<?typo?> or ''
env.value = other.<?value?> or 0
Consume(env.item)
]], { 'type-undefined-field', 'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local env = { cache = {}, rows = { [1] = { data = {} } } }
env.cache.records = env.cache.records or {}
env.cache.names = env['cache'].names or {}
env.rows[1].data['items'] = env.rows[1].data.items or {}
Consume(env.cache.records, env.cache.names, env.rows[1].data.items)
]], {}, nil, 'type-undefined-field')

expectDiagnostics([[
local env = { left = {}, right = {} }
local other = { left = {} }
env.left.records = env.left.<?record?> or {}
env.left.names = env.right.<?names?> or {}
env.left.items = other.left.<?items?> or {}
env.left.state = env.left.<?state?>
local key = 'left'
env[key].data = env.left.<?data?> or {}
]], { 'type-undefined-field', 'type-undefined-field', 'type-undefined-field',
      'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local state, other = {}, {}
local function read()
    Consume(state.done, other.<?done?>)
    Consume(state.<?early?>)
    state.early = true
end
local function complete()
    state.done = true
end
]], { 'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local state = { timer = nil, ['next'] = nil }
Consume(state.timer, state.next, state.<?typo?>)
state.timer = nil
Consume(state.<?timer?>)
]], { 'type-undefined-field', 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local run
local methods
methods = {
    function () run() end,
    named = function () run() end,
    ['indexed'] = function () run() end,
}
function run() end
methods.named()
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
local run
local methods = { start = function () <?run?>() end }
methods.start()
function run() end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local run
local methods = { start = function () run() end }
Consume(methods)
function run() end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
local decode
local function row() return decode() end
local handlers
handlers = {
    A = function () return decode() end,
    B = function () return row() end,
}
local dispatch = {}
for key, handler in next, handlers do
    dispatch[key] = handler
end
function decode(key) return dispatch[key]() end
]], {}, nil, 'type-need-check-nil')

expectDiagnostics([[
local function setup()
    local run
    local function read() return run() end
    register(read)
    register(function () return run() end)
    run = function () end
end
]], {}, nil, 'type-need-check-nil')

do
    local source = [[
local fromNumber, fromString
local function lookup() return fromNumber(1) end
register({}, { lookup = lookup, parse = function () return fromString('ok') end })
---@param n number
---@return string
fromNumber = function (n) return '' end
---@param text string
---@return string
fromString = function (text) return text end
]]
    expectDiagnostics(source, {}, nil, 'type-need-check-nil')
    expectDiagnostics(source:gsub('fromNumber, fromString', '<?fromNumber?>, <?fromString?>'),
        { 'type-assumed-initialized', 'type-assumed-initialized' }, nil, 'type-assumed-initialized', true)
    expectDiagnostics(source:gsub('fromNumber%(1%)', "fromNumber(<?'bad'?>)"),
        { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)
end

expectDiagnostics([[
local decode
register(function () return decode(<?'bad'?>) end)
---@param code integer
---@return string
function decode(code) end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
local run
local function read() return <?run?>() end
register(read)
read()
<?run?>()
function run() end
]], { 'type-need-check-nil', 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local run
local function invoke(callback) callback() end
invoke(function () return <?run?>() end)
function run() end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local run
local methods = { start = function () <?run?>() end }
local function step(t) t.start() end
for k, v in step, methods do save(k, v) end
function run() end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
local run
local methods = { start = function () <?run?>() end }
for k, v in next, methods do v() end
function run() end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

for _, after in ipairs {
    'if enabled then function run() end end',
    'if skip then return end function run() end',
    'function run() end run = nil',
    'function run() end function run() end',
} do
    expectDiagnostics([[
local run
register(function () return <?run?>() end)
]] .. after, { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)
end

expectDiagnostics([[
---@class Detached
---@field name string

local numberValue = 3
---@class Attached
---@field name string
local nextValue = <?4?>
Consume(numberValue, nextValue)
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
---@return never
local function abort() end
---@return integer
local function read(ok)
    if ok then
        return 1
    else
        abort()
    end
    ---@diagnostic enable: type-param-mismatch
end
Consume(read(true))
]], {}, nil, 'missing-return')

expectDiagnostics([[
---@class Tooltip
Tooltip = Tooltip or {}
Tooltip.items = {}
function Tooltip:show()
    Consume(self.items)
    local self = nil
    Consume(<?self?>.items)
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@class Widget
---@field item integer
Widget = {}
function Widget:show()
    Consume(self.item, self.<?typo?>)
end
]], { 'type-undefined-field' }, nil, 'type-undefined-field', true)

expectDiagnostics([[
local env = _ENV
env.Direct = 42
local function init()
    env['Nested'] = env.Nested or {}
end
Consume(Direct, Nested)
]], {}, nil, 'undefined-global')

expectDiagnostics([[
local env = _ENV
env = {}
env.Hidden = true
Consume(<?Hidden?>)
]], { 'undefined-global' }, nil, 'undefined-global', true)

expectDiagnostics([[
local original = _ENV
local _ENV = original
local _ = <?MissingSharedName?>
]], { 'undefined-global' }, nil, 'undefined-global', true)

expectDiagnostics([[
---@type string[]
local values
local _ = values[<?missingIndex?>]
]], { 'undefined-global' }, nil, 'undefined-global', true)

expectDiagnostics([[
local original = _ENV
local _ENV = original
_ENV = {}
local _ = MissingSharedName
]], {}, nil, 'undefined-global')

expectDiagnostics([[
local original = _ENV
local _ENV = {}
_ENV = original
local _ = <?MissingSharedName?>
]], { 'undefined-global' }, nil, 'undefined-global', true)

expectDiagnostics([[
local original = _ENV
local condition = true
local _ENV = original
if condition then
    _ENV = {}
end
local _ = MissingSharedName
]], {}, nil, 'undefined-global')

expectDiagnostics([[
_ENV = {}
local _ = MissingSharedName
]], {}, nil, 'undefined-global')

expectDiagnostics([[
local original = _ENV
_ENV = {}
_ENV = original
local _ = <?MissingSharedName?>
]], { 'undefined-global' }, nil, 'undefined-global', true)

expectDiagnostics([[
_ENV = {}
local _ = MissingSharedName
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
local original = _ENV
local condition = true
if condition then
    _ENV = {}
end
local _ = MissingSharedName
]], {}, nil, 'undefined-global')

expectDiagnostics([[
local original = _ENV
_ENV = {}
_ENV = original
SharedValue = 1
local _ = SharedValue
]], {}, nil, 'undefined-global')

expectDiagnostics([[
local condition = ...
if condition then
    _ENV = {}
end
---@cast MissingSharedName integer
]], {}, nil, 'cats-unknown-cast-variable')

expectDiagnostics([[
_ENV = { existing = nil }
---@cast existing integer
---@cast <?missing?> integer
]], { 'cats-unknown-cast-variable' }, nil, 'cats-unknown-cast-variable', true)

expectDiagnostics([[
---@type { existing: integer }
_ENV = {}
---@cast existing string
---@cast <?missing?> string
]], { 'cats-unknown-cast-variable' }, nil, 'cats-unknown-cast-variable', true)

expectDiagnostics([[
local original = _ENV
_ENV = {}
_ENV = original
---@cast <?missing?> integer
]], { 'cats-unknown-cast-variable' }, nil, 'cats-unknown-cast-variable', true)

expectDiagnostics([[
local condition = ...
if condition then
    _ENV = {}
end
MissingSharedName = 1
local _ = MissingSharedName
]], {}, nil, 'undefined-global')

expectDiagnostics([[
local original = _ENV
local condition = ...
if condition then
    _ENV = {}
    LeakedName = 1
end
_ENV = original
local _ = <?LeakedName?>
]], { 'undefined-global' }, nil, 'undefined-global', true)

expectDiagnostics([[
local original = _ENV
local _ENV = {}
_ENV = original
SharedName = 1
local _ = SharedName
]], {}, nil, 'undefined-global')

expectDiagnostics([[
local _ENV = _ENV
local condition = ...
if condition then
    _ENV = {}
end
LeakedName = 1
]], {}, nil, 'undefined-global')

expectDiagnostics([[
local _ = <?LeakedName?>
]], { 'undefined-global' }, nil, 'undefined-global', true)

expectDiagnostics([[
_ENV = { present = 1 }
local _ = present
local _ = missing
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
---@type { present: integer }
_ENV = {}
local _ = <?missing?>
]], { 'undefined-env-child' }, nil, 'undefined-env-child', true)

expectDiagnostics([[
---@class EnvironmentClass
---@field present integer
_ENV = {}
local _ = <?missing?>
]], { 'undefined-env-child' }, nil, 'undefined-env-child', true)

expectDiagnostics([[
local condition = ...
local _ENV
if condition then
    ---@type { present: integer }
    _ENV = {}
else
    ---@type { present: string }
    _ENV = {}
end
local _ = <?missing?>
]], { 'undefined-env-child' }, nil, 'undefined-env-child', true)

expectDiagnostics([[
local condition = ...
---@type { present: integer }
local _ENV = {}
if condition then
    ---@type { present: string }
    _ENV = {}
end
local _ = <?missing?>
]], { 'undefined-env-child' }, nil, 'undefined-env-child', true)

expectDiagnostics([[
local condition = ...
local _ENV
if condition then
    ---@type { present: integer }
    _ENV = {}
else
    _ENV = { missing = 1 }
end
local _ = missing
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
local condition = ...
local _ENV
if condition then
    ---@type { present: integer }
    _ENV = {}
else
    _ENV = {}
end
local _ = missing
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
local condition = ...
if condition then
    ---@type { present: integer }
    _ENV = {}
else
    ---@type { present: string }
    _ENV = {}
end
local _ = <?missing?>
]], { 'undefined-env-child' }, nil, 'undefined-env-child', true)

expectDiagnostics([[
local condition = ...
if condition then
    ---@type { present: integer }
    _ENV = {}
else
    _ENV = {}
end
local _ = missing
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
local condition = ...
if condition then
    ---@type { present: integer }
    _ENV = {}
else
    ---@type { present: string }
    _ENV = { missing = 1 }
end
local _ = missing
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
---@type { present: integer }
_ENV = {}
_ENV = { missing = 1 }
local _ = missing
]], {}, nil, 'undefined-env-child')

expectDiagnostics([[
---@type { present: integer }
_ENV = {}
missing = 1
local _ = missing
]], {}, nil, 'undefined-env-child')

-- 只查已命中的字段，不应为了检查接收者而对无关字段的来源做流分析。
TEST_FRAME('return SharedFields.ready', function (_, uri, scope)
    local hot, cold = scope.uri / 'shared-ready.lua', scope.uri / 'shared-other.lua'
    local first <close> = ls.file.setServerText(hot, 'SharedFields.ready = true')
    local second <close> = ls.file.setServerText(cold, 'local value = 1\nSharedFields.other = value + 1')
    assert(scope:awaitSnapshot(hot))
    assert(scope:awaitSnapshot(cold))
    assert(scope:awaitSnapshot(uri))
    local vm = scope.vm
    assert(not vm.graphs[cold]?.flowReady)
    for _, item in ipairs(ls.feature.diagnostic(uri)) do
        assert(item.code ~= 'undefined-field' and item.code ~= 'type-undefined-field')
    end
    assert(not vm.graphs[cold]?.flowReady)
    vm:publish(hot, nil)
    vm:publish(cold, nil)
    vm:flushPublications()
end)

TEST_FRAME([[
local _ = <?SharedFromOtherFile?>
local _ = <?LeakedFromOtherFile?>
]], function (catched, uri, scope)
    local otherUri = scope.uri / 'diagnostic-environment.lua'
    local otherFile <close> = ls.file.setServerText(otherUri, [[
SharedFromOtherFile = nil
do
    local _ENV = {}
    LeakedFromOtherFile = 1
end
]])
    assert(scope:awaitSnapshot(otherUri))
    local file = assert(ls.file.get(uri))
    ls.file.setClientText(uri, assert(file.serverText), file.clientVersion + 1)
    assert(scope:awaitSnapshot(uri))

    local diagnostics = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'undefined-global' then
            diagnostics[#diagnostics+1] = diag
        end
    end
    lt.assertEquals(#diagnostics, 1)
    local mark = assert(catched['?'][2])
    lt.assertEquals(diagnostics[1]?.start, mark[1])
    lt.assertEquals(diagnostics[1]?.finish, mark[2])

    scope.vm:publish(otherUri, nil)
    scope.vm:flushPublications()
end)

expectDiagnostics([[
local _ = AllowedGlobal
]], {}, { ['Lua.diagnostics.globals'] = { 'AllowedGlobal' } })

expectDiagnostics([[
local _ = ALLOWED_VALUE
]], {}, { ['Lua.diagnostics.globalsRegex'] = { '^ALLOWED_' } })

expectDiagnostics([[
local _ = _ENV
]], {})

expectDiagnostics([[
DefinedGlobal = nil
local _ = DefinedGlobal
]], {})

expectDiagnostics([[
local _ = <?DefinedGlobal?>
]], { 'undefined-global' })

expectDiagnostics([[
local _ = MissingGlobal
]], {}, { ['Lua.diagnostics.disable'] = { 'undefined-global' } })

expectDiagnostics([[
---@diagnostic disable-next-line: undefined-global
local _ = MissingGlobal
]], {})

expectDiagnostics([[
function Recursive()
    return Recursive
end
local _ = Recursive
]], {})

do
    local function check(script, count)
        local expected = {}
        for i = 1, count do
            expected[i] = 'type-inject-field'
        end
        expectDiagnostics(script, expected, nil, 'type-inject-field', true)
    end
    check([[
---@alias Identity<T> T
---@generic T: table
---@param t T
---@return Identity<T>
local function keep(t) return t end
local m = keep({})
function m.run() end
function m.use() m.run() end
---@type {}
local declared = {}
local explicit = keep(declared)
function explicit.<?run?>() end
---@type {}
local target = keep({})
function target.<?run?>() end
]], 2)
    check([[
Keys = Keys or {}
Keys.Up = 1
Keys[1] = 'Up'
Keys.Down = 2
Keys[2] = 'Down'
Lib = {}
function Lib.first() end
function Lib.second() end
Lib.tools = {}
Lib.tools.one = 1
Lib.tools.two = 2
---@type { name: string }
Options = {}
Options.name = 'ok'
Options.<?extra?> = true
]], 1)
    check([[
---@class Extensible
local M = { existing = 1 }
M.direct = 1
function M:update()
    self.added = 2
    local self = {}
    self.hidden = 3
end
---@type Extensible
local other
other.existing = 2
other.direct = 2
other.added = 3
other.<?hidden?> = 1
other.<?missing?> = 2
]], 2)
    check([[
---@class Module
---@field sub Sub
local M = {}
---@class Sub
M.sub = {}
function M.sub.count() end
---@type Sub
local instance
function instance.<?extra?>() end
do
    ---@type Module
    local M
    function M.sub.<?hidden?>() end
end
]], 2)
    check([[
---@meta
---@class Module
---@field sub Strict
local M = {}
---@class (exact) Strict
M.sub = {}
function M.sub:open() end
M.sub.<?extra?> = 1
]], 1)
    check([[
---@class (exact) Strict
---@field x integer
---@field [integer] string
local M = { x = 1, <?y?> = 2, [1] = 'a', [<?'z'?>] = 3 }
M.x = 2
M.<?y?> = 3
function M:init()
    self.x = 3
    self[2] = 'b'
    self.<?y?> = 4
    function self:<?extra?>() end
end
---@type Strict
local instance
instance.x = 4
instance.init = M.init
instance.<?y?> = 5
instance.<?extra?> = 6
]], 7)
    check([[
---@class GlobalObject
GlobalObject = {}
function GlobalObject:set()
    self.created = 1
end
---@type GlobalObject
local instance = {}
instance.created = 2
instance.<?extra?> = 1
]], 1)
    check([[
---@class(exact) Locked
---@field name string
Locked = { name = 'ok', <?extra?> = 1 }
function Locked:update()
    self.<?extra?> = 1
end
---@type Locked
local object
object.name = 'new'
object.<?extra?> = 2
]], 3)
    check([[
---@class Dictionary
---@field [string] any
---@type Dictionary
local dict
dict.anyKey = 1
---@type { x: number }
local record
record.x = 3
record.<?y?> = 2
---@type { x: number, [any]: any }
local open
open.y = 2
]], 1)
end

do
    local function check(script, count)
        local expected = {}
        for i = 1, count do
            expected[i] = 'duplicate-set-field'
        end
        expectDiagnostics(script, expected, nil, 'duplicate-set-field', true)
    end
    check([[
local m = {}
function m:f() end
---@diagnostic disable-next-line: duplicate-set-field
function m:f() end
---@diagnostic disable-next-line: duplicate-set-field
function m.g() end
function m.g() end
function <?m.h?>() end
function <?m.h?>() end
]], 2)
    check([[
local m = {}
function <?m:f?>() end
do
    function <?m:f?>() end
end
function <?m.g?>() end
<?m.g?> = function () end
]], 4)
    check([[
---@class Defined
Global = {}
function <?Global.f?>() end
function <?Global.f?>() end
]], 2)
    check([[
local m = {}
function m:f() end
local old = m.f
function m:f() return old(self) end
if test then
    function m:g() end
else
    function m:g() end
end
m.x = true
m.x = false
function m:other() end
do
    local m = {}
    function m:other() end
end
m = {}
function m:other() end
]], 0)
    check([[
---@meta
local m = {}
function m:f() end
function m:f() end
]], 0)
    check([[
local m = {}
function m:f() end
m:f()
function m:f() end
local old = m['f']
function m:f() return old(self) end
function m:init()
    function self:f() end
    function m:f() end
end
]], 0)
end

do
    local prefix = [[
---@param input { x: integer }?
local function outer(input)
    local value
    value = input
    if not value then return end
]]
    local function check(body, warn)
        expectDiagnostics(prefix .. body .. '\nend', warn and { 'type-need-check-nil' } or {}, nil, 'type-need-check-nil', true)
    end
    check('return function () return value.x end')
    check([[
    local function read() return <?value?>.x end
    value = nil
    return read
]], true)
    check([[
    local function clear() value = nil end
    return function () return <?value?>.x end, clear
]], true)
    check([[
    while running do
        value = input
        if not value then return end
        save(function () return <?value?>.x end)
    end
]], true)
end

TEST_FRAME('function CrossFileObject:f() end', function (_, uri, scope)
    local other = scope.uri / 'another-method.lua'
    local source <close> = ls.file.setServerText(other, 'function CrossFileObject:f() end')
    assert(scope:awaitSnapshot(other))
    local file = assert(ls.file.get(uri))
    ls.file.setClientText(uri, assert(file.serverText), file.clientVersion + 1)
    for _, diag in ipairs(ls.feature.diagnostic(uri) or {}) do
        assert(diag.code ~= 'duplicate-set-field', diag.message)
    end
    scope.vm:publish(other, nil)
    scope.vm:flushPublications()
end)

expectDiagnostics([[
---@operator <?mull?>(integer, integer): number
]], { 'cats-unknown-operator' }, nil, 'cats-unknown-operator', true)
expectDiagnostics([[
---@operator lt(integer, integer): <?string?>
---@operator eq(string, integer): boolean
---@operator le(string, integer): boolean
]], { 'cats-invalid-operator' }, nil, 'cats-invalid-operator', true)
expectDiagnostics([[
---@operator add(string): integer
---@operator unm: integer
---@operator call: string
---@operator sar(integer, integer): integer
]], { 'cats-invalid-operator', 'cats-invalid-operator', 'cats-invalid-operator' }, nil, 'cats-invalid-operator')
expectDiagnostics([[
---@class Compatible
---@operator add: Compatible
---@operator div(string|integer): Compatible
---@operator call(): Compatible
---@operator call: Compatible
---@operator eq(Compatible): boolean
---@operator bnot(string): string
]], {}, nil, 'cats-invalid-operator')

expectDiagnostics([[
local x, y, z
x = <?x or 0 + 1?>
x = <?x + y or 0?>
x = x and y or '' .. z
x = x or -1
x = x or (0 + 1)
x = (x + y) or 0
x = x + 1 or 0
x = x + (y or 0)
]], { 'ambiguity-1', 'ambiguity-1' }, nil, 'ambiguity-1', true)

expectDiagnostics([=[
local a = 1
---@cast a <?string?>
local b = a --[[@as <?integer?>]]
local c = a --[[@as string]]
---@cast a +integer
---@cast a -string
]=], { 'type-cast-mismatch', 'type-cast-mismatch' }, nil, 'type-cast-mismatch', true)

expectDiagnostics([=[
---@param p string?
---@param x any
---@param y unknown?
local function test(p, x, y)
    local a = p --[[@as number?]]
    local b = y --[[@as integer]]
    local c = x --[[@as string]]
    if p then
        ---@cast p <?integer?>
    end
end
]=], { 'type-cast-mismatch' }, nil, 'type-cast-mismatch', true)
expectDiagnostics([=[
---@param p string|integer
local function test(p)
    local b = p --[[@as integer|boolean]]
    ---@cast p integer|string
    ---@cast p +boolean
    ---@cast p -string
    ---@cast p ?
end
]=], {}, nil, 'type-cast-mismatch')

expectDiagnostics([[
global g = nil
---@cast g <?integer?>
]], { 'type-cast-mismatch' }, { ['Lua.runtime.version'] = 'Lua 5.5' }, 'type-cast-mismatch', true)

expectDiagnostics([=[
---@return fun(): (string, ...: string|integer)
local function captures() end
for _, _, pos in captures() do
    ---@cast pos integer
end
---@alias Context { ast: table, options: table }
local ctx = { ast = {} }
---@cast ctx Context
]=], {}, nil, 'type-cast-mismatch')
expectDiagnostics([=[
---@class Slot: integer
---@class Cursor: string
---@alias SlotNumber 0 | 1
---@param key 'bag' | 'bar'
---@param slot Slot
---@param state 'normal' | 'hover'
---@param value SlotNumber | false
local function test(key, slot, state, value)
    local map = { bag = 0, bar = 1 }
    local mapped = map[key] --[[@as Slot?]]
    local reverse = slot --[[@as SlotNumber]]
    local text = state --[[@as Cursor]]
    ---@cast value Slot
end
]=], {}, nil, 'type-cast-mismatch')

expectDiagnostics([=[
---@class Slot: integer
---@class Cursor: string
---@param wrong 'bar' | false
---@param slot Slot
---@param numbers 1 | 2
local function test(wrong, slot, numbers)
    local bad = (wrong or 1.5) --[[@as <?Slot?>]]
    local reverse = slot --[[@as <?'x' | 'y'?>]]
    local text = numbers --[[@as <?Cursor?>]]
    ---@cast numbers <?3 | 4?>
end
]=], { 'type-cast-mismatch', 'type-cast-mismatch', 'type-cast-mismatch', 'type-cast-mismatch' }, nil, 'type-cast-mismatch', true)

expectDiagnostics([=[
---@class Slot: integer
---@param number 0 | 1
---@param use fun(slot: Slot)
local function test(number, use)
    use(number)
end
]=], { 'type-param-mismatch' }, nil, 'type-param-mismatch')

expectDiagnostics([=[
---@class ModifierKey: integer
---@class Caption: string
---@class Switch: boolean
local key = 42 --[[@as ModifierKey]]
local optional = 1 --[[@as ModifierKey?]]
local label = 'start' --[[@as Caption]]
local switch = false --[[@as Switch]]
local bad = 1.5 --[[@as ModifierKey]]
local wrong = '42' --[[@as ModifierKey]]
local other = 42 --[[@as 43]]
]=], { 'type-cast-mismatch', 'type-cast-mismatch', 'type-cast-mismatch' }, nil, 'type-cast-mismatch', true)

expectDiagnostics([=[
local x = {}
local s = x --[[@as <?string?>]]
]=], { 'type-cast-mismatch' }, nil, 'type-cast-mismatch', true)

do
    local rule = 'cannot-infer-type'
    local enabled = { ['Lua.diagnostics.neededFileStatus'] = { [rule] = 'Any' } }
    expectDiagnostics('local function f(x) return x end', {}, nil, rule)
    expectDiagnostics([[
---@param a any
---@param b unknown
---@param c unknown?
local function f(a, b, c, <?d?>)
    local copy = d
    return copy
end
---@param cb fun(x: string)
local function run(cb) end
run(function (x) return x end)
]], { rule }, enabled, rule, true)
    local reports = assert(expectDiagnostics([[
---@diagnostic disable-next-line: no-unknown
local function f(x) end
local function g(<?y?>) end
]], { rule }, {
        ['Lua.diagnostics.neededFileStatus'] = { ['no-unknown'] = 'Any' },
        ['Lua.diagnostics.severity'] = { ['no-unknown'] = 'Information' },
    }, rule, true))
    lt.assertEquals(reports[1].level, 3)
    expectDiagnostics('---@diagnostic disable: no-unknown, cannot-infer-type', {}, enabled, 'unknown-diag-code')
    expectDiagnostics('local function f(x) end', {}, {
        ['Lua.diagnostics.neededFileStatus'] = { [rule] = 'Any' },
        ['Lua.diagnostics.disable'] = { 'no-unknown' },
    }, rule)
end

expectDiagnostics([[
local function test(<?left?>, <?right?>)
    local a = left
    local b = a
    return b, right
end
]], { 'cannot-infer-type', 'cannot-infer-type' }, {
    ['Lua.diagnostics.neededFileStatus'] = { ['no-unknown'] = 'None', ['cannot-infer-type'] = 'Any' },
}, 'cannot-infer-type', true)

expectDiagnostics([[
local <?missing?> = unknownFunction()
local copy = missing
return copy
]], { 'cannot-infer-type' }, {
    ['Lua.diagnostics.neededFileStatus'] = { ['cannot-infer-type'] = 'Any' },
}, 'cannot-infer-type', true)

expectDiagnostics([[
---@class Box
---@field private secret integer
---@field(protected) shared integer
---@field(private, package) localField string
---@field(package, private) alternate string
local Box = {}
---@private
function Box:hidden() end
---@package
---@private
function Box:available() end
---@type Box
local obj
obj.<?secret?> = 1
obj:<?hidden?>()
obj:available()
Box.secret = 1
function Box:test()
    obj.secret = 3
    obj:hidden()
    return self.secret
end
---@class Child: Box
local Child = {}
function Child:test()
    obj.<?secret?> = 4
    return obj.shared
end
return obj.<?shared?>, obj.localField, obj.alternate, obj[<?'secret'?>]
]], { 'invisible', 'invisible', 'invisible', 'invisible', 'invisible' }, nil, 'invisible', true)

TEST_FRAME([[
---@class Account
---@field package localOnly boolean
local Account = {}
---@type Account
local other
function Account:copy()
    other:internal()
    return other.key, other.<?remoteOnly?>, self.localOnly
end
---@class Admin: Account
local Admin = {}
function Admin:copy()
    return other.<?key?>, other.shared
end
other:<?internal?>()
return other.<?remoteOnly?>, other.localOnly
]], function (marks, uri, scope)
    local source = scope.uri / 'remote-members.lua'
    local file <close> = ls.file.setServerText(source, [[
---@class Account
---@field(package, private) key integer
---@field(protected, package) shared string
---@field package remoteOnly boolean
local Account = {}
---@package
---@private
function Account:internal() end
]])
    assert(scope:awaitSnapshot(source))
    local found = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'invisible' then
            found[#found+1] = { diag.start, diag.finish }
        end
    end
    lt.assertEquals(found, marks['?'])
    scope.vm:publish(source, nil)
end)

do
    local rule = 'unreachable-code'
    local function check(script, count)
        local expected = {}
        for i = 1, count do
            expected[i] = rule
        end
        expectDiagnostics(script, expected, nil, rule, true)
    end
    check([[
---@return never
local function stop() end
local current = { handler = stop }
local fixed = { handler = stop }
function current.set(handler)
    current.handler = handler
end
function current.run()
    current.handler()
    Consume(1)
end
function fixed.run()
    fixed.handler()
    <?Consume(2)?>
end
]], 1)
    check([[
local function f(x)
    if x then return 1 else return 2 end
    <?Consume(x)?>
end
]], 1)
    check([[
if false then <?Consume(1)?> end
while true do Consume(2) end
<?Consume(3)?>
]], 2)
    check([[
---@param x string
local function f(x)
    if not x then return end
    if not x then <?Consume(1)?> end
    x = nil
    if not x then Consume(2) end
end
]], 1)
    check([[
local function f(x)
    local function mutate() x = nil end
    if not x then return end
    mutate()
    if not x then Consume(1) end
end
]], 0)
    check([[
while true do
    if choose() then goto more end
    break
    <?Consume(1)?>
    ::more::
    Consume(2)
end
Consume(3)
]], 1)
    check([[
---@return never
local function quit() end
quit()
<?Consume(1)?>
]], 1)
    check([[
---@overload fun(x: boolean): never
---@overload fun(x: string): string
local function maybe(x) end
maybe('x')
Consume(1)
]], 0)
    check([[
while true do
    break
    ---@diagnostic disable-next-line: code-after-break
    Consume(1)
end
]], 0)
end

expectDiagnostics([[
--!include assert
---@param item {id: integer}?
local function run(item)
    print(item ~= nil)
    Consume(<?item?>.id)
    assert(item ~= nil)
    Consume(item.id)
    item = nil
    Consume(<?item?>.id)
end
]], { 'type-need-check-nil', 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
--!include assert
---@param root { info: table? }
local function build(root)
    assert(root.info)
    if ready then
        root.info[#root.info+1] = create()
    end
    root.info[#root.info+1] = create()
    root.info = nil
    return <?root.info?>.id
end
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)

expectDiagnostics([[
---@narrow v
local function ensure(v) end
---@narrow v string
local function check(v) end
---@param x string|integer
local function use(x)
    check(x)
    ensure(x)
    Consume(x)
end
local function fail()
    check(1)
    <?Consume(1)?>
end
ensure(false)
<?Consume(2)?>
]], { 'unreachable-code', 'unreachable-code' }, nil, 'unreachable-code', true)

expectDiagnostics([[
---@return never
local function quit() end
quit = function () end
quit()
Consume(1)
]], {}, nil, 'unreachable-code')
expectDiagnostics([[
while true do
    break
    Consume(1)
end
]], {}, { ['Lua.diagnostics.disable'] = { 'code-after-break' } }, 'unreachable-code')

expectDiagnostics([[
---@return boolean
local function probe() return false end
---@narrow value
local function check(value) end
check(probe())
check?(false)
Consume(1)
]], {}, { ['Lua.runtime.nonstandardSymbol'] = { '?(' } }, 'unreachable-code')

do
    local config = { ['Lua.diagnostics.groupFileStatus'] = { await = 'Any' } }
    local prelude = [[
---@async
local function wait() end
local function sync() end
]]
    local function check(text, count, rule)
        rule = rule or 'await-in-sync'
        local expected = {}
        for i = 1, count do
            expected[i] = rule
        end
        expectDiagnostics(prelude .. text, expected, config, rule, true)
    end

    check([[
---@async a # only a
---@param a async fun()
---@param b async fun()
local function run(a, b)
    a()
    <?b?>()
end
local function use()
    run(sync, wait)
    <?run?>(wait, sync)
end
]], 2)
    check([[
---@param a async fun()
---@param b async fun()
local function run(a, b)
    a()
    b()
end
---@param f async fun()
local function store(f) return f end
local function use()
    <?run?>(sync, wait)
    <?run?>(wait, sync)
    run(sync, sync)
    store(wait)
end
]], 2)
    check([[
---@async a, b @ execute
---@param a async fun()
---@param b async fun()
local function run(a, b) end
---@type async[a, b] fun(a: async fun(), b: async fun())
local inline
local function use()
    <?run?>(sync, wait)
    <?inline?>(wait, sync)
    <?inline?>(sync, wait)
    inline(sync, sync)
end
]], 3)
    check([[
---@async <?bad?> -- typo
local function run(f) end
---@type async[<?bad?>] fun(f: async fun())
local inline
]], 2, 'cats-undefined-param')
    check([[
---@async bad
---@param f async fun()
local function run(f) <?f?>() end
local function use()
    run(wait)
end
]], 1)
    check([[
---@param f fun()
local function syncOnly(f) f() end
---@param f async fun()
local function store(f) return f end
syncOnly(<?wait?>)
syncOnly(sync)
store(wait)
]], 1, 'not-yieldable')
    check([[
---@overload async[f] fun<...R>(f: async fun(...): (...R), ...any): (true, ...R)
local function protect(f, ...) end
local function use()
    <?protect?>(wait)
    protect(sync)
end
]], 1)
end

expectDiagnostics([[
local co = {}
---@param f async fun(...):...
function co.create(f) end
---@async f
---@param f async fun()
local function protect(f) end
---@param callbacks async fun()[]
local function waitAll(callbacks)
    local callback = callbacks[1]
    co.create(function ()
        protect(callback)
    end)
end
]], {}, anyStatusAwait, 'await-in-sync')

do
    local source = [[
---@async
local function dialog() end
local function helper()
    <?dialog?>()
end
local function recursive()
    recursive()
end
---@async
local function index()
    helper()
    recursive()
end
]]
    local function check(enabled, propagate, count)
        local config = {
            ['Lua.hint.await'] = enabled,
            ['Lua.hint.awaitPropagate'] = propagate,
            ['Lua.hint.paramName'] = 'Disable',
            ['Lua.diagnostics.neededFileStatus'] = { ['await-in-sync'] = 'Any' },
        }
        expectDiagnostics(source, { 'await-in-sync' }, config, 'await-in-sync', true)
        local result, err = TEST_FRAME(source, function (_, uri, scope)
            local ast = assert(scope:awaitSnapshot(uri))
            local task <close> = ls.task.create()
            local hints = ls.feature.calls.hints(scope, uri, ast, 0, #source, task)
            local offsets = {}
            for _, hint in ipairs(hints) do
                if hint.text == 'await' then
                    offsets[#offsets+1] = hint.offset
                end
            end
            return offsets
        end, config)
        assert(result, err)
        lt.assertEquals(#result, count)
        if count > 0 then
            lt.assertEquals(result[1], assert(source:find('<?', 1, true)) - 1)
        end
    end
    check(false, true, 0)
    check(true, false, 1)
    check(true, true, 2)
end

expectDiagnostics([[
--!include pcall
---@async
local function wait() end
local function use()
    <?pcall?>(wait)
    <?xpcall?>(wait, print)
    pcall(print)
end
]], { 'await-in-sync', 'await-in-sync' }, anyStatusAwait, 'await-in-sync', true)

expectDiagnostics([[
---@meta coroutine

---@class CoroutineLib
coroutine = {}

---
---coroutine.create
---
---@param f async fun(...):...
---@return thread
---@nodiscard
function coroutine.create(f) end

local original = coroutine.create
---@type $original
coroutine.create = function (f) return original(f) end

---@async
local function wait() end
local co = coroutine.create(function ()
    wait()
end)
]], {}, anyStatusAwait, 'await-in-sync')

expectDiagnostics([[
---@async
local function wait() end
local function sync() end
---@alias Execute async[f] fun(f: async fun())
---@type Execute
local execute
local obj = {}
---@async f -- callback
---@param f async fun()
function obj:run(f) f() end
local function use()
    <?execute?>(wait)
    execute(sync)
    <?obj:run?>(wait)
    obj:run(sync)
    <?obj.run?>(obj, wait)
end
]], { 'await-in-sync', 'await-in-sync', 'await-in-sync' }, anyStatusAwait, 'await-in-sync', true)

expectDiagnostics([[
---@async
local function wait() end
---@param f fun()
local function use(f) end
use(<?wait?>)
]], { 'not-yieldable' }, {
    ['Lua.diagnostics.neededFileStatus'] = { ['not-yieldable'] = 'Any' },
}, 'not-yieldable', true)

local properties = [[
---@class Timeout
---@field (get) value integer
---@field (set) value string
---@field (readonly) id integer
local t = { id = 1 }
t.value = '2s'
---@type integer
local duration = t.value
t.value = <?false?>
t.<?id?> = 2
]]
expectDiagnostics(properties, { 'type-assign-mismatch', 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)
expectDiagnostics(properties:gsub('<%?(%w+)%?>', '%1'), {}, nil, 'cats-duplicate-field')
expectDiagnostics([[
---@class Parent
---@field (get) name string
---@field (set) name integer
---@class Child: Parent
---@field (private, set) name string
---@type Child
local child
local text = child.name
child.<?name?> = 's'
]], { 'invisible' }, nil, 'invisible', true)
expectDiagnostics([[
---@class Base
---@field value integer
---@class Sub: Base
---@field (get) value integer
---@type Sub
local sub
sub.value = 2
---@class Locked: Base
---@field (readonly) value integer
---@type Locked
local locked
locked.<?value?> = 2
]], { 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
---@class TargetMove
---@field speed number
---@field target string
---@field offset number
---@class LineMove
---@field speed number
---@field angle number
local obj = {}
---@param data TargetMove
function obj:follow(data) end
---@param data LineMove
function obj:line(data) end
local function run(flag)
    local data = { speed = 1 }
    if flag then
        data.target = 'A'
        obj:follow(<?data?>)
        data.offset = 0
        obj:follow(data)
    else
        data.angle = 90
        obj:line((data))
        obj:follow(<?data?>)
    end
    obj:line(<?data?>)
end
]], { 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@class ChildRecord
---@field id integer
---@class ParentRecord
---@field child ChildRecord
---@param p ParentRecord
local function accept(p) end
accept { child = { id = 1 } }
local existing = { id = 2 }
accept { child = <?existing?> }
]], { 'type-param-mismatch' }, { ['Lua.type.strictClassCheck'] = true }, 'type-param-mismatch')

expectDiagnostics([[
---@generic T
---@param t T
---@return T
local function keep(t) return t end
---@class Fresh
---@field id integer
local a = keep { id = 1 }
local old = { id = 1 }
---@class Existing
---@field id integer
local b = <?keep(old)?>
---@class Invalid
---@field id integer
local c = keep { id = <?'wrong'?> }
]], { 'type-assign-mismatch', 'type-assign-mismatch' }, { ['Lua.type.strictClassCheck'] = true }, 'type-assign-mismatch', true)

expectDiagnostics([[
---@class Frozen
---@field (readonly) id integer
local Frozen = {}
function Frozen:__init()
    self.<?id?> = 1
end
function Frozen:change()
    self[<?'id'?>] = 2
end
---@type Frozen
local first = { id = 3 }
---@type Frozen
local bad = { id = <?'wrong'?> }
first.<?id?> = 4
]], { 'type-assign-mismatch', 'type-assign-mismatch', 'type-assign-mismatch', 'type-assign-mismatch' }, nil, 'type-assign-mismatch', true)

expectDiagnostics([[
---@param obj table
local function send(obj) end
send(<?Object?>)
local function read()
    send(Object)
    send(<?Wrong?>)
end
local function init()
    Object = {}
    Wrong = 42
end
init()
read()
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@param obj table
local function release(obj) end
local function reset()
    if Object then release(Object) end
    Object = {}
end
reset()
reset()
]], {}, nil, 'type-param-mismatch')

expectDiagnostics([[
---@class Placeholder
local M = {}
---@param t table
local function send(t) end
function M:reset()
    self.value = nil
    send(<?self.value?>)
end
---@type Placeholder
Holder = make()
---@type Placeholder
OtherHolder = make()
Holder.value = 42
send(<?Holder.value?>)
send(OtherHolder.value)
---@type Placeholder
local third = make()
third.value = nil
send(<?third.value?>)
]], { 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

do
    local create = [[
---@class CountTimer
---@field step fun(self: CountTimer)
---@field remove fun(self: CountTimer)
---@return CountTimer
local function create() end
local timer
]]
    expectDiagnostics(create .. [[
register(function()
    if not timer then timer = create() end
    timer:step()
    if finished then timer:remove() end
end)
timer = timer or create()
]], {}, nil, 'type-need-check-nil', true)
    expectDiagnostics(create .. [[
local function stop() timer = nil end
register(function()
    if not timer then timer = create() end
    timer:step()
    if finished then timer:remove() end
    stop()
    if finished then <?timer?>:remove() end
end)
timer = timer or create()
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)
    local typed = create:gsub('local timer', '---@type CountTimer?\nlocal timer')
    local function uncertain(assign)
        expectDiagnostics(typed .. assign .. [[

register(function()
    if not timer then timer = create() end
    timer:step()
    timer:remove()
    reset()
    <?timer?>:remove()
end)
]], { 'type-need-check-nil' }, nil, 'type-need-check-nil', true)
    end
    uncertain([[
---@return CountTimer?
local function maybe() end
local function reset() timer = maybe() end]])
    uncertain([[
---@return CountTimer, CountTimer?
local function pair() end
local function reset() local first; first, timer = pair() end]])
    uncertain('local function reset() timer = unknown() end')
    uncertain([[
---@return any
local function untyped() end
local function reset() timer = untyped() end]])
end

expectDiagnostics([[
---@param word string
local function score(word) end
---@param n integer
local function count(n) end
---@param words string[]
local function filter(words)
    local list = {}
    for i = 1, #words do
        local word = words[i]
        if word ~= '' then list[#list+1] = word end
    end
    if #list == 0 then return list end
    score(list[1])
    for i = 1, #list do
        score(list[i])
        if list[i] == 'skip' then list[i] = nil end
    end
    count(<?list[1]?>)
    return list
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@class Root
---@field name? string
---@class Data: Root
---@field name string
---@class Bag: Data, Root
---@class Slot: Root, Bag
---@class Incomplete: Bag
---@field name? string

---@param value Bag
local function take(value) end

---@param slot Slot
---@param either Bag | Slot
---@param broken Incomplete
local function use(slot, either, broken)
    take(slot)
    take(either)
    take(<?broken?>)
end
]], { 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

do
    local code = 'type-param-mismatch'
    expectDiagnostics([[
---@param options { id: integer, extra, label? }
local function configure(options) end
configure({ id = 1, extra = true })
configure({ id = 1, extra = 'ok', label = 2 })
configure(<?{ id = 1 }?>)
configure({ id = <?false?>, extra = true })
]], { code, code }, nil, code)
end

expectDiagnostics([[
local function test_case() end
<?local function other() end?>
]], { 'unused-function' }, {
    ['Lua.diagnostics.unusedLocalExclude'] = { 'test_*' },
}, 'unused-function', true)

expectDiagnostics([[
---@alias Task<T> async fun(): T
---@type Task<string>
local function loadText() return 'ok' end
---@alias Wait async fun()
---@type Wait
local function wait() end
local function sync()
    <?loadText?>()
    <?wait?>()
end
]], { 'await-in-sync', 'await-in-sync' }, anyStatusAwait, 'await-in-sync', true)

for _, weak in ipairs { false, true } do
    local diagnostics = expectDiagnostics([[
---@class Player
---@class Mage
---@overload fun(c: Player, field: 'hp')
---@overload fun(c: Mage, field: 'mana')
local function change(...) end
---@type Player, Player|Mage
local player, actor
change(player, <?'mana'?>)
change(actor, <?'missing'?>)
]] .. (weak and "change(actor, 'hp')" or "change(<?actor?>, 'hp')"),
        weak and { 'type-param-mismatch', 'type-param-mismatch' }
             or { 'type-param-mismatch', 'type-param-mismatch', 'type-param-mismatch' },
        { ['Lua.type.weakUnionCheck'] = weak }, 'type-param-mismatch', true)
    assert(diagnostics and diagnostics[1].message:find('hp', 1, true))
end

expectDiagnostics([[
---@class A
---@class B
---@overload fun(c: A, n: integer, field: 'hp'|'max_hp')
---@overload fun(c: B, n: integer, field: 'mana'|'cooldown')
local function set(...) end
---@type A
local a
set(a, 1, <?'mana'?>)
set(a, <?false?>, 'hp')
set(a, 1, 'max_hp')
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)

expectDiagnostics([[
---@alias Ratio 0.125 | 0.25 | 1 | 2
---@alias Flag
---| 0x10
---| -0x20
---@param ratio Ratio
---@param flag Flag
local function use(ratio, flag) end
use(0.125, 16)
use(1, -32)
use(<?0?>, 0x10)
use(2, <?1?>)
]], { 'type-param-mismatch', 'type-param-mismatch' }, nil, 'type-param-mismatch', true)
