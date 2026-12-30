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
