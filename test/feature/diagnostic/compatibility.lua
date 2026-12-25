local compatibility = require 'config.compatibility'

do
    local define = require 'feature.diagnostic.define'
    local v3 = {
        ['duplicate-doc-param'] = 'cats-duplicate-param',
        ['duplicate-doc-field'] = 'cats-duplicate-field',
        ['duplicate-doc-alias'] = 'cats-duplicate-alias',
        ['undefined-doc-name'] = 'cats-undefined-name',
        ['undefined-doc-class'] = 'cats-undefined-class',
        ['undefined-doc-param'] = 'cats-undefined-param',
        ['doc-field-no-class'] = 'cats-field-no-class',
        ['circle-doc-class'] = 'cats-circle-class',
        ['incomplete-signature-doc'] = 'cats-incomplete-signature',
        ['missing-global-doc'] = 'cats-missing-global',
        ['missing-local-export-doc'] = 'cats-missing-local-export',
        ['unknown-cast-variable'] = 'cats-unknown-cast-variable',
        ['unknown-operator'] = 'cats-unknown-operator',
    }
    for old, current in pairs(v3) do
        lt.assertEquals(define.canonicalName(old), current)
        assert(define.diagnosticDatas[current] and not define.diagnosticDatas[old])
    end
    for name in pairs(define.diagnosticDatas) do
        assert(not name:match('^doc%-'), name)
        if name:match('^cats%-') then
            local preview = name:gsub('^cats%-', 'doc-')
            assert(v3[preview] or not define.matches(preview, name))
            assert(define.matches('cats-*', name))
            assert(not define.matches('doc-*', name))
        end
    end
    assert(not define.matches('invalid-operator', 'cats-invalid-operator'))
    assert(not define.matches('invalid-format-tag', 'cats-invalid-format-tag'))
    assert(define.matches('doc-*', 'doc-custom'))

    TEST_FRAME([[
---@diagnostic disable-next-line: doc-field-no-class
---@field id integer
---@diagnostic disable-next-line: undefined-doc-name
---@type MissingV3
local a
---@diagnostic disable-next-line: doc-undefined-name
---@type <?MissingPreview?>
local b
---@diagnostic disable-next-line: cats-*
---@type MissingCurrent
local c
return a, b, c
]], function (marks, uri)
        local reported, unknown = 0, 0
        for _, diag in ipairs(ls.feature.diagnostic(uri) or {}) do
            if diag.code == 'cats-undefined-name' then
                reported = reported + 1
                lt.assertEquals(diag.start, marks['?'][1][1])
                lt.assertEquals(diag.level, ls.spec.DiagnosticSeverity.Error)
            elseif diag.code == 'unknown-diag-code' then
                unknown = unknown + 1
                assert(diag.message:find('doc-undefined-name', 1, true))
            end
            assert(diag.code ~= 'cats-field-no-class')
        end
        lt.assertEquals(reported, 1)
        lt.assertEquals(unknown, 1)
    end, {
        ['Lua.diagnostics.disable'] = { 'doc-*' },
        ['Lua.diagnostics.severity'] = { ['undefined-doc-name'] = 'Error' },
    })
end

do
    ---@type table<string, string?>
    local codes = compatibility.codes
    codes['fixture-first'] = 'fixture-second'
    codes['fixture-second'] = 'syntax-break-outside-loop'
    local cleanup <close> = function ()
        codes['fixture-first'] = nil
        codes['fixture-second'] = nil
    end

    TEST_FRAME([[
---@diagnostic disable-next-line: fixture-first
break
---@diagnostic disable-next-line: break-outside-loop
<?break?>
]], function (marks, uri)
        local reported, unknown = 0, 0
        for _, diag in ipairs(ls.feature.diagnostic(uri) or {}) do
            assert(diag.code ~= 'fixture-first' and diag.code ~= 'fixture-second')
            if diag.code == 'syntax-break-outside-loop' then
                reported = reported + 1
                lt.assertEquals(diag.start, marks['?'][1][1])
            elseif diag.code == 'unknown-diag-code' then
                unknown = unknown + 1
                assert(diag.message:find('break-outside-loop', 1, true))
            end
        end
        lt.assertEquals(reported, 1)
        lt.assertEquals(unknown, 1)
    end)

    TEST_FRAME('break', function (_, uri)
        for _, diag in ipairs(ls.feature.diagnostic(uri) or {}) do
            assert(diag.code ~= 'syntax-break-outside-loop')
        end
    end, { ['Lua.diagnostics.disable'] = { 'fixture-first' } })
end

do
    ---@async
    ---@param directive string
    ---@param expected table<string, boolean>
    ---@param disabled? string[]
    local function check(directive, expected, disabled)
        TEST_FRAME(directive .. [[

<?MissingCompatibilityGlobal?>()
local x <const> = 1
<?x?> = 2
<?break?>
]], function (marks, uri)
            local found = {}
            local positions = {
                ['undefined-global'] = 1,
                ['syntax-set-const'] = 2,
                ['syntax-break-outside-loop'] = 3,
            }
            for _, diag in ipairs(ls.feature.diagnostic(uri)) do
                assert(diag.code ~= 'unknown-diag-code', diag.message)
                local index = positions[diag.code]
                if index then
                    assert(not found[diag.code])
                    lt.assertEquals(diag.start, marks['?'][index][1])
                    lt.assertEquals(diag.finish, marks['?'][index][2])
                    found[diag.code] = true
                end
            end
            lt.assertEquals(found, expected)
        end, { ['Lua.diagnostics.disable'] = disabled })
    end

    local syntax = { ['syntax-set-const'] = true, ['syntax-break-outside-loop'] = true }
    local semantic = { ['undefined-global'] = true }
    check('---@diagnostic disable', syntax)
    check('---@diagnostic disable: *', {})
    check('---@diagnostic disable: syntax-*', semantic)
    check('', semantic, { 'syntax-*' })
    check('', syntax, { '*-global' })
    check('', {}, { '*' })
end

TEST_FRAME([[
---@diagnostic disable: unused-*
local function hidden() end
---@diagnostic enable: unused-function
local ignored = 1
---@diagnostic disable-next-line: *-function
local function temporary() end
<?local function visible() end?>
]], function (marks, uri)
    local count = 0
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'unused-local' and diag.code ~= 'unknown-diag-code', diag.message)
        if diag.code == 'unused-function' then
            count = count + 1
            lt.assertEquals(diag.start, marks['?'][1][1])
            lt.assertEquals(diag.finish, marks['?'][1][2])
        end
    end
    lt.assertEquals(count, 1)
end, { ['Lua.diagnostics.neededFileStatus'] = { ['unused-*'] = 'Any' } })

TEST_FRAME([[
---@type string
local first = 1 ---@diagnostic disable-line: assign-type-mismatch
---@type string
local second = 2 ---@diagnostic disable-line: type-*
---@type string
local third = <?3?>
]], function (marks, uri)
    local count = 0
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'unknown-diag-code' and diag.code ~= 'assign-type-mismatch', diag.message)
        if diag.code == 'type-assign-mismatch' then
            count = count + 1
            lt.assertEquals(diag.start, marks['?'][1][1])
            lt.assertEquals(diag.finish, marks['?'][1][2])
            lt.assertEquals(diag.level, ls.spec.DiagnosticSeverity.Information)
        end
    end
    lt.assertEquals(count, 1)
end, {
    ['Lua.diagnostics.neededFileStatus'] = { ['assign-type-mismatch'] = 'Any' },
    ['Lua.diagnostics.severity'] = { ['assign-type-mismatch'] = 'Information' },
})

TEST_FRAME('<?local function unused() end?>', function (marks, uri, scope)
    local child = scope.uri / 'diagnostic-compatibility'
    local rc = child / '.luarc.json'
    local source = child / 'main.lua'
    local file <close> = ls.file.setServerText(source, 'local function unused() end')
    assert(scope:awaitSnapshot(source))
    ---@async
    local function check(target, level)
        local levels = {}
        for _, diag in ipairs(ls.feature.diagnostic(target)) do
            if diag.code == 'unused-function' then
                lt.assertEquals(diag.start, marks['?'][1][1])
                lt.assertEquals(diag.finish, marks['?'][1][2])
                levels[#levels+1] = diag.level
            end
        end
        lt.assertEquals(levels, { level })
    end
    scope.config:applyRC(rc, {
        ['diagnostics.severity'] = { ['unused-*'] = 'Hint' },
        ['diagnostics.neededFileStatus'] = { ['unused-*'] = 'Any' },
    })
    check(source, ls.spec.DiagnosticSeverity.Hint)
    check(uri, ls.spec.DiagnosticSeverity.Error)
    scope.config:removeRC(rc)
    check(source, ls.spec.DiagnosticSeverity.Error)
    scope.vm:publish(source, nil)
end, {
    ['Lua.diagnostics.severity'] = { ['unused-function'] = 'Error' },
    ['Lua.diagnostics.neededFileStatus'] = { ['unused-function'] = 'Any' },
})

TEST_FRAME([=[
<?local?> x = 1
local y = 2 ---@diagnostic disable-line: myproject-*
--[[@@@diagnostic myproject-invalid-event
push(document:range(0, 5), 'event')
push(document:range(12, 17), 'hidden event')
]]
--[[@@@diagnostic myproject-invalid-path
push(document:range(0, 5), 'path')
push(document:range(12, 17), 'hidden path')
]]
]=], function (marks, uri, scope)
    ---@async
    local function check(expected)
        local found = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            assert(diag.code ~= 'metaprogram' and diag.code ~= 'unknown-diag-code', diag.message)
            if diag.code == 'myproject-invalid-event' or diag.code == 'myproject-invalid-path' then
                lt.assertEquals(diag.start, marks['?'][1][1])
                lt.assertEquals(diag.finish, marks['?'][1][2])
                lt.assertEquals(diag.level, ls.spec.DiagnosticSeverity.Information)
                found[diag.code] = true
            end
        end
        lt.assertEquals(found, expected)
    end
    check { ['myproject-invalid-event'] = true, ['myproject-invalid-path'] = true }
    scope.config:set(scope.uri, 'Lua.diagnostics.disable', { '*-path' })
    check { ['myproject-invalid-event'] = true }
    scope.config:set(scope.uri, 'Lua.diagnostics.disable', { 'myproject-*' })
    check {}
end, {
    ['Lua.diagnostics.neededFileStatus'] = { ['myproject-*'] = 'Any' },
    ['Lua.diagnostics.severity'] = { ['myproject-*'] = 'Information' },
    ['Lua.diagnostics.disable'] = {},
})

local option = 'Lua.type.inferParamType'
for _, config in ipairs {
    {},
    { [option] = false, ['Lua.type.maxUnionVariants'] = 1, ['Lua.type.inferTableSize'] = 1 },
    { [option] = true, ['Lua.type.maxUnionVariants'] = 100000, ['Lua.type.inferTableSize'] = 100000 },
} do
    TEST_FRAME([[
---@type 'a'|'b'|'c'
local value = 'c'
---@type integer
local i
local a = { 1, 2, 'tail' }
return a[i], a[3]
]], function (_, uri, scope)
        for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
            assert(diagnostic.code ~= 'assign-type-mismatch')
        end
        local vm = scope.vm
        local ast = assert(vm.files[uri])
        local read = require 'test.vm.return-read'(ast)
        local result = vm:evaluate(uri, read)
        lt.assertEquals(ls.vm.viewBoundValue(result), '1 | 2 | "tail"')
        lt.assertEquals(vm:evaluate(uri, ast.next[read]), 'tail')
    end, config)
    TEST_FRAME([[
local function <?identity?>(<?x?>)
    print(x.<??>id)
    return x
end
local result = identity { id = 1 }
return result.<?id?>
]], function (marks, uri)
        local positions = marks['?']
        local signature = assert(ls.feature.hover(uri, positions[1][1]))
        lt.assertEquals(signature.items[2].label, 'function identity(x: { id: 1 })\n  -> { id: 1 }')
        local parameter = assert(ls.feature.hover(uri, positions[2][1]))
        assert(parameter.value:find('id: 1', 1, true), parameter.value)
        local found = false
        for _, item in ipairs(ls.feature.completion(uri, positions[3][1])) do
            if item.label == 'id' then
                found = true
            end
        end
        assert(found)
        local result = assert(ls.feature.hover(uri, positions[4][1]))
        lt.assertEquals(result.items[1].label, '(field) result.id: 1')
    end, config)

    TEST_FRAME([[
---@param callback fun(value: { id: integer })
local function use(callback) end
local function consume(<?value?>)
    return value.<??>id
end
use(consume)
]], function (marks, uri)
        local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
        assert(hover.value:find('id: integer', 1, true), hover.value)
        local found = false
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][2][1])) do
            if item.label == 'id' then
                found = true
            end
        end
        assert(found)
    end, config)

    TEST_FRAME([[
---@param x any
local function consume(<?x?>) end
consume { id = 1 }
]], function (marks, uri)
        local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
        lt.assertEquals(hover.items[1].label, '(parameter) x: any')
    end, config)
end
