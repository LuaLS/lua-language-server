TEST_FRAME([[
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local run
---@type fun<X: boolean, ...P, ...R>(fn: fun(...P): (...R), tag: X, ...P): (...R)
local prefix
local host = {}
---@generic ...P, ...R
---@param fn fun(...P): (...R)
---@param ...P
---@return ...R
function host:forward(fn, ...) end
---@type fun<T, U>(one: T, two: U): (T, U)
local pair
---@type fun<T>(a: T, b: T): T
local twice
---@type fun<T=string>(value: T): T
local fallback
---@overload fun(x: number)
---@overload fun(x: number, name: string, enabled: boolean)
local function choose(...) end
---@overload fun(kind: 'start', x: integer)
---@overload fun(kind: 'finish', x: string)
local function send(...) end
local function handle(err) return err end
run(pair, 1, <??>)
run(pair, false, nil<??>)
run(twice, false, <??>)
host:forward(fallback, <??>)
pcall(choose, 1, <??>)
run(choose, 1, 'a', <??>)
run(send, 'fi<??>', 'a')
xpcall(send, handle, 's<??>', 2)
pcall(pcall, send, 'fi<??>', 'a')
run(transform, false, <??>)
prefix(transform, <??>)
run(pcall, transform, 1, <??>)
host:forward(transform, 2, <??>)
]], function (marks, uri, scope)
    scope:buildRoots({})
    local dir
    for _, root in ipairs(scope.roots) do
        if root.kind == 'builtin' then dir = root.uri break end
    end
    local basic <close> = test.openBuiltin(scope, assert(dir) / 'basic.lua')
    local library = scope.uri / 'forwarded-signature.lua'
    local file <close> = ls.file.setServerText(library, '')
    local doc = assert(scope:getDocument(uri))
    local ast = assert(scope:awaitSnapshot(uri))
    local function check(index, position, expected) ---@async
        local help = assert(ls.feature.calls.helpWithLabels(scope, uri, ast, doc.text, marks['?'][index][1], function (_, parts)
            return parts
        end))
        local active = help.signatures[help.activeSignature+1]
        lt.assertEquals(help.activeParameter, position, active.label)
        lt.assertEquals(active.parameters[position+1].label, expected, active.label)
        return active
    end
    local function publish(bound) ---@async
        file:setServerText([[
---@meta
---@generic T, U: ]] .. bound .. [[

---@param tag T # input
---@param convert fun(key:T):U # conversion
---@param data {raw:T,cooked:U} # output
---@return U
function transform(tag, convert, data) end
]])
        assert(scope:awaitSnapshot(library))
        local current = check(10, 2, 'convert: fun(key:false):U')
        assert(current.label:find('<U: ' .. bound .. '>', 1, true), current.label)
        lt.assertEquals(current.parameters[2].documentation, 'input')
        lt.assertEquals(current.parameters[3].documentation, 'conversion')
        lt.assertEquals(current.parameters[4].documentation, 'output')
        local outer = check(11, 1, 'tag: X')
        assert(outer.label:find('<T, U: ' .. bound .. ', X: boolean>', 1, true), outer.label)
        lt.assertEquals(outer.parameters[2].documentation, nil)
        lt.assertEquals(outer.parameters[3].documentation, 'input')
        lt.assertEquals(outer.parameters[4].label, 'convert: fun(key:T):U')
        lt.assertEquals(outer.parameters[4].documentation, 'conversion')
        lt.assertEquals(outer.parameters[5].label, 'data: {raw:T,cooked:U}')
        check(12, 3, 'convert: fun(key:1):U')
        check(13, 2, 'convert: fun(key:2):U')
    end
    publish('number')
    check(1, 2, 'two: U')
    check(2, 2, 'two: nil')
    check(3, 2, 'b: false')
    check(4, 1, 'value: string')
    check(5, 2, 'name: string')
    check(6, 3, 'enabled: boolean')
    check(7, 1, "kind: 'finish'")
    check(8, 2, "kind: 'start'")
    check(9, 2, "kind: 'finish'")
    publish('string')
    publish('number')
    scope.vm:publish(library, nil)
end, {
    ['Lua.runtime.version'] = 'Lua 5.5',
})

TEST_FRAME([[
---Function description
---@param count integer First line
---second line
---@param label string # Label
--- line two
---@param example string
---
---Usage
---
---```lua
---local n = 1
---```
---@param mode string # Kind
---| 'auto' # Automatic
local function show(count, label, example, mode) end
show(<??>)
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(scope:awaitSnapshot(uri))
    local help = assert(ls.feature.calls.help(scope, uri, ast, doc.text, marks['?'][1][1]))
    local signature = help.signatures[help.activeSignature+1]
    lt.assertEquals(signature.documentation, 'Function description')
    local parameters = signature.parameters
    lt.assertEquals(parameters[1].documentation, 'First line\nsecond line')
    lt.assertEquals(parameters[2].documentation, 'Label\nline two')
    lt.assertEquals(parameters[3].documentation, 'Usage\n\n```lua\nlocal n = 1\n```')
    lt.assertEquals(parameters[4].documentation, 'Kind')
end)

TEST_FRAME([[
---@param count integer|nil # 数量
---@param read fun(key: '#key'): string, integer|false # read # entries
---@param nested fun(): fun(): integer # factory
---@param flag 'a#b' | '#id'
---@param mode string # mode
---| 'on' # only on
---| 'off' # only off
---@param choice
---|> 'read' # default
---@param other
---| 'first' # first
---| 'last' # last
---@param options {
--- key: integer
---} # record
---@param comment fun(): any -- note
local function configure(count, read, nested, flag, mode, choice, other, options, comment) end
configure(<??>)
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(scope:awaitSnapshot(uri))
    local help = assert(ls.feature.calls.help(scope, uri, ast, doc.text, marks['?'][1][1]))
    local parameters = help.signatures[help.activeSignature+1].parameters
    lt.assertEquals(parameters[1].documentation, '数量')
    lt.assertEquals(parameters[2].documentation, 'read # entries')
    lt.assertEquals(parameters[3].documentation, 'factory')
    lt.assertEquals(parameters[4].documentation, nil)
    lt.assertEquals(parameters[5].documentation, 'mode')
    lt.assertEquals(parameters[6].documentation, nil)
    lt.assertEquals(parameters[7].documentation, nil)
    lt.assertEquals(parameters[8].documentation, 'record')
    lt.assertEquals(parameters[9].documentation, '-- note')
end)

TEST_FRAME([[
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local run
---@type fun<T: boolean, ...P, ...R>(tag: T, fn: fun(...P): (...R), ...P): (...R)
local tagged
---@type fun<...P, ...R>(fn: fun(...P): (...R)): fun(...P): (...R)
local wrap
---@type number[]
local numbers
---@type string[]
local words
---@param ...? string[] # segments
local function join(...) end
---@generic X
---@param x X
---@vararg number[]
local function colors(x, ...) end
---@param ... string|integer
local function either(...) end
---@generic T: number
---@param ... T
local function numeric(...) end
---@generic T
---@param ... T
local function collect(...) end
---@generic T: number
---@param ... T[]
local function rows(...)
    local batch = ...
end
---@generic T: number
---@param ... fun(value: T): string
local function register(...) end
---@type fun(value: number): string
local good
---@type fun(value: string): string
local bad
local wrapped = wrap(join)
join()
join(<??>words)
join(words, numbers)
wrapped(<??>words, numbers)
run(join, words, <??>numbers)
run(run, join, words, <??>numbers)
colors(1, <??>numbers, words)
run(run, colors, 2, <??>numbers, words)
run(run, either, 'a', 1, false)
tagged(true, numeric, <??>1, 2, 'wrong')
run(run, numeric, 3, 'nested')
run(collect, 1, false)
tagged(false, collect, 1, 'ok')
rows(numbers, words)
run(run, rows, <??>numbers, words)
run(register, good, bad)
---@type fun<T: number>(seed: T, ...: T[])
local batches
---@type fun<T: number[]>(...: T): (...T)
local echo
---@type fun(...integer[][])
local matrix
---@type fun(...: [integer, string])
local records
---@type [integer, string]
local record
run(batches, 1, numbers, <??>numbers)
run(run, echo, numbers, <??>numbers)
run(matrix, numbers, <??>numbers)
records(record, <??>record)
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(scope:awaitSnapshot(uri))
    local function check(index, position, expected) ---@async
        local help = assert(ls.feature.calls.helpWithLabels(scope, uri, ast, doc.text, marks['?'][index][1], function (_, parts)
            return parts
        end))
        local active = help.signatures[help.activeSignature+1]
        lt.assertEquals(help.activeParameter, position, active.label)
        lt.assertEquals(active.parameters[position+1].label, '...: ' .. expected, active.label)
        return active.parameters[position+1].documentation
    end
    lt.assertEquals(check(1, 0, 'string[]'), 'segments')
    check(2, 0, 'string[]')
    lt.assertEquals(check(3, 1, 'string[]'), 'segments')
    lt.assertEquals(check(4, 2, 'string[]'), 'segments')
    check(5, 1, 'number[]')
    check(6, 3, 'number[]')
    check(7, 2, 'number')
    check(8, 2, 'number[]')
    check(9, 2, 'number[]')
    check(10, 2, 'number[]')
    check(11, 1, 'integer[]')
    check(12, 0, '[integer, string]')
    local rowOffset = assert(doc.text:find('rows(', 1, true))
    local declaration = assert(ls.feature.hover(uri, rowOffset))
    assert(declaration.value:find('rows<T: number>(...: T[])', 1, true), declaration.value)
    local batchOffset = assert(doc.text:find('batch =', 1, true))
    local value = assert(ls.feature.hover(uri, batchOffset))
    assert(value.value:find('batch: number[]', 1, true), value.value)
    local errors = {}
    for _, issue in ipairs(ls.feature.diagnostic(uri)) do
        if issue.code == 'type-param-mismatch' or issue.code == 'missing-parameter'
        or issue.code == 'redundant-parameter' then
            errors[#errors+1] = doc.text:sub(issue.start + 1, issue.finish)
        end
    end
    table.sort(errors)
    lt.assertEquals(errors, {
        "'nested'", "'wrong'", 'bad', 'false',
        'numbers', 'numbers', 'numbers', 'numbers',
        'words', 'words', 'words', 'words',
    })
end)

TEST_FRAME([[
---@class Compare<T>
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local run
---@type fun<T: boolean, ...P, ...R>(tag: T, fn: fun(...P): (...R), ...P): (...R)
local tagged
---@generic T
---@param key T
---@param ... Compare<T>
---@return T
local function sort(key, ...) end
---@type fun(): (...[string, Compare<string>]|[integer, Compare<integer>])
local choices
run(sort, cho<??>ices())
run(run, sort, cho<??>ices())
tagged(true, sort, cho<??>ices())
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(scope:awaitSnapshot(uri))
    for index, mark in ipairs(marks['?']) do
        local help = assert(ls.feature.calls.helpWithLabels(scope, uri, ast, doc.text, mark[1], function (_, parts)
            return parts
        end))
        local active = help.signatures[help.activeSignature+1]
        local position = index == 1 and 1 or 2
        lt.assertEquals(help.activeParameter, position, active.label)
        lt.assertEquals(active.parameters[position+1].label, 'key: T', active.label)
        lt.assertEquals(active.parameters[position+2].label, '...: Compare<T>', active.label)
        assert(active.label:find('function <T>(', 1, true), active.label)
        assert(active.label:find('-> string | integer', 1, true), active.label)
        if index == 3 then lt.assertEquals(active.parameters[1].label, 'tag: true') end
    end
end)

TEST_FRAME([[
---@alias Pair<T> [T, string]
---@alias Step<T> [boolean, string] | [integer, T]
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local run
---@type fun<T>(tag: T, ...Pair<T>): T
local pair
---@type fun<T: number>(tag: T, ...[T, string], flag: boolean)
local tuple
---@type fun<T>(tag: T, ...Step<T>)
local step
pair(1, <??>1, 'ok')
run(run, pair, 2, <??>2, 'ok')
tuple(3, <??>3, 'ok', true)
step(4, 1, <??>4)
step(5, true, <??>'ok')
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(scope:awaitSnapshot(uri))
    for index, expected in ipairs { '1', '2', '3', '4', 'string' } do
        local help = assert(ls.feature.calls.helpWithLabels(scope, uri, ast, doc.text, marks['?'][index][1], function (_, parts)
            return parts
        end))
        local active = help.signatures[help.activeSignature+1]
        lt.assertEquals(active.parameters[help.activeParameter+1].label, expected, active.label)
    end
end)
