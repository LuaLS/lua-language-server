---@async
local function openBasic(scope)
    scope:buildRoots({})
    local dir
    for _, root in ipairs(scope.roots) do
        if root.kind == 'builtin' then dir = root.uri break end
    end
    return test.openBuiltin(scope, assert(dir) / 'basic.lua')
end

TEST_FRAME([[
---@async
local function wait() end
local function sync() end
---@async f
---@param f async fun()
local function invoke(f) end
---@param f async fun()
local function hold(f) end
---@param f fun()
local function onlySync(f) end
---@type async[fn] fun<...P, ...R>(fn: async fun(...P): (...R), ...P): (...R)
local run
local host = {}
---@async fn
---@generic ...P, ...R
---@param fn async fun(...P): (...R)
---@param ...P
---@return ...R
function host:exec(fn, ...) end
---@class Clock
---@field on fun(self: Clock, name: 'sec', fn: async fun())
---@field onSync fun(self: Clock, name: 'sec', fn: fun())
---@type Clock
local clock
---@type fun<...P, ...R>(fn: async fun(...P): (...R), ...P): (...R)
local store
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local strict
---@overload async fun(kind: 'async')
---@overload fun(kind: 'sync')
local function choose(kind) end
---@overload fun(index: integer)
---@overload async fun(index: integer)
local function both(index) end
---@overload async fun(index: integer)
---@overload fun(index: integer)
local function reversed(index) end
---@alias Event<T> async fun(value: T)
---@type fun<T>(fn: Event<T>, value: T)
local listen
---@type fun<T>(fn: fun(value: T)|nil, value: T)
local optional
---@generic T
---@param fn async fun(value: T)
---@param value T
local function apply(fn, value) fn(value) end
---@type async[first, fn] fun<T, ...P, ...R>(first: async fun(value: T), tag: T, fn: async fun(...P): (...R), ...P): (...R)
local join
local function test()
    pcall(hold, wait)
    listen(function() wait() end, 1)
    optional(wait, 1)
    optional(nil, 1)
    apply(wait, 1)
    apply(sync, 1)
    run(apply, wait, 1)
    run(join, wait, 1, hold, sync)
    run(join, sync, 1, invoke, wait)
    run(join, sync, 1, hold, wait)
    strict(wait)
    strict(invoke, wait)
    strict(invoke, sync)
    run(store, invoke, wait)
    run(store, wait)
    run(choose, 'sync')
    run(choose, 'async')
    run(both, 1)
    run(reversed, 1)
    pcall(onlySync, wait)
    pcall(onlySync, function() wait() end)
    pcall(invoke, wait)
    pcall(invoke, sync)
    run(invoke, wait)
    run(hold, wait)
    run(clock.on, clock, 'sec', wait)
    run(clock.on, clock, 'sec', function() wait() end)
    run(clock.onSync, clock, 'sec', wait)
    run(clock.onSync, clock, 'sec', function() wait() end)
    host:exec(invoke, wait)
    host.exec(host, clock.onSync, clock, 'sec', wait)
    pcall(pcall, hold, wait)
    run(run, invoke, wait)
    run(run, onlySync, wait)
    pcall(run, invoke, wait)
    pcall(pcall, invoke, wa<??>it)
end
]], function (marks, uri, scope)
    local basic <close> = openBasic(scope)
    local ast = assert(scope:awaitSnapshot(uri))
    local text = assert(scope:getDocument(uri)).text
    local function label(start)
        local line = text:sub(1, start):match('[^\r\n]*$')
        local rest = text:sub(start + 1):match('^[^\r\n]*')
        return (line .. '|' .. rest):match('^%s*(.*)$')
    end
    local errors, blocked = {}, {}
    for _, issue in ipairs(ls.feature.diagnostic(uri)) do
        if issue.code == 'await-in-sync' then
            errors[#errors+1] = label(issue.start)
        elseif issue.code == 'not-yieldable' then
            blocked[#blocked+1] = label(issue.start)
        end
    end
    local task <close> = ls.task.create()
    local hints = {}
    for _, hint in ipairs(ls.feature.calls.hints(scope, uri, ast, 0, #text, task)) do
        if hint.text == 'await' then hints[#hints+1] = label(hint.offset) end
    end
    local expected = {
        'pcall(onlySync, function() |wait() end)',
        '|pcall(invoke, wait)',
        '|run(invoke, wait)',
        "|run(choose, 'async')",
        '|run(both, 1)',
        '|apply(wait, 1)',
        '|run(apply, wait, 1)',
        '|run(join, wait, 1, hold, sync)',
        '|run(join, sync, 1, invoke, wait)',
        '|run(reversed, 1)',
        "run(clock.onSync, clock, 'sec', function() |wait() end)",
        '|host:exec(invoke, wait)',
        '|run(run, invoke, wait)',
        '|pcall(run, invoke, wait)',
        '|pcall(pcall, invoke, wait)',
    }
    table.sort(expected)
    table.sort(errors)
    table.sort(blocked)
    lt.assertEquals(errors, expected)
    lt.assertEquals(blocked, {
        "host.exec(host, clock.onSync, clock, 'sec', |wait)",
        'optional(|wait, 1)',
        'pcall(onlySync, |wait)',
        "run(clock.onSync, clock, 'sec', |wait)",
        'run(run, onlySync, |wait)',
        'strict(|invoke, wait)',
        'strict(|wait)',
    })
    expected[#expected+1] = "run(clock.on, clock, 'sec', function() |wait() end)"
    expected[#expected+1] = 'listen(function() |wait() end, 1)'
    expected[#expected+1] = 'local function apply(fn, value) |fn(value) end'
    table.sort(expected)
    table.sort(hints)
    lt.assertEquals(hints, expected)
    local help = assert(ls.feature.calls.help(scope, uri, ast, text, marks['?'][1][1]))
    local signature = help.signatures[help.activeSignature+1]
    assert(signature.label:find('async[f] function pcall', 1, true), signature.label)
end, {
    ['Lua.runtime.version'] = 'Lua 5.5',
    ['Lua.hint.await'] = true,
    ['Lua.hint.paramName'] = 'Disable',
    ['Lua.diagnostics.neededFileStatus'] = {
        ['await-in-sync'] = 'Any',
        ['not-yieldable'] = 'Any',
    },
})

for _, version in ipairs { 'Lua 5.1', 'Lua 5.2', 'Lua 5.3', 'Lua 5.4', 'Lua 5.5', 'LuaJIT' } do
    TEST_FRAME([[
---@async
local function wait() end
local function sync() end
local function test()
    pcall(wait)
    xpcall(wait, sync)
    xpcall(sync, wait)
end
]], function (_, uri, scope)
        local basic <close> = openBasic(scope)
        local text = assert(scope:getDocument(uri)).text
        local issues = {}
        for _, issue in ipairs(ls.feature.diagnostic(uri)) do
            if issue.code == 'await-in-sync' or issue.code == 'not-yieldable' then
                issues[#issues+1] = issue.code .. ' ' .. text:sub(issue.start + 1, issue.finish)
            end
        end
        table.sort(issues)
        if version == 'Lua 5.1' then
            lt.assertEquals(issues, { 'not-yieldable wait', 'not-yieldable wait', 'not-yieldable wait' })
        else
            lt.assertEquals(issues, { 'await-in-sync pcall', 'await-in-sync xpcall', 'not-yieldable wait' })
        end
    end, {
        ['Lua.runtime.version'] = version,
        ['Lua.diagnostics.neededFileStatus'] = {
            ['await-in-sync'] = 'Any',
            ['not-yieldable'] = 'Any',
        },
    })
end
