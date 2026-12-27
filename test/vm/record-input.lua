local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'
local vm = ls.vm.create()

local function publish(uri, text)
    local ast = parse(text)
    lt.assertEquals(#ast.errors, 0, text)
    vm:publish(uri, ast)
    return ast
end

local prefix = [[
---@generic T
---@param input {value:T}
---@return T
local function get(input) end
---@alias Item<T> {value:T}
---@generic T
---@param input Item<T>
---@return T
local function fromAlias(input) end
---@generic T
---@param input {nested:{value:T}}
---@return T
local function nested(input) end
]]

---@async
local function check(text, expected)
    local ast = publish('read.lua', prefix .. text)
    local node = returnRead(ast)
    for index, view in ipairs(expected) do
        local value, complete = vm:evaluate('read.lua', node)
        lt.assertEquals(complete, true, text)
        lt.assertEquals(ls.vm.viewValue(value, true), view, index)
        node = ast.next[node]
    end
end

check([[
local t = {}
local alias = t
t.value = false
local first = get(alias)
alias['value'] = 'new'
local second = fromAlias(t)
t.value = nil
local third = get(t)
t.value = 9
return first, second, third, get(t)
]], { 'false', "'new'", 'any', '9' })

check([[
---@type {value:boolean}
local typed = {value=false}
local t = {value=1, value=2}
local first = get(t)
t = {value=3}
return get(typed), first, get((t)), get({value=false})
]], { 'boolean', '2', '3', 'false' })

check([[
---@type boolean
local flag
local t = {}
local alias = t
if flag then t.value = 5 else t.value = 8 end
local both = get(alias)
local single = {}
if flag then single.value = 4 end
return both, get(single)
]], { '5 | 8', '4 | nil' })

check([[
---@type string
local key
local t = {value=4}
local first = get(t)
t[key] = 'unknown'
local other = {value=3}
local function mutate() other.value = 5 end
mutate()
return first, get(t), get(other)
]], { '4', 'any', 'any' })

check([[
local child = {value=1}
local t = {nested=child}
local first = nested(t)
child.value = false
local second = nested({nested=child})
t.nested.value = 3
local cyclic = {}
cyclic.nested = cyclic
cyclic.value = 4
return first, second, nested(t), nested({nested={value='ok'}}), nested(cyclic)
]], { '1', 'false', '3', "'ok'", '4' })

check([[
---@generic T
---@param input {data:T[]}
---@return T
local function element(input) end
local t = {data={1, 2}}
t.data[1] = 'x'
local shared = {nested={value=3}}
local ref = shared.nested
local function update() ref.value = 5 end
update()
return element(t), element({data={false}}), nested(shared)
]], { "'x' | 2", 'false', 'any' })

check([[
---@class Object
---@class Actor: Object
---@field id integer
---@generic T: Object, P
---@param class {init:fun(self:T, ...:P)}
---@param ... P
---@return T
local function make(class, ...) end
---@param self Actor
---@param n integer
local function start(self, n) end
local class = {init=start}
local other = {}
other.init = start
return make(class, 1), make(other, 2).id
]], { 'Actor', 'integer' })

check([[
---@class Bin<T>
---@overload fun(input:{value:T}): Bin<T>
local bin = {}
---@class Parent<U>
---@overload fun(input:U): self
local parent = {}
---@class Child<V>: Parent<{value:V}>
local child = {}
local t = {}
t.value = 7
return bin(t), child(t)
]], { 'Bin<7>', 'Child<7>' })

check([[
---@overload fun(t:{other:number}):number
---@overload fun(t:{nested:{value:integer}}):integer
---@overload fun(t:{nested:{value:string}}):string
local function choose(t) end
local t = {nested={value=1}}
local first = choose(t)
t.nested.value = 'x'
local child = {value='a'}
child.value = 6
return first, choose(t), choose({nested=child})
]], { 'integer', 'string', 'integer' })

check([[
local t = {nested={value=3}}
t.value = 'outer'
local first = nested(t)
local alias = t.nested
alias.value = 4
t.value = 'other'
local shared = {nested={value=6}}
local function change() shared['nested'].value = 5 end
change()
return first, nested(t), nested(shared)
]], { '3', '4', 'any' })

publish('factory.lua', [[
function makeItem()
    local t = {value='old'}
    t.value = 42
    return t
end
function makeBoth()
    local t = {nested={}}
    t.nested.value = 3
    local other = {}
    other.value = false
    return t, other
end
]])
check([[
local function forward() return makeItem() end
---@generic T,U
---@param a {nested:{value:T}}
---@param b {value:U}
---@return T,U
local function pair(a,b) end
local first = makeItem()
first.value = 'local'
local second = forward()
local a, b = pair(makeBoth())
return get(first), get(second), get(makeItem()), get((makeItem)()), a, b
]], { "'local'", '42', '42', '42', '3', 'false' })

check([[
local function make() return { child={value='old'} } end
local function many() return {}, make() end
local _, t = many()
local alias = t.child
if a then alias.value=1 else t.child.value=2 end
local first = get(t.child)
local second = get(alias)
t.child.value = false
return first, second, get(t.child), get(alias), get({value=false})
]], { '1 | 2', '1 | 2', 'false', 'false', 'false' })

check([[
local t = {left={value=1}, right={value=2}}
local alias = t.left
local function update() t.left.value = false end
update()
return get(t.left), get(alias), get(t.right)
]], { 'any', 'any', '2' })
