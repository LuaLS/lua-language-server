local parse = require 'parser'.parse
local guide = require 'parser.guide'
local result = require 'test.vm.return-read'

local function publish(vm, uri, code)
    local ast = parse(code)
    lt.assertEquals(ast.errors, {}, code)
    vm:publish(uri, ast)
    return ast
end

-- 裸名和环境别名可以先后替换同一对象，成员写入只扩展当时可见的对象。
for _, reverse in ipairs { false, true } do
    for _, names in ipairs {
        { 'Object', 'env.Object' },
        { 'env.Object', 'Object' },
        { '_ENV.Object', '_G["Object"]' },
    } do
        local vm = ls.vm.create()
        publish(vm, 'globals', '_G = _ENV')
        local code = [[
local env = _ENV
]] .. names[1] .. [[ = { id = 1 }
Object.first = 10
local old = Object.id
]] .. names[2] .. [[ = { id = 2 }
Object.last = 20
return Object.id
]]
        local ast = publish(vm, 'main', code)
        local reads = {}
        for node in guide.eachKind(ast, 'field') do
            if ast.data[ast.next[ast.first[node]]] == 'id' then
                reads[#reads+1] = node
            end
        end
        lt.assertEquals(#reads, 2)
        for _, i in ipairs(reverse and { 2, 1 } or { 1, 2 }) do
            local value, ready = vm:evaluate('main', reads[i])
            lt.assertEquals(ready and value, i, code)
        end
        lt.assertEquals(vm:getSoleEnvironmentWrite('main', 'Object'), nil)
        local other = publish(vm, 'other', 'return Object.id')
        local field = result(other)
        local value, ready = vm:evaluate('other', field)
        lt.assertEquals(ready and value, 2, code)
        local receiver = assert(other.first[field])
        local namesAtRead = vm:getFieldCompletionNames('other', receiver)
        assert(namesAtRead.id and namesAtRead.last and not namesAtRead.first)
    end
end

-- 环境别名与普通表同名字段要区分。修改、撤回另一个文件后重新判断唯一写入。
do
    local vm = ls.vm.create()
    local ast = publish(vm, 'main', [[
local env = _ENV
env.Registry = { id = 42 }
Registry.active = true
]])
    local target = assert(guide.eachKind(ast, 'field')())
    local other = publish(vm, 'other', 'return Registry.id')
    local read = result(other)
    ---@async
    local function check()
        lt.assertEquals(vm:getSoleGlobalWrite('main', 'Registry'), nil)
        lt.assertEquals(vm:getSoleEnvironmentWrite('main', 'Registry'), target)
        local value, ready = vm:evaluate('other', read)
        lt.assertEquals(ready and value, 42)
    end
    check()
    publish(vm, 'patch', 'local env = {}\nenv.Registry = {}')
    check()
    publish(vm, 'patch', 'local env = _ENV\nenv.Registry = {}')
    lt.assertEquals(vm:getSoleEnvironmentWrite('main', 'Registry'), nil)
    publish(vm, 'patch', 'Registry = {}')
    lt.assertEquals(vm:getSoleEnvironmentWrite('main', 'Registry'), nil)
    vm:publish('patch', nil)
    check()
end
