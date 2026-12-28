local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'
local vm = ls.vm.create()

local function publish(uri, code)
    local ast = parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    return ast
end

---@async
local function expect(ast, expected)
    local node = returnRead(ast)
    for i, view in ipairs(expected) do
        local value, complete = vm:evaluate('use.lua', node)
        assert(complete, i)
        lt.assertEquals(ls.vm.viewValue(value, true), view, i)
        node = ast.next[node]
    end
end

---@async
local function check(code, expected)
    expect(publish('use.lua', code), expected)
end

check([[
---@class Box<T>
---@field data T
---@overload fun(value: T): Box<T>
---@overload fun(): Box<T>
local Box = {}
local alias = Box
local first = Box(1)
local second = alias('ok')
local empty = alias()
return first, second, empty, Box(false), first.data, second.data, empty.data
]], { 'Box<1>', "Box<'ok'>", 'Box<any>', 'Box<false>', '1', "'ok'", 'any' })

check([[
---@class Pair<T = string, U = T>
---@field other U
---@operator call(T): self
---@operator call(): self
local make = {}
return make(), make(false), make(2).other, make().other
]], { 'Pair<string, string>', 'Pair<false, false>', '2', 'string' })

check([[
---@class Only<T = string>
---@overload fun(value: T): self
local make = {}
return make(), make(nil), make(false)
]], { 'Only<string>', 'Only<nil>', 'Only<false>' })

check([[
---@class Shadow<T = number>
---@overload fun<T>(value: T): self
local make = {}
return make('abc')
]], { 'Shadow<number>' })

check([[
---@class Fixed<T>
---@overload fun(value: T): Fixed<T>
local make = {}
---@type Fixed<integer>
local fixed = make
local instance = make(7)
return fixed('x'), instance('y'), make('z')
]], { 'Fixed<integer>', 'Fixed<7>', "Fixed<'z'>" })

check([[
---@class Factory<T>
---@overload fun(callback: fun(): T): self
local make = {}
return make(function() return false end), make(function() return 4 end)
]], { 'Factory<false>', 'Factory<4>' })

publish('parent.lua', [[
---@class Parent<A, B>
---@overload fun(a: A, b: B): self
---@overload fun(): self
local parent = {}
---@class Single<V>
---@overload fun(value: V): self
---@overload fun(): self
local single = {}
]])
check([[
---@class Swap<X, Y = X>: Parent<Y, X>
local make = {}
---@class Same<T>: Parent<T, T>
local same = {}
---@class Partial<T>: Parent<string, T>
local partial = {}
return make(1, false), make(), same(1, 1), same(1, false), partial('test', 5)
]], { 'Swap<false, 1>', 'Swap<any, any>', 'Same<1>', 'Same<any>', 'Partial<5>' })

check([[
---@class Items<T = boolean>: Single<T[]>
local make = {}
---@type number[]
local list
local raw = { 'abc' }
return make({1, 2}), make(list), make(raw), make()
]], { 'Items<1 | 2>', 'Items<number>', "Items<'abc'>", 'Items<boolean>' })

check([[
---@class Base<K>: Single<K>
local base = {}
---@class Leaf<T = number>: Base<T>
local make = {}
return make(1), make('x'), make()
]], { 'Leaf<1>', "Leaf<'x'>", 'Leaf<number>' })

publish('middle.lua', [[
---@class Rows<V>: Single<V[]>
local rows = {}
---@class Limits<V: number>: Single<V>
local limits = {}
]])
check([[
---@class Matrix<T = string>: Rows<T[]>
local matrix = {}
---@class Limited<T = integer>: Limits<T>
local limited = {}
local values = {{1, 2}}
local row = {3}
row[1] = false
return matrix({{1}, {3}}), matrix(values), matrix({row}), limited(7), limited('bad')
]], { 'Matrix<1 | 3>', 'Matrix<1 | 2>', 'Matrix<string>', 'Limited<7>', 'Limited<integer>' })

local definition = [[
Registry = {}
---@class Data<T = boolean>
---@overload fun(value: T): Data<T>
---@overload fun(): Data<T>
Registry.make = {}
function Registry.make:method() end
]]
publish('factory.lua', definition)
local user = publish('use.lua', 'return Registry.make(), Registry.make(4)')
expect(user, { 'Data<boolean>', 'Data<4>' })
publish('factory.lua', definition:gsub('boolean', 'string'))
expect(user, { 'Data<string>', 'Data<4>' })

local shared = [[
---@class Builder<T = boolean>
---@overload fun(value: T): Builder<T>
---@overload fun(): Builder<T>
Build = {}
Make = Build
function Build.count() return 7 end
]]
publish('builder.lua', shared)
local consumer = publish('use.lua', [[
local alias = Make
return Make(1), alias('x'), Make(), Make.count()
]])
expect(consumer, { 'Builder<1>', "Builder<'x'>", 'Builder<boolean>', '7' })
publish('builder.lua', shared:gsub('boolean', 'string'))
expect(consumer, { 'Builder<1>', "Builder<'x'>", 'Builder<string>', '7' })

publish('builder.lua', shared .. [[
Make = {}
function Make.count() return 8 end
]])
local replaced = publish('use.lua', 'return Make, Make.count()')
local value, ready = vm:evaluate('use.lua', returnRead(replaced))
assert(ready)
lt.assertEquals(ls.vm.resolveCallable(vm, value), nil)
local count = assert(replaced.next[returnRead(replaced)])
lt.assertEquals(vm:evaluate('use.lua', count), 8)
publish('builder.lua', shared)
check('return Make(2)', { 'Builder<2>' })

publish('builder.lua', shared:gsub('Make = Build', [[
---@type { count: fun(): integer }
Make = Build]]))
local annotated = publish('use.lua', 'return Make')
local record, complete = vm:evaluate('use.lua', returnRead(annotated))
assert(complete and record)
lt.assertEquals(ls.vm.resolveCallable(vm, record), nil)
