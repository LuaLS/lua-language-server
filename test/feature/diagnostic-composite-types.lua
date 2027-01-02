local param = 'type-param-mismatch'
local assign = 'type-assign-mismatch'
local returns = 'type-return-mismatch'
local inject = 'type-inject-field'
local undefined = 'type-undefined-field'

---@async
---@param text string
---@param codes string[]
---@param config? table<string, any>
local function check(text, codes, config)
    TEST_FRAME(text, function (marks, uri)
        local expected, found = {}, {}
        lt.assertEquals(#marks['?'], #codes, text)
        for i, mark in ipairs(marks['?']) do
            expected[i] = { codes[i], mark[1], mark[2] }
        end
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code == param or d.code == assign or d.code == returns or d.code == inject or d.code == undefined then
                found[#found+1] = { d.code, d.start, d.finish }
            end
        end
        table.sort(found, function (a, b) return a[2] < b[2] end)
        lt.assertEquals(found, expected, text)
    end, config)
end

check([[
---@class Base
local Base = {}
---@return self
function Base:reset() return self end
---@class Child: Base
local Child = {}
---@param n integer
function Child:move(n) end
---@type Child
local child
child:reset():move(1)
child:reset():move(<?false?>)
child.reset(child):move(<?'x'?>)
]], { param, param })

check([[
---@generic K, V
---@param data table<K, V>
---@return V
local function value(data) end
local items = { score = 42 }
---@type boolean
local flag = <?value(items)?>
---@generic T, R
---@param cb fun(x: T): R
---@param data T[]
---@return R[]
local function map(cb, data) end
---@type integer[]
local numbers
---@type string
local text = <?map(function(x) return x end, numbers)[1]?>
---@generic T
---@param data T[] | (fun(): T)
---@return T
local function read(data) end
---@type string
local bad = <?read(numbers)?>
]], { assign, assign, assign })

check([[
---@param names string[]
local function consume(names) end
consume({ 'ok' })
consume(<?'one'?>)
---@type string[]
local names = <?42?>
---@type string[]
local items = { 'ok', <?false?> }
---@param obj { names: string[] }
local function update(obj)
    obj.names = { 'ok' }
    obj.names = <?true?>
end
---@return string[]
local function read(ok)
    if ok then return { 'ok' } end
    return <?'bad'?>
end
]], { param, assign, assign, assign, returns })

check([[
---@generic T
---@param fn fun(val: T): boolean
---@param data T[]
local function filter(fn, data) end
---@param val string
---@return boolean
local function nonempty(val) return val ~= '' end
---@param val integer
---@return boolean
local function positive(val) return val > 0 end
---@type integer[]
local numbers = { 1, 2 }
filter(<?42?>, numbers)
filter(<?nonempty?>, numbers)
filter(<?nonempty?>, { 1, 2 })
filter(positive, numbers)
filter(positive, { 1, 2 })
filter(nonempty, { 'ok' })

---@generic K, V
---@param data table<K, V>
local function visit(data) end
visit({ key = 1 })
visit(<?false?>)

---@generic T
---@param list T[]
---@param item T
local function append(list, item) end
local labels = { 'old' }
append(labels, 'new')
append(<?false?>, 'new')
]], { param, param, param, param, param })

check([=[
---@type fun<T: integer[]>(...T): ...T
local function forward(...) end
forward(1, 2)
forward(1, <?'wrong'?>)
]=], { param })

check([=[
---@generic ...R: number[]
---@overload fun(...R): (...R)
local function forward(...) end
forward({ 1 }, { 2 })
forward(<?1?>)
]=], { param })

check([=[
---@generic T
---@param rows T[][]
---@return T[]
local function flatten(rows) end
---@type string
local good = flatten({ { 'abc' } })[1]
---@type boolean
local bad = <?flatten({ { 'abc' } })[1]?>
]=], { assign })

check([[
---@type { huge: number }
local math
---@enum Depth
local depth = { Front = math.huge, Back = -200 }
---@param value Depth
local function set(value) end
set(depth.Front)
set(depth.Back)
set(-200)
set(<?true?>)
set(<?'back'?>)
---@param obj { depth: Depth | number }
local function update(obj)
    obj.depth = depth.Front
    obj.depth = 42
    obj.depth = <?false?>
    obj.depth = <?'front'?>
end
]], { param, param, assign, assign })

check([[
---@generic T
---@overload fun(list: T[], value: T)
---@param list T[]
---@param pos integer
---@param value T
---@writes list[]: T
local function push(list, pos, value) end
---@alias Names string[]
---@type Names
local names = {}
local alias = names
push(names, <?123?>)
push(alias, 1, <?false?>)
---@type string|integer
local mixed
push(names, <?mixed?>)
push(names, 'ok')
push(alias, 1, 'ok')
---@class MoreNames: string[]
---@type MoreNames
local more
push(more, <?123?>)
local items = {}
push(items, 'first')
push(items, 2)
local initial = { 'a' }
push(initial, 'b')
push(initial, 3)
---@generic T
---@param list T[]
---@param value T
local function compare(list, value) end
compare(names, 123)
---@type any
local unknown
push(names, unknown)
---@type string[]~
local guessed
push(guessed, 1)
]], { param, param, param, param })

check([[
---@generic T
---@overload fun(list: string[], count: integer)
---@param list T[]
---@param value T
---@writes list[]: T
local function append(list, value) end
---@type string[]
local names
append(names, 42)
append(names, 'abc')
append(names, <?false?>)
]], { param })

check([[
---@generic T: number
---@param list T[]
---@param value T
---@writes list[]: T
local function push(list, value) end
---@type integer[]
local list
push(list, 1)
push(list, <?1.5?>)
push(list, <?'str'?>)
]], { param, param })

check([[
---@class Entry
local entry
---@type Entry[]
local entries
---@param items Entry[]
---@return Entry
local function take(items)
    items = <?entry?>
    return <?entries?>
end
take(<?entry?>)
]], { assign, returns, param })

check([[
---@class Element
local Element = {}
---@class Other
local Other = {}
---@type Element[]
local values = { Element, <?Other?> }
values = <?Element?>
values = <?Other?>
]], { assign, assign, assign })

check([[
---@param items number[]
local function take(items) end
local dict = { a = 'a' }
---@type number[]
local list = <?dict?>
take(<?{ a = 1 }?>)
take(<?dict?>)
---@type { id: integer }
local rec
take(<?rec?>)
---@type { [string]: integer }
local byName
take(<?byName?>)
---@type { [integer]: string }
local wrong
take(<?wrong?>)
---@type { [integer]: number }
local index
take(index)
take({})
take({ 1, label = 'x' })
take({ [2] = 1, label = 'x' })
take({ <?'oops'?>, label = 'x' })
---@type table
local broad
take(broad)
---@type any
local unknown
take(unknown)
]], { assign, param, param, param, param, param, param })

check([[
---@class Vec<T>: T[]
---@field name string
---@class Points: Vec<integer>
---@class Named
---@field name string
---@class Indexed
---@field [integer] number
---@type Points, Vec<string>, Named, Indexed
local points, labels, named, indexed
---@param items number[]
local function take(items) end
take(points)
take(<?labels?>)
take(<?named?>)
take(indexed)
---@type MissingBase
local missing
take(missing)
]], { param, param })

check([[
---@alias Numbers number[]
---@param items? Numbers
local function take(items)
    items = nil
    items = <?{ label = 'name' }?>
end
local mixed = { label = 'name' }
take(<?mixed?>)
mixed[1] = 1
take(mixed)
mixed[1] = 'bad'
take(<?mixed?>)
local appended = { name = 'list' }
appended[#appended + 1] = 1
take(appended)
local built = {}
built.name = 'record'
take(<?built?>)
---@type { [0]: integer }
local zero
take(<?zero?>)
take(<?{ [0] = 2 }?>)
]], { assign, param, param, param, param, param })

check([[
---@param items number[]
local function take(items) end
---@param ok boolean
---@param value number?
local function run(ok, value)
    local list = {}
    if ok then list[1] = 1 end
    take(list)
    local wrong = {}
    if ok then wrong[1] = 'bad' end
    take(<?wrong?>)
    local optional = {}
    optional[1] = value
    take(<?optional?>)
end
]], { param, param })

check([[
---@alias Point [integer, integer]
---@param p Point
local function take(p)
    p = { 1, 2, <?3?> }
end
take(<?{ 1 }?>)
take({ 1, 2 })
take({ 1, 2, <?3?> })
take({ 1, 2, <?label?> = 'x' })
take({ 1, 2, [<?5?>] = 5 })
local existing = { 1, 2, 3 }
take(<?existing?>)
local built = { 1, 2 }
take(built)
built[3] = 3
take(<?built?>)
---@type [integer, integer, integer]
local longer
take(<?longer?>)
---@type integer[]
local unknown
take(unknown)
---@return Point
local function make() return { 1, 2, <?3?> } end
]], { assign, param, param, param, param, param, param, param, returns })

check([[
---@alias Point [integer, integer]
---@alias Named Point & { name: string }
---@type Named
local good = { 1, 2, name = 'ok' }
---@type Named
local wrong = { 1, 2, name = <?false?> }
---@type Named
local extra = { 1, 2, name = 'ok', <?other?> = 42 }
---@type Named
local missing = <?{ 1, 2 }?>
---@type Point
local plain = <?good?>
---@type Point
local named = { 1, 2, <?name?> = 'bad' }
---@type Point
local long = { 1, 2, <?3?> }
---@type Point
local zero = { 1, 2, [<?0?>] = 3 }
]], { assign, assign, assign, assign, assign, assign, assign })

check([[
---@alias Point [integer, integer]
---@type Point
local pair = { 1, 2 }
local alias = pair
alias[<?3?>] = 3
alias.<?name?> = 'bad'
pair[<?#pair + 1?>] = 3
pair[1] = <?'wrong'?>
pair[2] = <?nil?>
pair[2] = 3
local a = pair[<?0?>]
local b = pair[<?-1?>]
local c = pair[<?3?>]
local d = pair.<?name?>
---@type integer
local i
local ok = pair[i]
pair[i] = 4
---@type Point & { label: string }
local tagged
tagged.label = 'x'
local label = tagged.label
tagged.<?other?> = 4
---@type [integer, string?]
local optional
optional[2] = nil
local list = { 1, 2 }
list[#list + 1] = 3
list.name = 'ok'
]], { inject, inject, inject, assign, assign, undefined, undefined, undefined, undefined, inject })

check([[
---@param list integer[]
---@writes list[]: integer
local function push(list) end
---@type [integer, integer]
local point = { 1, 2 }
push(<?point?>)
---@param list integer[]
local function inspect(list) end
inspect(point)
local list = { 1, 2 }
push(list)
]], { param })

check([[
---@type [integer, integer] | [integer, integer, integer]
local point
local third = point[3]
local fourth = point[<?4?>]
point[<?4?>] = 1
local extra = point.<?extra?>
---@type [integer, integer?]
local holes = { 1 }
holes[#holes + 1] = 2
---@param pos [integer, integer]?
local function read(pos)
    local a = pos?[<?3?>]
    local b = pos?.<?extra?>
    local c = pos?[1]
end
]], { undefined, inject, undefined, undefined, undefined }, {
    ['Lua.runtime.nonstandardSymbol'] = { '?.', '?[' },
})

check([[
---@overload fun(point: [integer, integer], mode: string)
---@param list integer[]
---@param mode integer
---@writes list[]: integer
local function append(list, mode) end
---@type [integer, integer]
local point
append(point, 'inspect')
local other = {}
---@param t any
function other.insert(t, v) end
other.insert(point, 3)
point[<?0?>] = 3
]], { inject })
