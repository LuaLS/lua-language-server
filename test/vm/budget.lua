local parse = require 'parser'.parse
local returned = require 'test.vm.return-read'
local function numbers(n, reverse)
    local union = ls.vm.createUnion()
    for i = 1, n do union[i] = reverse and n + 1 - i or i end
    union.n = n
    return union:result()
end

do
    local target = numbers(5000)
    local comparisons = {}
    lt.assertEquals(ls.vm.canCast(5000, target, comparisons), nil)
    lt.assertEquals(ls.vm.canCast(1, target, comparisons), true)
    lt.assertEquals(ls.vm.canCast(64, numbers(64)), true)
    lt.assertEquals(ls.vm.canCast(65, numbers(64)), false)
    lt.assertEquals(ls.vm.isSubtype(numbers(128), numbers(128, true)), nil)
    lt.assertEquals(ls.vm.canCast(target, 0), false)
    lt.assertEquals(ls.vm.canCast(target, 1, { weakUnion = true }), true)
end

for _, fixedFirst in ipairs { true, false } do
    local vm = ls.vm.create()
    local uri = 'budget.lua'
    local ast = parse([[
---@type integer
local i
local a = { ]] .. ('1,'):rep(1023) .. [[ 'tail' }
return a[i], a[1024], a[1]
]])
    vm:publish(uri, ast)
    local dynamic = returned(ast)
    local fixed = ast.next[dynamic]
    if fixedFirst then lt.assertEquals(vm:evaluate(uri, fixed), 'tail') end
    local result, complete = vm:evaluate(uri, dynamic)
    lt.assertEquals(complete, false)
    lt.assertEquals(result, nil)
    lt.assertEquals(vm:evaluate(uri, fixed), 'tail')
    lt.assertEquals(vm:evaluate(uri, ast.next[fixed]), 1)
end
