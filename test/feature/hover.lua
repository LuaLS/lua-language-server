TEST_HOVER([[
global answer
answer = 42
print(<?answer?>)
]], 'global answer: 42')

TEST_HOVER([[
---@type string | integer
local value
print(<?value?>)
]], 'local value: string | integer')

TEST_HOVER([[
local source = 1
local value = source
print(<?value?>)
]], 'local value: 1')

-- 声明位置
TEST_HOVER([[
local <?x?> = 1
]], 'local x: 1')

TEST_HOVER([[
<?x?> = 1
]], 'global x: 1')

TEST_HOVER([[
local function <?x?>(a, b)
end
]], {
    'local x: function',
    'function x(a: any, b: any)',
})

TEST_HOVER([[
local <?function?> x(a, b)
end
]], 'function x(a: any, b: any)')

TEST_HOVER([[
local function x(a, b)
end
<?x?>(1, 2)
]], {
    'local x: function',
    'function x(a: any, b: any)',
})

TEST_HOVER([[
function <?x?>(a, b)
end
]], {
    'global x: function',
    'function x(a: any, b: any)',
})

TEST_HOVER([[
function M.<?x?>(a, b)
end
]], {
    'global M.x: function',
    'function M.x(a: any, b: any)',
})

TEST_HOVER([[
function M:<?x?>(a, b)
end
]], {
    'global M.x: function',
    'function M:x(a: any, b: any)',
})

-- 字段读取
TEST_HOVER([[
local t = {}
t.<?x?> = 1
]], '(field) t.x: 1')

TEST_HOVER([[
t = {}
t.<?x?> = 1
]], 'global t.x: 1')

TEST_HOVER([[
t = {
    <?x?> = 1,
}
]], '(field) x: 1')

TEST_HOVER([[
---@type any
local x

print(x.<?y?>)
]], '(field) x.y: any')

TEST_HOVER([[
local mt = {}

function mt:add(a, b)
end

local function init()
    return mt
end

local t = init()
t:<?add?>()
]], {
    '(method) t.add: function',
    'function mt:add(a: any, b: any)',
})

-- 形参
TEST_HOVER([[
local function f(<?a?>, b)
end
]], '(parameter) a: any')

-- vararg 形参与 `...` 解构
TEST_HOVER([[
---@param ... boolean
local function f(<?...?>)
end
]], '(parameter) ...: boolean')

TEST_HOVER([[
---@param ... boolean
local function f(...)
    local <?a?> = ...
end
]], 'local a: boolean')

TEST_HOVER([[
---@param ... boolean
local function f(...)
    local value = <?...?>
end
]], '...: boolean')

TEST_HOVER([[
---@param ... boolean
local function f(...)
    local _, <?x?> = ...
end
]], 'local x: boolean')

TEST_HOVER([[
---@vararg boolean
local function f(...)
    local <?t?> = {...}
end
]], 'local t: boolean[]')

TEST_HOVER([[
---@param ... boolean
local function <?f?>(...)
end
]], {
    'local f: function',
    'function f(...: boolean)',
})
