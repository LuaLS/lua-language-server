local parser = require 'parser'
local vm = ls.vm.create(true)
local uri = 'instance.lua'
local library <close> = assert(io.open('meta/template/tools-lua.lua', 'rb'))
vm:publish('tools-lua.lua', parser.parse(assert(library:read('a'))))

local function evaluate(code)
    local ast = parser.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    local result, ready = vm:getMainReturn(uri)
    if not ready then
        return nil, false
    end
    return ls.vm.expandAliases(result)
end

local function constructor(declarations, parameters)
    return evaluate(declarations .. '\n---@type Lua.Constructor<' .. parameters .. '>\nlocal make\nreturn make')
end

local empty = '---@class Empty'
local fallback, ready = constructor(empty, "Empty, 'init', fun(): Empty")
assert(ready and ls.vm.isSignature(fallback))
lt.assertEquals(#fallback.parameters, 0)
lt.assertEquals(fallback.returns[1].type, 'Empty')

local function incomplete(declarations, parameters)
    local value, complete = constructor(declarations, parameters)
    assert(not complete, declarations .. ' ' .. ls.vm.viewValue(value))
end

incomplete(empty, "Empty, 'init'")
incomplete(empty, "Empty, 'init', never")
incomplete('---@class Empty: MissingParent', "Empty, 'init', fun(): Empty")
incomplete('---@class Empty\n---@field init number', "Empty, 'init', fun(): Empty")
incomplete('---@class Empty\n---@field init MissingMethod', "Empty, 'init', fun(): Empty")
incomplete('---@alias Loop Loop\n---@class Empty\n---@field init Loop', "Empty, 'init', fun(): Empty")
incomplete('', "UnknownClass, 'init', fun(): integer")

local function intersection(expression)
    local instance, complete = evaluate([[
---@class Thing
---@field value string
---@type ]] .. expression .. [[

local obj
return obj
]])
    assert(complete)
    local plain = ls.vm.evaluateNamedType(vm, uri, 'Thing')
    local callable = assert(ls.vm.resolveCallable(vm, instance))
    local field, known = ls.vm.evaluateTypeField(vm, instance, 'value', uri)
    assert(known)
    lt.assertEquals(ls.vm.viewValue(field), 'string')
    lt.assertEquals(ls.vm.resolveCallable(vm, plain), nil)
    lt.assertEquals(ls.vm.sameTypeMember(plain, instance), false)
    lt.assertEquals(ls.vm.canCast(plain, instance), false)
    lt.assertEquals(ls.vm.canCast(instance, plain), true)
    lt.assertEquals(ls.vm.canCast(instance, callable.signatures[1]), true)
    lt.assertEquals(ls.vm.canCast(instance, instance), true)
end

intersection('Thing & fun(n: integer): Thing')
intersection('(fun(n: integer): Thing) & Thing')
