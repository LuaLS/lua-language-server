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

do
    local tools <close> = assert(io.open('meta/template/tools.lua', 'rb'))
    vm:publish('tools.lua', parser.parse(assert(tools:read('a'))))
    local callback, ok = evaluate([[
---@alias Callback fun(id: integer, title?: string, ...: boolean)
---@type fun(prefix: string, ...ParamsOf<Callback>)
local func
return func
]])
    assert(ok and ls.vm.isSignature(callback))
    lt.assertEquals(#callback.parameters, 4)
    local params = callback.parameters
    lt.assertEquals(params[2].name, 'id')
    lt.assertEquals(params[2].type, 'integer')
    lt.assertEquals(params[3].name, 'title')
    lt.assertEquals(params[3].type, 'string')
    assert(params[3].optional)
    assert(params[4].variadic)
    lt.assertEquals(params[4].type, 'boolean')
    lt.assertEquals(ls.vm.signatureParameterAt(callback, 6)?.type, 'boolean')
    local fixed = evaluate([[
---@type ParamsOf<fun(n: string)>
local args
return args
]])
    local variadic = evaluate([[
---@type ParamsOf<fun(...: string)>
local args
return args
]])
    assert(fixed and variadic and not ls.vm.sameTypeMember(fixed, variadic))
    local expanded, valid = ls.vm.expandSequence(variadic, false)
    assert(not expanded and not valid)
    local display = ls.vm.viewSignature(callback)
    assert(display:find('title?: string', 1, true) and not display:find('title?: string | nil', 1, true), display)
    local emptyParams = evaluate([[
---@type fun(...ParamsOf<fun()>)
local func
return func
]])
    assert(ls.vm.isSignature(emptyParams))
    lt.assertEquals(#emptyParams.parameters, 0)
    local slots = evaluate([[
---@type ParamsOf<fun(self: string, index: integer)>
local params
return params
]])
    lt.assertEquals(ls.vm.viewValue(slots), '[string, integer]')
    local method = evaluate([[
---@class Example
local M = {}
---@param n integer
---@param ... string
function M:run(n, ...) end
---@type fun(...ParamsOf<Example['run']>)
local f
return f
]])
    assert(ls.vm.isSignature(method))
    lt.assertEquals(#method.parameters, 3)
    lt.assertEquals(method.parameters[1].name, 'self')
    lt.assertEquals(method.parameters[1].type, 'Example')
    lt.assertEquals(method.parameters[2].name, 'n')
    lt.assertEquals(method.parameters[3].type, 'string')
    assert(method.parameters[3].variadic)
    local sliced = evaluate([[
---@alias Callback fun(self: string, id: integer, title?: string, ...: boolean)
---@type fun(...Slice<ParamsOf<Callback>, 2>)
local f
return f
]])
    assert(ls.vm.isSignature(sliced))
    lt.assertEquals(#sliced.parameters, 3)
    lt.assertEquals(sliced.parameters[1].name, 'id')
    lt.assertEquals(sliced.parameters[2].name, 'title')
    assert(sliced.parameters[2].optional)
    lt.assertEquals(sliced.parameters[2].type, 'string')
    assert(sliced.parameters[3].variadic)
    lt.assertEquals(ls.vm.signatureParameterAt(sliced, 5)?.type, 'boolean')
    local selected = evaluate([[
---@alias Callback fun(self: string, id: integer, title?: string, ...: boolean)
---@type fun(...Lua.Select<2, ParamsOf<Callback>>)
local f
return f
]])
    assert(ls.vm.isSignature(selected))
    lt.assertEquals(ls.vm.viewSignature(selected), ls.vm.viewSignature(sliced))
    local middle = evaluate([[
---@type fun(...Slice<ParamsOf<fun(x: integer, y?: number, z?: string)>, 2, -2>)
local f
return f
]])
    assert(ls.vm.isSignature(middle))
    lt.assertEquals(#middle.parameters, 1)
    lt.assertEquals(middle.parameters[1].name, 'y')
    assert(middle.parameters[1].optional)
    local tail = evaluate([[
---@type Slice<[1, false, nil, 4], -3, -2>
local args
return args
]])
    lt.assertEquals(ls.vm.viewValue(tail), '[false, nil]')
    local optional = evaluate([[
---@type ParamsOf<fun(n?: integer)>
local values
return values[1]
]])
    lt.assertEquals(ls.vm.viewValue(optional), 'integer | nil')
    local overload = evaluate([[
---@class Loader
local Loader = {}
---@overload fun(path: string)
---@overload fun(handle: integer, mode: string)
function Loader.load(...) end
---@type fun(...ParamsOf<Loader['load']>)
local f
return f
]])
    assert(ls.vm.isSignature(overload))
    local variants = ls.vm.parameterSignatures(overload)
    assert(#variants >= 2)
    lt.assertEquals(variants[1].parameters[1].name, 'path')
    lt.assertEquals(variants[2].parameters[2].name, 'mode')
    local slicedOverloads = evaluate([[
---@class Loader
local Loader = {}
---@overload fun(path: string)
---@overload fun(self: Loader, handle: integer, mode?: string)
function Loader:load(...) end
---@type fun(...Slice<ParamsOf<Loader['load']>, 2>)
local f
return f
]])
    assert(ls.vm.isSignature(slicedOverloads))
    local branches = ls.vm.parameterSignatures(slicedOverloads)
    assert(#branches >= 2)
    lt.assertEquals(branches[1].parameters[1].name, 'path')
    lt.assertEquals(branches[2].parameters[1].name, 'handle')
    assert(branches[2].parameters[2].optional)
    local function initCode(paramType)
        return [[
---@class Panel
---@generic T, P
---@param name `T` | table
---@param parent `P`
---@param init? fun(self: T, super: fun(...), ...Slice<ParamsOf<T['__init']>, 2>)
---@declareclass T: P
local function extend(name, parent, init) end
---@generic T
---@param name `T`
---@declareclass T
---@return T
local function create(name) end
local M = create('Child')
extend('Child', 'Panel', function(self, super, parent, path)
    super(parent, path)
end)
---@param parent ]] .. paramType .. [[

---@param path? string
function M:__init(parent, path) end
return M
]]
    end
    local cycle = parser.parse(initCode("ParamsOf<Child['__init']>"))
    lt.assertEquals(cycle.errors, {})
    vm:publish(uri, cycle)
    for id, kind in ipairs(cycle.kind) do
        if kind == 'read' and cycle.data[id] == 'parent' then
            local value, ready = vm:evaluate(uri, id)
            if ready then lt.assertEquals(ls.vm.viewValue(value), 'any') end
        end
    end
    for _, name in ipairs { 'integer', 'string' } do
        local code = initCode(name)
        local ast = parser.parse(code)
        lt.assertEquals(ast.errors, {}, code)
        vm:publish(uri, ast)
        local seen = {}
        for id, kind in ipairs(ast.kind) do
            if kind == 'read' and (ast.data[id] == 'parent' or ast.data[id] == 'path') then
                local value, complete = vm:evaluate(uri, id)
                assert(complete)
                seen[ast.data[id]] = ls.vm.viewValue(value)
            end
        end
        lt.assertEquals(seen.parent, name)
        lt.assertEquals(seen.path, 'string | nil')
    end
end

do
    local classes = [[
---@class First
---@field id integer
local First = {}
---@class Second
---@field title string
local Second = {}
---@class Third
---@field id integer
local Third = {}
---@generic T: table
---@param t T
---@return T & fun(n: integer): (T, string)
local function make(t) end
---@generic T: table
---@param t T
---@return (fun(n: integer): T?) & T
local function reverse(t) end
]]
    local factory = assert(ls.vm.asType(evaluate(classes .. 'return make(First)')))
    lt.assertEquals(factory.type, 'First')
    local signature = assert(factory.callSignatures).signatures[1]
    lt.assertEquals(signature.parameters[1].type, 'integer')
    lt.assertEquals(signature.returns[1].type, 'First')
    lt.assertEquals(signature.returns[2].type, 'string')
    local instance = assert(ls.vm.asType(signature.returns[1].value))
    assert(instance.classes and not instance.callSignatures)
    local second = evaluate(classes .. [[
local one = make(First)
local another = make(Second)
return another(2).title
]])
    lt.assertEquals(ls.vm.viewValue(second), 'string')
    local twins = evaluate(classes .. [[
---@generic T: table, U: table
---@param original T
---@param target U
---@return T & fun(): (T, U)
local function both(original, target) end
local a, b = both(First, Third)()
return b
]])
    local target = assert(ls.vm.asType(twins))
    assert(target.classOrigin and not target.callSignatures)
    lt.assertEquals(target.classOrigin.type, 'Third')
    local reverse = evaluate(classes .. 'return reverse(First)(3)')
    lt.assertEquals(ls.vm.viewValue(reverse), 'First | nil')
    local namedFactory = assert(ls.vm.asType(evaluate(classes .. [[
---@alias NamedTable<T> T
---@alias(transparent) Factory<T> T & fun(): T
---@generic T: table
---@param t T
---@return Factory<NamedTable<T>>
local function named(t) end
return named(First)
]])))
    local namedSignature = assert(namedFactory.callSignatures).signatures[1]
    local aliased = assert(ls.vm.asType(namedSignature.returns[1].value))
    assert(aliased.aliases)
    lt.assertEquals(aliased.type, 'NamedTable')
    local mixed = evaluate(classes .. [[
---@generic T: table
---@param t T
---@return T & fun(): (T | false | nil)
local function try(t) end
return try(First)()
]])
    lt.assertEquals(ls.vm.viewValue(mixed), 'First | false | nil')
    local plain = evaluate(classes .. 'return make({})')
    lt.assertEquals(ls.vm.viewValue(plain), 'never')
    local other = evaluate(classes .. [[
---@generic T: table
---@param original T
---@return T & fun(): Second
local function factory(original) end
return factory(First)()
]])
    lt.assertEquals(ls.vm.viewValue(other), 'Second')
end

do
    local factory = evaluate([[
---@class Widget
local Widget = {}
---@overload fun(self: Widget, count: integer)
---@param text string
function Widget:__init(text) end
---@generic T: table
---@param t T
---@return T & Lua.Constructor<T, '__init'>
local function wrap(t) end
return wrap(Widget)
]])
    local class = assert(ls.vm.asType(factory))
    lt.assertEquals(class.type, 'Widget')
    local signatures = assert(class.callSignatures).signatures
    lt.assertEquals(#signatures, 2)
    local parameters = {}
    for _, fn in ipairs(signatures) do
        parameters[fn.parameters[1].type] = true
        lt.assertEquals(fn.returns[1].type, 'Widget')
    end
    assert(parameters.integer and parameters.string)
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
