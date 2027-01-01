---@async
local function check(code, expected)
    TEST_FRAME(code, function (_, uri, scope)
        local source = assert(scope:getDocument(uri)).text
        local errors = {}
        for _, issue in ipairs(ls.feature.diagnostic(uri)) do
            if issue.code == 'type-param-mismatch' then
                errors[#errors+1] = source:sub(issue.start+1, issue.finish)
            end
        end
        table.sort(errors)
        lt.assertEquals(errors, expected)
    end, {
        ['Lua.diagnostics.neededFileStatus'] = {
            ['type-param-mismatch'] = 'Any',
        },
    })
end

local source = [[
---@class Parent
---@field on fun(self: Parent, name: 'item', cb: fun(x: string))
---@field on fun(self: Parent, name: string, cb: fun(x: boolean))
---@class Child: Parent
---@field on fun(self: Child, name: 'item', cb: fun(x: integer))
---@type Child
local child
---@type fun(x: string)
local wrong
---@type fun(x: integer)
local right
---@type fun(x: boolean)
local other
]]

check(source .. [=[
---@type fun<...P, ...R>(fn: fun(...P): (...R)): fun(...P): (...R)
local wrap
local on = wrap(child.on)
on(child, 'item', right)
on(child, 'item', wrong)
on(child, 'other', other)
--[[@@@ alias Factory<T, K>
return lua.signature(lua.member(lua.args.T, lua.args.K), { omitReceiver = true, returns = { lua.args.T } })
]]
---@type Factory<Child, 'on'>
local create
create('item', right)
create('item', wrong)
create('other', other)
]=], { 'wrong', 'wrong' })

TEST_FRAME([[
---@class IntCompare: Compare<integer>
---@type fun<T>(cmp: Compare<T>, item: T): T
local reversed
---@type fun<T>(items: T[], cmp: Compare<T>?)
local many
---@type fun<T=string>(cmp: Compare<T>, item?: T)
local fallback
---@type Compare<integer>
local ints
---@type IntCompare
local inherited
---@type Compare<integer | string>
local either
---@type Compare<unknown>
local unknowns
---@type string[]
local words
---@type any
local dynamic
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local run
---@type fun<...P, ...R>(id: integer, fn: fun(...P): (...R), ...P): (...R)
local invoke
local host = {}
---@generic ...P, ...R
---@param fn fun(...P): (...R)
---@param ...P
---@return ...R
function host:run(fn, ...) end
---@generic T
---@param value T
---@param cmp Compare<T>
function host:compare(value, cmp) end
---@overload fun(item: string, cmp: Compare<integer>)
---@generic T
---@param item T
---@param cmp Compare<T>
local function accept(item, cmp) end
local function handle(err) return err end
pcall(find, 'a', <?ints?>)
xpcall(reversed, handle, <?inherited?>, false)
invoke(1, many, words, <?ints?>)
host:run(find, nil, <?ints?>)
invoke(2, run, find, 'a', <?ints?>)
run(pcall, find, 'a', <?ints?>)
pcall(xpcall, find, handle, 'a', <?ints?>)
pcall(pcall, find, 'a', <?ints?>)
run(pcall, find, 1, ints)
run(host.compare, host, 'a', <?ints?>)
pcall(find, 1, ints)
pcall(find, 'a', either)
run(find, false, unknowns)
run(find, dynamic, ints)
run(many, words, nil)
run(fallback, ints)
run(accept, 'a', ints)
run(selectKey, 'a', 1)
run(selectKey, 1, 'a')
run(selectKey, 'a', <?'b'?>)
pcall(selectKey, 1, <?2?>)
run(pcall, subscribe, <?'oth'?>, 'name', true)
invoke(1, subscribe, 'other', 'name', true)
run(pcall, subscribe, 'on', false)
run(pcall, subscribe, 'other', 'name', <?'bad'?>)
run(external, 'a', <!ints!>)
---@type fun(...(['a', integer] | ['b', string]))
local grouped
---@type fun(): (...['a', string] | ['b', integer])
local swapped
---@type 'a' | 'b'
local event
---@type string | integer
local data
pcall(grouped, <?swapped()?>)
xpcall(grouped, handle, <?event?>, data)
pcall(pcall, grouped, <?swapped()?>)
pcall(grouped, 'b', 'text')
---@type fun(data: { child: { key: integer } })
local payload
---@type fun<T: number>(tag: T, ...: (fun(i: T): string)[])
local callbacks
---@type fun(i: number): integer
local badCallback
pcall(payload, { child = { key = <?false?> } })
xpcall(payload, handle, { child = { key = <?'bad'?> } })
pcall(callbacks, 1, { <?badCallback?> })
pcall(run, payload, { child = { key = <?'wrong'?> } })
pcall(payload, { child = { key = 1 } })
]], function (marks, uri, scope)
    scope:buildRoots({})
    local dir
    for _, root in ipairs(scope.roots) do
        if root.kind == 'builtin' then dir = root.uri break end
    end
    local basic <close> = test.openBuiltin(scope, assert(dir) / 'basic.lua')
    local library = scope.uri / 'forwarded-input.lua'
    local file <close> = ls.file.setServerText(library, '')
    local function publish(cmp) ---@async
        file:setServerText([[
---@meta
---@class Compare<T>
---@generic T
---@param item T
---@param cmp Compare<T>
---@return T
function find(item, cmp) end
---@overload fun(key: string, value: integer)
---@overload fun(key: integer, value: string)
function selectKey(...) end
---@overload fun(event: 'on', flag: boolean)
---@overload fun(event: 'other', name: string, flag: boolean)
function subscribe(...) end
---@generic T
---@param item T
---@param cmp Compare<]] .. cmp .. [[>
function external(item, cmp) end
]])
        assert(scope:awaitSnapshot(library))
        local expected = {}
        for _, range in ipairs(marks['?']) do
            expected[range[1]] = range[2]
        end
        if cmp == 'T' then
            local range = marks['!'][1]
            expected[range[1]] = range[2]
        end
        local actual = {}
        for _, issue in ipairs(ls.feature.diagnostic(uri)) do
            if issue.code == 'type-param-mismatch' then
                assert(not actual[issue.start])
                actual[issue.start] = issue.finish
            elseif issue.code == 'missing-parameter' or issue.code == 'redundant-parameter' then
                lt.assertEquals(issue.code, nil, issue.message)
            end
        end
        lt.assertEquals(actual, expected)
    end
    publish('T')
    publish('integer')
    publish('T')
    scope.vm:publish(library, nil)
end, {
    ['Lua.runtime.version'] = 'Lua 5.5',
    ['Lua.diagnostics.neededFileStatus'] = {
        ['type-param-mismatch'] = 'Any',
        ['missing-parameter'] = 'Any',
        ['redundant-parameter'] = 'Any',
    },
})

local variadic = [[
---@class Compare<T>
---@class ById: Compare<integer>
---@alias Comparator<T> Compare<T>
---@type Compare<integer>
local ids
---@type ById
local byId
---@type Compare<string>
local names
---@type Compare<integer>|Compare<string>
local choice
---@type Compare<string|integer>
local both
---@type Compare<unknown>
local unknown
---@type string
local key
---@type string[]
local words
---@type any
local dynamic
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local run
---@type fun<T: boolean, ...P, ...R>(tag: T, fn: fun(...P): (...R), ...P): (...R)
local tagged
---@generic T
---@param key T
---@param ... Compare<T>|false
local function tail(key, ...) end
---@type fun<T>(key: T, ...: Compare<T>?)
local inline
local host = {}
---@generic T
---@param key T
---@vararg Comparator<T>
function host:sort(key, ...) end
---@generic T
---@param cmp Compare<T>
---@param ... T
local function head(cmp, ...) end
---@type fun<T = string>(cmp: Compare<T>, ...: T)
local defaulted
---@generic T
---@param cmp Compare<T>
---@param ... T[]
local function many(cmp, ...) end
]]

check(variadic .. [[
tail(key, names, false, ids, byId, choice, both, unknown)
inline(key, choice, nil, byId, names)
run(tail, key, names, ids, choice, unknown)
run(inline, key, choice, byId, both, names)
tagged(true, tail, key, choice, ids)
host:sort(key, names, byId, names)
run(run, host.sort, host, key, ids, names)
tail(dynamic, ids, names)
]], { 'byId', 'byId', 'byId', 'byId', 'ids', 'ids', 'ids', 'ids' })

check(variadic .. [[
head(ids, key, key)
head(ids, key, 1)
head(ids, dynamic, key)
defaulted(ids)
run(defaulted, ids, key)
run(defaulted, both, key)
run(head, byId, false)
many(ids, words)
run(many, names, words)
]], { 'byId', 'ids', 'ids', 'ids' })

check(variadic .. [[
---@type fun<T>(cmp: Compare<T>, value: T?)
local optional
---@type fun(): ...string[]
local values
---@type fun(): (Compare<integer>, ...string[])
local maybe
---@type fun(): (Compare<integer>, string, ...string[])
local definite
---@type fun(): (Compare<string>, Compare<integer>)
local comparators
head(ids, values())
head(ids, (values()))
run(optional, ids, values())
optional(maybe())
run(optional, definite())
tail(key, comparators())
run(inline, key, (comparators()))
]], { 'comparators()', 'definite()', 'ids' })

check(variadic .. [[
---@generic T
---@param key T
---@param ... fun(value: T)
local function listen(key, ...) end
---@type fun(value: string)
local show
---@type fun(value: integer)
local count
listen(key, show, count)
run(listen, key, count, show)
listen(dynamic, count)
]], { 'count', 'count' })

check(variadic .. [[
---@type fun(): (...[string, Compare<string>]|[integer, Compare<integer>])
local choices
---@type fun(): (...[string, string]|[integer, integer])
local duo
---@type fun<T>(key: T, second: T): T
local pair
---@type fun<T: number>(key: T, second: any): T
local constrained
---@type fun<T>(key: T, second: integer): T
local fixed
tail(choices())
run(tail, choices())
tagged(true, inline, choices())
run(run, pair, duo())
run(pair, duo())
tagged(true, pair, duo())
run(constrained, duo())
run(fixed, duo())
run(run, constrained, duo())
tagged(true, run, run, fixed, duo())
]], { 'duo()', 'duo()', 'duo()', 'duo()' })

check(variadic .. [[
---@type fun<...P, ...R>(fn: fun(...P): (...R)): fun(...P): (...R)
local wrap
---@type fun(...(['a', integer] | ['b', string]))
local grouped
---@overload fun(event: 'a', id: integer)
---@param event 'b'
---@param name string
local function send(event, name) end
---@type fun(): (...['a', integer] | ['b', string])
local events
---@type fun(): (...['a', string] | ['b', integer])
local swapped
local saved = wrap(grouped)
local event, data = events()
local wrong, payload = swapped()
send(events())
run(send, event, data)
send(swapped())
run(run, send, wrong, payload)
saved(event, data)
saved(wrong, payload)
saved('a', 'wrong')
run(grouped, swapped())
run(grouped, event, data)
local other, value = events()
send(event, value)
run(grouped, event, value)
]], { "'wrong'", 'event', 'payload', 'payload', 'swapped()', 'swapped()' })

check(variadic .. [[
---@overload fun(flag: true, value: integer)
---@param flag false
---@param value nil
local function send(flag, value) end
---@type fun(): (...[true, nil] | [false, integer])
local crossed
---@type fun(): (...[true, integer] | [false, nil])
local matched
send(matched())
run(send, matched())
send(crossed())
run(run, send, crossed())
]], { 'crossed()', 'crossed()' })

check(variadic .. [[
---@alias Numbers integer[]
---@alias Row [integer, string]
---@type Numbers
local numbers
---@type Row
local row
---@type fun(...: integer[])
local arrays
---@type fun(...?: Numbers)
local optional
---@type fun(...: Row)
local rows
---@type fun(...Numbers)
local spread
---@type fun(...integer[][])
local matrix
---@type fun(...([integer, string][]))
local entries
arrays()
arrays(numbers, numbers)
arrays(numbers, 1)
optional(numbers, 2)
rows(row, row)
rows(row, 3)
run(arrays, numbers, 4)
run(rows, row, 5)
run(spread, 1, 2, numbers)
run(matrix, numbers, 6)
run(run, entries, row, 7)
]], { '1', '2', '3', '4', '5', '6', '7', 'numbers' })

check(variadic .. [[
---@type fun<T: number>(tag: T, ...: T[])
local numeric
---@type fun<T>(cmp: Compare<T>, ...: T[])
local compare
---@type integer[]
local numbers
numeric(1, numbers, words)
tagged(true, numeric, 1, numbers, words)
compare(ids, words)
run(compare, ids, words)
run(compare, names, words)
run(compare, ids, numbers, words)
]], { 'ids', 'ids', 'words', 'words' })

check(variadic .. [[
---@alias Items<T> T[]
---@alias Checks<T> Compare<T>[]
---@type fun<T>(cmp: Compare<T>, ...Items<T>)
local items
---@type fun<T>(cmp: Compare<T>, ...T[][])
local lists
---@type fun<T>(key: T, ...Checks<T>)
local compare
---@type fun<T>(key: T, ...(fun(value: T))[])
local callbacks
---@type fun(value: integer)
local count
items(ids, key, key)
items(ids, key, 1)
run(items, names, key)
run(run, lists, byId, words)
compare(key, names, ids, both)
run(compare, key, choice, byId)
callbacks(key, count)
run(callbacks, key, count)
]], { 'byId', 'byId', 'count', 'count', 'ids', 'ids' })

TEST_FRAME([[
---@alias Couple<T> [T, T]
---@alias Events<T> [T, integer] | [boolean, string]
---@type fun<T: number>(...Couple<T>, name: string)
local pair
---@type fun<T: number>(...Events<T>)
local send
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local run
pair(1, 2, 'label')
pair(1, 2)
pair(1, 2, 'label', 3)
send(1, 2)
send(true, 'ok')
send(true, 1)
run(send, 1, 'mismatch')
]], function (_, uri, scope)
    local source = assert(scope:getDocument(uri)).text
    local found = {}
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        if diagnostic.code == 'type-param-mismatch' or diagnostic.code == 'missing-parameter'
        or diagnostic.code == 'redundant-parameter' then
            found[#found+1] = diagnostic.code .. ' ' .. source:sub(diagnostic.start+1, diagnostic.finish)
        end
    end
    table.sort(found)
    lt.assertEquals(found, {
        'missing-parameter pair(1, 2)',
        'redundant-parameter 3',
        "type-param-mismatch 'mismatch'",
        'type-param-mismatch 1',
    })
end, {
    ['Lua.diagnostics.neededFileStatus'] = {
        ['type-param-mismatch'] = 'Any',
        ['missing-parameter'] = 'Any',
        ['redundant-parameter'] = 'Any',
    },
})
