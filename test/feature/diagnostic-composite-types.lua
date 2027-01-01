local param = 'type-param-mismatch'
local assign = 'type-assign-mismatch'
local returns = 'type-return-mismatch'

---@async
---@param text string
---@param codes string[]
local function check(text, codes)
    TEST_FRAME(text, function (marks, uri)
        local expected, found = {}, {}
        lt.assertEquals(#marks['?'], #codes, text)
        for i, mark in ipairs(marks['?']) do
            expected[i] = { codes[i], mark[1], mark[2] }
        end
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code == param or d.code == assign or d.code == returns then
                found[#found+1] = { d.code, d.start, d.finish }
            end
        end
        table.sort(found, function (a, b) return a[2] < b[2] end)
        lt.assertEquals(found, expected, text)
    end)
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
