local parse = require 'parser'.parse

---@async
local function check(text, expected, options)
    local vm = ls.vm.create()
    local ast = parse(text, options)
    lt.assertEquals(ast.errors, {}, text)
    vm:publish('counter', ast)
    local reads = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' then
            local read = ast.first[node]
            while read do
                reads[#reads+1] = read
                read = ast.next[read]
            end
        end
    end
    for pass = 1, 2 do
        local values = {}
        for index = 1, #reads do
            local slot = pass == 1 and index or #reads - index + 1
            local value, ready = vm:evaluate('counter', reads[slot])
            values[slot] = ready and ls.vm.viewValue(value) or false
        end
        lt.assertEquals(values, expected, text)
        vm:releaseValues()
    end
end

check([[
---@type string[]
local array
local n = 0
local before = n
while n < #array do
    local item = array[n + 1]
    if ready then return n, item end
    n = n + 1
end
return before, n
]], { 'integer', 'string', '0', 'integer' })

check([[
local n = 0
repeat
    if jump then n = n + 2 else n = 1 + (n) end
until done
return n
]], { 'integer' })

check([[
local n = 10
while ready do
    if reset then n = 2 end
    n = n - 1
    n = n + 2
end
return n
]], { 'integer' })

check([[
local n = -1
while ready do
    n += 1
end
return n
]], { 'integer' }, { nonstandardSymbols = { '+=' } })

check([[
local n = 0
if change then n = n + 1 end
return n
]], { '0 | 1' })

check([[
local n = 0
while ready do
    n = n + 1
    do local n = 'shadow' end
end
local total = n
n = 4
return n, total
]], { '4', 'integer' })

check([[
local n = 0
while ready do
    n = n + 1
    if n == 3 then return n end
end
return n
]], { '3', 'integer' })

check([[
local n = 0
while ready do
    do local n = n + 1 end
end
return n
]], { '0' })

check([[
local n = 1
local function change() n = 'x' end
while again do
    n = n + 1
end
return n
]], { false })

check([[
local n
while ready do
    n = n + 1
end
return n
]], { false })

check([[
local n = 0
while ready do
    ---@cast n string
    n = n + 1
end
return n
]], { false })

check([[
---@type number
local n = 0
while ready do
    n = n + 1
end
return n
]], { 'number' })

check([[
local n = 0
while ready do
    n -= 1
end
return n
]], { 'integer' }, { nonstandardSymbols = { '-=' } })

check([[
local n = 0
while ready do
]] .. ('    n = n + 1\n'):rep(33) .. [[
end
return n
]], { false })

for _, update in ipairs {
    'if changed then n = external() end',
    'if changed then n = nil end',
    'if changed then n = 1.5 end',
    'if changed then n = "x" end',
    'if changed then n = n + step end',
    'if changed then n = n / 2 end',
} do
    check([[
local n = 0
while ready do
    ]] .. update .. [[

    n = n + 1
end
return n
]], { false })
end

check([[
---@type integer
local step
local n = 0
local initial = n
while ready do
    n = step + n
end
local final = n
n = 4
return initial, final, n
]], { '0', 'integer~', '4' })

check([[
---@type number
local ratio
local value = 1.0
while ready do
    value = (value * ratio) + 2
end
return value
]], { 'number~' })

check([[
---@type string
local name
local text = ''
while ready do
    if change then
        text = (text .. name) .. '!'
    else
        text = text .. name
    end
end
return text
]], { 'string~' })

check([[
---@type any
local part
local total = 0
while ready do
    total += part
end
return total
]], { 'number~' }, { nonstandardSymbols = { '+=' } })

for _, input in ipairs {
    'unknown', 'nil', 'boolean', 'number?', 'number | string', 'Money', 'never',
} do
    check([[
---@class Money
---@operator add(number): Money
---@type {}
local part
local total = 0
while ready do
    total = total + part
end
return total
]] % { input }, { false })
end

for _, update in ipairs {
    'total = total + total',
    'total = total + (1 + total)',
    'total = total .. part',
    'total = total + missing',
    'if reset then total = "x" end',
    'if reset then total = nil end',
    'if reset then total = 1.5 end',
    'local function change() total = 2 end',
    '---@cast total integer',
} do
    check([[
---@type number
local part
local total = 0
while ready do
    {}
    total = total + part
end
return total
]] % { update }, { false })
end

check([[
---@type integer
local step
local n = 0
while ready do
    n = n + step
    if done then return n, -n, n * 2, n / 2, n & 3, n > 0 end
end
return n
]], { 'integer~', 'integer~', 'integer~', 'float~', 'integer~', 'boolean', 'integer~' })

check([[
---@type string
local name
local text = ''
while ready do
    text = text .. name
    if done then return text, '<' .. text end
end
return text
]], { 'string~', 'string~', 'string~' })

for _, case in ipairs {
    { 'any', 'item.count', 'number~' },
    { 'table', '(item.count or 0)', 'number~' },
    { 'any', '(item.count or 0)', 'number~' },
    { 'any', '(item or 0)', 'number~' },
    { '{ count: integer? }', '(item.count or 0)', 'integer~' },
    { '{ count: integer? }', 'item.count', false },
    { '{ count: string }', '(item.count or 0)', false },
    { '{ count: unknown }', 'item.count', false },
    { 'unknown', '(item.count or 0)', false },
    { 'any', '(item.count or false)', false },
    { 'any', '(item.count or "missing")', false },
    { 'any', 'item[key]', false },
    { 'any', 'unknown.count', false },
    { 'any', 'unknown()', false },
} do
    check([[
---@type {}
local item
local total = 0
while ready do
    total = total + {}
end
return total
]] % { case[1], case[2] }, { case[3] })
end

check([[
---@type table
local item = { count = 'bad' }
local total = 0
while ready do
    total = total + item.count
end
return total
]], { false })

check([[
---@type any
local item
local total = 0
while ready do
    item = other
    total = total + item.count
end
return total
]], { false })

check([[
---@type any
local item
local text = ''
while ready do
    text = text .. (item.label or '')
end
return text
]], { 'string~' })

check([[
---@type number
local amount
local total = 0
while ready do
    total = total + amount
    if total == 0 then return total end
end
return total
]], { '0', 'number~' })

for size = 8, 9 do
    check([[
local total = 0
while ready do
    total = total + (1]] .. (' + 1'):rep(size - 1) .. [[)
end
return total
]], { size == 8 and 'integer~' or false })
end

check([[
local source = {}
---@return number
function source:cost(a, b) end
local total = 0
while ready do
    total = total + source:cost(1, 2)
end
return total
]], { 'number~' })

check([[
source = {}
---@return number
function source:cost(a, b) end
local total = 0
while ready do
    total = total + source:cost(1, 2)
end
return total
]], { false })

for _, initial in ipairs { 'initial', 'convert(1)' } do
    check([[
---@type fun(n: number): string
local convert
---@param initial string
local function pad(initial)
    local text = {}
    for i = 1, 5 do
        if done then return text end
        text = '0' .. text
    end
    return text
end
]] % { initial }, { 'string~', 'string~' })
end

check([[
---@type string?
local initial
local text = initial
while ready do text = '0' .. text end
return text
]], { false })
