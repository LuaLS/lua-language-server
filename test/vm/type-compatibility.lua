local createType = ls.vm.createType
local canCast = ls.vm.canCast

local any = createType 'any'
local never = createType 'never'
local unknown = createType 'unknown'
local integer = createType 'integer'
local number = createType 'number'
local float = createType 'float'
local boolean = createType 'boolean'
local string = createType 'string'

local values = { any, nil, never, unknown, 1 }
for source, row in ipairs {
    { true, true, false, true, true },
    { true, true, false, false, false },
    { true, true, true, true, true },
    { true, false, false, true, true },
    { true, false, false, true, true },
} do
    for target, expected in ipairs(row) do
        lt.assertEquals(canCast(values[source], values[target]), expected, '{} → {}' % { source, target })
    end
end

---@async
local function directions(left, right, forward, backward)
    lt.assertEquals(canCast(left, right), forward)
    lt.assertEquals(canCast(right, left), backward)
end

directions(1, 1.0, true, true)
directions(1, 2, false, false)
directions(1, integer, true, false)
directions(1.0, integer, true, false)
directions(1.1, integer, false, false)
directions(1.1, number, true, false)
directions(integer, number, true, true)
directions(float, integer, true, false)
directions(true, false, false, false)
lt.assertEquals(canCast({}, string), false)
lt.assertEquals(canCast({}, createType 'table'), true)
directions(true, boolean, true, false)
directions(false, boolean, true, false)
local truly = createType 'truly'
lt.assertEquals(canCast(true, truly), true)
lt.assertEquals(canCast(false, truly), false)
lt.assertEquals(canCast(nil, truly), false)
lt.assertEquals(canCast(createType 'nil', truly), false)
lt.assertEquals(canCast(boolean, truly), false)
lt.assertEquals(canCast(unknown, truly), false)
lt.assertEquals(canCast(createType 'falsy', truly), false)
lt.assertEquals(canCast(any, truly), true)
lt.assertEquals(canCast(string, truly), true)
lt.assertEquals(canCast(createType 'Undeclared', truly), nil)
for _, origin in ipairs { any, unknown } do
    local narrowed, matches = ls.vm.filterTruth(origin, true)
    lt.assertEquals(matches, true)
    lt.assertEquals(canCast(narrowed, integer), true)
    lt.assertEquals(canCast(narrowed, false), false)
    lt.assertEquals(canCast(narrowed, nil), false)
    lt.assertEquals(ls.vm.isSubtype(narrowed, integer), false)
    local union = ls.vm.createUnion()
    union:add(narrowed)
    union:add(false)
    lt.assertEquals(canCast(union:result(), integer), false)
end
directions('abc', "abc", true, true)
directions('abc', string, true, false)
directions(number, string, false, false)

local imaginary = createType 'imaginary'
imaginary.real = 0
imaginary.imag = 1
directions(imaginary, number, false, true)
directions(1, imaginary, true, false)
directions(imaginary, imaginary, true, true)
directions('a', imaginary, false, false)

local cdata = createType 'cdata'
directions(cdata, createType 'userdata', false, false)
directions(cdata, number, false, false)
directions(imaginary, cdata, true, false)
lt.assertEquals(ls.vm.isSubtype(number, imaginary), false)
lt.assertEquals(ls.vm.isSubtype(imaginary, cdata), true)

lt.assertEquals(ls.vm.isMoreSpecific(integer, number), true)
lt.assertEquals(ls.vm.isMoreSpecific(number, integer), false)
lt.assertEquals(ls.vm.isMoreSpecific(ls.vm.createArray(integer), ls.vm.createArray(number)), true)
lt.assertEquals(ls.vm.isSubtype(number, integer), false)
lt.assertEquals(ls.vm.isSubtype(float, integer), false)

lt.assertEquals(canCast(
    ls.vm.createArray(number),
    ls.vm.createIndexTable(integer, string)
), false)
lt.assertEquals(canCast(
    ls.vm.createArray(string),
    ls.vm.createIndexTable(integer, string)
), true)
lt.assertEquals(canCast(
    ls.vm.createArray(string),
    ls.vm.createIndexTable(string, string)
), false)
lt.assertEquals(canCast(
    ls.vm.createArray(ls.vm.createType 'Record'),
    ls.vm.createIndexTable(integer, string)
), false)

local function unionOf(...)
    local union = ls.vm.createUnion()
    for index = 1, select('#', ...) do
        union:add((select(index, ...)))
    end
    return union
end

local numbers = unionOf(1, 2)
local numberOrString = unionOf(number, string)
local numberOrBoolean = unionOf(number, boolean)
local wider = unionOf(number, boolean, string)
local optional = unionOf(number, nil)
local oneOrNumber = unionOf(1, number)
local twoOrNumber = unionOf(2, number)

directions(number, numberOrString, true, false)
directions(numberOrString, numberOrBoolean, false, false)
directions(numberOrString, wider, true, false)
directions(numbers, number, true, false)
directions(numbers, numberOrString, true, false)
directions(1, twoOrNumber, true, false)
directions(2, oneOrNumber, true, false)
directions(nil, optional, true, false)
directions(optional, unknown, false, true)
directions(unionOf(unknown, nil), nil, false, true)
directions(false, unknown, true, true)

local missing = createType 'Missing'
directions(missing, createType 'userdata', false, false)
directions(missing, createType 'Missing', true, true)
lt.assertEquals(canCast(createType 'Record', number), false)

local snapshot = require 'parser'
local returnRead = require 'test.vm.return-read'

---@async
local function returnedValue(code)
    local vm = test.newIndexVM()
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('test.lua', ast)
    local value, complete = vm:evaluate('test.lua', returnRead(ast))
    lt.assertEquals(complete, true, code)
    return value
end

---@async
local function functionReturnValue(code)
    local vm = ls.vm.create()
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('test.lua', ast)
    local returnNode
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' then
            returnNode = node
        end
    end
    local expression = ast.first[returnNode]
    local actual, actualComplete = vm:withEvaluation(function (context) ---@async
        local value, complete = ls.vm.evaluateNode(context, 'test.lua', expression)
        if not complete then
            return nil, false
        end
        return ls.vm.evaluateTableValue(context, 'test.lua', ast, value, nil, nil, expression, true)
    end)
    lt.assertEquals(actualComplete, true, code)
    return actual
end

---@async
local function functionValue(code)
    local value = returnedValue(code)
    assert(ls.vm.isFunctionSignature(value))
    return value
end

local requiredRecord = returnedValue [[
---@type { f: integer }
local value
return value
]]
local optionalRecord = returnedValue [[
---@type { f?: integer }
local value
return value
]]
local nestedRecord = returnedValue [[
return { nested = { f = 1 } }
]]
local nestedTarget = returnedValue [[
---@type { nested: { f: integer } }
local value
return value
]]
local literalRecord = returnedValue [[
return { f = 1, extra = 'value' }
]]
local emptyRecord = returnedValue [[
return {}
]]
local incompatibleRecord = returnedValue [[
return { f = 'value' }
]]
local unknownTable = returnedValue [[
---@type table
local value
return value
]]
local dynamicKeyRecord = returnedValue [[
---@type string
local key
return { [key] = 1 }
]]
local anyDynamicKeyRecord = returnedValue [[
---@type any
local key
return { [key] = 1 }
]]
local numericIndexTable = returnedValue [[
---@type table<number, string>
local value
return value
]]
local stringIndexTable = returnedValue [[
---@type table<string, string>
local value
return value
]]
local compatibleStringIndexTable = returnedValue [[
---@type table<string, integer>
local value
return value
]]
local namedIndexTable = returnedValue [[
---@type { f: integer, [string]: integer }
local value
return value
]]
local mixedIndexTable = returnedValue [[
---@type { [string]: integer, [number]: integer }
local value
return value
]]
local dynamicKeyWithKnownField = returnedValue [[
---@type string
local key
return { f = 1, [key] = 2 }
]]

lt.assertEquals(canCast(literalRecord, requiredRecord), true)
lt.assertEquals(canCast(literalRecord, optionalRecord), true)
lt.assertEquals(canCast(nestedRecord, nestedTarget), true)
lt.assertEquals(canCast(emptyRecord, optionalRecord), true)
lt.assertEquals(canCast(emptyRecord, requiredRecord), false)
lt.assertEquals(canCast(incompatibleRecord, requiredRecord), false)
lt.assertEquals(canCast(unknownTable, requiredRecord), nil)
lt.assertEquals(canCast(optionalRecord, requiredRecord), false)
lt.assertEquals(canCast(optionalRecord, optionalRecord), true)
for _, declaration in ipairs { 'f?: integer', 'f: integer?', 'f: integer | nil' } do
    local target = returnedValue('---@type { ' .. declaration .. ' }\nlocal value\nreturn value')
    directions(target, optionalRecord, true, true)
    lt.assertEquals(canCast(emptyRecord, target), true, declaration)
    lt.assertEquals(canCast(literalRecord, target), true, declaration)
    lt.assertEquals(canCast(incompatibleRecord, target), false, declaration)
    lt.assertEquals(canCast(target, requiredRecord), false, declaration)
end
lt.assertEquals(canCast(emptyRecord, returnedValue('---@type { f: any }\nlocal value\nreturn value')), false)
lt.assertEquals(canCast(dynamicKeyRecord, requiredRecord), false)
lt.assertEquals(canCast(dynamicKeyRecord, optionalRecord), nil)
lt.assertEquals(canCast(dynamicKeyWithKnownField, requiredRecord), nil)
lt.assertEquals(canCast(anyDynamicKeyRecord, requiredRecord), nil)
lt.assertEquals(canCast(numericIndexTable, requiredRecord), false)
lt.assertEquals(canCast(stringIndexTable, requiredRecord), false)
lt.assertEquals(canCast(compatibleStringIndexTable, requiredRecord), false)
lt.assertEquals(canCast(mixedIndexTable, requiredRecord), false)
lt.assertEquals(canCast(compatibleStringIndexTable, optionalRecord), nil)
lt.assertEquals(canCast(namedIndexTable, requiredRecord), nil)
lt.assertEquals(ls.vm.isSubtype(literalRecord, requiredRecord), true)
lt.assertEquals(ls.vm.isSubtype(emptyRecord, requiredRecord), false)

local repeatedIndexTable = returnedValue [[
---@type { [string]: integer, f: integer }
local value
return value
]]
local mixedCallbacks = returnedValue [[
---@type { id: integer, [string]: function?, [number]: string }
local value
return value
]]
local sameCallbacks = returnedValue [[
---@type { id: integer, [number]: string, [string]: function? }
local value
return value
]]
local changedIndex = returnedValue [[
---@type { id: integer, [number]: boolean, [string]: function? }
local value
return value
]]
local changedName = returnedValue [[
---@type { id: string, [number]: string, [string]: function? }
local value
return value
]]
lt.assertEquals(canCast(namedIndexTable, namedIndexTable), true)
directions(namedIndexTable, repeatedIndexTable, true, true)
directions(mixedCallbacks, sameCallbacks, true, true)
lt.assertEquals(ls.vm.isSubtype(sameCallbacks, mixedCallbacks), true)
lt.assertEquals(ls.vm.isSubtype(changedIndex, mixedCallbacks), nil)
lt.assertEquals(ls.vm.isSubtype(changedName, mixedCallbacks), nil)

local classTarget = returnedValue [[
---@class CompatibilityClass
---@field x integer
---@field y string
---@type CompatibilityClass
local value
return value
]]
lt.assertEquals(canCast(classTarget, string), false)
lt.assertEquals(canCast(1, classTarget), false)
lt.assertEquals(canCast(classTarget, createType 'table'), true)
lt.assertEquals(canCast(classTarget, any), true)
lt.assertEquals(canCast(classTarget, unknown), true)
lt.assertEquals(canCast(classTarget, createType 'function'), nil)
lt.assertEquals(ls.vm.isSubtype(classTarget, createType 'function'), false)
lt.assertEquals(ls.vm.isSubtype(classTarget, createType 'table'), true)
lt.assertEquals(canCast(unionOf(classTarget, any), string), true)

-- 合并类经回调参数递归引用自身，回边之后仍须比较第二处声明的字段。
do
    ---@async
    local function recursiveClass(fieldType)
        local vm = ls.vm.create()
        vm:publish('callback.lua', snapshot.parse [[
---@class RecursiveRecord
---@field callback fun(record: RecursiveRecord)
]])
        vm:publish('member.lua', snapshot.parse(([[
---@class RecursiveRecord
---@field value %s
]]):format(fieldType)))
        local value, complete = ls.vm.evaluateNamedType(vm, 'callback.lua', 'RecursiveRecord')
        lt.assertEquals(complete, true)
        return value
    end
    local left = recursiveClass('integer')
    lt.assertEquals(canCast(left, recursiveClass('integer')), true)
    lt.assertEquals(canCast(left, recursiveClass('string')), false)

    -- 同轮复用字段时，递归回边不能掩盖后续比较的冲突。
    local comparisons = {}
    local matching = recursiveClass('integer')
    local conflict = recursiveClass('string')
    lt.assertEquals(canCast(matching, left, comparisons), true)
    lt.assertEquals(canCast(conflict, left, comparisons), false)
    lt.assertEquals(canCast(matching, left, comparisons), true)
end
do
    ---@async
    local function tree(kind)
        return returnedValue([[
---@alias Branch<T> { left: Branch<T>, right: Branch<T>, value: T }
---@type Branch<]] .. kind .. [[>
local root
return root
]])
    end
    local a, b, c = tree('integer'), tree('integer'), tree('string')
    local comparisons = {}
    lt.assertEquals(canCast(a, b, comparisons), true)
    lt.assertEquals(canCast(a, c, comparisons), false)
    lt.assertEquals(canCast(a, b, comparisons), true)
    lt.assertEquals(ls.vm.isSubtype(a, c), false)
    local changed = returnedValue [[
---@alias Branch<T> { left: Branch<string>, right: Branch<T>, value: T }
---@type Branch<integer>
local root
return root
]]
    directions(a, changed, false, false)

    local cyclic = returnedValue [[
---@alias A B
---@alias B A
---@type { value: A }
local root
return root
]]
    local plain = returnedValue [[
---@type { value: string }
local root
return root
]]
    directions(cyclic, plain, nil, nil)
end

local partialClassValue = returnedValue [[
return { x = 1 }
]]
local emptyClassValue = returnedValue [[
return {}
]]
local numericClassValue = returnedValue [[
return { [1] = 1 }
]]
local emptyAfterNilWrite = functionReturnValue [[
local function value()
    local object = {}
    object.name = nil
    object[1] = nil
    return object
end
]]
local unrelatedClassValue = returnedValue [[
return { other = 1 }
]]
local incompatibleClassValue = returnedValue [[
return { x = 'value' }
]]
lt.assertEquals(canCast(partialClassValue, classTarget), false)
lt.assertEquals(canCast(emptyClassValue, classTarget), false)
lt.assertEquals(canCast(emptyAfterNilWrite, classTarget), false)
lt.assertEquals(canCast(numericClassValue, classTarget), false)
lt.assertEquals(canCast(unrelatedClassValue, classTarget), false)
lt.assertEquals(canCast(incompatibleClassValue, classTarget), false)

local integerArray = returnedValue [[
---@type integer[]
local value
return value
]]
local numberArray = ls.vm.createArray(number)
lt.assertEquals(canCast(false, numberArray), false)
lt.assertEquals(canCast(1, numberArray), false)
lt.assertEquals(canCast('text', numberArray), false)
lt.assertEquals(canCast(boolean, numberArray), false)
lt.assertEquals(canCast(integer, numberArray), false)
lt.assertEquals(canCast(string, numberArray), false)
lt.assertEquals(canCast(any, numberArray), true)
lt.assertEquals(canCast(never, numberArray), true)
local integerTable = returnedValue [[
return { [1] = 1, [2] = 2 }
]]
local incompatibleIntegerTable = returnedValue [[
return { [1] = 1, [2] = 'value' }
]]
lt.assertEquals(canCast(integerTable, integerArray), true)
lt.assertEquals(canCast(incompatibleIntegerTable, integerArray), false)
lt.assertEquals(canCast(emptyRecord, integerArray), true)
lt.assertEquals(canCast(ls.vm.createIndexTable(integer, string), numberArray), false)
lt.assertEquals(canCast(ls.vm.createIndexTable(integer, integer), numberArray), true)
directions(ls.vm.createIndexTable(any, number), numberArray, true, true)

local integerStringTuple = returnedValue [[
---@type [integer, string]
local value
return value
]]
local integerTuple = returnedValue [[
---@type [integer, integer]
local value
return value
]]
local stringArray = returnedValue [[
---@type string[]
local value
return value
]]
local integerStringTable = returnedValue [[
return { [1] = 1, [2] = 'value' }
]]
lt.assertEquals(canCast(integerStringTable, integerStringTuple), true)
lt.assertEquals(canCast(stringArray, integerStringTuple), false)
lt.assertEquals(canCast(stringArray, returnedValue [[
---@type [string, string]
local value
return value
]]), true)
lt.assertEquals(canCast(integerStringTuple, returnedValue [[
---@type [integer]
local value
return value
]]), false)
lt.assertEquals(canCast(integerTuple, integerStringTuple), false)
lt.assertEquals(canCast(integerStringTuple, integerArray), false)

local unionTable = functionReturnValue [[
local function f()
    local objs = {}
    objs[1] = 1
    return objs
end
]]
local unionTableType = ls.vm.asType(unionTable)
lt.assertEquals(unionTableType?.tuple ~= nil, true, ls.vm.viewValue(unionTable))

local unionCallTable = functionReturnValue [[
---@class CompatibilityCallClass
---@field name string

---@return CompatibilityCallClass | [CompatibilityCallClass] | string | number | boolean | nil
local function value()
    return nil
end

---@return CompatibilityCallClass | [CompatibilityCallClass] | string | number | boolean | nil
local function f()
    local objs = {}
    objs[1] = value()
    return objs
end
]]
local unionCallTableType = ls.vm.asType(unionCallTable)
lt.assertEquals(
    ls.vm.asUnion(unionCallTableType?.tuple?[1]) ~= nil,
    true,
    ls.vm.viewValue(unionCallTable)
)

---@async
local function signature(typeName)
    return functionValue([[
---@type {}
local function value() end
return value
]] % { typeName })
end

---@param value VM.Value
---@return VM.Signature
local function expectSignature(value)
    assert(ls.vm.isSignature(value))
    return value
end

local nonNilNumber = expectSignature(functionValue [[
---@return number - nil
local function value() end
return value
]])
lt.assertEquals(ls.vm.valueType(nonNilNumber.returns[1].value), 'number')
lt.assertEquals(canCast('str', nonNilNumber.returns[1].value), false)
lt.assertEquals(canCast(1, nonNilNumber.returns[1].value), true)

local floatMinusInteger = expectSignature(functionValue [[
---@return float - integer
local function value() return 1.5 end
return value
]])
lt.assertEquals(ls.vm.valueType(floatMinusInteger.returns[1].value), 'float')

do
    local signature = expectSignature(functionValue [[
---@alias Payload string | false | table | nil
---@alias Other string | table
---@return Payload - nil, Payload - table, Other - nil
local function decode() end
return decode
]])
    lt.assertEquals(ls.vm.viewValue(signature.returns[1].value), 'string | false | table')
    lt.assertEquals(ls.vm.viewValue(signature.returns[2].value), 'string | false | nil')
    lt.assertEquals(ls.vm.viewValue(signature.returns[3].value), 'Other')
end

do
    local signature = expectSignature(functionValue [[
---@alias Maybe<T> T | nil
---@alias Nested Maybe<string>
---@return (Nested | false) - nil, Maybe<string> - (string | nil)
local function decode() end
return decode
]])
    lt.assertEquals(ls.vm.viewValue(signature.returns[1].value), 'string | false')
    lt.assertEquals(ls.vm.viewValue(signature.returns[2].value), 'never')
end

local unionRemainder = expectSignature(functionValue [[
---@return (number | string) - number
local function value() end
return value
]])
lt.assertEquals(ls.vm.valueType(unionRemainder.returns[1].value), 'string')

local anyMinusString = expectSignature(functionValue [[
---@return any - string
local function value() end
return value
]])
lt.assertEquals(ls.vm.valueType(anyMinusString.returns[1].value), 'any')
lt.assertEquals(ls.vm.valueType(ls.vm.subtractTypes(any, nil)), 'unknown')
lt.assertEquals(ls.vm.viewValue(ls.vm.subtractTypes(any, truly)), 'false | nil')
lt.assertEquals(ls.vm.valueType(ls.vm.subtractTypes(any, ls.vm.falsyValue())), 'truly')

local nonNilNumberFunctionType = expectSignature(functionValue [[
---@type fun(): number - nil
local value
return value
]])
lt.assertEquals(ls.vm.isSignature(nonNilNumberFunctionType), true)
lt.assertEquals(ls.vm.valueType(nonNilNumberFunctionType.returns[1].value), 'number')

local overloaded = functionValue [[
---@param value integer
---@return string
---@overload fun(value: string): number
local function choose(value) end
return choose
]]
local integerToString = signature 'fun(value: integer): string'
local stringToNumber = signature 'fun(value: string): number'
local booleanToNumber = signature 'fun(value: boolean): number'

directions(overloaded, integerToString, true, false)
directions(overloaded, stringToNumber, true, false)
directions(overloaded, booleanToNumber, false, false)
directions(integerToString, signature 'fun(other: integer): string', true, true)
directions(unionOf(integerToString, stringToNumber), integerToString, false, true)
directions(unionOf(integerToString, signature 'fun(other: integer): string'), integerToString, true, true)

do
    local generic = expectSignature(signature 'fun<T>(value: T): T')
    local integerToString = expectSignature(integerToString)
    local stringToNumber = expectSignature(stringToNumber)
    local booleanToNumber = expectSignature(booleanToNumber)
    local group = ls.vm.createOverloadSet { integerToString, stringToNumber, booleanToNumber }
    local same = ls.vm.createOverloadSet { integerToString, stringToNumber, booleanToNumber }
    local reverse = ls.vm.createOverloadSet { booleanToNumber, stringToNumber, integerToString }
    local missing = ls.vm.createOverloadSet { integerToString, stringToNumber }
    local unresolved = ls.vm.createOverloadSet { integerToString, stringToNumber, generic }
    for _, strict in ipairs { false, true } do
        lt.assertEquals(ls.vm.signatureCanCast(group, group, strict), true)
        lt.assertEquals(ls.vm.signatureCanCast(group, same, strict), true)
        lt.assertEquals(ls.vm.signatureCanCast(group, reverse, strict), true)
        lt.assertEquals(ls.vm.signatureCanCast(missing, group, strict), false)
        lt.assertEquals(ls.vm.signatureCanCast(group, missing, strict), true)
        lt.assertEquals(ls.vm.signatureCanCast(unresolved, unresolved, strict), nil)
        lt.assertEquals(ls.vm.signatureCanCast(group, unresolved, strict), nil)
        lt.assertEquals(ls.vm.signatureCanCast(unresolved, group, strict), nil)
    end
end

local overloadOnly = functionValue [[
---@param value boolean
---@overload fun(value: integer): string
local function choose(value) end
return choose
]]
lt.assertEquals(canCast(overloadOnly, integerToString), true)

directions(signature 'fun(value: number): integer', signature 'fun(value: integer): number', true, true)
lt.assertEquals(ls.vm.isMoreSpecific(
    signature 'fun(value: number): integer',
    signature 'fun(value: integer): number'
), true)
directions(signature 'fun(value?: string)', signature 'fun(value: string)', true, false)
directions(signature 'fun()', signature 'fun(value: string)', true, false)
directions(signature 'fun(): (false, string)', signature 'fun(): false', true, false)
directions(signature 'fun()', signature 'fun(): nil', true, true)
directions(signature 'fun(...: string)', signature 'fun(value: string)', true, true)
directions(signature 'fun(...: number)', signature 'fun(value: string)', false, false)
directions(signature 'fun(): ...string', signature 'fun(): (string, string)', true, true)

local declaredStringVariadic = expectSignature(functionValue [[
---@param ... string
local function value(...) end
return value
]])
local declaredNumberVariadic = expectSignature(functionValue [[
---@param ... number
local function value(...) end
return value
]])
local inlineStringVariadic = expectSignature(signature 'fun(...: string)')

lt.assertEquals(ls.vm.signatureCanCast(declaredStringVariadic, declaredNumberVariadic, true), false)
lt.assertEquals(ls.vm.signatureCanCast(declaredNumberVariadic, declaredStringVariadic, true), false)
lt.assertEquals(ls.vm.signatureCanCast(declaredStringVariadic, declaredStringVariadic, true), true)
lt.assertEquals(ls.vm.signatureCanCast(declaredStringVariadic, inlineStringVariadic, true), true)
lt.assertEquals(ls.vm.signatureCanCast(inlineStringVariadic, declaredStringVariadic, true), true)
directions(integerToString, createType 'function', true, true)
directions(overloaded, any, true, true)
directions(overloaded, unknown, true, true)
directions(overloaded, never, false, true)
directions(overloaded, string, false, false)
lt.assertEquals(canCast(overloaded, unionOf(stringToNumber, booleanToNumber)), true)
lt.assertEquals(canCast(integerToString, unionOf(stringToNumber, overloaded)), false)
lt.assertEquals(canCast(signature 'fun<T>(value: T): T', integerToString), nil)

directions(
    signature 'fun(callback: fun(value: integer): number)',
    signature 'fun(callback: fun(value: number): integer)',
    true,
    true
)

local aliasSignature = functionValue [[
---@alias Count integer
---@type fun(value: Count): string
local function value() end
return value
]]
directions(aliasSignature, integerToString, true, true)

do
    local vm = ls.vm.create()
    local ast = snapshot.parse [[
---@class EntityId: integer
---@class PlayerId: EntityId
---@class ItemId: EntityId
---@class Animal
---@class Dog: Animal
---@class Reader<T>
---@field (get) value T
---@class Writer<T>
---@field (set) value T
---@class Token<T>
---@field id integer
---@class PlayerToken: Token<'player'>
---@class (shape) View
---@field (get) id integer
---@class Mutable
---@field id integer
---@class Guest: Mutable
---@field (readonly) id integer
---@alias DogReader Reader<Dog>
---@alias AnimalReader Reader<Animal>
---@alias DogWriter Writer<Dog>
---@alias AnimalWriter Writer<Animal>
---@alias PlayerTag Token<'player'>
---@alias ItemTag Token<'item'>
---@class Stream<T>
---@field (get) item T
---@field (get) next? Stream<T>
---@class Forward<T>: Reader<T>
---@class Nested<T>: Forward<Reader<T>>
---@class Produce<T>
---@field (get) fetch fun(): T
---@class Consume<T>
---@field (get) store fun(value: T)
---@alias ReadDogs Stream<Dog>
---@alias ReadAnimals Stream<Animal>
---@alias ProduceDog Produce<Dog>
---@alias ProduceAnimal Produce<Animal>
---@alias ConsumeDog Consume<Dog>
---@alias ConsumeAnimal Consume<Animal>
---@alias DogNested Nested<Dog>
---@alias ReaderAnimals Reader<Reader<Animal>>
---@class (shape) Input
---@field (set) value integer
---@class (shape) WideInput
---@field (set) value integer|string
---@class (shape) Output
---@field (get) value integer
---@class (shape) WideOutput
---@field (get) value integer|string
---@class (shape) Label<T>
---@field id integer
---@alias LabelA Label<'a'>
---@alias LabelB Label<'b'>
---@class Handler<T>
---@field accept fun(name: 'clear')
---@field accept fun(name: 'set', value: T)
---@alias Words Handler<string>
---@alias Counts Handler<integer>
---@class Selector
---@field choose fun(token: Token<'player'>): integer
---@field choose fun(token: Token<'item'>): string
]]
    lt.assertEquals(#ast.errors, 0)
    vm:publish('classes', ast)
    ---@async
    local function named(name)
        return (ls.vm.evaluateNamedType(vm, 'classes', name))
    end
    directions(named 'PlayerId', named 'EntityId', true, false)
    directions(named 'PlayerId', named 'ItemId', false, false)
    directions(named 'PlayerId', integer, true, false)
    directions(named 'PlayerId', number, true, false)
    directions(named 'PlayerId', createType 'table', false, false)
    directions(named 'DogReader', named 'AnimalReader', true, false)
    directions(named 'AnimalWriter', named 'DogWriter', true, false)
    directions(named 'ProduceDog', named 'ProduceAnimal', true, false)
    directions(named 'ConsumeAnimal', named 'ConsumeDog', true, false)
    directions(named 'ReadDogs', named 'ReadAnimals', true, false)
    directions(named 'DogNested', named 'ReaderAnimals', true, false)
    directions(named 'WideInput', named 'Input', true, false)
    directions(named 'Output', named 'WideOutput', true, false)
    directions(named 'Input', named 'Output', false, false)
    directions(named 'LabelA', named 'LabelB', true, true)
    local words = ls.vm.evaluateTypeField(vm, named 'Words', 'accept', 'classes')
    local counts = ls.vm.evaluateTypeField(vm, named 'Counts', 'accept', 'classes')
    assert(ls.vm.isOverloadSet(words) and ls.vm.isOverloadSet(counts))
    directions(words, counts, false, false)
    local choose = ls.vm.evaluateTypeField(vm, named 'Selector', 'choose', 'classes')
    assert(ls.vm.isOverloadSet(choose))
    for index, name in ipairs { 'PlayerTag', 'ItemTag', 'PlayerToken' } do
        local selected = ls.vm.selectOverloadSignatures(choose.signatures, { named(name), n = 1 })
        assert(selected and #selected == 1)
        assert(selected[1] == choose.signatures[index == 2 and 2 or 1])
    end
    directions(named 'PlayerTag', named 'ItemTag', false, false)
    lt.assertEquals(canCast(named 'PlayerToken', named 'PlayerTag'), true)
    lt.assertEquals(canCast(named 'PlayerToken', named 'ItemTag'), false)
    lt.assertEquals(canCast(named 'Guest', named 'Mutable'), false)
    lt.assertEquals(canCast({ id = 1 }, named 'View'), true)
    lt.assertEquals(canCast({ id = 1 }, named 'Mutable'), false)
    local diagnostics = { structuralClasses = true }
    lt.assertEquals(canCast({ id = 1 }, named 'Mutable', diagnostics), true)
    lt.assertEquals(ls.vm.isSubtype({ id = 1 }, named 'Mutable', diagnostics), false)
    lt.assertEquals(canCast(named 'Guest', named 'Mutable', diagnostics), false)
    local broad = createType 'table'
    lt.assertEquals(canCast(broad, named 'Mutable'), true)
    lt.assertEquals(ls.vm.isSubtype(broad, named 'Mutable'), false)
    lt.assertEquals(canCast(ls.vm.createArray(integer), named 'Mutable'), false)
    lt.assertEquals(canCast(ls.vm.createIndexTable(string, integer), named 'Mutable'), false)
end

do
    local vm = ls.vm.create()
    local ast = snapshot.parse [[
---@class (shape) PublicView
---@field RequestRemove fun(id: integer)
local View = {}
function View:Extra() end
---@alias ViewRecord { RequestRemove: fun(id: integer) }
---@alias CountRecord { count?: integer }
---@class Source
local Source = {}
---@param id integer
function Source:RequestRemove(id) end
Source.count = 'wrong'
---@class Child: Source
---@class Wrong
local Wrong = {}
---@param id string
function Wrong:RequestRemove(id) end
---@class Hidden
local Hidden = {}
---@private
function Hidden:RequestRemove(id) end
---@class Protected
---@field protected RequestRemove fun(id: integer)
---@class Internal
---@field package RequestRemove fun(id: integer)
---@class Empty
---@class (shape) Read
---@field (get) value integer
---@class (shape) Write
---@field (set) value integer
---@class ReadOnly
---@field (get) value integer
---@field (private, set) value integer
---@class WriteOnly
---@field (private, get) value integer
---@field (set) value integer
---@alias Count integer
---@alias Text string
---@class (shape) WriteCount
---@field (set) value Count
---@class WriteText
---@field (set) value Text
]]
    lt.assertEquals(#ast.errors, 0)
    vm:publish('members', ast)
    ---@async
    local function check(from, to, expected)
        local source = ls.vm.evaluateNamedType(vm, 'members', from)
        local target = ls.vm.evaluateNamedType(vm, 'members', to)
        lt.assertEquals(canCast(source, target), expected, from .. ' → ' .. to)
    end
    for _, target in ipairs { 'PublicView', 'ViewRecord' } do
        for _, name in ipairs { 'Source', 'Child' } do
            check(name, target, true)
        end
        for _, name in ipairs { 'Wrong', 'Hidden', 'Protected', 'Internal', 'Empty' } do
            check(name, target, false)
        end
    end
    check('Source', 'CountRecord', false)
    check('Empty', 'CountRecord', true)
    check('ReadOnly', 'Read', true)
    check('ReadOnly', 'Write', false)
    check('WriteOnly', 'Read', false)
    check('WriteOnly', 'Write', true)
    check('WriteOnly', 'WriteCount', true)
    check('WriteText', 'WriteCount', false)
end

do
    local vm = ls.vm.create()
    vm:publish('child', snapshot.parse [[
---@class CurrentId: MiddleId
---@type CurrentId
local id
return id + 1
]])
    ---@async
    local function base(parent, kind)
        vm:publish('base', parent and snapshot.parse('---@class MiddleId: ' .. parent) or nil)
        local id = ls.vm.evaluateNamedType(vm, 'child', 'CurrentId')
        lt.assertEquals(ls.vm.primitiveBase(id), kind)
        lt.assertEquals(canCast(id, string), kind == 'string')
        lt.assertEquals(canCast(id, number), kind == 'integer')
        lt.assertEquals(ls.vm.isSubtype(id, createType 'table'), kind == 'table')
        local raw = createType 'userdata'
        lt.assertEquals(ls.vm.isSubtype(id, raw), kind == 'userdata')
        lt.assertEquals(canCast(raw, id), kind == 'userdata')
        lt.assertEquals(ls.vm.isSubtype(raw, id), false)
        lt.assertEquals(canCast(createType 'lightuserdata', id), false)
    end
    base('integer', 'integer')
    local value, ready = vm:getMainReturn('child')
    lt.assertEquals(ready, true)
    lt.assertEquals(ls.vm.viewValue(value), 'integer')
    base('string', 'string')
    base('userdata', 'userdata')
    base(nil, 'table')
    base('table', 'table')
    base('integer', 'integer')
end

do
    local vm = ls.vm.create()
    local function compare(declarations, expected) ---@async
        local ast = snapshot.parse([[
---@class List<T>
local List
---@class Parent
---@field private secret boolean
---@field id integer
---@field [1] string
local Parent
---@class Child: Parent
---@field extra List
]] .. declarations .. [[

local Child
---@type Child
local child
---@type Parent
local parent
return child, parent
]])
        lt.assertEquals(#ast.errors, 0, declarations)
        vm:publish('child.lua', ast)
        local node = returnRead(ast)
        local child = vm:evaluate('child.lua', node)
        local parent = vm:evaluate('child.lua', assert(ast.next[node]))
        lt.assertEquals(canCast(child, parent), expected, declarations)
        lt.assertEquals(ls.vm.isSubtype(child, parent), expected, declarations)
    end
    compare('', true)
    compare('---@field id string', false)
    compare('---@field id? integer', false)
    compare('---@field (readonly) id integer', false)
    compare('---@field [1] number', false)
end
