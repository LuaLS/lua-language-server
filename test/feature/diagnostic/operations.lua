local call = 'type-not-callable'
local operation = 'type-invalid-operator'

---@async
local function check(text, calls, operators, config)
    TEST_FRAME(text, function (_, uri, scope)
        local found = { [call] = {}, [operation] = {} }
        lt.assertEquals(#scope.vm.files[uri].errors, 0, text)
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            local targets = found[diag.code]
            if targets then
                targets[#targets+1] = text:sub(diag.start + 1, diag.finish)
            end
        end
        for name, expected in pairs { [call] = calls, [operation] = operators } do
            table.sort(found[name])
            table.sort(expected)
            lt.assertEquals(found[name], expected, name .. '\n' .. text)
        end
    end, config)
end

check([[
---@param name string
local function greet(name)
    return 'Hello ' .. name '!'
end
local num = 5
num()
local flag = false
flag()
local obj = { f = 42 }
obj.f()
local result = (0)()
]], { 'name', 'num', 'flag', 'obj.f', '(0)' }, {})

check([[
---@alias MaybeFun (fun(): integer)|false|nil
---@param f MaybeFun
---@param g function
---@param h unknown
---@param i any
---@param opt (fun())?
local function use(f, g, h, i, opt)
    f()
    f?()
    if f then f() end
    opt()
    g()
    h()
    i()
    missing()
    return h + 1, -i, missing() < true
end
]], { 'f', 'f' }, {}, { ['Lua.runtime.nonstandardSymbol'] = { '?(' } })

check([[
---@param f (fun())|false|nil
---@param obj { other: false }|false
local function use(f, obj)
    f?()
    obj?.other()
    obj?.other?()
end
]], { 'obj?.other' }, {}, {
    ['Lua.runtime.nonstandardSymbol'] = { '?.', '?(' },
    ['Lua.runtime.optionalChainMode'] = 'falsy',
})

check([[
---@class Factory
---@operator call(number): string
local create = {}
---@class Child: Factory
---@type Child
local child
---@class Options
---@overload fun(): Options
local opts = {}
---@class Point
local point = {}
create(1)
child(1)
opts()
point()
local direct = ({})()
]], { 'point', '({})' }, {})

check([[
---@class number
---@operator call(): string
local n = 1
n()
]], {}, {})

check([=[
local a = true + false
local b = -false
local c = #42
local d = false .. 1
local e = 'abc' / 2
local f = true --[[ < ]] < 1
local g = '5' >= 2
local h = ~true
local i = 1 & false
local j = 2.5 << 1
local k = false // 2
local l = 5 == false or 5 ~= false
local m = not 2 and true
]=], {}, { '+', '-', '#', '..', '/', '<', '>=', '~', '&', '<<', '//' })

check([[
---@param text string
local function test(text)
    return text - 1, #text, -'1', '1' + '2', 1 + '2', 1 .. '2', 'a' < 'b', #{}
end
local function f() end
local n = 2.0 ~ 1
]], {}, {})
check([[local n = '1' & 1]], {}, {}, { ['Lua.runtime.version'] = 'Lua 5.3' })
check([[local n = '1' & 1]], {}, { '&' }, { ['Lua.runtime.version'] = 'Lua 5.4' })

check([[
---@operator add(string, string): never
---@operator add(string, number): never
---@operator add(number, number): never
---@operator concat(string, string): never
---@param s string
local function test(s)
    return '1' + '2', s + 1, 1 + '2', 1 + 2, 'a' .. 'b'
end
]], {}, { '+', '+', '+' })

check([[
---@class Vec
---@operator add(number): Vec
---@operator lt(Vec): boolean
---@operator le(Vec): boolean
---@operator unm: Vec
---@operator concat(string): string
local a = {}
---@type Vec
local b
local x = a + 1
local y = 1 + b
local z = b .. a
local u = a < b or a >= b
local v = a <= 2
local w = a + false
local q = 'x' .. -b
]], {}, { '..', '<=', '+' })

local unions = [[
---@param f (fun())|false
---@param x number|false
---@param y boolean|thread
local function test(f, x, y)
    f()
    y()
    local a = x * 2
    local b = 1 - x
    local c = y ^ 2
    if x then return x * 2 end
end
]]
check(unions, { 'f', 'y' }, { '*', '-', '^' })
check(unions, { 'y' }, { '^' }, { ['Lua.type.weakUnionCheck'] = true })
check(unions, {}, {}, { ['Lua.diagnostics.disable'] = { call, operation } })

check([[
---@return never
local function stop() error('stop') end
local a = stop() + false
local b = false > stop()
stop()()
]], {}, {})

local nullable = [[
---@alias Approx integer | nil~
---@param sure integer?
---@param guess Approx
---@param maybe integer?~
---@param fn (fun()) | nil~
---@param bad false | nil~
local function use(sure, guess, maybe, fn, bad)
    fn()
    bad()
    local a = sure + 1
    local b = guess + 1
    local c = 1 + maybe
    local d = bad * 2
    local e = nil - 2
    if sure then return sure + 1 end
end
]]
check(nullable, { 'bad' }, { '+', '*', '-' })
check(nullable, { 'bad' }, { '*', '-' }, { ['Lua.type.weakNilCheck'] = true })
check(nullable, { 'bad' }, { '*', '-' }, { ['Lua.type.weakUnionCheck'] = true })

check([[
---@return ...[string, integer] | ...[nil, nil]
local function scan() end
local function test()
    local word, pos = scan()
    if word then
        local a = pos + 1
    end
    word, pos = nil, nil
    local b = pos - 1
end
]], {}, { '-' })

check([[
---@return ...[string, integer] | ...[nil, nil]
local function scan() end
local word, pos = scan()
word = 'next'
if word then
    local x = pos + 1
end
local key, index = scan()
while key do
    local y = index - 1
    index = nil
end
]], {}, { '+', '-' })

check([[
---@return ...[string, integer] | ...[nil, nil]
local function scan() end
local word, pos = scan()
local function change() word = 'next' end
change()
if word then
    local x = pos + 1
end
]], {}, { '+' })

check([[
local registry = {}
local function register(k)
    local cls = {}
    registry[k] = cls
    attach(cls, { __call = function() end })
end
local function run(k)
    local cls = registry[k]
    cls()
end
local empty = {}
empty()
]], { 'empty' }, {})

check([[
---@param x integer?~
local function use(x)
    return x + 1, x + false
end
]], {}, { '+' })

check([[
local n = 1
n += 2
local b = false
b += 1
]], {}, { '+=' }, { ['Lua.runtime.nonstandardSymbol'] = { '+=' } })

check([[
local env = {}
env._G = env
---@class Log
env.log = {}
env.Class = function(name)
    local cls = {}
    cls.__name = name
    env[name] = cls
    setmetatable(cls, { __call = function() return {} end })
    return cls
end
env.New = function(name)
    local cls = env[name]
    return function(...)
        return cls(...)
    end
end
env.log()
---@param items table<string, Log>
---@param key string
local function test(items, key)
    items[key]()
end
]], { 'env.log', 'items[key]' }, {})

check([[
---@param t table
local function size(t)
    ---@type integer?
    local n = #t
    if n > 0 then n = nil end
    return n
end

---@param f fun(x: integer): integer
---@param level integer?
local function clamp(f, level)
    level = f(level or 1)
    if level <= 0 then return end
end

---@param self { client: { last?: integer } }
local function recent(self)
    if self.client.last and 1 - self.client.last < 1 then return true end
end

---@param id integer?
---@param data table<integer, string>
local function show(id, data)
    local cfg = id and data[id] or nil
    if cfg then return id % 10 end
end

---@param flag boolean
local function report(flag)
    local ids = flag and {} or nil
    if flag then return #ids end
end

---@param score integer?
---@param players integer[]
---@param update fun(): integer?
local function team(score, players, update)
    return function()
        if not score then
            score = 0
            for _, value in ipairs(players) do
                score = score + value
            end
            score = update()
            score = score // 2
        end
    end
end

---@param a (string?)[]
---@param i integer
local function append(a, i)
    local t = {}
    if i > 1 then t = a end
    if t[i] then t[i] = t[i] .. '!' end
end
]], {}, { '//' })

check([[
---@param a { child: { value?: number } }
---@param b { child: { value?: number } }
---@param t table<string, integer?>
---@param item { id: string }
---@param key string
local function test(a, b, t, item, key)
    if a.child.value then
        local x = b.child.value + 1
        change()
        local y = a.child.value - 1
    end
    if t[item.id] then
        local z = t[item.id] + 1
        item.id = 'x'
        local w = t[item.id] / 2
    end
    if t[key] then
        key = 'other'
        local u = t[key] * 2
    end
    if t[key] then
        t = {}
        local v = t[key] ^ 2
    end
end
]], {}, { '+', '-', '/', '*', '^' })

check([[
---@param flag boolean
---@param id integer?
local function report(flag, id)
    local ids = flag and {} or nil
    flag = true
    if flag then return #ids end
    local cfg = id and 'yes' or 'other'
    if cfg then return id % 10 end
end
---@class Sized
---@operator len: integer?
---@param t Sized
local function size(t)
    ---@type integer?
    local n = #t
    return n > 1
end
]], {}, { '#', '%', '>' })

check([[
---@param ready boolean
---@param data string[]
local function show(ready, data)
    local entries = ready and data or {}
    for i = 1, #entries do
        local entry = entries[i]
        local label = entry .. '!'
    end
    local t = { list = entries }
    local i = 0
    while i < #t.list do
        local label = t.list[i + 1] .. '!'
        i = i + 1
    end
end
]], {}, {})

check([[
---@param f fun(x: integer): integer | string
---@param g fun(): number?
---@param level integer?
local function clamp(f, g, level)
    level = f(level or 1)
    if level <= 0 then return end
    level = g()
    return level + 1
end

---@param ok boolean
---@param data (string?)[]
local function show(ok, data)
    local entries = ok and data or {}
    for i = 1, #entries do
        local label = entries[i] .. '!'
    end
end
]], {}, { '<=', '+', '..' })

check([[
---@param ok boolean
---@param data string[]
local function show(ok, data)
    local entries = ok and data or {}
    for i = 0, #entries do
        local label = entries[i] .. '!'
    end
    for i = 1, #data do
        local label = entries[i] .. '!'
    end
    for i = 1, #entries do
        local label = entries[i + 1] .. '!'
    end
end
]], {}, { '..', '..', '..' })

TEST_FRAME([[
local dirs = {}
---@param key string
---@return Dir
local function make(key)
    return setmetatable({}, dirs[key])
end
dirs.a = { __index = function() return 1 end }
dirs.b = { __index = function() return 2 end }
---@class Dir
---@field required integer
local Dir = {}
local a = setmetatable({ 1 }, { __add = function(x, y) return x[1] + y[1] end })
local good = a + a
local bad = a <!-!> a
]], function (marks, uri, scope)
    scope:buildRoots({})
    local meta = scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local basic <close> = test.openBuiltin(scope, meta.uri / 'basic.lua')
    local found = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == operation or diag.code == 'type-return-mismatch' then
            found[#found+1] = { diag.start, diag.finish }
        end
    end
    lt.assertEquals(found, marks['!'])
    scope.roots = {}
end)

check([[
---@param a integer|string
---@param b integer|string
local function compare(a, b)
    local same = a < a or (a) >= a
    local different = a < b
    do
        local a = b
        local shadowed = a > b
    end
end
]], {}, { '<', '>' })

local sameNullable = [[
---@param x integer?
---@param y integer|false
local function use(x, y)
    local invalid = x + x
    local boolean = y < y
    if x then return x + x end
end
]]
check(sameNullable, {}, { '+', '<' })
check(sameNullable, {}, { '<' }, { ['Lua.type.weakNilCheck'] = true })
check(sameNullable, {}, {}, { ['Lua.type.weakUnionCheck'] = true })

local paired = [[
---@return ...[integer, integer] | ...[string, string]
local function pair() end
local a, b = pair()
local c, d = pair()
local same = a < b or (b) >= (a)
local other = a <= d
local independent = c > b
]]
check(paired, {}, { '<=', '>' })

check([[
---@return ...[integer, integer] | ...[string, string]
local function pair() end
---@param value integer|string
local function changed(value)
    local a, b = pair()
    a = value
    return a < b
end
---@type integer|string, integer|string
local x, y = pair()
local function replace() x = 'next' end
replace()
local unsafe = x > y
]], {}, { '<', '>' })

local someInvalid = [[
---@return ...[integer, integer] | ...[string, boolean]
local function mixed() end
---@return ...[integer, integer] | ...[string]
local function short() end
local a, b = mixed()
local x, y = short()
local bad = a < b
local missing = y >= x
]]
check(someInvalid, {}, { '<', '>=' })
check(someInvalid, {}, { '<' }, { ['Lua.type.weakNilCheck'] = true })
check(someInvalid, {}, {}, { ['Lua.type.weakUnionCheck'] = true })

local allInvalid = [[
---@return ...[integer, string] | ...[string, integer]
local function flipped() end
local a, b = flipped()
local bad = a > b
]]
check(allInvalid, {}, { '>' })
check(allInvalid, {}, { '>' }, { ['Lua.type.weakUnionCheck'] = true })

check([[
---@return ...[integer|string, integer|string] | ...[string, string]
local function pair() end
local a, b = pair()
local invalid = a < b
]], {}, { '<' })

check([[
---@return ...[true, integer, integer] | ...[true, string, string] | ...[false, integer, string]
local function test() end
local ok, a, b = test()
if ok then
    local safe = a <= b
end
local unsafe = a < b
]], {}, { '<' })
