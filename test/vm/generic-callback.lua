local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'
local vm = test.newIndexVM()
local uri = 'callbacks.lua'

local source = [[
---@type table<string, integer>
local entries
---@type string[]
local words
---@type integer
local count
---@type string
local text
---@type fun<T>(list: T[], index?: integer): (integer, T)
local step
---@type fun<K, V>(data: table<K, V>, index?: K): (K, V)
local iter
---@type fun<T>(value: T): T
local identity
---@type fun<T>(value: T): T[]
local array
---@type fun<T: number>(value: T): T
local numberOnly
---@type fun<T, R>(cb: fun(value: T): R, value: T): R
local use
---@type fun<T, R>(value: T, cb: fun(value: T): R): R
local reverse
---@type fun<T, R>(fn: fun(value: T): R, values: T[]): R[]
local map
---@type fun<R>(fn: fun(value: integer): R): R
local fromInteger
---@type fun<T, R>(fn: fun(value: T): R, step: fun(): T): R
local fromStep
---@type fun(): string
local getText
---@overload fun(value: integer): boolean
---@overload fun(value: string): number
local function convert(value) end
]]

---@async
local function check(code, expected)
    local ast = parse(source .. code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    local values, complete = vm:evaluateReturns(uri, returnRead(ast))
    assert(complete and values, code)
    lt.assertEquals(values.n, #expected, code)
    for index, view in ipairs(expected) do
        lt.assertEquals(ls.vm.viewValue(values[index]), view, code)
    end
end

check('return use(identity, text)', { 'string' })
check('return reverse(count, identity)', { 'integer' })
check('return fromInteger(identity)', { 'integer' })
check('return use(numberOnly, count)', { 'integer' })
check('return use(numberOnly, text)', { 'any' })
check('return use(array, count)', { 'integer[]' })
check('return map(identity, words)', { 'string[]' })
check('return map(array, words)', { 'string[][]' })
check('return fromStep(identity, getText)', { 'string' })
check('return use(convert, count)', { 'boolean' })
check('return use(convert, text)', { 'number' })
check('return use(convert, false)', { 'any' })
check('return use(identity, false)', { 'false' })
check('return use(identity, nil)', { 'nil' })

local dictionary = { 'string', 'integer' }
local list = { 'integer', 'string' }
local unknown = { 'any', 'any' }
for _, callback in ipairs {
    'fun(state: I, control: J): (K, V)',
    '(fun(state: I, control: J): (K, V)) | string',
    'Sequence | (fun(state: I, control: J): (K, V))',
} do
    local api = [[
---@class Sequence
---@overload fun(): any
local Sequence = {}
---@type fun<I, J, K, V>(step: ]] .. callback .. [[, state?: I, control?: J): (K, V)
local collect
---@generic S: table
---@param t S
---@return fun<K, V>(data: table<K, V>, index?: K): (K, V - nil)
---@return S
---@return nil
local function each(t) end
]]
    check(api .. 'return collect(iter, entries)', dictionary)
    check(api .. 'return collect(iter, entries, nil)', dictionary)
    check(api .. 'return collect(step, words, 0)', list)
    check(api .. 'return collect(each(entries))', dictionary)
    check(api .. 'local f, data, key = each(entries)\nreturn collect(f, data, key)', dictionary)
    check(api .. 'return collect(step, words, text)', unknown)
    check(api .. 'return collect(iter)', unknown)
end

check([[
---@alias Identity fun<T>(value: T): T
---@type Identity
local id
return use(id, text)
]], { 'string' })

local generators = [[
---@type fun<T>(cb: (fun(x: integer): T) | T): T
local make
---@type fun<T>(cb: (fun(x: integer): T) | any): T
local ambiguous
---@type fun<T>(cb: (fun(x: integer): T) | (fun(x: string): T)): T
local either
]]
check(generators .. 'return make(identity)', { 'integer' })
check(generators .. 'return make(array)', { 'integer[]' })
check(generators .. 'return make(convert)', { 'boolean' })
check(generators .. 'return ambiguous(identity)', { 'any' })
check(generators .. 'return either(identity)', { 'any' })

local composition = [[
---@type fun<T, U, R>(f: fun(x: T): U, g: fun(y: U): R, value: T): R
local compose
---@type fun<T, U, R>(g: fun(y: U): R, f: fun(x: T): U, value: T): R
local composeReverse
---@type fun<T>(value: T[]): T
local unbox
]]
check(composition .. 'return compose(identity, array, text)', { 'string[]' })
check(composition .. 'return composeReverse(array, identity, text)', { 'string[]' })
check(composition .. 'return compose(array, unbox, count)', { 'integer' })
check(composition .. 'return compose(convert, identity, text)', { 'number' })
check(composition .. 'return compose(identity, convert, count)', { 'boolean' })
check(composition .. 'return compose(array, numberOnly, count)', { 'any' })

check([[
---@type fun<T, U>(f: fun(x: T): U, g: fun(y: U): T): (T, U)
local cycle
return cycle(identity, identity)
]], unknown)

check([[
---@type fun<R>(cb: fun(value?: integer): R): R
local optional
return optional(identity)
]], { 'integer | nil' })

local mapped = composition .. [[
---@type fun<T, U, R>(f: fun(x: T): U, g: fun(y: U[]): R, value: T): R
local mapped
]]
check(mapped .. 'return mapped(identity, unbox, text)', { 'string' })
check(mapped .. 'return mapped(array, identity, text)', { 'string[][]' })

local transform = [[
---@overload fun<T: number>(x: T): T
---@overload fun<T: string>(x: T): T[]
local function transform(x) end
]]
check(transform .. 'return use(transform, count)', { 'integer' })
check(transform .. 'return use(transform, text)', { 'string[]' })
check(transform .. 'return use(transform, false)', { 'any' })

local aliases = [[
---@alias Mapper<T, U> fun(value: T): U
---@alias Reversed<X, Y> fun(value: Y): X
---@alias ArrayMapper<X, Y> fun(value: X[]): Y
---@type fun<X, T>(f: Mapper<X, T>, x: X): T
local apply
---@type fun<Y, U>(f: Reversed<Y, U>, x: U): Y
local reverseApply
---@type fun<T, U, R>(f: fun(x: T): U, g: ArrayMapper<U, R>, x: T): R
local chained
---@type fun<T, U, R>(f: fun(x: T): U, g: Mapper<U[], R>, x: T): R
local chainedArrays
]]
check(aliases .. 'return apply(identity, text)', { 'string' })
check(aliases .. 'return apply(array, count)', { 'integer[]' })
check(aliases .. 'return reverseApply(identity, text)', { 'string' })
check(aliases .. 'return chained(array, identity, text)', { 'string[][]' })
check(aliases .. 'return chainedArrays(array, identity, text)', { 'string[][]' })

---@async
local function checkReuse(body, expected)
    check('local function caller()\n' .. body .. '\nend\nreturn caller()', expected)
end

local reuse = [[
local function same(x) return x end
local function last(a, b) return (b) end
local function flip(a, b) return b, a end
---@type fun<A, B, R>(cb: fun(a: A, b: B): R, a: A, b: B): R
local both
---@type fun<A, B, R, S>(cb: fun(a: A, b: B): (R, S), a: A, b: B): (R, S)
local pair
---@type fun<R>(fn: fun(value?: integer): R): R
local maybe
]]
checkReuse(reuse .. [[
return use(same, text), reverse(count, same), map(same, words), use(same, false), use(same, nil)
]], { 'string', 'integer', 'string[]', 'false', 'nil' })
checkReuse(reuse .. [[
local copied = identity(same)
return use(copied, text), use(copied, count)
]], { 'string', 'integer' })
checkReuse(reuse .. [[
return both(last, count, text), both(last, text, false), both(last, text, count)
]], { 'string', 'false', 'integer' })
checkReuse(reuse .. [[
local a, b = pair(flip, count, text)
return a, b, pair(flip, text, count)
]], { 'string', 'integer', 'integer', 'string' })
checkReuse(reuse .. composition .. [[
return compose(same, same, text), composeReverse(same, same, count), maybe(same)
]], { 'string', 'integer', 'integer | nil' })
checkReuse(reuse .. generators .. [[
return make(same), ambiguous(same), either(same)
]], { 'integer', 'any', 'any' })
checkReuse(reuse .. [[
---@type fun<T, U>(f: fun(x: T): U, g: fun(y: U): T): (T, U)
local cycle
return cycle(same, same)
]], unknown)
checkReuse([[
---@param x any
local function explicit(x) return x end
return use(explicit, text), use(explicit, count)
]], unknown)
