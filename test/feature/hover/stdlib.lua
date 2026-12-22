TEST_HOVER([[
---@generic T: any[]
---@param t T
---@return ...T
local function <?unpack?>(t) end
]], {
    'local unpack: function',
    'function unpack<T: any[]>(t: T)\n  -> ...T',
})

TEST_HOVER([[
---@generic T: any[]
---@param t T
---@return ...T
local function unpack(t) end
local a, b = unpack({ 1, 'a' })
print(a<??>)
]], 'local a: 1')

TEST_HOVER([[
--!include select
local x, y = select(1, 'a', 'b')
print(y<??>)
]], "local y: 'b'")

TEST_FRAME([[
local <?first?>, <?second?> = select(2, 'a', 'b')
local <?middle?> = table.unpack({ 1, 'ok', false }, 2, 2)
local <?size?> = rawlen('中')
local <?byte?> = ('ab'):byte(-1)
local <?point?> = utf8.codepoint('中')
local <?value?> = tonumber('2b', 16)
local count, cap = ('3#12'):match('^(%d+)#(%d+)$')
local <?before?> = tonumber(cap)
if count then
    local <?after?> = tonumber(cap)
    local <?part?> = cap:sub(1)
    local <?joined?> = cap .. '-'
end
local <?names?> = {}
table.insert(names, 'Lua')
local insert = table.insert
local rows = {}
insert(rows, 1, { id = 42 })
local <?id?> = rows[1].id
]], function (marks, uri, scope)
    scope.config:set(scope.uri, 'Lua.runtime.version', 'Lua 5.5')
    scope:buildRoots({})
    local root
    for _, item in ipairs(scope.roots) do
        if item.kind == 'builtin' then
            root = item
            break
        end
    end
    local dir = assert(root).uri
    local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
    local tables <close> = test.openBuiltin(scope, dir / 'table.lua')
    local strings <close> = test.openBuiltin(scope, dir / 'string.lua')
    local utf <close> = test.openBuiltin(scope, dir / 'utf8.lua')
    local tools <close> = test.openBuiltin(scope, dir / 'tools-lua.lua')
    assert(scope:awaitSnapshot(uri))
    for i, label in ipairs {
        "first: 'b'", "second: nil", "middle: 'ok'",
        'size: 3', 'byte: 98', 'point: 20013', 'value: 43',
        'before: number | nil', 'after: number', 'part: string', 'joined: string',
        'names: string[]', 'id: integer',
    } do
        local hover = assert(ls.feature.hover(uri, marks['?'][i][1]))
        assert(hover.value:find(label, 1, true), hover.value)
    end
    scope.roots = {}
end)

TEST_FRAME([[
local cache = setmetatable({}, { __index = { enabled = true } })
local alias = cache
local <?before?> = rawget(alias, 'enabled')
local <?default?> = alias.<!!>enabled
rawset(cache, 'enabled', false)
rawset(cache, 'id', 42)
local <?after?> = rawget(alias, 'enabled')
local <?written?> = alias.<!!>enabled
local <?id?> = alias.id
]], function (marks, uri, scope)
    scope:buildRoots({})
    local dir = scope.roots[2].uri
    local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
    local tools <close> = test.openBuiltin(scope, dir / 'tools-lua.lua')
    assert(scope:awaitSnapshot(uri))
    for _, i in ipairs { 2, 1, 2 } do
        local labels = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['!'][i][1])) do
            labels[item.label] = (labels[item.label] or 0) + 1
        end
        lt.assertEquals(labels.enabled, 1)
        lt.assertEquals(labels.id, i == 2 and 1 or nil)
    end
    local expected = { 'before: nil', 'default: true', 'after: false', 'written: false', 'id: 42' }
    for _, i in ipairs { 5, 3, 1, 4, 2 } do
        local hover = assert(ls.feature.hover(uri, marks['?'][i][1]))
        assert(hover.value:find(expected[i], 1, true), hover.value)
    end
    scope.roots = {}
end)

TEST_FRAME([[
---@param value number|string
local function convert(value) end

local cache = setmetatable({}, {
    __index = function (self, <?n?>)
        if math.type(<?n?>) == 'integer' then
            return n
        else
            return convert(n)
        end
    end,
})

---@param key number|string
local function lookup(key)
    return cache[key]
end
convert(<!false!>)

local known = setmetatable({ label = true }, {
    __index = function (_, <?key?>) return tostring(key) end,
})
print(known.label)

local names = setmetatable({}, {
    __index = function(_, <?key?>)
        return tostring(key)
    end,
})

---@param id integer
local function nameOf(id)
    return names[id]
end
]], function (marks, uri, scope)
    scope.config:set(scope.uri, 'Lua.runtime.version', 'Lua 5.5')
    scope:buildRoots({})
    local dir = scope.roots[2].uri
    local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
    local mathLib <close> = test.openBuiltin(scope, dir / 'math.lua')
    local tools <close> = test.openBuiltin(scope, dir / 'tools-lua.lua')
    assert(scope:awaitSnapshot(uri))
    local mismatches = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-param-mismatch' then
            mismatches[#mismatches+1] = { diag.start, diag.finish }
        end
    end
    lt.assertEquals(mismatches, marks['!'])
    local labels = {}
    for _, mark in ipairs(marks['?']) do
        local hover = assert(ls.feature.hover(uri, mark[1]))
        labels[#labels+1] = hover.items[1].label
    end
    lt.assertEquals(labels, {
        '(parameter) n: number | string',
        '(parameter) n: number | string',
        '(parameter) key: any',
        '(parameter) key: integer',
    })
    scope.roots = {}
end, {
    ['Lua.diagnostics.neededFileStatus'] = { ['type-param-mismatch'] = 'Any' },
})

TEST_HOVER([[
--!include tableremove
local <?v?> = table.remove({ 1, 2, 3 })
]], 'local v: 1 | 2 | 3')

TEST_HOVER([[
--!include tablemove
local t = { a = 1 }
local <?r?> = table.move(t, 1, 2, 1)
]], 'local r: { a: 1 }')

TEST_HOVER([[
--!include mathmaxmin
local <?m?> = math.max(1, 2, 3)
]], 'local m: 1')

TEST_HOVER([[
--!include mathmaxmin
local <?m?> = math.max(1.5, 2)
]], 'local m: 1.5')

local function expectReturnHover(labels)
    ---@async
    local function check(catched, uri)
        for index, expected in ipairs(labels) do
            local hover = ls.feature.hover(uri, catched['?'][index][1])
            lt.assertEquals(hover?.items?[1]?.label, expected)
        end
    end
    return check
end

local checkPcallHover = expectReturnHover { 'local ok: true | false', 'local a: 1 | any', "local b: 'a' | nil" }

TEST_FRAME([[
--!include pcall
local function f()
    return 1, 'a'
end
local ok, a, b = pcall(f)
print(ok<??>, a<??>, b<??>)
]], checkPcallHover)

TEST_FRAME([[
--!include pcall
local function f()
    return 1, 'a'
end
local function msgh(err) end
local ok, a, b = xpcall(f, msgh)
print(ok<??>, a<??>, b<??>)
]], checkPcallHover)

TEST_FRAME([[
--!include cowrap
local function f()
    return 1, 'a'
end
local co = coroutine.wrap(f)
local x, y = co()
print(x<??>, y<??>)
]], expectReturnHover { 'local x: 1', "local y: 'a'" })

TEST_HOVER([[
--!include osdate
local <?d?> = os.date("*t")
]], 'local d: osdate')

TEST_HOVER([[
--!include osdate
local <?d?> = os.date("%Y")
]], 'local d: string | nil')

TEST_HOVER([[
--!include unary
local t = {
    x = 1,
    [1] = 'x',
}
local <?x?> = t[#t]
]], "local x: 'x'")

TEST_HOVER([[
--!include setmetatable
local mt = {}
mt.__index = mt

function mt:init(a, b, c)
    return
end

local obj = setmetatable({}, mt)
obj:<?init?>(1, '测试')
]], {
    '(method) obj.init: function',
    'function mt:init(a: any, b: any, c: any)',
})

---@async
local function checkMethodCallHover(catched, uri)
    local labels = { '(method) obj.init: function', '(field) obj.init: function' }
    for index, mark in ipairs(catched['?']) do
        local hover = assert(ls.feature.hover(uri, mark[1]))
        lt.assertEquals(#hover.items, 2)
        lt.assertEquals(hover.items[1].label, labels[index])
        lt.assertEquals(hover.items[2].label, 'function mt:init(a: any, b: any, c: any)\n  -> {}')
    end
end

TEST_FRAME([[
--!include setmetatable
local mt = {}
mt.__index = mt

function mt:init(a, b, c)
    return {}
end

local obj = setmetatable({}, mt)
obj:<?init?>(1, '测试')
obj.<?init?>(obj, 1, '测试')
]], checkMethodCallHover)
