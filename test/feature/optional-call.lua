local options = {
    ['Lua.runtime.nonstandardSymbol'] = { '?(', '?.', '?:', '?[' },
    ['Lua.hint.enable'] = true,
    ['Lua.hint.paramName'] = 'All',
}

---@async
local function check(code, label, diagnostics, hint)
    TEST_FRAME(code, function (marks, uri, scope)
        local document = assert(scope:getDocument(uri))
        local ast = assert(document.ast)
        lt.assertEquals(#ast.errors, 0, code)
        local offset = marks['?'][1][1]
        local help = ls.feature.calls.help(scope, uri, ast, document.text, offset)
        if label then
            assert(help, code)
            lt.assertEquals(#help.signatures, 1)
            local text = help.signatures[1].label
            assert(text:find(label, 1, true), text)
            local hover = assert(ls.feature.hover(uri, marks['!'][1][1]))
            assert(hover.value:find(label, 1, true), hover.value)
        else
            assert(not help, code)
        end
        local collected = {}
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code:find('^type%-') or d.code == 'missing-parameter' or d.code == 'redundant-parameter' then
                collected[#collected+1] = d.code
            end
        end
        table.sort(collected)
        lt.assertEquals(collected, diagnostics, code)
        if hint then
            local task <close> = ls.task.create()
            local hints = ls.feature.calls.hints(scope, uri, ast, offset, offset + 1, task)
            lt.assertEquals(#hints, 1, code)
            lt.assertEquals(hints[1].text, hint)
        end
    end, options)
end

local callback = [[
---@alias Handler fun(id: integer): string
---@type Handler?
local f
]]

check(callback .. [[
local result = <!f!>?(<??>false)
]], 'id: integer', { 'type-param-mismatch' }, 'id:')

check(callback .. [[
local result = (<!f!>)?(<??>1)
]], 'id: integer', {})

check(callback .. [[
local result = <!f!>?(<??>)
]], 'id: integer', { 'missing-parameter' })

check(callback .. [[
local result = f(<??>false)
]], nil, { 'type-need-check-nil' })

check(callback .. [[
if not f then return end
local result = <!f!>(<??>false)
]], 'id: integer', { 'type-param-mismatch' })

local optionsType = [[
---@class Input
---@field send? fun(text: string): boolean
---@field stop fun(self: Input, reason: string)
---@field read fun(key: string): integer
]]

check(optionsType .. [[
---@type Input
local opts
local result = opts.<!send!>?(<??>42)
]], 'text: string', { 'type-param-mismatch' }, 'text:')

check(optionsType .. [[
---@type Input?
local opts
local result = opts?.<!read!>(<??>false)
]], 'key: string', { 'type-param-mismatch' }, 'key:')

check(optionsType .. [[
---@type Input?
local opts
opts?:<!stop!>(<??>true)
]], 'reason: string', { 'type-param-mismatch' }, 'reason:')

check(optionsType .. [[
---@type Input?
local opts
local result = (opts?.read)(<??>false)
]], nil, {})

check([[
---@type (fun(x: integer): boolean) | string | nil
local f
local result = f?(<??>false)
]], nil, { 'type-not-callable' })

check([[
---@type (fun(x: integer): boolean) | (fun(x: string): string) | nil
local f
local result = f?(<??>false)
]], nil, {})

check([[
local f = nil
local result = f?(<??>false)
]], nil, {})

TEST_FRAME([[
---@type (fun(cb: fun(id: integer)))?
local run
run?(function(<?id?>)
    ---@type string
    local text = id
end)
]], function (marks, uri)
    local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
    assert(hover.value:find('id: integer', 1, true), hover.value)
    local mismatches = 0
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-assign-mismatch' then
            mismatches = mismatches + 1
        end
    end
    lt.assertEquals(mismatches, 1)
end, options)

TEST_FRAME([[
---@type (fun<T>(data: T): T, string)?
local make
local <?n?>, <?text?> = make?(42)
---@type (fun(): never)?
local stop
stop?()
---@type integer
local bad = 'after'
]], function (marks, uri)
    for index, name in ipairs { '42 | nil', 'string | nil' } do
        local hover = assert(ls.feature.hover(uri, marks['?'][index][1]))
        assert(hover.value:find(name, 1, true), hover.value)
    end
    local mismatches = 0
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'unreachable-code')
        if diag.code == 'type-assign-mismatch' then
            mismatches = mismatches + 1
        end
    end
    lt.assertEquals(mismatches, 1)
end, options)

TEST_FRAME([[
---@class Service
---@field run fun(id: integer): string
---@type Service?
local service
local ref = service?.<?run?>
local result = service?.<?run?>(1)
]], function (marks, uri)
    local read = assert(ls.feature.hover(uri, marks['?'][1][1]))
    local call = assert(ls.feature.hover(uri, marks['?'][2][1]))
    assert(not read.value:find('id: integer', 1, true), read.value)
    assert(call.value:find('id: integer', 1, true), call.value)
end, options)

options['Lua.runtime.optionalChainMode'] = 'falsy'

check([[
---@alias Handler fun(id: integer): string
---@type Handler|false|nil
local f
local result = <!f!>?(<??>false)
]], 'id: integer', { 'type-param-mismatch' }, 'id:')

check(optionsType .. [[
---@type Input|false|nil
local opts
local result = opts?.<!read!>(<??>false)
]], 'key: string', { 'type-param-mismatch' }, 'key:')

check(optionsType .. [[
---@type Input|false
local opts
opts?:<!stop!>(<??>true)
]], 'reason: string', { 'type-param-mismatch' }, 'reason:')

check([[
local f = false
local result = f?(<??>false)
]], nil, {})
