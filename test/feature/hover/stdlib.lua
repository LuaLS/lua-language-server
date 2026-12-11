TEST_HOVER([[
---@generic T: any[]
---@param t T
---@return ...T
local function <?unpack?>(t) end
]], {
    'local unpack: function',
    'function unpack<T: any[]>(t: T)\n  -> ...: T',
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
local x, y = select(2, 'a', 'b')
print(y<??>)
]], "local y: 'b'")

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

local checkPcallHover = expectReturnHover { 'local ok: true | false', 'local a: 1 | string', "local b: 'a' | nil" }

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
