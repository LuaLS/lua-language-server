local parser = require 'parser'
local vm = test.newIndexVM()

---@async
local function check(source, expected)
    local ast = parser.parse('---@class Hero\nlocal Hero = {}\n' .. source)
    lt.assertEquals(#ast.errors, 0, source)
    vm:publish('guard', ast)
    local found = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' and ast.kind[ast.first[node]] == 'read' then
            local value, complete = vm:evaluate('guard', ast.first[node])
            lt.assertEquals(complete, true, source)
            local members = ls.vm.asUnion(value) or { value, n = 1 }
            local names = {}
            for index = 1, members.n do
                names[index] = ls.vm.viewValue(members[index])
            end
            table.sort(names)
            found[#found+1] = table.concat(names, ' | ')
        end
    end
    lt.assertEquals(found, expected, source)
end

do
    local classify = [[
---@overload fun(v: number): 'n'
---@overload fun(v: table): 't'
local function classify(v) end
local kind = classify
]]
    for _, declaration in ipairs {
        [[
---@type fun(): ...[number, number] | Hero
local f
local function move()
    local x, y = f()
]],
        [[
---@return ...[number, number] | Hero
local function f() end
local function move()
    local x, y = f()
]],
        [[
---@alias Choices [number, number] | [Hero]
---@type fun(...Choices)
local function move(x, y)
]],
        [[
---@overload fun(pos: Hero)
---@overload fun(x: number, y: number)
local function move(x, y)
]],
        [[
---@overload fun(pos: Hero)
---@param x number
---@param y number
local function move(x, y)
]],
    } do
        local function branch(body)
            return classify .. declaration .. body .. 'end'
        end
        check(branch([[
if kind(x) == 't' then return y end
return y
]]), { 'nil', 'number' })
        check(branch([[
if 't' ~= kind(x) then return y end
return y
]]), { 'number', 'nil' })
        check(branch([[
local tag = kind(x)
if tag == 't' then return y end
return y
]]), { 'nil', 'number' })
        check(branch([[
local tag = kind(x)
tag = 'n'
if tag == 'n' then return y end
]]), { 'nil | number' })
        check(branch([[
local function type(v) return 'n' end
if type(x) == 'n' then return y end
]]), { 'nil | number' })
        check(branch([[
if y == nil then return x end
return x
]]), { 'Hero', 'number' })
        check(branch([[
if kind(x) == 'n' then print(y) end
return y
]]), { 'nil | number' })
        check(branch([[
x = 1
if kind(x) == 'n' then return y end
]]), { 'nil | number' })
        check(branch([[
if kind(x) == 'n' then
    local x = 'shadow'
    return y
end
x = 1
]]), { 'number' })
        check(branch([[
local x = 1
if kind(x) == 'n' then return y end
]]), { 'nil | number' })
        check(branch([[
if kind(x) == 'n' then
    y = nil
    return y
end
]]), { 'nil' })
        check(branch([[
while condition do
    if kind(x) == 'n' then return y end
    x = 1
end
]]), { 'nil | number' })
        check(branch([[
local function overwrite() x = 1 end
if kind(x) == 'n' then return y end
]]), { 'nil | number' })
        check(branch([[
---@cast x number
if kind(x) == 'n' then return y end
]]), { 'nil | number' })
    end

    check(classify .. [[
---@overload fun(x: number, y: integer)
---@overload fun(x: number, y: string)
---@overload fun(x: Hero, y: boolean)
local function move(x, y)
    if kind(x) == 'n' then return y end
    return y
end
]], { 'integer | string', 'boolean' })

    check(classify .. [[
---@overload fun(x: number, y?: integer)
---@overload fun(x: Hero, y: string)
local function move(x, y)
    if kind(x) == 'n' then return y end
    return y
end
]], { 'integer | nil', 'string' })

    check(classify .. [[
---@overload fun(x: number, y: integer)
---@overload fun(x: Hero, y: string)
---@overload fun(x: boolean, y: boolean)
local function move(x, y)
    if kind(x) == 'n' then return y end
end
]], { 'boolean | integer | string' })

    check(classify .. [[
---@param x number | Hero
---@param y integer | string
local function move(x, y)
    if kind(x) == 'n' then return y end
end
]], { 'integer | string' })

    check([[
---@overload fun(event: 'say', data: string)
---@overload fun(event: 'hit', data: integer)
local function receive(event, data)
    if event == 'say' then return data end
    return data
end
]], { 'string', 'integer' })

    check([[
---@overload fun(value: integer, ok: true)
---@overload fun(value: string, ok: false)
local function receive(value, ok)
    if not ok then return value end
    return value
end
]], { 'string', 'integer' })
end

check([[
---@overload fun(v: number): 'n'
---@overload fun(v: string): 's'
---@overload fun(v: table): 't'
local function kind(v) end
---@overload fun(x: number, y: integer)
---@overload fun(x: string, y: string)
---@overload fun(x: Hero, y: boolean)
local function move(x, y)
    if kind(x) == 's' then return y end
    if kind(x) == 'n' then return y end
    return y
end
]], { 'string', 'integer', 'boolean' })
