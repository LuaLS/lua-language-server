local snapshot = require 'parser.snapshot'
local guide = require 'parser.guide'
local newVM = require 'vm.snapshot'.new
local returnRead = require 'test.vm.snapshot.return-read'

local function evaluateReturn(text, options)
    local ast = snapshot.parse(text, options)
    lt.assertEquals(#ast.errors, 0, text)
    local vm = newVM()
    vm:publish('test.lua', ast)
    return vm:evaluate('test.lua', returnRead(ast))
end

local function expectReturn(code, expected, options)
    local value, complete = evaluateReturn(code, options)
    lt.assertEquals(complete, true, code)
    lt.assertEquals(value, expected, code)
end

expectReturn([[return true]], true)
expectReturn([[return nil]], nil)
expectReturn([[return 0xA23p-4]], 162.1875)
expectReturn([[
local label = 'a\x62'
return label
]], 'ab')

expectReturn([[
local x = 1
local x
return x
]], nil)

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

do
    local code = [[
    local x, y = f()
    return y
    ]]
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    local vm = newVM()
    vm:publish('test.lua', ast)
    local value, complete = vm:evaluate('test.lua', returnRead(ast))
    lt.assertEquals(value, nil, code)
    lt.assertEquals(complete, false, code)
end

do
    local code = [[
    local x, y = f()
    ]]
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    local vm = newVM()
    vm:publish('test.lua', ast)
    local declaration = assert(vm:getVisibleLocals('test.lua', #code).y)
    lt.assertEquals(vm:getDeclarations('y')['test.lua'][1], declaration)
end

expectReturn([[
local x = 1
local y = ((x))
return (y)
]], 1)

expectReturn([[
local x = 2
return -x^2 + 3 * x
]], 2)
expectReturn([[return 2^3^2]], 512)
expectReturn([[return 10 - 3 - 2]], 5)
expectReturn([[return 1 << 2 + 1]], 8)
expectReturn([[return false and require 'missing']], false)
expectReturn([[return 'ok' or require 'missing']], 'ok')
expectReturn([=[
local key = 'size'
local t = { 2, [key] = 4, extra = { 8 }, 16 }
return t.size + t.extra[1] + t[2]
]=], 28)

expectReturn([[
local t = {}
local alias = t
return alias == t
]], true)

expectReturn([[
local t = {}
return t == {}
]], false)
expectReturn([[return ({ 1 }).missing]], nil)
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
    local value, complete = evaluateReturn([[return { [nil] = 1 }]])
    assert(value == nil and not complete)
end
do
    local ast = snapshot.parse([[local value = 2; return 1, value]])
    local vm = newVM()
    vm:publish('test.lua', ast)
    assert(vm:evaluate('test.lua', ast.next[returnRead(ast)]) == 2)
end
do
    local ast = snapshot.parse([[local value = 2; emit(value)]])
    local vm = newVM()
    vm:publish('test.lua', ast)
    local declaration = ast.first[ast.root]
    local argument = ast.next[ast.first[ast.next[declaration]]]
    assert(vm:getGraph('test.lua').definitions[argument] == ast.first[declaration])
end
local invalidValue, invalidComplete = evaluateReturn([[return 1 // 0]])
assert(invalidValue == nil and not invalidComplete)
expectReturn([[
local enabled = false
return enabled]], false)

assert(evaluateReturn('local x = 1; return x') == 1)
assert(evaluateReturn('local x = 1; local x = 2; return x') == 2)
assert(evaluateReturn('local x = 1; return y') == nil)
assert(evaluateReturn('local x = 1; local x = x; return x') == 1)
assert(evaluateReturn('local x = x; return x') == nil)
assert(evaluateReturn('local x = 1; local saved = x; local x = 2; return saved') == 1)
assert(evaluateReturn('local x = 1; do local x = 2 end; return x') == 1)

local scoped = snapshot.parse('local x = 1; do local y = x; local x = 2; return y end; return y')
local scopedVM = newVM()
scopedVM:publish('scope.lua', scoped)
local block = scoped.next[scoped.first[scoped.root]]
local innerReturn = scoped.next[scoped.next[scoped.first[block]]]
assert(scopedVM:evaluate('scope.lua', scoped.first[innerReturn]) == 1)
assert(scopedVM:evaluate('scope.lua', returnRead(scoped)) == nil)

local declarations = snapshot.parse([=[
--[[---@class Ignored]]
---@class Project.Model
local model = 1]=])
assert(#declarations.errors == 0)
scopedVM:publish('model.lua', declarations)
local model = scopedVM:getClassDeclarations('Project.Model')['model.lua'][1]
assert(declarations.kind[model] == 'class' and declarations.data[model] == 'Project.Model')
local modelStart, modelFinish = guide.getRange(declarations, model)
assert(modelFinish - modelStart == #'Project.Model')
assert(scopedVM:getClassDeclarations('Ignored') == nil)
assert(scopedVM:getDeclarations('model')['model.lua'])

local modules = newVM(function (uri, name)
    assert(uri == 'entry.lua')
    return name == 'runner' and 'model.lua' or nil
end)
local entry = snapshot.parse([[local value = require('runner'); return value]])
local entryRead = returnRead(entry)
assert(#entry.errors == 0)
modules:publish('entry.lua', entry)
local unseen, ready = modules:evaluate('entry.lua', entryRead)
assert(unseen == nil and not ready and modules.values['entry.lua'] == nil)
modules:publish('model.lua', snapshot.parse('return 21'))
assert(modules:evaluate('entry.lua', entryRead) == 21)
modules:publish('model.lua', snapshot.parse('return 22'))
assert(modules:evaluate('entry.lua', entryRead) == 22)
modules:publish('model.lua', snapshot.parse([[return 'loaded']]))
assert(modules:evaluate('entry.lua', entryRead) == 'loaded')
local computedModule = snapshot.parse([[local name = 'run'; return require(name .. 'ner')]])
modules:publish('entry.lua', computedModule)
assert(modules:evaluate('entry.lua', returnRead(computedModule)) == 'loaded')
local missingArgument = snapshot.parse([[return require()]])
modules:publish('entry.lua', missingArgument)
local missingValue, missingComplete = modules:evaluate('entry.lua', returnRead(missingArgument))
assert(missingValue == nil and not missingComplete)
local shadowed = snapshot.parse([[local require = 1; return require 'runner']])
assert(#shadowed.errors == 0)
modules:publish('entry.lua', shadowed)
assert(modules:evaluate('entry.lua', returnRead(shadowed)) == nil)
