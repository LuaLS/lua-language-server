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

local function expectReturnType(code, expected)
    local value, complete = evaluateReturn(code)
    lt.assertEquals(complete, true, code)
    lt.assertEquals(type(value), 'table', code)
    lt.assertEquals(value.type, expected, code)
end

-- 函数签名与调用返回
expectReturnType([[
local function identity(value)
    return value
end
return identity(42)
]], 'any')

expectReturnType([[
---@type fun<T>(value: T): T
local function identity(value)
    return false
end
return identity(identity('text'))
]], 'string')

expectReturnType([[
---@type fun<T>(...: T): (...T)
local function values(...) end
local items = { values(nil, 'text') }
return items[2]
]], 'string')

do
    local vm = newVM()
    local ast = publishCode(vm, 'caller.lua', [[return identity(42)]])
    local call = returnRead(ast)
    local value, complete = vm:evaluate('caller.lua', call)
    lt.assertEquals(value, nil)
    lt.assertEquals(complete, false)
    lt.assertEquals(vm.values['caller.lua']?[call], nil)

    publishCode(vm, 'declaration.lua', [[
    ---@type fun<T>(value: T): T
    function identity(value) end
    ]])
    value, complete = vm:evaluate('caller.lua', call)
    lt.assertEquals(complete, true)
    assert(type(value) == 'table')
    lt.assertEquals(value.type, 'integer')
end

expectReturnType([[
---@type fun(): (nil, string)
local function pair() end
local first, second = pair()
return second
]], 'string')

expectReturnType([[
---@type fun(): (nil, string)
local function pair() end
---@type fun<T>(first: any, second: T): T
local function pick(first, second) end
return pick(pair())
]], 'string')

expectReturn([[
---@type fun(): (nil, string)
local function pair() end
local first, second = (pair())
return second
]], nil)

expectReturnType([[
---@type fun<T>(...: T): (...T)
local function values(...) end
local first, second
first, second = values(nil, 'text')
return second
]], 'string')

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

do
    local code = [[
    local captured = 1
    local value = 2
    return function (value)
        return captured, value
    end
    ]]
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code)
    local capturedDeclaration = ast.first[ast.first[ast.root]]
    local functionNode = returnRead(ast)
    local parameters = ast.first[functionNode]
    local parameter = ast.first[parameters]
    local body = assert(ast.next[parameters])
    local returnStatement = ast.first[body]
    local capturedRead = ast.first[returnStatement]
    local parameterRead = assert(ast.next[capturedRead])
    local graph = assert(vm:getGraph('test.lua'))

    lt.assertEquals(graph.definitions[capturedRead], capturedDeclaration)
    lt.assertEquals(graph.definitions[parameterRead], parameter)
end

do
    local code = [[
    local value = 1
    local function recurse()
        value = 2
        return recurse
    end
    return value
    ]]
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code)
    local valueDeclaration = ast.first[ast.root]
    local functionDeclaration = assert(ast.next[valueDeclaration])
    local functionName = ast.first[functionDeclaration]
    local functionNode = assert(ast.next[functionName])
    local parameters = ast.first[functionNode]
    local body = assert(ast.next[parameters])
    local assignment = ast.first[body]
    local innerReturn = assert(ast.next[assignment])
    local graph = assert(vm:getGraph('test.lua'))

    lt.assertEquals(graph.definitions[ast.first[innerReturn]], functionName)
    lt.assertEquals(vm:evaluate('test.lua', returnRead(ast)), 1)
end

local function expectReadBindings(code, name, expected)
    local vm = newVM()
    local ast = publishCode(vm, 'test.lua', code)
    local graph = assert(vm:getGraph('test.lua'))
    local declarations = {}
    local reads = {}
    for nodeId, kind in ipairs(ast.kind) do
        if ast.data[nodeId] == name then
            if kind == 'name' then
                declarations[#declarations+1] = nodeId
            elseif kind == 'read' then
                reads[#reads+1] = nodeId
            end
        end
    end
    lt.assertEquals(#reads, #expected, code)
    for index, declaration in ipairs(expected) do
        local target = declaration and assert(declarations[declaration]) or nil
        lt.assertEquals(graph.definitions[reads[index]], target, code)
    end
end

expectReadBindings([[
local value = 1
if value then
    local value = 2
    use(value)
elseif value then
    use(value)
else
    local value = 3
    use(value)
end
return value
]], 'value', { 1, 2, 1, 1, 3, 1 })

expectReadBindings([[
local value = 1
for value = value, 2 do
    use(value)
end
for value in iterate(value) do
    use(value)
end
while value do
    local value = 2
    use(value)
end
repeat
    local value = 3
    use(value)
until value
return value
]], 'value', { 1, 2, 1, 3, 1, 4, 5, 5, 1 })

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
expectReturn([[
local prototype = { count = 8, flag = true }
local object = setmetatable({ flag = false }, { __index = prototype })
return object.flag
]], false)

expectReturn([[
local object = {}
local before = object.count
setmetatable(object, { __index = { count = 8 } })
return before == nil and object.count
]], 8)

expectReturn([[
local object = setmetatable({ count = 1 }, { __index = { count = 8 } })
object.count = nil
return object.count
]], 8)

expectReturnType([[
---@type fun<T>(object: table, key: T): T
local function fallback(object, key) return 42 end
return setmetatable({}, { __index = fallback }).name
]], 'string')

expectReturnType([[
local object = {}
---@type fun<T>(self: table, value: T): T
function object:accept(value)
    return false
end
return object:accept('text')
]], 'string')

expectReturnType([[
local prototype = {}
---@type fun<T>(self: table, value: T): T
function prototype:accept(value) end
local object = setmetatable({}, { __index = prototype })
return object:accept('text')
]], 'string')

expectIncomplete [[
local left, right = {}, {}
setmetatable(left, { __index = right })
setmetatable(right, { __index = left })
return left.missing
]]

expectReturn([[
local values = { count = 1 }
local alias = values
local before = values.count
alias['count'] = 4
return before * 10 + values.count
]], 14)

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

do
    local vm = newVM()
    local missing, complete = vm:getMainReturn('module.lua')
    lt.assertEquals(missing, nil)
    lt.assertEquals(complete, false)

    publishCode(vm, 'module.lua', [[
    local value = 2
    return value, 3
    ]])
    local value, found = vm:getMainReturn('module.lua')
    lt.assertEquals(value, 2)
    lt.assertEquals(found, true)
end

do
    local vm = newVM()
    local types = publishCode(vm, 'types.lua', [[
    ---@class Project.Record
    ---@alias Project.Id integer
    ---@alias(local) PrivateId integer
    ]])
    publishCode(vm, 'usage.lua', [[
    ---@type Project.Id
    local id = 1
    ]])

    local classes = assert(vm:getClassDeclarations('Project.Record'))
    local aliases = assert(vm:getAliasDeclarations('Project.Id'))
    lt.assertEquals(types.kind[classes['types.lua'][1]], 'class')
    lt.assertEquals(types.kind[aliases['types.lua'][1]], 'cat-alias')
    lt.assertEquals(aliases['usage.lua'], nil)
    lt.assertEquals(vm:getAliasDeclarations('PrivateId'), nil)

    vm:publish('types.lua', nil)
    lt.assertEquals(vm:getClassDeclarations('Project.Record'), nil)
    lt.assertEquals(vm:getAliasDeclarations('Project.Id'), nil)
end

-- 跨文件共享默认环境，不共享局部变量或局部 _ENV。
do
    local vm = newVM()
    local source = publishCode(vm, 'source.lua', [[
    _ENV.answer = 42
    local private = 1
    private = 2
    do
        local _ENV = {}
        hidden = 3
    end
    return _ENV
    ]])
    local reader = publishCode(vm, 'reader.lua', [[
    return answer, _ENV.answer, _ENV, private, hidden
    ]])
    local answer = returnRead(reader)
    local field = assert(reader.next[answer])
    local environment = assert(reader.next[field])
    local private = assert(reader.next[environment])
    local hidden = assert(reader.next[private])
    local assignment = source.first[source.root]
    local target = source.first[assignment]

    lt.assertEquals(vm:getDefinitions('reader.lua', answer), { ['source.lua'] = { target } })
    lt.assertEquals(vm:getDefinitions('reader.lua', field), { ['source.lua'] = { target } })
    lt.assertEquals(vm:evaluate('reader.lua', answer), 42)
    lt.assertEquals(vm:evaluate('reader.lua', field), 42)
    local shared = assert(vm:getMainReturn('source.lua'))
    assert(vm:evaluate('reader.lua', environment) == shared)
    lt.assertEquals(vm:getDefinitions('reader.lua', private), nil)
    lt.assertEquals(vm:getDefinitions('reader.lua', hidden), nil)

    publishCode(vm, 'shadowed.lua', [[
    local _ENV = { answer = 7 }
    return answer
    ]])
    lt.assertEquals(vm:getMainReturn('shadowed.lua'), 7)

    local rebound = publishCode(vm, 'rebound.lua', [[
    _ENV = { answer = 8 }
    return answer, _ENV.answer
    ]])
    local reboundRead = returnRead(rebound)
    lt.assertEquals(vm:evaluate('rebound.lua', reboundRead), 8)
    lt.assertEquals(vm:evaluate('rebound.lua', assert(rebound.next[reboundRead])), 8)
    lt.assertEquals(vm:evaluate('reader.lua', answer), 42)

    publishCode(vm, 'source.lua', [[answer = 43]])
    lt.assertEquals(vm:evaluate('reader.lua', answer), 43)
    vm:publish('source.lua', nil)
    lt.assertEquals(vm:getDefinitions('reader.lua', answer), nil)
    lt.assertEquals(vm:evaluate('reader.lua', answer), nil)
end

do
    local vm = newVM()
    local source = publishCode(vm, 'source.lua', [[global answer = 42]], { version = 'Lua 5.5' })
    local reader = publishCode(vm, 'reader.lua', [[return answer]])
    local declaration = source.first[source.first[source.root]]

    lt.assertEquals(vm:getDefinitions('reader.lua', returnRead(reader)), { ['source.lua'] = { declaration } })
    lt.assertEquals(vm:getMainReturn('reader.lua'), 42)

    publishCode(vm, 'other.lua', [[answer = 7]])
    local value, complete = vm:getMainReturn('reader.lua')
    lt.assertEquals(value, nil)
    lt.assertEquals(complete, false)
end

do
    local vm = newVM()
    local source = publishCode(vm, 'source.lua', [[
    function exported()
    end
    local private
    function private()
    end
    ]])
    local reader = publishCode(vm, 'reader.lua', [[return exported, private]])
    local exported = returnRead(reader)
    local private = assert(reader.next[exported])
    local declaration = source.first[source.first[source.root]]

    lt.assertEquals(vm:getDefinitions('reader.lua', exported), { ['source.lua'] = { declaration } })
    lt.assertEquals(vm:getDefinitions('reader.lua', private), nil)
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
