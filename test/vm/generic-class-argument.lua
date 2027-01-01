local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'
local vm = test.newIndexVM()
local uri = 'generic-class-argument.lua'

local source = [[
---@class Box<T>
---@field value T
---@class Empty<T>
---@class Limited<T: number>
---@class Pair<A, B = A>
---@class Child<T>: Box<T>
---@class TextBox: Child<string>
---@class Other<T>
---@field value T
---@class Both: Box<string>, Box<integer>
---@alias Bucket<T> Box<T>
---@alias Reverse<X, Y> Pair<Y, X>
---@type Box<string>
local text
---@type Box<integer>
local count
---@type Empty<boolean>
local empty
---@type Limited<integer>
local limited
---@type Pair<integer, string>
local pair
---@type Pair<integer>
local same
---@type Child<boolean>
local child
---@type TextBox
local inherited
---@type Other<number>
local other
---@type Both
local both
---@type Bucket<false>
local bucket
---@type Box<integer[]>
local array
---@type Box<integer> | Box<string>
local mixed
---@type fun<T>(value: Box<T>): T
local read
---@type fun<T>(value: Empty<T>): T
local get
---@type fun<T>(value: Limited<T>): T
local unlimit
---@type fun<A, B>(value: Pair<A, B>): (B, A)
local flip
---@type fun<A, B>(value: Reverse<A, B>): (A, B)
local flipAlias
---@type fun<T>(value: Bucket<T>): T
local readAlias
---@type fun<T>(value: Box<T[]>): T
local first
---@type fun<T>(value: Box<T> | nil): T
local maybe
---@type fun<T>(value: Box<T>, fn: fun(item: T): boolean): T
local filter
---@type fun<T>(fn: fun(): Box<T>): T
local extract
---@type fun(): Box<string>
local provide
]]

---@async
local function check(code, expected)
    local ast = parse(source .. code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    local result, complete = vm:evaluateReturns(uri, returnRead(ast))
    assert(complete and result, code)
    lt.assertEquals(result.n, #expected, code)
    for i, view in ipairs(expected) do
        lt.assertEquals(ls.vm.viewValue(result[i]), view, code)
    end
end

check('return read(text)', { 'string' })
check('return read(count)', { 'integer' })
check('return get(empty)', { 'boolean' })
check('return unlimit(limited)', { 'integer' })
check('return read(child)', { 'boolean' })
check('return read(inherited)', { 'string' })
check('return read(both)', { 'string' })
check('return read(bucket)', { 'false' })
check('return readAlias(count)', { 'integer' })
check('return readAlias(inherited)', { 'string' })
check('return readAlias(bucket)', { 'false' })
check('return flip(pair)', { 'string', 'integer' })
check('return flip(same)', { 'integer', 'integer' })
check('return flipAlias(pair)', { 'string', 'integer' })
check('return first(array)', { 'integer' })
check('return maybe(count)', { 'integer' })
check('return maybe(nil)', { 'any' })
check('return read(other)', { 'any' })
check('return read(mixed)', { 'integer | string' })
check('return filter(text, function(item) return item ~= nil end)', { 'string' })
check('return extract(provide)', { 'string' })

for _, expression in ipairs { 'read(TextChild)', 'read(alias)', 'readAlias(alias)' } do
    check([[
---@class TextChild: Child<string>
local TextChild = {}
local alias = TextChild
return ]] .. expression, { 'string' })
end

for _, case in ipairs { { 'original', 'integer' }, { 'Count', 'any' }, { '{}', 'any' } } do
    check([[
---@class Count: Empty<integer>
local Count = {}
local original = Count
Count = {}
return get(]] .. case[1] .. ')', { case[2] })
end

check([[
---@class Flag: Empty<false>
local Flag = {}
return get(Flag)
]], { 'false' })

check([[
---@class Different: Other<false>
local Different = {}
return get(Different)
]], { 'any' })

check([[
---@class IntegerComponent: Empty<integer>
local IntegerComponent = {}
---@class TextComponent: Empty<string>
local TextComponent = {}
---@type boolean
local flag
local choice = flag and IntegerComponent or TextComponent
return get(choice)
]], { 'integer | string' })

check([[
---@class IntegerComponent: Empty<integer>
local IntegerComponent = {}
---@type boolean
local flag
local choice = flag and IntegerComponent or {}
return get(choice)
]], { 'any' })

check([[
---@class Map<K, V>
---@field [K] V
---@type fun<K, V>(map: Map<K, V>): (K, V)
local unpackMap
---@type Map<string, false>
local map
return unpackMap(map)
]], { 'string', 'false' })

check([[
---@class List<T>
---@class Array<T>: List<T>
---@type fun<T>(list: List<T>): Array<T>
local copy
---@type List<integer>
local initial
return copy(copy(initial))
]], { 'Array<integer>' })

check([[
---@type Box<nil>
local box
return read(box)
]], { 'nil' })

check([[
---@type Box<string> | Other<string>
local source
return read(source)
]], { 'any' })

check([[
---@class Nested<T>: Pair<Box<T>, T[]>
---@type Nested<integer>
local nested
---@type fun<A, B>(value: Pair<Box<A>, B[]>): (A, B)
local unpackPair
return unpackPair(nested)
]], { 'integer', 'integer' })

local types = 'generic-class-types.lua'
local use = parse(source .. [[
---@type Updated
local instance
return read(instance)
]])
lt.assertEquals(#use.errors, 0)
vm:publish(uri, use)
for _, item in ipairs { 'integer', 'string', 'integer' } do
    local declaration = parse('---@class Updated: Box<{}>' % { item })
    lt.assertEquals(#declaration.errors, 0)
    vm:publish(types, declaration)
    local values, complete = vm:evaluateReturns(uri, returnRead(use))
    assert(complete and values)
    lt.assertEquals(ls.vm.viewValue(values[1]), item)
end

local compare = [[
---@type fun<T>(item: T, data: Box<T>): T
local find
---@type fun<T>(data: Box<T>, item: T): T
local reversed
]]
check(compare .. "return find('a', count)", { 'any' })
check(compare .. "return reversed(count, 'a')", { 'any' })
check(compare .. 'return find(1, count)', { 'integer' })
check(compare .. "return reversed(text, 'a')", { 'string' })

local repeated = [[
---@type string
local key
---@generic T
---@param item T
---@param ... Box<T>
---@return T
local function tail(item, ...) end
---@type fun<T>(data: Box<T>, ...: T): T
local head
]]
check(repeated .. 'return tail(key, count)', { 'string' })
check(repeated .. 'return head(count, key, key)', { 'integer' })

local constrained = [[
---@class StringBox: Box<string>
local StringBox = { extra = 123 }
---@class NumberBox: Box<integer>
local NumberBox = { extra = 456 }
---@alias TextConstraint Box<string>
---@generic T: TextConstraint
---@param box T
---@return T
local function keep(box) end
local original = StringBox
StringBox = { extra = false }
---@type fun<U>(value: U): U
local identity
]]
check(constrained .. 'return identity(keep(original).extra)', { '123' })
check(constrained .. 'return keep(StringBox)', { 'TextConstraint' })
check(constrained .. 'return keep(NumberBox)', { 'TextConstraint' })
