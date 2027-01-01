---@diagnostic disable: await-in-sync

local function checkLabels(text, expected)
    TEST_FRAME(text, function (marks, uri)
        lt.assertEquals(#marks['?'], #expected)
        for index, mark in ipairs(marks['?']) do
            local hover = assert(ls.feature.hover(uri, mark[1]))
            lt.assertEquals(hover.items[1].label, expected[index])
        end
    end)
end

checkLabels([[
---@class Config
---@class Methods
local M = {}
---@param name string
---@return Config
function M.getConfig(name) end
local function update(other, key)
    other[key] = {}
    local <?config?> = M.<?getConfig?>(key)
    other.getConfig = false
    return M.<?getConfig?>(key)
end
]], { 'local config: Config', '(field) M.getConfig: function', '(field) M.getConfig: function' })

local wrapper = [[
local seen = {}
---@generic T
---@param o T
---@return T
local function private(o)
    if not o then return nil end
    seen[o] = true
    return o
end
]]

checkLabels(wrapper .. [[
local m = {}
---@param old table
---@param new table
---@return table
m.compare = private(function (<?old?>, <?new?>)
    local ret = {}
    ret[#ret + 1] = { old = <?old?>, new = <?new?> }
    return ret
end)
local <?result?> = m.compare({}, {})
]], { '(parameter) old: table', '(parameter) new: table', '(parameter) old: table',
    '(parameter) new: table', 'local result: table' })

checkLabels(wrapper .. [[
local wrap = private
---@param flag boolean
---@return number
local f = wrap((function (<?flag?>) return 1 end))
local <?result?> = f(true)
]], { '(parameter) flag: boolean', 'local result: number' })

checkLabels(wrapper .. [[
local methods = {
    ---@param value string
    set = private(function (<?value?>) end),
    ---@return number
    get = private(function () return 1 end),
}
local <?result?> = methods.get()
---@param n integer
return private(function (<?n?>) end)
]], { '(parameter) value: string', 'local result: number', '(parameter) n: integer' })

checkLabels([[
---@param callback fun(value: string)
---@return integer
local function subscribe(callback) return 1 end
---@param value boolean
local id = subscribe(function (<?value?>) end)
]], { '(parameter) value: string' })

checkLabels(wrapper .. [[
local function identity(f) return f end
---@param value integer
local f = identity(private(function (<?value?>) end))
---@return string
local g = private(
    ---@return boolean
    function () return true end
)
local <?result?> = g()
]], { '(parameter) value: integer', 'local result: boolean' })

checkLabels(wrapper .. [[
---@generic T
---@param left T
---@param right T
---@return T
local function either(left, right) return left end
---@param x integer
local a = either(function (<?x?>) end, function (<?x?>) end)
private = function (f) return 1 end
---@param y integer
local b = private(function (<?y?>) end)
]], { '(parameter) x: any', '(parameter) x: any', '(parameter) y: any' })

checkLabels([[
local function build(n)
    local <?ret?> = {}
    local before = <?ret?>
    for i = 1, n do
        if ready then ret[#ret + 1] = { id = 1 } end
    end
    local <?item?> = ret[1]
    return <?ret?>
end
local <?all?> = build(3)
]], { 'local ret: { id: integer }[]', 'local ret: {}', 'local item: { id: integer }',
    'local ret: { id: integer }[]', 'local all: { id: integer }[]' })

checkLabels([[
--!include pairslib
local function compare(old, new)
    local lookup = {}
    local <?ret?> = {}
    for _, item in ipairs(new.root) do
        lookup[item.key] = item
    end
    for _, item in ipairs(old.root) do
        if lookup[item.key] then
            ret[#ret + 1] = { old = item, new = lookup[item.key] }
        end
    end
    return <?ret?>
end
]], { 'local ret: { new: any, old: any }[]', 'local ret: { new: any, old: any }[]' })

checkLabels([[
---@generic Src: any[]
---@param (readonly) src Src
---@writes items[]: Src[integer] - nil
local function append(items, src) end
local items = { 1 }
local copy = append
copy(items, {})
local <?same?> = items[1]
copy(items, { 'x' })
local <?changed?> = items[2]
]], { 'local same: 1', "local changed: integer | 'x'" })

checkLabels([[
--!include tableinsert
---@generic T
---@param (readonly) items T[]
---@return fun(): T?
local function each(items) end
local <?items?> = { 1 }
local <?before?> = items[1]
local insert = table.insert
insert(items, 1, 'x')
local <?first?> = items[1]
local <?second?> = items[2]
for item in each(items) do
    local <?element?> = item
end
]], {
    'local items: (integer | string)[]',
    'local before: 1',
    'local first: integer | string',
    'local second: integer | string',
    'local element: integer | string',
})

checkLabels([[
--!include tableinsert
---@type boolean
local cond
local items = { 1 }
if cond then
    table.insert(items, 'x')
    local <?after?> = items[2]
else
    local <?other?> = items[1]
end
local <?joined?> = items[2]
]], { 'local after: integer | string', 'local other: 1', 'local joined: integer | string' })

checkLabels([[
--!include tableinsert
local items = { 1 }
local function put() table.insert(items, 'x') end
local function get()
    local <?element?> = items[1]
end
]], { 'local element: integer | string' })

checkLabels([[
--!include tableinsert
local insert = table.insert
local <?items?> = {}
table.insert(items, 'a')
local <?initial?> = items[1]
insert(items, 1, 'b')
local <?first?> = items[1]
return <?items?>
]], { 'local items: string[]', 'local initial: string', 'local first: string', 'local items: string[]' })

checkLabels([[
--!include tableinsert
local insert = table.insert
local <?rows?> = {}
insert(rows, 1, { ok = false })
local <?ok?> = rows[1].ok
]], { 'local rows: { ok: boolean }[]', 'local ok: boolean' })

checkLabels([[
--!include tableinsert
local function collect(input, key)
    local lookup = {}
    lookup[key] = input
    local <?rows?> = {}
    table.insert(rows, { old = input, new = lookup[key] })
    return <?rows?>
end
]], { 'local rows: { new: any, old: any }[]', 'local rows: { new: any, old: any }[]' })

checkLabels([[
local <?t?> = {}
if choose then
    t[#t+1] = 1
    local <?number?> = t[1]
else
    t[#t+1] = 'a'
    local <?text?> = t[1]
end
return <?t?>
]], { 'local t: (integer | string)[]', 'local number: integer', 'local text: string', 'local t: (integer | string)[]' })

checkLabels([[
--!include tableinsert
local <?items?> = {}
items[#items+1] = 'x'
for i = 1, #items do
    local <?word?> = items[i]
    items[i] = nil
end
local <?values?> = {}
table.insert(values, 42)
values[1] = (nil)
return <?items?>, <?values?>
]], {
    'local items: string[]', 'local word: string', 'local values: integer[]',
    'local items: string[]', 'local values: integer[]',
})

checkLabels([[
local <?empty?> = {}
empty[1] = nil
local <?mixed?> = {}
mixed[#mixed+1] = 'x'
mixed.label = nil
]], { 'local empty: {}', 'local mixed: {}' })

checkLabels([[
local <?t?> = {}
t[#t+1] = 42
t.label = 'a'
local <?u?> = {}
u[#u+1] = 42
u[key] = 'a'
---@type number[]
local <?v?> = {}
v[#v+1] = 42
]], { 'local t: {}', 'local u: {}', 'local v: number[]' })

checkLabels([[
local <?entries?> = {}
local function add()
    local item = { unit = 'unit', value = 0 }
    entries[#entries + 1] = item
end
local function refresh()
    for i = #entries, 1, -1 do
        local <?entry?> = entries[i]
        local <?value?> = entry.value
    end
end
local function cleanup()
    entries = {}
end
]], { 'local entries: { unit: string, value: integer }[]', 'local entry: {\n    unit: string,\n    value: integer,\n}', 'local value: integer' })

checkLabels([[
local <?items?> = {}
local function add()
    items[#items+1] = 42
end
local function get()
    local <?value?> = items[1]
end
]], { 'local items: integer[]', 'local value: integer' })

checkLabels([[
--!include pairslib
local entries = {}
local function add(unit)
    local entry
    for _, current in ipairs(entries) do
        if current.unit == unit then entry = current break end
    end
    if not entry then
        entry = { unit = unit, value = 0 }
        entries[#entries + 1] = entry
    end
end
local function read(i)
    local item = entries[i]
    local <?value?> = item.value
end
local function clear() entries = {} end
]], { 'local value: integer' })

checkLabels([[
--!include tableinsert
local <?items?> = {}
local function add()
    table.insert(items, 'x')
end
local function clear() items = {} end
local function read()
    local <?item?> = items[1]
end
]], { 'local items: string[]', 'local item: string' })

checkLabels([[
local items = {}
local function add()
    local <?before?> = items
    items[#items + 1] = 1
    local <?after?> = items
end
local function clear() items = {} end
]], { 'local before: {}', 'local after: integer[]' })

checkLabels([[
local items = {}
local function addInteger() items[#items+1] = 1 end
local function addString() items[#items+1] = 'x' end
local function clear() items = {} end
local function read()
    local <?result?> = items[1]
end
]], { 'local result: integer | string' })

checkLabels([[
local <?items?> = {}
local function add() items[#items+1] = 42 end
local function reset() items = { name = 'test' } end
local <?other?> = {}
local function push() other[#other+1] = 42 end
local function mix() other.tag = true end
local <?aliasList?> = {}
local alias = aliasList
local function insert() aliasList[#aliasList+1] = 42 end
alias.tag = true
]], { 'local items: {}', 'local other: {}', 'local aliasList: {}' })

checkLabels([[
local <?items?> = {}
local alias = items
items[#items+1] = 42
alias.label = 'mixed'
local <?other?> = {}
local function mutate() other.name = 'mixed' end
other[#other+1] = 42
mutate()
]], { 'local items: {}', 'local other: {}' })

checkLabels([[
--!include assert
---@param root { info: string | false | nil, other: string? }
local function use(root)
    assert(root.<?info?>)
    root.other = nil
    local first = root.<?info?>
    regularCall()
    local second = root.<?info?>
    root['info'] = nil
    return root.<?info?>
end
]], {
    '(field) root.info: string | false | nil',
    '(field) root.info: string',
    '(field) root.info: string',
    '(field) root.info: string | false | nil',
})

checkLabels([[
--!include assert
---@param (mutable) root table
local function change(root) end
---@param root { info: string | false | nil }
local function use(root)
    assert(root.info)
    change(root)
    local first = root.<?info?>
    assert(root.info)
    return root.<?info?>
end
]], { '(field) root.info: string | false | nil', '(field) root.info: string' })

checkLabels([[
--!include assert
---@param root { info: string | false | nil }
local function use(root)
    assert(root['info'] ~= nil)
    local first = root.<?info?>
    root = other
    return root.<?info?>
end
]], { '(field) root.info: string | false', '(field) root.info: string | false | nil' })

checkLabels([[
--!include assert
---@param root { info: string? }
local function use(root)
    ordinary(root.info)
    local first = root.<?info?>
    if ready then assert(root.info) end
    local second = root.<?info?>
    local assert = function (v) end
    assert(root.info)
    return root.<?info?>
end
]], { '(field) root.info: string | nil', '(field) root.info: string | nil', '(field) root.info: string | nil' })

checkLabels([[
---@param cb fun()
local function run(cb) end
---@param (deferred) cb fun()
local function later(cb) end
---@param user { name?: string }
local function read(user)
    if user.<?name?> then
        run(function()
            local before = user.<?name?>
            if not user.name then return end
            local after = user.<?name?>
        end)
        later(function()
            local delayed = user.<?name?>
        end)
    end
end
]], {
    '(field) user.name: string | nil',
    '(field) user.name: string?~',
    '(field) user.name: string',
    '(field) user.name: string | nil',
})

local callbackOwner = [[
---@class Owner
---@field id integer
local Owner = {}
---@param cb fun()
local function run(cb) end
]]

for _, case in ipairs {
    { 'Owner?', 'Owner?~' },
    { 'Owner~?', '(Owner?)~' },
} do
    TEST_HOVER(callbackOwner .. [[
---@param session { owner: ]] .. case[1] .. [[ }
local function setup(session)
    if session.owner then
        run(function()
            local owner = session.owner
            return <?owner?>
        end)
    end
end
]], { 'local owner: ' .. case[2], '(class) Owner {\n    id: integer,\n}' })
end

TEST_HOVER(callbackOwner .. [[
---@type (Owner | integer)?~
local owner
return <?owner?>
]], { 'local owner: (Owner | integer)?~' })

checkLabels([[
--!include assert
local exclude = {}
local function remember(o)
    exclude[o] = true
    return o
end
local function append(list, item)
    list[#list+1] = item
end
---@param root { info: table? }
local function build(root)
    assert(root.info)
    remember({})
    local first = root.<?info?>
    assert(root.info)
    append(root.info, create())
    local second = root.<?info?>
    local function clear(key) root[key] = nil end
    clear('info')
    return root.<?info?>
end
]], { '(field) root.info: table', '(field) root.info: table', '(field) root.info: table | nil' })

TEST_HOVER([[
---@param n integer
---@param s string
local function f(n, s)
    ---@type integer | string
    local x = n
    <?x?> = s
end
]], 'local x: string')

checkLabels([[
---@param n integer
---@param s string
local function f(n, s)
    local x = n
    local t = {}
    <?x?>, t[<?x?>] = s, <?x?>
    return <?x?>
end
]], { 'local x: string', 'local x: integer', 'local x: integer', 'local x: string' })

TEST_FRAME([[
---@param x string
local function f(x)
    local flag
    if x then flag = true end
    if <?flag?> then use(<?x?>) end
end
]], function (marks, uri)
    for _, mark in ipairs(marks['?']) do
        local hover = assert(ls.feature.hover(uri, mark[1]))
        lt.assertEquals(hover.items[1].description, nil)
    end
end)

TEST_FRAME([[
---@param x table? # An optional record
local function f(x)
    local flag
    if x then flag = true end
    if <?flag?> then use(<?x?>) end
    local x = 1
    if <?flag?> then use(x) end
end
]], function (marks, uri)
    ---@async
    local function hover(index)
        return assert(ls.feature.hover(uri, marks['?'][index][1])).items[1]
    end
    assert(hover(1).description)
    local narrowed = hover(2)
    lt.assertEquals(narrowed.label, '(parameter) x: table')
    assert(narrowed.description and narrowed.description:find('flag', 1, true))
    assert(narrowed.description:find('An optional record', 1, true), narrowed.description)
    lt.assertEquals(hover(3).description, nil)
end)

checkLabels([[
---@param a integer
---@param b string
local function swap(a, b)
    <?a?>, <?b?> = <?b?>, <?a?>
end
]], { '(parameter) a: string', '(parameter) b: integer', '(parameter) b: string', '(parameter) a: integer' })

checkLabels([[
---@return string, integer
local function read() end
local a, b
<?a?>, <?b?> = read()
<?a?>, <?b?> = a
]], { 'local a: string', 'local b: integer', 'local a: string', 'local b: nil' })

TEST_FRAME([[
---@return table?
local function get() end
local function f()
    if skip then
        return
    else
        local mt = get()
        local ts
        if mt then ts = fetch() end
        if <?ts?> then use(<?mt?>) end
    end
end
]], function (marks, uri)
    local guard = assert(ls.feature.hover(uri, marks['?'][1][1])).items[1]
    assert(guard.description and guard.description:find('mt', 1, true))
    local value = assert(ls.feature.hover(uri, marks['?'][2][1])).items[1]
    lt.assertEquals(value.label, 'local mt: table')
    assert(value.description and value.description:find('ts', 1, true))
end)

TEST_FRAME([[
---@param t table
local function use(t) end
---@param mt table?
local function f(mt)
    local ts
    if mt then
        ts = fetch(mt)
        if <?ts?> then use(<?mt?>) end
    end
    between()
    if <?ts?> then use(<?mt?>) end
    use(<?mt?>)
end
]], function (marks, uri, scope)
    ---@async
    local function hover(index)
        return assert(ls.feature.hover(uri, marks['?'][index][1])).items[1]
    end
    lt.assertEquals(hover(1).description, nil)
    lt.assertEquals(hover(2).description, nil)
    local guard = hover(3)
    assert(guard.description and guard.description:find('mt', 1, true) and guard.description:find('table', 1, true))
    local narrowed = hover(4)
    lt.assertEquals(narrowed.label, '(parameter) mt: table')
    assert(narrowed.description and narrowed.description:find('ts', 1, true) and narrowed.description:find('11', 1, true))
    lt.assertEquals(hover(5).description, nil)
    local warnings = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-param-mismatch' then warnings[#warnings+1] = diag.start end
    end
    lt.assertEquals(warnings, { marks['?'][5][1] })
    local text = assert(scope:getDocument(uri)).text
    ls.file.setServerText(uri, (text:gsub('between%(%)', 'ts = true')))
    assert(scope:awaitSnapshot(uri))
    lt.assertEquals(hover(3).description, nil)
    lt.assertEquals(hover(4).description, nil)
    lt.assertEquals(hover(4).label, '(parameter) mt: table | nil')
end)

TEST_HOVER([[
---@type string?
HostValue = read()
local function run()
    if not HostValue then return end
    prepare()
    return <?HostValue?>
end
]], 'global HostValue: string')

checkLabels([[
local function use(t) end
local function run(flag)
    local data = { speed = 1 }
    if flag then
        data.target = 2
        use(<?data?>)
    else
        data.angle = 3
        use((<?data?>))
    end
    use(<?data?>)
end
]], {
    'local data: {\n    speed: 1,\n    target: 2,\n}',
    'local data: {\n    angle: 3,\n    speed: 1,\n}',
    'local data: {\n    angle?: 3,\n    speed: 1,\n    target?: 2,\n}',
})

TEST_FRAME([[
--!include type
---@param x boolean|string
local function f(x)
    return type(x) == 'boolean' and convert(x) or <??>x
end
]], function (marks, uri, scope)
    local source = scope.uri / 'convert.lua'
    local file <close> = ls.file.setServerText(source, '')
    local offset = marks['?'][1][1]
    ---@async
    local function check(result, expected)
        file:setServerText('---@return ' .. result .. '\nfunction convert(x) end')
        assert(scope:awaitSnapshot(source))
        local hover = assert(ls.feature.hover(uri, offset))
        lt.assertEquals(hover.items[1].label, '(parameter) x: ' .. expected)
    end
    check('string', 'string')
    check('string?', 'boolean | string')
    check('string', 'string')
    scope.vm:publish(source, nil)
end)
