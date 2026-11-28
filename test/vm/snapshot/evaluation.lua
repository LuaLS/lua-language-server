local snapshot = require 'parser.snapshot'
local guide = require 'parser.guide'
local newVM = require 'vm.snapshot'.new
local returnRead = require 'test.vm.snapshot.return-read'

local function publishCode(vm, uri, code, options)
    local ast = snapshot.parse(code, options)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

local function evaluateReturn(code, options)
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code, options)
    return vm:evaluate('test.lua', returnRead(ast))
end

local function expectReturn(code, expected, options)
    local value, complete = evaluateReturn(code, options)
    lt.assertEquals(complete, true, code)
    lt.assertEquals(value, expected, code)
end

local function expectIncomplete(code)
    local value, complete = evaluateReturn(code)
    lt.assertEquals(complete, false, code)
    lt.assertEquals(value, nil, code)
end

-- 字面量与表达式
expectReturn([[return true]], true)
expectReturn([[return nil]], nil)
expectReturn([[return 0xA23p-4]], 162.1875)
expectReturn([[
local label = 'a\x62'
return label
]], 'ab')

expectReturn([[
local value = 1
local saved = ((value))
return (saved)
]], 1)

expectReturn([[
local value = 2
return -value^2 + 3 * value
]], 2)

expectReturn([[return 2^3^2]], 512)
expectReturn([[return 10 - 3 - 2]], 5)
expectReturn([[return 1 << 2 + 1]], 8)
expectReturn([[return false and require 'missing']], false)
expectReturn([[return 'ok' or require 'missing']], 'ok')
expectIncomplete [[return 1 // 0]]

-- 局部变量、遮蔽与块作用域
expectReturn([[
local value = 1
return value
]], 1)

expectReturn([[
local value = 1
local value = 2
return value
]], 2)

expectReturn([[
local x = 1
local x
return x
]], nil)

expectReturn([[
local value = 1
return missing
]], nil)

expectReturn([[
local value = 1
local value = value
return value
]], 1)

expectReturn([[
local value = value
return value
]], nil)

expectReturn([[
local value = 1
local saved = value
local value = 2
return saved
]], 1)

expectReturn([[
local value = 1
do
    local value = 2
end
return value
]], 1)

expectReturn([[
local enabled = false
return enabled
]], false)

do
    local code = [[
    local value = 1
    do
        local saved = value
        local value = 2
        return saved
    end
    return saved
    ]]
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code)
    local outerDeclaration = ast.first[ast.root]
    local block = ast.next[outerDeclaration]
    local savedDeclaration = ast.first[block]
    local shadowingDeclaration = ast.next[savedDeclaration]
    local innerReturn = ast.next[shadowingDeclaration]
    lt.assertEquals(vm:evaluate('test.lua', ast.first[innerReturn]), 1)
    local value, complete = vm:evaluate('test.lua', returnRead(ast))
    lt.assertEquals(complete, true)
    lt.assertEquals(value, nil)
end

-- 多值声明、赋值与返回
expectReturn([[
local x = 1
local x, y = 2, x
return y
]], 1)

expectReturn([[
local x, y = 1
return y
]], nil)

expectReturn([[
local x, y = (f())
return y
]], nil)

expectIncomplete [[
local x, y = f()
return y
]]

expectReturn([[
local x, y = 1, 2
x, y = y, x
return x * 10 + y
]], 21)

expectReturn([[
local x = 1
local before = x
do
    x = 2
end
return before * 10 + x
]], 12)

expectReturn([[
local x, y = 1, 2
x, y = 3
return y
]], nil)

expectReturn([[
local <const> x, y = 1, 2
return y
]], 2, { version = 'Lua 5.5' })

do
    local code = [[
    local value = 2
    return 1, value
    ]]
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code)
    local secondResult = assert(ast.next[returnRead(ast)], 'missing second return expression')
    lt.assertEquals(vm:evaluate('test.lua', secondResult), 2)
end

-- 表字段与对象身份
expectReturn([=[
local key = 'size'
local values = { 2, [key] = 4, extra = { 8 }, 16 }
return values.size + values.extra[1] + values[2]
]=], 28)

expectReturn([[
local values = {}
local alias = values
return alias == values
]], true)

expectReturn([[
local values = {}
return values == {}
]], false)

expectReturn([[return ({ 1 }).missing]], nil)
expectIncomplete [[return { [nil] = 1 }]]

-- 声明索引与读取绑定
do
    local code = [[
    local x, y = f()
    ]]
    local vm = newVM()
    publishCode(vm, 'test.lua', code)

    local visible = vm:getVisibleLocals('test.lua', #code)
    local declarations = assert(vm:getDeclarations('y'))
    lt.assertEquals(declarations['test.lua'][1], assert(visible.y))
end

do
    local code = [[
    local value = 2
    emit(value)
    ]]
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code)

    local declaration = ast.first[ast.root]
    local call = ast.next[declaration]
    local callee = ast.first[call]
    local argument = ast.next[callee]
    local graph = assert(vm:getGraph('test.lua'))
    lt.assertEquals(graph.definitions[argument], ast.first[declaration])
end

do
    local code = [=[
    --[[---@class Ignored]]
    ---@class Project.Model
    local model = 1
    ]=]
    local vm = newVM()
    local ast = publishCode(vm, 'model.lua', code)

    local classes = assert(vm:getClassDeclarations('Project.Model'))
    local model = classes['model.lua'][1]
    lt.assertEquals(ast.kind[model], 'class')
    lt.assertEquals(ast.data[model], 'Project.Model')
    local start, finish = guide.getRange(ast, model)
    lt.assertEquals(finish - start, #'Project.Model')
    lt.assertEquals(vm:getClassDeclarations('Ignored'), nil)
    local declarations = assert(vm:getDeclarations('model'))
    assert(declarations['model.lua'])
end

-- 跨文件 require
local function newModuleVM()
    return newVM(function (uri, name)
        lt.assertEquals(uri, 'entry.lua')
        if name == 'runner' then
            return 'model.lua'
        end
    end)
end

do
    local code = [[
    local value = require('runner')
    return value
    ]]
    local vm = newModuleVM()
    local entry = publishCode(vm, 'entry.lua', code)
    local result = returnRead(entry)

    local value, complete = vm:evaluate('entry.lua', result)
    lt.assertEquals(complete, false)
    lt.assertEquals(value, nil)
    lt.assertEquals(vm.values['entry.lua'], nil)

    publishCode(vm, 'model.lua', [[return 21]])
    lt.assertEquals(vm:evaluate('entry.lua', result), 21)

    publishCode(vm, 'model.lua', [[return 22]])
    lt.assertEquals(vm:evaluate('entry.lua', result), 22)

    publishCode(vm, 'model.lua', [[return 'loaded']])
    lt.assertEquals(vm:evaluate('entry.lua', result), 'loaded')
end

do
    local code = [[
    local name = 'run'
    return require(name .. 'ner')
    ]]
    local vm = newModuleVM()
    publishCode(vm, 'model.lua', [[return 'loaded']])
    local entry = publishCode(vm, 'entry.lua', code)

    lt.assertEquals(vm:evaluate('entry.lua', returnRead(entry)), 'loaded')
end

do
    local vm = newModuleVM()
    local entry = publishCode(vm, 'entry.lua', [[return require()]])

    local value, complete = vm:evaluate('entry.lua', returnRead(entry))
    lt.assertEquals(complete, false)
    lt.assertEquals(value, nil)
end

do
    local code = [[
    local require = 1
    return require 'runner'
    ]]
    local vm = newModuleVM()
    publishCode(vm, 'model.lua', [[return 'loaded']])
    local entry = publishCode(vm, 'entry.lua', code)

    local value, complete = vm:evaluate('entry.lua', returnRead(entry))
    lt.assertEquals(complete, false)
    lt.assertEquals(value, nil)
end
