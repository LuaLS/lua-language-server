local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'
local vm = test.newIndexVM()
local uri = 'generic-nested-index.lua'

---@async
local function check(shape, code, key, value)
    local source = [[
---@generic K, V
---@param t ]] .. shape .. [[

---@return K, V
local function read(t) end
]] .. code
    local ast = parse(source)
    lt.assertEquals(#ast.errors, 0, source)
    vm:publish(uri, ast)
    local node = returnRead(ast)
    if ast.next[node] then
        for _, expected in ipairs { key, value } do
            local result, ready = vm:evaluate(uri, node)
            lt.assertEquals(ready, true, source)
            lt.assertEquals(ls.vm.viewValue(result), expected, source)
            node = ast.next[node]
        end
        return
    end
    local pack, ready = vm:evaluateReturns(uri, node)
    assert(ready and pack)
    lt.assertEquals(pack.n, 2, source)
    lt.assertEquals(ls.vm.viewValue(pack[1]), key, source)
    lt.assertEquals(ls.vm.viewValue(pack[2]), value, source)
end

for _, dictionary in ipairs { '{ [K]: V }', 'table<K, V>' } do
    local rows = dictionary .. '[]'
    check(rows, 'return read({{x = 1}, {y = 2}})', '"x" | "y"', '1 | 2')
    check(rows, 'return read({{}, {x = false}})', '"x"', 'false')
    check(rows, [[
local t = {{x = 1}, {y = 2}}
t[1].x = 3
t[2].y = 4
return read(t)
]], '"x" | "y"', '3 | 4')
    check(rows, [[
local t = {{x = 1}}
t[1].y = false
return read(t)
]], '"x" | "y"', '1 | false')
    check(rows, [[
local t = {{x = 1}, {y = 2}}
local function edit() t[1].x = false end
return read(t)
]], 'any', 'any')
    check(rows, [[
local t = {{x = 1}}
---@type string
local key
t[1][key] = 2
return read(t)
]], 'any', 'any')
    check(rows, [[
---@type table<string, boolean>[]
local t
return read(t)
]], 'string', 'boolean')
end

for _, lists in ipairs { '{ [K]: V[] }', 'table<K, V[]>' } do
    check(lists, 'return read({x = {1, 2}})', '"x"', '1 | 2')
    check(lists, 'return read({x = {1}, y = {false}})', '"x" | "y"', '1 | false')
    check(lists, 'return read({x = {}, y = {}})', '"x" | "y"', 'any')
    check(lists, [[
local t = {x = {1}}
t.x[1] = 2
t.x[2] = 3
return read(t)
]], '"x"', '2 | 3')
    check(lists, [[
local t = {x = {1}}
local function edit() t.x[1] = 2 end
return read(t)
]], '"x"', 'any')
    check(lists, [[
local t = {x = {1}, y = {2}}
---@type integer
local key
t.x[key] = 3
return read(t)
]], '"x" | "y"', 'any')
    check(lists, [[
---@type table<string, integer[]>
local t
return read(t)
]], 'string', 'integer')
end

check('{ [K]: V }[]', [[
local t = {{x = 1}}
local k, v = read(t)
t[1].x = 2
return k, v
]], '"x"', '1')
check('{ [K]: V[] }', [[
local t = {x = {1}}
local k, v = read(t)
t.x[1] = 2
return k, v
]], '"x"', '1')

check('table<K, V[]>', [[
local row = {1}
row[2] = 2
return read({x = row})
]], '"x"', '1 | 2')
check('table<K, V>[]', [[
local row = {x = 1}
row.y = false
return read({row})
]], '"x" | "y"', '1 | false')
check('table<K, V>[]', [[
local t = {{x = 1}}
local a = t[1]
a.x = false
return read(t)
]], '"x"', 'false')
check('table<K, V[]>', [[
local t = {x = {1}}
local a = t.x
local function edit() a[1] = 2 end
return read(t)
]], '"x"', 'any')

check('{ [K]: V }[]', 'return read({[1] = {x = 1}})', '"x"', '1')
check('{ [K]: V[] }', 'return read({["a"] = {1, false}})', '"a"', '1 | false')
check('{ [string]: V[] }', 'return read({x = {1}, [2] = {false}})', 'any', '1')
check('{ [string]: V }[]', 'return read({{x = 1}, {[2] = false}})', 'any', '1')

check('{ [K]: V }[]', [[
local t = {{x = 1}}
t[1] = {y = 2}
return read(t)
]], '"y"', '2')
check('{ [K]: V[] }', [[
local t = {x = {1}}
t.y = {false}
return read(t)
]], '"x" | "y"', '1 | false')
check('{ [K]: V[] }', [[
local t = {x = {1}}
---@type string
local name
t[name] = {false}
return read(t)
]], 'any', 'any')
check('{ [K]: V }[]', [[
local t = {{x = 1}}
---@type integer
local n
t[n] = {y = false}
return read(t)
]], 'any', 'any')
check('{ [K]: V[] }', [[
---@type boolean[]
local flags
return read({x = flags, y = {1}})
]], '"x" | "y"', 'boolean | 1')
check('{ [K]: V }[]', [[
---@class Scores
---@field [string] integer
---@type Scores
local scores
return read({scores})
]], 'string', 'integer')
check('{ [K]: V[] }', 'return read({x = {[1] = 1, [3] = 3}})', '"x"', '1 | 3 | nil')

local declarations = [[
---@class Pair<K, V>
---@field key K
---@field value V
---@type fun<T>(t: T): Pair<string, T>
local box
---@class Rows
---@overload fun<K, V>(t: { [K]: V }[]): Pair<K, V>
---@overload fun<K, V>(t: { [K]: V }): never
local rows = {}
---@class Lists
---@overload fun<K, V>(t: Pair<K, V>): Pair<K, V>
---@overload fun<K, V>(t: { [K]: V[] }): Pair<K, V>
local lists = {}
]]

---@async
local function result(code, expected)
    local ast = parse(declarations .. code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    local value, ready = vm:evaluate(uri, returnRead(ast))
    lt.assertEquals(ready, expected ~= nil, code)
    if ready then lt.assertEquals(ls.vm.viewValue(value), expected, code) end
end

result('return box({[3] = 1}).value[3]', '1')
result('return box({[false] = 2}).value[false]', '2')
result('return box({[-2] = 3}).value[-2]', '3')
result('return box({[1.5] = 4}).value[1.5]', '4')
result('return box({{[30000000] = 5}}).value[1][30000000]', '5')
result('return box({6, 7}).value[2]', '7')
result('return rows{{[3] = 8}}', 'Pair<3, 8>')
result('return lists{[3] = {9}}', 'Pair<3, 9>')
result('return lists{[true] = {10}}', 'Pair<true, 10>')
result([[
local t = { [3] = 1 }
t[3] = false
local b = box(t)
t[3] = 2
return b.value[3]
]], 'false')
result([[
local t = { [3] = 1 }
local function edit() t[3] = false end
return box(t).value[3]
]], nil)
result([[
local t = { [3] = 1 }
---@type integer
local key
t[key] = false
return box(t).value[3]
]], nil)
