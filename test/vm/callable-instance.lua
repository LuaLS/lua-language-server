local parser = require 'parser'
local vm = ls.vm.create(true)
local uri = 'instance.lua'
local library <close> = assert(io.open('meta/template/tools-lua.lua', 'rb'))
vm:publish('tools-lua.lua', parser.parse(assert(library:read('a'))))

---@async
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

---@async
local function constructor(declarations, parameters)
    return evaluate(declarations .. '\n---@type Lua.Constructor<' .. parameters .. '>\nlocal make\nreturn make')
end

local empty = '---@class Empty'
local fallback, ready = constructor(empty, "Empty, 'init', fun(): Empty")
assert(ready and ls.vm.isSignature(fallback))
lt.assertEquals(#fallback.parameters, 0)
lt.assertEquals(fallback.returns[1].type, 'Empty')

do
    local classes = [[
---@class Registered: Base
---@field __init? fun(self: any, ...)
---@class Base
---@field(protected, package) __getter table
---@declareclass name: Base
---@param name string
function Class(name) end
local Empty = Class 'Empty'
local Node = Class 'Node'
---@param onDel function
function Node:__init(onDel) end
]]
    local plain, ok = constructor(classes, "Empty, '__init', fun(): Empty")
    assert(ok and ls.vm.isSignature(plain))
    lt.assertEquals(#plain.parameters, 0)
    local node, found = constructor(classes, "Node, '__init', fun(): Node")
    assert(found and ls.vm.isSignature(node))
    lt.assertEquals(#node.parameters, 1)
    lt.assertEquals(node.parameters[1].name, 'onDel')
    lt.assertEquals(node.parameters[1].type, 'function')
    lt.assertEquals(node.returns[1].type, 'Node')
end

---@async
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

---@async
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
    local callable = ls.vm.resolveCallable(vm, instance)
    assert(ls.vm.isOverloadSet(callable))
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
