local snapshot   = require 'parser'
local newVM      = test.newIndexVM
local returnRead = require 'test.vm.return-read'

local wrapCustomNode = ls.vm.wrapCustomNode
local unwrapCustomNode = ls.vm.unwrapCustomNode

do
    local absent = wrapCustomNode(nil)
    local falsy = wrapCustomNode(false)
    lt.assertEquals(unwrapCustomNode(absent), nil)
    lt.assertEquals(unwrapCustomNode(falsy), false)
    lt.assertEquals(unwrapCustomNode(absent | absent), nil)
    lt.assertEquals(unwrapCustomNode(falsy | falsy), false)
    local combined = (falsy | absent) | (wrapCustomNode(1) | falsy)
    local result = assert(ls.vm.asUnion(unwrapCustomNode(combined)))
    lt.assertEquals(result.n, 3)
    lt.assertEquals(result[1], false)
    lt.assertEquals(result[2], nil)
    lt.assertEquals(result[3], 1)
end

do
    local never = ls.vm.createType 'never'
    local values = ls.vm.createUnion()
    values:add(never)
    values:add(never)
    lt.assertEquals(ls.vm.viewValue(values:result()), 'never')
    values:add(nil)
    values:add(never)
    values:add(false)
    lt.assertEquals(values.n, 2)
    lt.assertEquals(values[1], nil)
    lt.assertEquals(values[2], false)
    local reversed = ls.vm.createUnion()
    reversed:add(false)
    reversed:add(never)
    lt.assertEquals(reversed:result(), false)
end

do
    local items = ls.vm.createUnion()
    items:add(false)
    items:add(nil)
    for i = 1, 64 do
        items:add(i)
        items:add(tostring(i))
    end
    local copy = ls.vm.createUnion()
    copy:add(items)
    for i = 64, 1, -1 do
        copy:add(i * 1.0)
        copy:add(tostring(i))
    end
    copy:add(false)
    copy:add(nil)
    copy:add(ls.vm.createType 'integer')
    copy:add(ls.vm.createType 'integer')
    lt.assertEquals(items.n, 130)
    lt.assertEquals(copy.n, 131)
    for index = 1, items.n do lt.assertEquals(copy[index], items[index]) end
    local values = ls.vm.createArray(items)
    for _, change in ipairs { false, true } do
        local reversed = ls.vm.createUnion()
        for index = items.n, 1, -1 do
            local member = items[index]
            if change and member == '17' then member = 'different' end
            reversed:add(member)
        end
        lt.assertEquals(ls.vm.sameTypeMember(values, ls.vm.createArray(reversed)), not change)
    end
end

do
    local original = ls.vm.createUnion()
    original:add(false)
    original:add(nil)
    original:add(0)
    local copy = ls.vm.createUnion()
    copy:add(original)
    copy:add(false)
    copy:add('end')
    lt.assertEquals(original.n, 3)
    lt.assertEquals(copy.n, 4)
    lt.assertEquals(copy[2], nil)
    local nonNil, found, optional, complete = ls.vm.splitNil(copy)
    assert(found and optional and complete)
    local members = assert(ls.vm.asUnion(nonNil))
    lt.assertEquals(members.n, 3)
    lt.assertEquals(members[1], false)
    lt.assertEquals(members[2], 0)
    lt.assertEquals(members[3], 'end')
    local value, present, maybeNil = ls.vm.splitNil(false)
    assert(value == false and present and not maybeNil)
    local _, known, nullable = ls.vm.splitNil(ls.vm.typeValue('any'))
    assert(known and nullable)
end

do
    local vm = newVM()
    local ast = snapshot.parse('return { a = false, b = 1, c = false, d = 1.0, e = "1" }')
    vm:publish('enum.lua', ast)
    local value, complete = vm:withEvaluation(ls.vm.evaluateEnumUnion, 'enum.lua', returnRead(ast), false)
    assert(complete)
    local members = assert(ls.vm.asUnion(value))
    lt.assertEquals(members.n, 3)
    lt.assertEquals(members[1], false)
    lt.assertEquals(members[2], 1)
    lt.assertEquals(members[3], '1')
end

do
    local never = ls.vm.createType 'never'
    local merged = ls.vm.mergeReturnPacks {
        { n = 2, 1, never },
        { n = 1 },
    }
    lt.assertEquals(merged.n, 1)
    lt.assertEquals(merged[1], nil)
    lt.assertEquals(#assert(merged.alternatives), 1)
    local variadic = ls.vm.mergeReturnPacks {
        { n = 1, never, variadic = true },
        { n = 1, 1 },
    }
    lt.assertEquals(#assert(variadic.alternatives), 2)
    local empty = ls.vm.mergeReturnPacks {
        { n = 1, never },
        { n = 1, never },
    }
    lt.assertEquals(ls.vm.viewValue(empty[1]), 'never')
end

do
    local record = ls.vm.createRecord { { name = 1, value = true }, { name = '1', value = false } }
    lt.assertEquals(ls.vm.viewValue(record), '{ [1]: true, 1: false }')
    record.indexers = { { key = 2, value = 3 } }
    lt.assertEquals(ls.vm.viewValue(record), '{ [2]: 3, [1]: true, 1: false }')
end

do
    local leftSources = { ['left.lua'] = { 1 } }
    local rightSources = { ['right.lua'] = { 2 } }
    local left = ls.vm.createRecord { { name = 'x', value = 1, sources = leftSources } }
    local right = ls.vm.createRecord { { name = 'x', value = 1, sources = rightSources } }
    local wrappedLeft = wrapCustomNode(left)
    local wrappedRight = wrapCustomNode(right)
    lt.assertEquals(rawequal(unwrapCustomNode(wrappedLeft), left), true)
    local result = assert(ls.vm.asType(unwrapCustomNode(wrappedLeft | wrappedRight)))
    local field = assert(result.fields)[1]
    lt.assertEquals(field.sources, { ['left.lua'] = { 1 }, ['right.lua'] = { 2 } })
    lt.assertEquals(assert(left.fields)[1].sources, leftSources)
    lt.assertEquals(assert(right.fields)[1].sources, rightSources)
end

do
    local absent = wrapCustomNode(nil)
    local falsy = wrapCustomNode(false)
    local one = wrapCustomNode(1)
    local members = absent | falsy | one
    local value, complete = unwrapCustomNode(members & absent)
    lt.assertEquals(value, nil)
    lt.assertEquals(complete, true)
    lt.assertEquals(unwrapCustomNode(members & falsy), false)
    lt.assertEquals(unwrapCustomNode(members - (absent | one)), false)
    lt.assertEquals(ls.vm.viewValue((unwrapCustomNode(falsy - falsy))), 'never')
end

local function publishCode(vm, code, options)
    local ast = snapshot.parse(code, options)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('test.lua', ast)
    return ast
end

---@async
---@param code string
---@param options? table
---@param enableCustomAliases? boolean
---@return VM.Value? value
---@return boolean complete
local function evaluateReturn(code, options, enableCustomAliases)
    local vm = newVM(enableCustomAliases)
    local ast = publishCode(vm, code, options)
    return vm:evaluate('test.lua', returnRead(ast))
end

do
    local value, complete = evaluateReturn [[
---@alias RecursiveOperand RecursiveOperand
---@type RecursiveOperand
local value
return value
]]
    lt.assertEquals(complete, true)
    local absent = wrapCustomNode(nil)
    local unresolved = wrapCustomNode(value) & absent
    for _, node in ipairs { unresolved, unresolved | absent, absent - unresolved } do
        local result, done = unwrapCustomNode(node)
        lt.assertEquals(result, nil)
        lt.assertEquals(done, false)
    end
end

do
    local vm = newVM()
    local uri = 'use.lua'
    local ast = snapshot.parse [[
---@alias Merge<A> A
---@alias Merge<A, B> A | B
---@type Merge<1, 2>
local value
return value
]]
    vm:publish(uri, ast)

    ---@async
    local function countAliases()
        local value, complete = vm:evaluate(uri, returnRead(ast))
        lt.assertEquals(complete, true)
        return #assert(assert(ls.vm.asType(value)).aliases)
    end

    local customUri = 'custom.lua'
    local function publishCustom(code)
        local customAst = snapshot.parse(code)
        lt.assertEquals(#customAst.errors, 0)
        vm:publish(customUri, customAst)
    end
    lt.assertEquals(countAliases(), 1)
    publishCustom [=[
--[[@@@ alias Merge<A, B>
error('must not run during binding')
]]
]=]
    lt.assertEquals(countAliases(), 2)
    publishCustom [=[
--[[@@@ alias Merge<A>
return args[1]
]]
]=]
    lt.assertEquals(countAliases(), 1)
    vm:publish(customUri, nil)
    lt.assertEquals(countAliases(), 1)
    lt.assertEquals(vm:getAliasDeclarations('Merge')?[customUri], nil)
end

do
    local vm = newVM()
    local code = [[
---@type Hidden
local value
return value
]]
    local other = snapshot.parse(code)
    local owner = snapshot.parse([=[
--[[@@@ alias(local) Hidden
return
]]
]=] .. code)
    vm:publish('owner.lua', owner)
    vm:publish('other.lua', other)
    local value, complete = vm:evaluate('owner.lua', returnRead(owner))
    lt.assertEquals(complete, true)
    lt.assertEquals(#assert(assert(ls.vm.asType(value)).aliases), 1)
    local unresolved, visible = vm:evaluate('other.lua', returnRead(other))
    lt.assertEquals(visible, true)
    lt.assertEquals(ls.vm.viewValue(unresolved), 'Hidden')
    lt.assertEquals(ls.vm.asType(unresolved)?.aliases, nil)
end

---@async
local function expectReturnView(code, expected, options, enableCustomAliases)
    local value, complete = evaluateReturn(code, options, enableCustomAliases)
    lt.assertEquals(complete, true, code)
    value, complete = ls.vm.expandAliases(value)
    lt.assertEquals(complete, true, code)
    lt.assertEquals(ls.vm.viewValue(value), expected, code)
end

expectReturnView([[
---@alias Labels { [nil]: 'absent', ['nil']: 'text', [number]: 'number' }
---@generic T
---@param x T
---@return Labels[T]
local function label(x) end
return label(nil)
]], '"absent"')

expectReturnView([[
---@alias Labels { [nil]: 'absent', ['nil']: 'text' }
---@alias Label<T> Labels[T]
---@type Label<'nil'>
local value
return value
]], '"text"')

expectReturnView([[
---@alias Labels { [nil]: 'absent' }
---@alias Label<T> Labels[T]
---@type Label<nil>
local value
return value
]], '"absent"')

expectReturnView([[
---@alias Labels { [number]: 'number', [nil]: 'absent' }
---@type Labels[number?]
local value
return value
]], '"number" | "absent"')

expectReturnView([[
---@alias Labels { [number | nil]: 'optional' }
---@type Labels[nil]
local value
return value
]], '"optional"')

expectReturnView([[
---@alias Labels { [number | nil]: 'optional', [nil]: 'absent' }
---@type Labels[nil]
local value
return value
]], '"absent"')

expectReturnView([[
---@alias Labels { [number | nil]: 'number', [string | nil]: 'text' }
---@type Labels[nil]
local value
return value
]], '"number" | "text"')

expectReturnView([[
---@type { [number | nil]: 'optional' }
local values
return values[nil]
]], 'nil')

expectReturnView([[
---@alias Labels { [number]: 'number' }
---@type Labels[nil]
local value
return value
]], 'nil')

expectReturnView([[
---@type { [nil]: 'absent' }
local values
return values[nil]
]], 'nil')

expectReturnView([[
---@enum Values
local values = { x = 1, y = 2, z = 3 }
---@type Values
local value
return value
]], '1 | 2 | 3')

expectReturnView([[
---@alias Limit number
---@type Limit
local limit = 200
---@enum Depth
local depth = { high = limit, low = -200, other = limit }
---@type Depth
local value
return value
]], 'number | -200')

expectReturnView([[
local values
---@enum(key) Keys
values = { x = 1, y = 2, z = 3 }
---@type Keys
local value
return value
]], '"x" | "y" | "z"')

expectReturnView([[
---@enum Values
local values = { x = 1, y = 2, z = 3 }
return values.y
]], '2')

do
    local code = [=[
---@alias f fun<T>(a: T): T[]
---@alias r f(number)
---@type r
local value
return value
]=]
    local value, complete = evaluateReturn(code)
    lt.assertEquals(complete, true, code)
    lt.assertEquals(ls.vm.viewValue(value), 'r', code)
    value, complete = ls.vm.expandAliases(value)
    lt.assertEquals(complete, true, code)
    lt.assertEquals(ls.vm.viewValue(value), 'number[]', code)
end

expectReturnView([=[
--[[@@@ alias Union<A, B>
return args[1] | args.B
]]
---@alias Union<A, B> 'ordinary'
---@type Union<1, false>
local value
return value
]=], '1 | false | "ordinary"', nil, true)

expectReturnView([=[
--[[@@@ alias Sectioned<T>
@definition
return lua.findModules(lua.text):map(lua.definition)
@value
return lua.args.T
]]
---@type Sectioned<false>
local value
return value
]=], 'false', nil, true)

local dynamicTypeAlias = [=[
--[[@@@ alias Lookup<T>
local lua = ...
return lua.type(lua.args.T)
]]
]=]

do
    local vm = newVM(true)
    vm:publish('lookup.lua', snapshot.parse(dynamicTypeAlias .. [[
---@alias(local) OwnerOnly false
]]))
    ---@async
    local function lookup(name, expected, complete)
        local ast = publishCode(vm, [[
---@alias(local) CallerOnly true
---@type Lookup<{}>
local value
return value
]] % { name })
        local alias, bound = vm:evaluate('test.lua', returnRead(ast))
        lt.assertEquals(bound, true)
        lt.assertEquals(assert(ls.vm.asType(alias)).type, 'Lookup')
        local value, resolved = ls.vm.expandAliases(alias)
        lt.assertEquals(resolved, complete, name)
        lt.assertEquals(value, expected, name)
    end
    lookup('"OwnerOnly"', false, true)
    lookup('"CallerOnly"', nil, false)
    lookup('"nil"', nil, true)
    lookup('false', nil, false)
    lookup('"Loop"', nil, false)
    vm:publish('types.lua', snapshot.parse [=[
--[[@@@ alias Loop
local lua = ...
return lua.type('Loop')
]]
]=])
    lookup('"Loop"', nil, false)
    local ast = publishCode(vm, [[
---@type Lookup<'Live'>
local value
return value
]])
    local read = returnRead(ast)
    ---@async
    local function expectLive(expected, complete)
        local alias, bound = vm:evaluate('test.lua', read)
        lt.assertEquals(bound, true)
        local value, resolved = ls.vm.expandAliases(alias)
        lt.assertEquals(resolved, complete)
        lt.assertEquals(value, expected)
    end
    expectLive(nil, false)
    vm:publish('types.lua', snapshot.parse '---@alias Live 10')
    expectLive(10, true)
    vm:publish('types.lua', snapshot.parse '---@alias Live 20')
    expectLive(20, true)
    vm:publish('types.lua', nil)
    expectLive(nil, false)
end

local partialAlias = [=[
--[[@@@ alias Partial<T>
local lua = ...
local result = {}
for field in lua.fields(lua.args.T) do
    result[#result + 1] = lua.optional(field)
end
if #result == 0 then
    return lua.args.T
end
return lua.record(result)
]]
]=]

expectReturnView(partialAlias .. [[
---@type Partial<{}>
local value
return value
]], '{}', nil, true)

expectReturnView(partialAlias .. [[
---@type Partial<{ x: false, y: nil }>
local value
return value
]], '{ x?: false, y?: nil }', nil, true)

expectReturnView(partialAlias .. [[
---@type Partial<{ x: false }>
local value
return value.x
]], 'false | nil', nil, true)

do
    local code = partialAlias .. [[
---@alias Original { x: false }
---@type Original
local original
---@type Partial<Original>
local partial
return partial, original.x, partial.x
]]
    local vm = newVM(true)
    local ast = publishCode(vm, code)
    local partial = returnRead(ast)
    local originalField = assert(ast.next[partial])
    local partialField = assert(ast.next[originalField])
    local value, bound = vm:evaluate('test.lua', partial)
    lt.assertEquals(bound, true)
    local expanded, complete = ls.vm.expandAliases(value)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(expanded), '{ x?: false }')
    local original, resolved = vm:evaluate('test.lua', originalField)
    lt.assertEquals(resolved, true)
    lt.assertEquals(original, false)
    local definitions = assert(vm:getFieldDefinitions('test.lua', partialField))
    local nodes = assert(definitions['test.lua'])
    lt.assertEquals(#nodes, 1)
    local start = require 'parser.guide'.getRange(ast, nodes[1])
    lt.assertEquals(start, assert(code:find('x: false', 1, true)) - 1)
end

for _, input in ipairs { '{ [string]: number, x: 1 }', '{ x: 1 } | { y: 2 }', 'MissingBase', '{ x: RecursiveField }' } do
    local code = partialAlias .. [[
---@class MissingBase: NotDeclared
---@field x number
---@alias RecursiveField RecursiveField
---@type Partial<{}>
local value
return value
]] % { input }
    local value, bound = evaluateReturn(code, nil, true)
    lt.assertEquals(bound, true)
    local _, complete = ls.vm.expandAliases(value)
    lt.assertEquals(complete, false, input)
end

for _, operation in ipairs {
    'lua.fields(lua.args.T & lua.value(nil))',
    'lua.fields(lua.value(false))',
} do
    local value, bound = evaluateReturn([=[
---@alias RecursiveFields RecursiveFields
--[[@@@ alias IgnoreFields<T>
local lua = ...
for field in {operation} do end
return lua.value(true)
]]
---@type IgnoreFields<RecursiveFields>
local value
return value
]=] % { operation = operation }, nil, true)
    lt.assertEquals(bound, true)
    local result, complete = ls.vm.expandAliases(value)
    lt.assertEquals(result, nil, operation)
    lt.assertEquals(complete, false, operation)
end

do
    local vm = newVM(true)
    local classUri = 'partial-class.lua'
    local ast = publishCode(vm, [=[
--[[@@@ alias Partial<T>
local lua = ...
return lua.args.T
    : chain()
        : eachField(function (field)
            return field:optional()
        end)
    : result()
]]
---@type Partial<PartialChild>
local partial
return partial.x
]=])
    local field = returnRead(ast)
    ---@async
    local function publishClass(literal)
        local text = [[
---@class PartialBase
---@field x 0
---@field y false
---@class PartialChild: PartialBase
---@field x {}
]] % { literal }
        local declaration = snapshot.parse(text)
        lt.assertEquals(#declaration.errors, 0)
        vm:publish(classUri, declaration)
        local value, complete = vm:evaluate('test.lua', field)
        lt.assertEquals(complete, true)
        lt.assertEquals(ls.vm.viewValue(value), literal .. ' | nil')
        local definitions = assert(vm:getFieldDefinitions('test.lua', field))
        local nodes = definitions[classUri]
        lt.assertEquals(#nodes, 1)
        local start = require 'parser.guide'.getRange(declaration, nodes[1])
        lt.assertEquals(start, assert(text:find('x ' .. literal, 1, true)) - 1)
    end
    publishClass('1')
    publishClass('2')
    vm:publish(classUri, nil)
    local _, complete = vm:evaluate('test.lua', field)
    lt.assertEquals(complete, false)
    lt.assertEquals(vm:getFieldDefinitions('test.lua', field), nil)
end

local chainAlias = [=[
--[[@@@ alias Chained<T>
local lua = ...
return lua.args.T
    : chain()
        : every()
        : eachField(function (field)
            return field:optional()
        end)
        : array()
    : result()
    : array()
]]
]=]

expectReturnView(chainAlias .. [[
---@type Chained<{ x: 1 } | { y: 2 }>
local value
return value
]], '({ x?: 1 }[] | { y?: 2 }[])[]', nil, true)

expectReturnView(chainAlias .. [[
---@type Chained<({ x: 1 } & { y: 2 }) | false | nil>
local value
return value
]], '({ x?: 1, y?: 2 }[] | false[] | nil[])[]', nil, true)

expectReturnView([=[
--[[@@@ alias Nested<A, B>
local lua = ...
return lua.args.A:every(function (node)
    local nested = lua.args.B
        : chain()
            : every()
            : array()
        : result()
    return (node | nested):array()
end)
]]
---@type Nested<1 | 2, false | nil>
local value
return value
]=], '(1 | false[] | nil[])[] | (2 | false[] | nil[])[]', nil, true)

for _, expression in ipairs {
    'lua.args.T:chain()',
    'lua.args.T:chain():every():eachField(function (field) return field:optional() end):result()',
} do
    local value, bound = evaluateReturn([=[
--[[@@@ alias InvalidChain<T>
local lua = ...
return {expression}
]]
---@type InvalidChain<{input}>
local value
return value
]=] % { expression = expression, input = '{ x: 1 } | { [string]: number }' }, nil, true)
    lt.assertEquals(bound, true)
    assert(ls.vm.asType(value)?.aliases, expression)
    local result, complete = ls.vm.expandAliases(value)
    lt.assertEquals(complete, false, expression .. ' => ' .. ls.vm.viewValue(result))
end

local customArrays = [=[
--[[@@@ alias ArrayOf<T>
local lua = ...
return lua.array(lua.args.T)
]]
--[[@@@ alias ArrayEach<T>
local lua = ...
return lua.args[1]:every(lua.array)
]]
]=]

---@async
local function expectCustomArray(typeName, expected)
    expectReturnView(customArrays .. ('---@type {}\nlocal value\nreturn value' % { typeName }), expected, nil, true)
end

expectCustomArray('ArrayOf<10>', '10[]')
expectCustomArray('ArrayOf<10 | 20>', '(10 | 20)[]')
expectCustomArray('ArrayEach<10 | 20>', '10[] | 20[]')
expectCustomArray('ArrayEach<nil | false>', 'nil[] | false[]')

expectReturnView([=[
--[[@@@ alias Context<T>
local lua = ...
if array or _G or getmetatable or lua.args.T.__index or lua.args.T.__bor then
    return value(false)
end
return lua.array(lua.value(false))
]]
---@type Context<1>
local value
return value
]=], 'false[]', nil, true)

local incompleteArrayChecks = {
    { 'RecursiveArrayOperand', 'lua.array(lua.args.T)' },
    { '10 | RecursiveArrayOperand', 'lua.args.T:every(lua.array)' },
    { '10 | 20', [[lua.args.T:every(function (member)
    if first then
        first = false
        return lua.array(member)
    end
    return lua.array(lua.args.U & lua.value(10))
end)]] },
}
for _, check in ipairs(incompleteArrayChecks) do
    local code = [=[
---@alias RecursiveArrayOperand IncompleteArray<RecursiveArrayOperand, nil>
--[[@@@ alias IncompleteArray<T, U>
local lua = ...
local first = true
return {operation}
]]
---@type IncompleteArray<{input}, RecursiveArrayOperand>
local value
return value
]=] % { input = check[1], operation = check[2] }
    local value, bound = evaluateReturn(code, nil, true)
    lt.assertEquals(bound, true)
    local result, complete = ls.vm.expandAliases(value)
    lt.assertEquals(result, nil)
    lt.assertEquals(complete, false)
end

expectReturnView([=[
--[[@@@ alias Isolated<T>
if _G or os or io or debug or require or load or package or ls or getmetatable then
    return value(false)
end
if args.T.__init or args.T.__index or args.T.value then
    return value(false)
end
_ENV.ls = value(false)
return value(true)
]]
---@type Isolated<1>
local value
return value
]=], 'true', nil, true)

-- 透明性只影响展示，普通别名仍保留名称，完整求值仍穿过它。
do
    local code = [=[
---@alias UserId integer
--[[@@@ alias(transparent, local) Identity<T>
return lua.args.T
]]
---@type Identity<UserId>
local result
return result
]=]
    local value, complete = evaluateReturn(code, nil, true)
    assert(complete)
    lt.assertEquals(ls.vm.valueType(value), 'Identity')
    lt.assertEquals(ls.vm.viewBoundValue(value), 'Identity<UserId>')
    lt.assertEquals(ls.vm.viewValue(value), 'UserId')
    lt.assertEquals(ls.vm.viewValue((ls.vm.expandAliases(value))), 'integer')
    local disabled = evaluateReturn(code)
    lt.assertEquals(ls.vm.viewValue(disabled), 'any')
    lt.assertEquals(ls.vm.viewBoundValue(disabled), 'Identity<UserId>')
    local unresolved = evaluateReturn((code:gsub('return lua.args.T', 'return nil')), nil, true)
    lt.assertEquals(ls.vm.viewValue(unresolved), 'any')
    lt.assertEquals(ls.vm.viewBoundValue(unresolved), 'Identity<UserId>')
    local _, resolved = ls.vm.expandAliases(unresolved)
    lt.assertEquals(resolved, false)
    local plainCode = code:gsub('transparent, ', '')
    local ordinary = evaluateReturn(plainCode, nil, true)
    lt.assertEquals(ls.vm.viewValue(ordinary), 'Identity<UserId>')
    lt.assertEquals(ls.vm.viewValue((evaluateReturn(plainCode))), 'Identity<UserId>')

    local vm = newVM(true)
    local ast = publishCode(vm, code)
    local stale = vm:evaluate('test.lua', returnRead(ast))
    vm:publish('test.lua', nil)
    lt.assertEquals(ls.vm.viewValue(stale), 'Identity<UserId>')
end

do
    ---@async
    local function check(aliases, name, expected)
        local value, complete = evaluateReturn(aliases .. '\n---@type ' .. name .. '\nlocal v\nreturn v')
        assert(complete)
        lt.assertEquals(ls.vm.viewValue(value), expected)
    end
    check('---@alias(transparent) A false', 'A', 'false')
    check('---@alias(transparent) A nil', 'A', 'nil')
    check('---@alias(transparent) A integer', 'A | string', 'integer | string')
    check('---@alias(transparent) A integer', 'A | integer', 'integer')
    check('---@alias(transparent) A integer | string', 'A[]', '(integer | string)[]')
    check('---@alias(transparent) A B\n---@alias(transparent) B A', 'A', 'any')
    check('---@alias(transparent) A B\n---@alias(transparent) B A', 'A | string', 'any | string')
    check('---@alias(transparent) A B\n---@alias B A', 'A', 'B')
    check('---@alias(transparent) A { next: A }', 'A', '{ next: A }')
    check('---@alias(transparent) A integer\n---@alias A string', 'A', 'A')
end

expectReturnView([=[
--[[@@@ alias ExplicitNil
return value(nil)
]]
---@type ExplicitNil
local value
return value
]=], 'nil', nil, true)

do
    local code = [=[
--[[@@@ alias CustomResult
return value(true)
]]
---@type CustomResult
local value
return value
]=]
    local value, complete = evaluateReturn(code)
    lt.assertEquals(complete, true)
    local _, expanded = ls.vm.expandAliases(value)
    lt.assertEquals(expanded, false)
end

do
    local value, complete = evaluateReturn([=[
--[[@@@ alias InvalidResult
return {}
]]
---@type InvalidResult
local value
return value
]=], nil, true)
    lt.assertEquals(complete, true)
    local _, expanded = ls.vm.expandAliases(value)
    lt.assertEquals(expanded, false)
end

do
    local vm = newVM(true)
    local ast = publishCode(vm, [[
---@type Replaceable
local value
return value
]])
    ---@async
    local function expectExpansion(expected, expectedComplete)
        local value, complete = vm:evaluate('test.lua', returnRead(ast))
        lt.assertEquals(complete, true)
        local result, expanded = ls.vm.expandAliases(value)
        lt.assertEquals(result, expected)
        lt.assertEquals(expanded, expectedComplete)
    end
    vm:publish('custom.lua', snapshot.parse [=[
--[[@@@ alias Replaceable
return value(os)
]]
]=])
    expectExpansion(nil, true)
    vm:publish('custom.lua', snapshot.parse [=[
--[[@@@ alias Replaceable
return os.time()
]]
]=])
    expectExpansion(nil, false)
    vm:publish('custom.lua', snapshot.parse [=[
--[[@@@ alias Replaceable
return value(2)
]]
]=])
    expectExpansion(2, true)
    vm:publish('custom.lua', snapshot.parse [=[
--[[@@@ alias Replaceable
return value(path.dirname('config/items.json') / 'image.png')
]]
]=])
    expectExpansion('config/image.png', true)
end

---@async
local function expectSignature(code, expected)
    local value, complete = evaluateReturn(code)
    lt.assertEquals(complete, true, code)
    value, complete = ls.vm.expandAliases(value)
    lt.assertEquals(complete, true, code)
    assert(ls.vm.isSignature(value), code)
    lt.assertEquals(#value.parameters, expected.parameters, code)
    lt.assertEquals(#value.returns, expected.returns, code)
    if expected.parameters >= 3 then
        local second = assert(value.parameters[2])
        local third = assert(value.parameters[3])
        lt.assertEquals(second.optional, true, code)
        lt.assertEquals(third.variadic, true, code)
    end
    local generics = {}
    for name in pairs(value.generics) do
        generics[#generics+1] = name
    end
    table.sort(generics)
    lt.assertEquals(table.concat(generics, ','), expected.generics, code)
end

do
    local code = [=[
---@param results float[*,*]
local function f(results) end
return f
]=]
    local vm = newVM()
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 1, code)
    lt.assertEquals(ast.errors[1].code, 'expected-cat-index-type', code)
    vm:publish('test.lua', ast)
    local value, complete = vm:evaluate('test.lua', returnRead(ast))
    lt.assertEquals(complete, true, code)
    lt.assertEquals(ls.vm.isSignature(value), true, code)
    lt.assertEquals(ls.vm.viewValue(value.parameters[1].value), 'float[]', code)
end

expectReturnView([[
---@alias ProbeLiteral 1
---@type ProbeLiteral
local value
return value
]], '1')

expectReturnView([[
---@alias ProbeOptional number?
---@type ProbeOptional
local value
return value
]], 'number | nil')

expectReturnView([[
---@alias ProbeUnion 1 | 2 | 3
---@type ProbeUnion
local value
return value
]], '1 | 2 | 3')

expectReturnView([[
---@class ProbeIntersectLeft
---@field left string
---@class ProbeIntersectRight
---@field right number
---@type ProbeIntersectLeft & ProbeIntersectRight
local value
return value
]], 'ProbeIntersectLeft & ProbeIntersectRight')

expectReturnView([[
---@class ProbeIntersectLeft
---@field left string
---@class ProbeIntersectRight
---@field right number
---@type ProbeIntersectLeft & ProbeIntersectRight
local value
return value.left
]], 'string')

expectReturnView([[
---@class ProbeIntersectLeft
---@field left string
---@class ProbeIntersectRight
---@field right number
---@type ProbeIntersectLeft & ProbeIntersectRight
local value
return value.right
]], 'number')

expectReturnView([[
---@type { x: number, [number]: boolean }
local value
return value
]], '{ [number]: boolean, x: number }')

expectReturnView([[
---@type { x: number, [number]: boolean }
local value
return value.x
]], 'number')

expectReturnView([[
---@type { x: number, [number]: boolean }
local value
return value[1]
]], 'boolean')

expectReturnView([[
---@alias ProbeFn fun<T>(a: T): T[]
---@alias ProbeApplied ProbeFn(number)
---@type ProbeApplied
local value
return value
]], 'number[]')

expectReturnView([[
---@alias ProbeMulti fun<T>(a: T): (T, T[])
---@alias ProbeApplied ProbeMulti(string)
---@type ProbeApplied
local value
return value
]], 'string')

expectReturnView([[
---@alias ProbeMapping table<number, boolean>
---@type ProbeMapping
local value
return value
]], '{ [number]: boolean }')

expectReturnView([[
---@alias ProbeArray number[]
---@type ProbeArray
local value
return value
]], 'number[]')

expectReturnView([[
---@alias ProbeTuple [1, 2, 3]
---@type ProbeTuple
local value
return value
]], '[1, 2, 3]')

expectReturnView([[
---@alias ProbeSource { x: 1, y: 2 }
---@alias ProbeIndex ProbeSource['x']
---@type ProbeIndex
local value
return value
]], '1')

expectReturnView([[
---@alias ProbePair<X, Y> [X, Y]
---@alias ProbeSecond<T> ProbePair<T, 2>
---@alias ProbeConcrete ProbeSecond<number>
---@type ProbeConcrete
local value
return value
]], '[number, 2]')

expectReturnView([[
---@class ProbeBase<X, Y>
---@field data [X, Y]

---@class ProbeChild<T>: ProbeBase<T, 2>
---@field extra T[]

---@alias ProbeInstance ProbeChild<number>
---@type ProbeInstance
local value
return value.data
]], '[number, 2]')

expectReturnView([[
---@class ProbeBase<X, Y>
---@field data [X, Y]

---@class ProbeChild<T>: ProbeBase<T, 2>
---@field extra T[]

---@alias ProbeInstance ProbeChild<number>
---@type ProbeInstance
local value
return value.extra
]], 'number[]')

expectReturnView([[
---@class ProbeShape
local shape = {
    x = 1,
    y = 1,
    ['abc'] = 1,
    [10] = 1,
    1,
}
return shape.x
]], '1')

expectReturnView([[
---@class ProbeShape
local shape = {
    ['abc'] = 1,
    [10] = 1,
}
return shape['abc']
]], '1')

expectReturnView([[
---@class ProbeShape
local shape = {
    [10] = 1,
    1,
}
return shape[1]
]], '1')

expectReturnView([[
ProbeNested.B.C = 1
return ProbeNested
]], '{ B: { C: 1 } }')

expectReturnView([[
ProbeNested.B.C = 1
ProbeNested.B.D = 2
return ProbeNested
]], '{ B: { C: 1, D: 2 } }')

expectReturnView([[
ProbeNested.B.C = 1
return ProbeNested.B.C
]], '1')

expectReturnView([[
ProbeIndexed[1].C = 1
return ProbeIndexed
]], '{ [1]: { C: 1 } }')

expectReturnView([[
ProbeIndexed[1].C = 1
return ProbeIndexed[1].C
]], '1')

expectReturnView([[
local t = {
    insert = 1,
}
return t.insert
]], '1')

expectReturnView([[
local t = {
    l = {
        insert = 1,
    },
}
return t.l.insert
]], '1')

expectReturnView([[
ProbeNilKey[nil] = 10
return 1
]], '1')

do
    local vm = newVM()
    local ast = publishCode(vm, [[
local mt = {}
mt.__index = mt
mt.xxx = 1
MT = mt
return MT
]])
    local node = returnRead(ast)
    local value, complete = vm:evaluate('test.lua', node)
    lt.assertEquals(complete, true)
    lt.assertEquals(type(value), 'table')
    local view
    view, complete = vm:viewValue('test.lua', node)
    lt.assertEquals(complete, true)
    lt.assertEquals(view, [[
{
    xxx: 1,
    __index: { ... },
}]])
end

do
    local vm = newVM()
    local ast = publishCode(vm, [[
local mt = {}
MT = mt
local before = MT
mt.x = 1
return MT
]])
    local before
    local graph = assert(vm:getGraph('test.lua'))
    for node, kind in ipairs(ast.kind) do
        if kind == 'read' and ast.data[node] == 'MT'
        and node ~= returnRead(ast) and not graph.globalWrites[node] then
            before = node
            break
        end
    end
    assert(before)
    local view, complete = vm:viewValue('test.lua', before)
    lt.assertEquals(complete, true)
    lt.assertEquals(view, '{}')
    view, complete = vm:viewValue('test.lua', returnRead(ast))
    lt.assertEquals(complete, true)
    lt.assertEquals(view, '{ x: 1 }')
end

do
    local vm = newVM()
    local ast = publishCode(vm, [[
local mt = {}
MT = mt
if flag then
    mt.x = 1
end
return MT
]])
    local view, complete = vm:viewValue('test.lua', returnRead(ast))
    lt.assertEquals(complete, false)
    lt.assertEquals(view, nil)
end

do
    local vm = newVM()
    local ast = publishCode(vm, [[
local mt = { nested = { x = 1, y = 2 }, z = 3 }
MT = mt
return MT
]])
    local view, complete = vm:viewValue('test.lua', returnRead(ast))
    lt.assertEquals(complete, true)
    lt.assertEquals(view, [[
{
    nested: {
        x: 1,
        y: 2,
    },
    z: 3,
}]])
end

do
    local vm = newVM()
    local ast = publishCode(vm, [[
---@overload fun(x: string)
---@param x number
local function f(x) end
return f
]])
    local view, complete = vm:viewValue('test.lua', returnRead(ast))
    lt.assertEquals(complete, true)
    lt.assertEquals(view, 'function')
end

local mergedClass = [[
---@class Constructed
---@field id integer
local M = {}
function M.new()
    ---@class Constructed
    local self = {
        id = 1,
        name = 'Alice',
        ['age'] = 12,
        ---@type boolean
        ready = false,
        pending = unknown(),
    }
    return self
end
---@type Constructed
local other
]]
expectReturnView(mergedClass .. 'return other.name', '"Alice"')
expectReturnView(mergedClass .. 'return other.age', '12')
expectReturnView(mergedClass .. 'return other.id', 'integer')
expectReturnView(mergedClass .. 'return other.ready', 'boolean')
expectReturnView([[
---@class Constructed
local M = { count = 0 }
M.count = 42
---@type Constructed
local other
return other.count
]], '42')

expectReturnView([[
local original = { field = 42 }
---@type $original
local copy
return copy.field
]], '42')

expectReturnView([[
local M = {}
---@generic T
---@param input T
---@return T
function M.start(input) return input end
local old = M.start
---@type $old
function M.start(...) return old(...) end
return M.start('ok')
]], '"ok"')

expectReturnView([[
local M = {}
---@overload fun(x: string): number
---@overload fun(x: number): boolean
function M.start(x) end
local old = M.start
---@type ($old)
M.start = function(...) return old(...) end
return M.start('ok')
]], 'number')

do
    local events = [[
---@class Events<T>
---@field on fun(self: self, name: string, callback: fun(arg: T)): T
---@field on fun(self: self, name: string, options: table, callback: fun(arg: T)): boolean
---@field label number
---@class Game
---@field on fun(self: Game, name: 'ready', callback: fun(arg: integer)): integer
---@field label string
---@class Game: Events<string>
---@type Game
local game
]]
    expectReturnView(events .. "return game:on('other', function() end)", 'string')
    expectReturnView(events .. "return game:on('ready', function() end)", 'integer')
    expectReturnView(events .. "return game:on('other', {}, function() end)", 'boolean')
    expectReturnView(events .. "return game.on(game, 'other', function() end)", 'string')
    expectReturnView(events .. 'return game.label', 'string')
end

do
    local vm = newVM()
    vm.resolveTypeRoot = function (uri)
        return { priority = uri == 'lib' and 0 or 1 }
    end
    vm:publish('lib', snapshot.parse([[
---@class Source
---@field on fun(event: string): string
]]))
    vm:publish('workspace', snapshot.parse([[
---@class Source
---@field on fun(event: 'start'): integer
]]))
    vm:publish('main', snapshot.parse([[
---@type Source
local source
return source.on
]]))
    local value = vm:getMainReturn('main')
    assert(ls.vm.isSignature(value))
    lt.assertEquals(value.returns[1].type, 'integer')
    vm:publish('workspace', nil)
    value = vm:getMainReturn('main')
    assert(ls.vm.isSignature(value))
    lt.assertEquals(value.returns[1].type, 'string')
end

expectReturnView([[
---@class Parent
---@field on fun(group: 'file', event: 'open'): string
---@class Child: Parent
---@field on fun(group: 'file', event: 'close'): integer
---@type Child
local child
return child.on('file', 'open')
]], 'string')

do
    local vm = newVM()
    vm:publish('child', snapshot.parse([[
---@class Child
---@field on fun(event: 'start'): integer
---@class Child: Left, Right
---@type Child
local child
return child.on
]]))
    ---@async
    local function update(field, count)
        vm:publish('base', snapshot.parse([[
---@alias Listener fun(event: 'stop'): string
---@class Left: Root
---@class Right: Root
---@class Root
]] .. field))
        local value, ready = vm:getMainReturn('child')
        lt.assertEquals(ready, true)
        if count == 1 then
            lt.assertEquals(ls.vm.isSignature(value), true, field)
        else
            assert(ls.vm.isOverloadSet(value))
            lt.assertEquals(#value.signatures, count, field)
        end
    end
    update('---@field on Listener', 2)
    update('---@field on number', 1)
    update('---@field private on fun(): string', 1)
    update('---@field (get) on fun(): boolean', 1)
    update('---@field on fun(): boolean', 2)
end

expectReturnView([[
---@class Parent
---@field on fun(self: self, event: string): self
---@class Child: Parent
---@field on fun(self: self, event: 'stop'): boolean
---@type Child
local child
return child:on('start')
]], 'Child')

expectReturnView([[
---@class ShapeBase
---@overload fun(x: number): self
local M = {}
---@class ShapeChild: ShapeBase
local N = {}
---@type ShapeChild
local shape
return shape(1)
]], 'ShapeChild')

expectReturnView([[
---@class Box<T>
---@overload fun(): self
---@field value T
local M = {}
---@type Box<string>
local box
return box().value
]], 'string')

local methodWrapper = [[
local M = {}
---@generic T
---@param input T
---@return T
function M:start(input) return input end
local old = M.start
---@type $old
function M:start(...) return old(self, ...) end
]]
expectReturnView(methodWrapper .. "return M:start('ok')", '"ok"')
expectReturnView(methodWrapper .. "return M.start(M, 'ok')", '"ok"')
expectReturnView(methodWrapper .. "return old(M, 'ok')", '"ok"')

expectReturnView([[
local M = {}
---@return integer
function M.start() end
---@type $M.start
function M.start() end
return M.start()
]], 'integer')

expectReturnView([[
local M = {}
local function first() return 1 end
local function second() return 2 end
---@type $first, $second
M.a, M.b = function() end, function() end
return M.b()
]], '2')

expectReturnView([[
local function original() return 42 end
---@type $original
local function wrapper() return 'wrapped' end
return wrapper()
]], '42')

expectReturnView([[
local t = { x = 1 }
---@alias WitnessField $t['x']
---@type WitnessField
local value
return value
]], '1')

expectReturnView([[
WitnessGlobal = 1
---@alias WitnessValue $WitnessGlobal
---@type WitnessValue
local value
return value
]], '1')

expectReturnView([[
WitnessGlobal = 1
local _ENV = { WitnessGlobal = 'local' }
---@alias WitnessValue $WitnessGlobal
---@type WitnessValue
local value
return value
]], '"local"')

do
    local vm = newVM()
    local modelAst = snapshot.parse('ProbeShared.B.C = 1', nil)
    lt.assertEquals(#modelAst.errors, 0)
    vm:publish('model.lua', modelAst)
    local usageAst = snapshot.parse('return ProbeShared', nil)
    lt.assertEquals(#usageAst.errors, 0)
    vm:publish('usage.lua', usageAst)
    local value, complete = vm:evaluate('usage.lua', returnRead(usageAst))
    lt.assertEquals(complete, true)
    value, complete = ls.vm.expandAliases(value)
    lt.assertEquals(ls.vm.viewValue(value), '{ B: { C: 1 } }')
end

expectReturnView([[
local t = {
    insert = 1,
}
ProbeTableGlobal = t
return ProbeTableGlobal.insert
]], '1')

expectReturnView([[
x, y, z = f1(), f2()
return 1
]], '1')

expectReturnView([[
local x, y, z = f1(), f2()
return 1
]], '1')

expectReturnView([[
local x, y, z = f1()
return 1
]], '1')

expectSignature([[
---@alias ProbeAsync async fun<T1: table, T2>(a: T1, b?: string, ...: T2): (T2[], desc: string?, ...: T1)
---@type ProbeAsync
local value
return value
]], { parameters = 3, returns = 3, generics = 'T1,T2' })

expectSignature([[
---@alias ProbeMultiReturn fun(): string, number
---@type ProbeMultiReturn
local value
return value
]], { parameters = 0, returns = 2, generics = '' })

---@async
local function expectIncomplete(code, options)
    local value, complete = evaluateReturn(code, options)
    lt.assertEquals(complete, false, code)
    lt.assertEquals(value, nil, code)
end

expectReturnView([[
local value = 12.5i
return value
]], '0+12.5i', { jit = true })

expectReturnView([[
local value = 123i
return value
]], '0+123i', { jit = true })

expectReturnView('return 1LL', 'cdata', { jit = true })
expectReturnView('return 18446744073709551615ULL', 'cdata', { jit = true })
expectReturnView('return -0x7fLL', 'cdata', { jit = true })

expectReturnView([[
local value = -1i
return value
]], '0-1i', { jit = true })

expectReturnView([[
---@type imaginary
local value = 1
return value
]], 'imaginary', { jit = true })

expectReturnView([[
---@type boolean
local flag
local value = flag and 1i or 2i
return value
]], '0+1i | 0+2i', { jit = true })

expectIncomplete([[
local value = 12.5i + 1
return value
]], { jit = true })

local treeAlias = [=[
--[[@@@ alias Schema<T>
local lua = ...
if cache.node then
    if cache.node:addField(lua.field('late', lua.type 'string')) then return lua.type 'boolean' end
    return cache.root
end
local node = lua.table { id = lua.type 'integer' }
local other = lua.table { id = lua.type 'string', owner = node }
node:addField(lua.field('children', lua.array(node)))
node:addField(lua.field('order', other))
cache.node = node
cache.root = lua.table { User = node, Order = other }
return cache.root
]]
]=]
expectReturnView(treeAlias .. [[
---@type Schema<1>
local model
return model.User.children[1].order.id
]], 'string', nil, true)
expectReturnView(treeAlias .. [[
---@type Schema<1>
local model
---@type Schema<2>
local copy
local owner = model.Order.owner
return copy.Order.owner.children[1].id
]], 'integer', nil, true)
do
    local vm = ls.vm.create(true)
    local node = assert(ls.vm.customTable({}, {}, vm))
    local field = assert(ls.vm.customField('child', node))
    assert(node:addField(field))
    local record = ls.vm.commitCustomNode(node)
    assert(not node:addField(assert(ls.vm.customField('late', node))))
    assert(ls.vm.viewValue(record):find('child', 1, true))
    local copy = assert(ls.vm.customTable({ child = node }, {}, vm))
    assert(ls.vm.sameTypeMember(record, (ls.vm.commitCustomNode(copy))))
end

local fallback = [=[
--[[@@@ alias(transparent) Inherit<T, F>
return lua.fallback(lua.args.T, lua.args.F)
]]
---@generic T, F
---@param first T
---@param other F
---@return Inherit<T, F>
local function inherit(first, other) end
]=]
expectReturnView(fallback .. [[
local t = inherit({ x = false }, { x = 'default', y = 1 })
return t.x
]], 'false', nil, true)
expectReturnView(fallback .. [[
local t = inherit({ x = false }, { x = 'default', y = 1 })
return t.y
]], '1', nil, true)
expectReturnView(fallback .. [[
---@type Inherit<{ x?: integer }, { x: string }>
local t
return t.x
]], 'integer | string', nil, true)
expectReturnView(fallback .. [[
---@class Proto
---@field id integer
local proto = {}
local t = inherit({}, proto)
return t.id
]], 'integer', nil, true)

do
    local vm = test.newIndexVM(true)
    require 'scope.meta-builder'
    local template = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/basic.lua'))
    local basic = New 'MetaBuilder' ('Lua 5.5', 'auto', 'utf-8'):compileFile(template)
    vm:publish('basic', snapshot.parse(basic))
    local tools = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/tools-lua.lua'))
    vm:publish('tools', snapshot.parse(tools))
    ---@async
    local function checkResult(expected, expression)
        local value, ready = vm:getMainReturn('main')
        lt.assertEquals(ready, expected ~= nil, expression)
        if ready then lt.assertEquals(ls.vm.viewValue(value), expected, expression) end
    end
    ---@async
    local function query(expression, expected, setup)
        local code = (setup or [[
local t = setmetatable({ x = false }, { __index = { x = 'default', y = 1 } })
]]) .. 'return ' .. expression
        vm:publish('main', snapshot.parse(code))
        checkResult(expected, expression)
    end
    query('t.x', 'false')
    query('t.y', '1')
    query("rawget(t, 'x')", 'false')
    query("rawget(t, 'y')", 'nil')
    local optional = [[
---@type { x?: integer }
local base
local t = setmetatable(base, { __index = { x = 'default' } })
]]
    query("rawget(t, 'x')", 'integer | nil', optional)
    query('t.x', 'integer | "default"', optional)
    query("rawget(t, 'x')", 'any', [[
---@type table
local t
]])
    local pending = [[
local t = { x = unresolved() }
]]
    query("rawget(t, 'x')", 'any', pending)
    vm:publish('provider', snapshot.parse 'function unresolved() return 42 end')
    checkResult('42', pending)
    vm:publish('provider', nil)
    checkResult('any', pending)
    local pendingWrite = [[
local t = setmetatable({}, { __index = { x = 'default' } })
rawset(t, 'x', unresolved())
]]
    query("rawget(t, 'x')", '9', pendingWrite .. "rawset(t, 'x', 9)\n")
    query('t.x', nil, pendingWrite)
    query("rawget(t, 'x')", 'any', pendingWrite)
    vm:publish('provider', snapshot.parse 'function unresolved() return 42 end')
    checkResult('42', pendingWrite)
    vm:publish('provider', nil)
    checkResult('any', pendingWrite)
    local choice = [[
---@type Lua.WithFallback<{ x: integer }, { y: string }>|Lua.WithFallback<{ y: boolean }, { x: string }>
local t
]]
    query("rawget(t, 'x')", 'integer | nil', choice)
    query("rawget(t, 'y')", 'nil | boolean', choice)
    local performance = require 'metaprogram.performance'
    local function titles()
        local result = {}
        performance.lenses(vm, 'tools', function (offset, title)
            assert(offset >= 0 and offset < #tools)
            result[#result+1] = title
        end)
        return result
    end
    local measured = titles()
    local executed = performance.aliasEntries(vm, 'tools')
    lt.assertEquals(#executed, 3)
    local active = 0
    for _, title in ipairs(measured) do
        if not title:find('Executions 0 |', 1, true) then active = active + 1 end
    end
    lt.assertEquals(active, #executed)
    assert(#measured > active)
    require 'metaprogram.registry'.invalidate(vm)
    lt.assertEquals(titles(), measured)
    vm:publish('table-extension', snapshot.parse [[
---@class table
---@field extension string
]])
    query("rawget(getmetatable(t), '__mode')", 'nil')
    query("rawget(getmetatable(t), '__mode')", 'any', '---@type table\nlocal t\n')
    local debugLib = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/debug.lua'))
    vm:publish('debug', snapshot.parse(New 'MetaBuilder' ('Lua 5.5', 'auto', 'utf-8'):compileFile(debugLib)))
    query('debug.setmetatable(42, {})', '42')
    query('debug.setmetatable(42)', '42')
    local guard = snapshot.parse [[
local type = type
local rawget = rawget
local getmetatable = debug.getmetatable
_ENV = nil
local function scan()
    local function inspect(t)
        local mt = getmetatable(t)
        if mt then
            local mode = rawget(mt, '__mode')
            if type(mode) == 'string' then
                if mode:find('k') then return mode end
            end
        end
    end
end
]]
    vm:publish('guard', guard)
    local guarded
    for node, kind in ipairs(guard.kind) do
        if kind == 'return' then guarded = guard.first[node] end
    end
    local mode, known = vm:evaluate('guard', assert(guarded))
    lt.assertEquals(known, true)
    lt.assertEquals(ls.vm.viewValue(mode), 'string')
    vm:publish('factory', snapshot.parse [[
local setmetatable = debug.setmetatable
---@class Operation
---@field cache string[]
---@field map table<string, function>
local meta = {}
meta.__index = meta
function meta:set(value) self.value = value end
function meta:__call() end
---@return Operation
local function create()
    local object = setmetatable({ map = {}, cache = {} }, meta)
    return object
end
]])
    local instanceType = ls.vm.evaluateNamedType(vm, 'factory', 'Operation')
    for id, kind in ipairs(vm.files.factory.kind) do
        if kind == 'read' and vm.files.factory.data[id] == 'object' then
            local object, ready = vm:evaluate('factory', id)
            lt.assertEquals(ready, true)
            lt.assertEquals(ls.vm.canAssign(vm, 'factory', id, object, instanceType), true)
        end
    end
    vm:publish('proto', snapshot.parse [[
---@class Command
---@field name string
local Command = {}
Command.__index = Command
function Command:__call() end
local cmd = setmetatable({ name = 'ok' }, Command)
return cmd
]])
    local command, ready = vm:getMainReturn('proto')
    lt.assertEquals(ready, true)
    lt.assertEquals(ls.vm.canCast(command, (ls.vm.evaluateNamedType(vm, 'proto', 'Command'))), true)
    ---@async
    local function checkFactory(body, expected, overload)
        local code = [[
---@generic T
---@declareclass name
---@param name `T`
---@return T
local function define(name) end
---@class Other
local Other = {}
---@class Entity
---@field (get) id integer
]] .. (overload or '') .. [[
local E = define('Entity')
]] .. body
        vm:publish('main', snapshot.parse(code))
        local value, complete = vm:getMainReturn('main')
        assert(complete, code)
        local result, resolved = ls.vm.expandAliases(value)
        local class = ls.vm.asType(result)
        assert(resolved and class and not class.prototype, code)
        lt.assertEquals(ls.vm.viewValue(value), expected, code)
        lt.assertEquals(ls.vm.evaluateTypeField(vm, result, 'flag', 'main'), false)
        if expected == 'Entity' then
            local entity = ls.vm.evaluateNamedType(vm, 'main', 'Entity')
            local other = ls.vm.evaluateNamedType(vm, 'main', 'Other')
            lt.assertEquals(ls.vm.canCast(result, entity), true, code)
            lt.assertEquals(ls.vm.canCast(result, other), false, code)
            lt.assertEquals(ls.vm.viewValue((ls.vm.evaluateTypeField(vm, result, 'id', 'main'))), 'integer')
        end
    end
    local selfIndex = [[
E.__index = E
return setmetatable({ flag = false }, E)
]]
    checkFactory(selfIndex, 'Entity')
    checkFactory('return setmetatable({ flag = false }, { __index = E })', 'Entity')
    checkFactory('return setmetatable({ flag = false }, E)', '{ flag: false }')
    checkFactory([[
E.__index = E
local original = { flag = true }
local alias = original
alias.flag = false
return setmetatable(original, E)
]], 'Entity')
    checkFactory(selfIndex, 'Entity', '---@overload fun(): Entity\n')
    checkFactory(selfIndex, 'Entity')
    ---@async
    local function instance(expression, expected)
        local code = [[
---@class Vector
---@field x integer
local Vector = {}
Vector.__index = Vector
local original = {}
local result = setmetatable(original, ]] .. expression .. [[)
return result
]]
        local ast = snapshot.parse(code)
        vm:publish('main', ast)
        local value, complete = vm:getMainReturn('main')
        lt.assertEquals(complete, true, expression)
        local class = ls.vm.evaluateNamedType(vm, 'main', 'Vector')
        lt.assertEquals(ls.vm.canCast(value, class), expected, expression)
        for node, kind in ipairs(ast.kind) do
            if kind == 'read' and ast.data[node] == 'original' then
                lt.assertEquals(ls.vm.canCast((vm:evaluate('main', node)), class), false)
            end
        end
    end
    instance('Vector', true)
    instance('{ __index = Vector }', true)
    instance('{ __index = { x = 1 } }', false)
    local ast = snapshot.parse [[
---@class BaseObject
local base = {}
---@class DerivedObject: BaseObject
local derived = setmetatable({}, { __index = base })
return derived
]]
    vm:publish('main', ast)
    for node, kind in ipairs(ast.kind) do
        if kind == 'call' then
            local value, complete = vm:evaluate('main', node)
            lt.assertEquals(complete, true)
            local parent = ls.vm.evaluateNamedType(vm, 'main', 'BaseObject')
            lt.assertEquals(ls.vm.canCast(value, parent), true)
        end
    end
    vm:publish('tools', snapshot.parse(''))
    lt.assertEquals(titles(), {})
end

do
    local tools = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/tools.lua'))
    local vm = ls.vm.create(true)
    vm:publish('tools', snapshot.parse(tools))
    ---@async
    ---@param expression string
    ---@return table<string, VM.RecordField>
    local function fields(expression)
        local ast = publishCode(vm, [[
---@alias Item { id: integer, title?: string }
---@type ]] .. expression .. [[

local item
return item
]])
        local value = vm:evaluate('test.lua', returnRead(ast))
        local expanded = ls.vm.expandAliases(value)
        local result = {}
        for _, field in ipairs(assert(ls.vm.asType(expanded)?.fields)) do
            result[field.name] = field
        end
        return result
    end
    local partial = fields('Partial<Item>')
    assert(partial.id.optional and partial.title.optional)
    assert(not fields('Required<Item>').title.optional)
    local frozen = fields('Readonly<Item>')
    assert(frozen.id.readonly and frozen.title.readonly)
    local combined = fields('Required<Readonly<Partial<Item>>>')
    assert(combined.id.readonly and not combined.id.optional)
    assert(combined.title.readonly and not combined.title.optional)
    local picked = fields("Pick<Item, 'title'>")
    assert(picked.title.optional and not picked.id)
    local omitted = fields("Omit<Item, 'title'>")
    assert(omitted.id and not omitted.title)
    lt.assertEquals(ls.vm.viewValue(omitted.id.value), 'integer')
    assert(not fields('Item').id.optional and not fields('Item').id.readonly)
end

local generatedTuple = [=[
--[[@@@ alias(transparent) Results<T>
return lua.tuple { lua.args.T, lua.value(nil), lua.type 'string' }
]]
---@type fun<T>(v: T): (...Results<T>, boolean)
local decode
local first, middle, last, suffix = decode(42)
local second = decode('ok')
]=]
for name, expected in pairs { first = '42', middle = 'nil', last = 'string', suffix = 'boolean', second = '"ok"' } do
    expectReturnView(generatedTuple .. 'return ' .. name, expected, nil, true)
end

do
    local vm = ls.vm.create(true)
    local builder = New 'MetaBuilder' ('Lua 5.5', 'auto', 'utf-8')
    for _, name in ipairs { 'string', 'tools-lua' } do
        local template = assert(ls.fs.read(ls.env.ROOT_URI / ('meta/template/{}.lua' % { name })))
        vm:publish(name, snapshot.parse(builder:compileFile(template)))
    end
    local ast = publishCode(vm, [[
local i, f, s, z, offset = string.unpack('<!4I2xXifc4z', bytes)
local j, nextPos = string.unpack('d', bytes)
---@type string
local fmt
local dynamic = string.unpack(fmt, bytes)
return i, f, s, z, offset, j, nextPos, dynamic
]])
    local expected = { i = 'integer', f = 'number', s = 'string', z = 'string', offset = 'integer',
        j = 'number', nextPos = 'integer', dynamic = 'any' }
    for id = #ast.kind, 1, -1 do
        local name = ast.data[id]
        if ast.kind[id] == 'read' and expected[name] then
            local value, ready = vm:evaluate('test.lua', id)
            lt.assertEquals(ready, true, name)
            lt.assertEquals(ls.vm.viewValue(value), expected[name], name)
            expected[name] = nil
        end
    end
    lt.assertEquals(expected, {})
end

do
    local lines = {}
    for index = 1, 32 do
        lines[index] = "---@overload fun(event: 'event{}'): integer" % { index }
    end
    lines[#lines+1] = [[
---@param event string
---@return boolean
local function on(event) end
]]
    ---@async
    local function result(name)
        local vm = newVM()
        local ast = publishCode(vm, table.concat(lines, '\n') .. "return on('{}')" % { name })
        local value, complete = vm:evaluate('test.lua', returnRead(ast))
        assert(complete)
        return ls.vm.viewValue(value)
    end
    lt.assertEquals(result('event27'), 'integer')
    lt.assertEquals(result('unknown'), 'boolean')
end

do
    local record = [[
---@type { id: integer, extra, note?, [integer], [false]? }
local obj
]]
    expectReturnView(record .. 'return obj.id', 'integer')
    expectReturnView(record .. 'return obj.extra', 'unknown')
    expectReturnView(record .. 'return obj.note', 'unknown | nil')
    expectReturnView(record .. 'return obj[1]', 'unknown')
    expectReturnView(record .. 'return obj[false]', 'unknown | nil')
    expectReturnView(record .. 'return obj.absent', 'nil')
    expectReturnView([[
---@alias Info<T> { data: T, more }
---@type Info<string>
local t
return t.data
]], 'string')
    expectReturnView([[
---@type {number}
local t
return t.number
]], 'unknown')
end
