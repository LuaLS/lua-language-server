local snapshot = require 'parser'
local newVM = ls.vm.create
local returnRead = require 'test.vm.return-read'

local function publishCode(vm, uri, code)
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

-- 同一父表的不同子表分别沿用旧值，不得互相展开或把局部结果当成完整父表。
do
    local vm = newVM()
    publishCode(vm, 'catalog.lua', [[
---@class Fields
local fields = {}
fields.left = { original = 1 }
fields.right = { original = 2 }
fields.other = 3
---@class Catalog
Catalog = {}
Catalog.fields = fields
]])
    local left = publishCode(vm, 'left.lua', [[
Catalog.fields.left = Catalog.fields["left"] or { skipped = true }
Catalog.fields.left.extra = 4
return Catalog.fields.right.extra
]])
    local right = [[
Catalog.fields.right = Catalog.fields.right or {}
Catalog.fields.right.extra = 5
]]
    publishCode(vm, 'right.lua', right)
    local use = publishCode(vm, 'read.lua', [[
return Catalog.fields.left.original, Catalog.fields.left.extra, Catalog.fields.right.extra, Catalog.fields.other
]])
    local first = returnRead(use)
    local extra = assert(use.next[first])
    local last = assert(use.next[extra])
    ---@async
    local function check(expected)
        lt.assertEquals(vm:evaluate('read.lua', first), 1)
        lt.assertEquals(vm:evaluate('read.lua', extra), 4)
        lt.assertEquals(vm:evaluate('read.lua', last), expected)
        lt.assertEquals(vm:evaluate('read.lua', use.next[last]), 3)
        assert(vm:getFieldDefinitions('read.lua', first)?['catalog.lua'])
        assert(vm:getFieldDefinitions('read.lua', extra)?['left.lua'])
        assert(vm:getFieldDefinitions('read.lua', last)?['right.lua'])
        local names = vm:getFieldCompletionNames('read.lua', assert(use.first[first]))
        assert(names.original and names.extra and not names.skipped)
        local write = assert(vm:getBindings('left.lua')).globalFieldWrites[1]
        assert(type(write.initializer) == 'number')
        local parent = left.first[left.first[write.initializer]]
        local fields = vm:evaluate('left.lua', parent)
        local sibling = ls.vm.evaluateTypeField(vm, fields, 'right', 'left.lua')
        lt.assertEquals(ls.vm.evaluateTypeField(vm, sibling, 'extra', 'left.lua'), expected)
    end
    check(5)
    vm:resetValues()
    lt.assertEquals(vm:evaluate('left.lua', returnRead(left)), 5)
    check(5)
    publishCode(vm, 'right.lua', right:gsub('5', '6'))
    check(6)
    vm:publish('right.lua', nil)
    assert(not vm:getFieldDefinitions('read.lua', last)?['right.lua'])
    lt.assertEquals(vm:evaluate('read.lua', extra), 4)
end

do
    local vm = newVM()
    publishCode(vm, 'root.lua', [[
Root = { dict = { [1] = { value = 1 }, ["1"] = { value = 2 } } }
]])
    publishCode(vm, 'number.lua', [[
Root.dict[1] = Root.dict[1] or {}
Root.dict[1].extra = 3
]])
    publishCode(vm, 'text.lua', [[
Root.dict["1"] = Root.dict["1"] or {}
Root.dict["1"].extra = 4
]])
    local usage = publishCode(vm, 'usage.lua', [[
return Root.dict[1].value, Root.dict["1"].value, Root.dict[1].extra, Root.dict["1"].extra
]])
    local node = returnRead(usage)
    for _, expected in ipairs { 1, 2, 3, 4 } do
        lt.assertEquals(vm:evaluate('usage.lua', node), expected)
        node = usage.next[node]
    end
end

do
    local vm = newVM()
    publishCode(vm, 'base.lua', 'Root = {}')
    publishCode(vm, 'left.lua', [[
Root.dict.left = Root.dict.left or { first = 6 }
Root.dict.left.last = 7
]])
    publishCode(vm, 'right.lua', 'Root.dict.right = { id = 9 }')
    local usage = publishCode(vm, 'use.lua', 'return Root.dict.left.first, Root.dict.left.last, Root.dict.right.id')
    ---@async
    local function check(expected)
        local node = returnRead(usage)
        for _, value in ipairs { expected, 7, 9 } do
            lt.assertEquals(vm:evaluate('use.lua', node), value)
            node = usage.next[node]
        end
    end
    check(6)
    publishCode(vm, 'right.lua', [[
Root.dict.right = Root.dict.right or {}
Root.dict.right.id = 9
]])
    check(6)
    publishCode(vm, 'base.lua', 'Root = { dict = { left = false } }')
    check(6)
    publishCode(vm, 'left.lua', [[
Root.dict.left = { first = 5 }
Root.dict.left = Root.dict.left or { first = 6 }
Root.dict.left.last = 7
]])
    check(5)
    publishCode(vm, 'left.lua', 'Root.dict.left = Root.dict.right or {}')
    publishCode(vm, 'right.lua', 'Root.dict.right = Root.dict.left or {}')
    local _, complete = vm:evaluate('use.lua', returnRead(usage))
    lt.assertEquals(complete, false)
end
