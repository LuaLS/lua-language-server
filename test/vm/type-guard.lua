local parser = require 'parser'

local types = [[
---@class Unit
---@field attack? fun(self: Unit)
local Unit = {}
---@class Hero: Unit
local Hero = {}
function Hero:attack() end
---@class Knight: Hero
---@class Pet: Unit

---@overload fun(self: Hero): true
---@overload fun(self: Unit): false
function Unit:isHero() end
---@overload fun(self: Hero): 'hero'
---@overload fun(self: Pet): 'pet'
function Unit:kind() end
---@overload fun(value: Hero): true
---@overload fun(value: Pet): false
local function isHero(value) end
]]

---@async
local function check(source, expected, returnedName, options)
    local vm = ls.vm.create()
    local ast = parser.parse(types .. source, options)
    lt.assertEquals(#ast.errors, 0, source)
    vm:publish('guard', ast)
    local found = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' and ast.first[node]
        and (not returnedName or ast.data[ast.first[node]] == returnedName) then
            local value, complete = vm:evaluate('guard', ast.first[node])
            lt.assertEquals(complete, true, source)
            local members = ls.vm.asUnion(value) or { value, n = 1 }
            local names = {}
            for index = 1, members.n do
                names[index] = ls.vm.viewValue(members[index])
            end
            table.sort(names)
            found[#found+1] = table.concat(names, ' | ')
        end
    end
    lt.assertEquals(found, expected, source)
end

do
    local guard = [[
---@overload fun(value: string): 'text'
---@overload fun(value: table): 'object'
---@overload fun(value: nil): 'empty'
local function kind(value) end
---@narrow condition
local function check(message, condition) end
local function normal(message, condition) end
---@param x table | string | nil
local function run(x)
]]
    ---@async
    local function after(code, expected)
        check(guard .. code .. '\nreturn x\nend', { expected })
    end
    local original = 'nil | string | table'
    after("check(nil, kind(x) == 'object')", 'table')
    after([[
---@class CallableCheck
---@overload $check
local verify = {}
verify(nil, kind(x) == 'object')
]], 'table')
    after([[
---@class MixedCheck
---@overload $check
---@overload $normal
local verify = {}
verify(nil, kind(x) == 'object')
]], original)
    after("check(nil, 'text' == kind(x))", 'string')
    after("check(nil, kind(x) ~= 'empty')", 'string | table')
    after("check(nil, true and (kind(x) == 'object'))", 'table')
    after("check(nil, kind(x) == 'object' or other)", original)
    after("normal(nil, kind(x) == 'object')", original)
    after("check(kind(x) == 'object', true)", original)
    after("if other then check(nil, kind(x) == 'object') end", original)
    after("x = nil", 'nil')
    after("check(nil, kind(x) == 'object') x = nil", 'nil')
    after("check(nil, kind(x) == 'object') local function clear() x = nil end", original)
    after("local check = normal check(nil, kind(x) == 'object')", original)
    ---@async
    local function fieldAfter(code, expected)
        check(guard .. [[
    local box = { value = x }
    check(nil, kind(box.value) == 'object')
]] .. code .. '\nreturn box.value\nend', { expected })
    end
    fieldAfter('', 'table')
    fieldAfter('box.value = nil', 'nil')
    fieldAfter('box = { value = false }', 'false')
    check([[
---@narrow condition
local function ensure(condition) end
---@param unit Unit
local function incomplete(unit)
    ensure(isHero(unit))
    return unit
end
---@param unit Hero | Pet
local function covered(unit)
    ensure(isHero(unit))
    return unit
end
---@param unit Unit
local function method(unit)
    ensure(unit:isHero())
    return unit
end
]], { 'Unit', 'Hero', 'Hero' })
end

check([[
---@overload fun(value: string): 'text'
---@overload fun(value: table): 'object'
local function kind(value) end
---@param s string
local function explicit(s)
    if kind(s) == 'object' then return s end
    return s
end
---@generic T
---@param name `T`
local function fromName(name)
    if kind(name) == 'object' then return name end
    return name
end
---@param value string | Hero
local function mixed(value)
    if kind(value) == 'object' then return value end
    return value
end
local function variables()
    ---@type string
    local text = 'hi'
    if kind(text) == 'object' then return text end
    local inferred = 'hi'
    if kind(inferred) == 'object' then return inferred end
end
]], { 'never', 'string', 'never', 'string', 'Hero', 'string', 'never', '"hi"' })

check([[
---@class BigNumber
---@field [1] number
---@class Handle: userdata
---@class File: Handle
---@class Callable: table
---@overload fun(): number
local Callable = {}
---@overload fun(value: table): 'object'
---@overload fun(value: userdata): 'handle'
---@overload fun(value: function): 'fn'
---@overload fun(value: number): 'num'
---@overload fun(value: string): 'text'
local function kind(value) end
---@param key number | string | BigNumber
local function parse(key)
    if kind(key) == 'object' then return key end
    if kind(key) == 'text' then return key end
    return key
end
---@param x Callable | File | function
local function inspect(x)
    if kind(x) == 'fn' then return x end
    if kind(x) ~= 'object' then return x end
    return x
end
---@param x BigNumber
local function object(x)
    if kind(x) == 'fn' then return x end
    return x
end
]], { 'BigNumber', 'string', 'number', 'function', 'File', 'Callable', 'never', 'BigNumber' })

check([[
---@overload fun(value: string): 'text'
---@overload fun(value: table): 'object'
local function kind(value) end
---@class Box
---@field name string
---@param box Box
---@param record { name: string }
local function fields(box, record)
    if kind(box.name) == 'object' then return box.name end
    if kind(record.name) == 'object' then return record.name end
    local obj = { name = 'hi' }
    if kind(obj.name) == 'object' then return obj.name end
end
---@generic T
---@param name `T`
---@param unit Unit?
local function new(name, unit)
    local class = unit
    if not class then
        if kind(name) == 'object' then
            class = name
        else
            return name
        end
    end
    return class
end
]], { 'never', 'never', '"hi"', 'string', 'Unit' })

check([[
---@overload fun(v: number): 'num'
---@overload fun(v: string): 'text'
local function classify(v) end
---@param value any
local function test(value)
    if classify(value) ~= 'num' then return value end
    return value
end
]], { 'any', 'number' })

check([[
---@overload fun(value: string): 'text'
---@overload fun(value: table): 'object'
local function kind(value) end
---@class Message
---@field body Hero
---@field mixed Hero | string
---@param msg Message
local function handle(msg)
    local body = msg.body
    if kind(body) ~= 'text' then return end
    return body
end
---@param msg Message
local function chain(msg)
    local first = msg['body']
    local copy = (first)
    if kind(copy) == 'text' then return copy end
    return copy
end
---@param msg Message
local function mixed(msg)
    local body = msg.mixed
    if kind(body) ~= 'text' then return body end
    return body
end
---@param msg Message
local function overwritten(msg)
    local body = msg.body
    body = 'new'
    if kind(body) == 'object' then return body end
end
---@param msg Message
local function assigned(msg)
    local body
    body = msg.body
    if kind(body) == 'text' then return body end
end
local function inferred()
    local msg = { body = 'text' }
    local body = msg.body
    if kind(body) == 'object' then return body end
end
]], { 'never', 'never', 'Hero', 'Hero', 'string', '"new"', 'never', '"text"' })

check([[
---@overload fun(value: string): 'text'
---@overload fun(value: table): 'object'
local function kind(value) end
---@param msg { body: Hero }
local function merged(msg)
    local body = msg.body
    if flag then body = msg.body end
    if kind(body) == 'text' then return body end
end
---@param msg { body: Hero }
local function reset(msg)
    local body = msg.body
    local old = body
    body = 'new'
    if kind(old) == 'text' then return old end
    if kind(body) == 'object' then return body end
end
]], { 'Hero', 'never', '"new"' })

local tagFunction = [[
---@overload fun(v: number): 'num'
---@overload fun(v: string): 'text'
---@overload fun(v: table): 'object'
local function identify(v) end
]]

check(tagFunction .. [[
---@param obj string | number | table
local function inspect(obj)
    local tag = identify(obj)
    if tag == 'num' then return obj end
    if 'text' ~= tag then return obj end
    return obj
end
local function open(obj)
    local tag = identify(obj)
    if tag == 'object' then return obj end
    return obj
end
]], { 'number', 'table', 'string', 'table', 'any' })

check([[
---@overload fun(unit: Hero): 'hero'
---@overload fun(unit: Pet): 'pet'
local function identify(unit) end
---@param unit Hero | Pet
local function inspect(unit)
    local tag = identify(unit)
    if tag == 'hero' then return unit end
    return unit
end
]], { 'Hero', 'Pet' })

for _, change in ipairs {
    'tag = other()',
    'obj = other()',
    'local function update() tag = other() end',
    'local function update() obj = other() end',
} do
    check(tagFunction .. [[
---@param obj string | number
local function inspect(obj)
    local tag = identify(obj)
    ]] .. change .. [[

    if tag == 'num' then return obj end
    return obj
end
]], { 'number | string', 'number | string' })
end

check(tagFunction .. [[
---@param obj number | string
local function inspect(obj)
    local label = identify(obj)
    if label == 'num' then use(obj) end
    return obj
end
---@param obj number | string
local function extra(obj)
    local label = identify(obj, 1)
    if label == 'num' then return obj end
end
---@param obj number | string
local function indirect(obj)
    local label = identify(obj)
    local other = label
    if other == 'num' then return obj end
end
---@param obj number | string
local function shadow(obj)
    local label = identify(obj)
    ---@type boolean
    local obj
    if label == 'num' then return obj end
end
]], { 'number | string', 'number | string', 'number | string', 'boolean' })

check(tagFunction .. [[
---@param obj number | string
local function inspect(obj)
    local tag = identify(obj)
    if tag == 'num' or tag == 'text' then return obj end
end
---@return string
local function plain(v) end
---@param obj string | number
local function compare(obj)
    local tag = plain(obj)
    if tag == 'num' then return obj end
end
]], { 'number | string', 'number | string' })

check([[
function Unit:test(other)
    if self:isHero() and other == nil then
        return self
    end
    return self
end
---@param unit Unit
local function test(unit)
    if not unit:isHero() then return unit end
    return unit
end
]], { 'Hero', 'table', 'Unit', 'Hero' })

check([[
---@param unit Knight | Pet
local function test(unit)
    if isHero(unit) then return unit end
    return unit
end
---@param unit Hero | Pet
local function method(unit)
    if unit:kind() == 'hero' then return unit end
    return unit
end
---@param unit Unit
local function explicit(unit)
    if Unit.isHero(unit) == true then return unit end
    return unit
end
]], { 'Knight', 'Pet', 'Hero', 'Pet', 'Hero', 'Unit' })

check([[
---@param unit Unit
local function incomplete(unit)
    if isHero(unit) then return unit end
    return unit
end
---@overload fun(value: Hero): true
---@overload fun(value: Unit): boolean
local function broad(value) end
---@param unit Unit
local function wide(unit)
    if broad(unit) then return unit end
    return unit
end
---@param unit Hero | Pet
local function tag(unit)
    if unit:kind() then return unit end
    return unit
end
]], { 'Unit', 'Unit', 'Unit', 'Unit', 'Hero | Pet', 'Hero | Pet' })

check([[
---@param unit Unit
---@param replacement Unit
local function changed(unit, replacement)
    if unit:isHero() then
        unit = replacement
        return unit
    end
    return unit
end
---@param unit Unit
local function saved(unit)
    local ok = unit:isHero()
    if ok then return unit end
    return unit
end
]], { 'Unit', 'Unit', 'Unit', 'Unit' })

check([[
---@param unit Knight | Pet
local function classify(unit)
    if unit:isHero() then return unit end
    return unit
end
---@param unit Hero | Pet
local function compare(unit)
    if 'hero' ~= unit:kind() then return unit end
    return unit
end
---@param unit Unit
local function negative(unit)
    if unit:isHero() == false then return unit end
    return unit
end
]], { 'Knight', 'Knight | Pet', 'Pet', 'Hero', 'Unit', 'Hero' })

check([[
---@overload fun(value: Hero): true
---@overload fun(value: Unit): 'other'
local function mixed(value) end
---@param unit Unit
local function truth(unit)
    if mixed(unit) then return unit end
    return unit
end
---@param box { value: Hero | Pet }
---@param replacement Hero | Pet
local function field(box, replacement)
    if isHero(box.value) then
        local before = box.value
        box.value = replacement
        if more then return before end
        return box.value
    end
    return box.value
end
]], { 'Unit', 'Unit', 'Hero', 'Hero | Pet', 'Pet' })

check(('---@overload fun(value: Hero): true\n'):rep(64) .. [[
---@overload fun(value: Unit): false
local function many(value) end
---@param unit Unit
local function test(unit)
    if many(unit) then return unit end
    return unit
end
]], { 'Unit', 'Unit' })

check([[
---@overload fun(value: Hero): true
---@overload fun(value: Unit): 'other'
local function mixed(value) end
---@param unit Unit
local function closure(unit)
    if mixed(unit) then
        local function capture()
            return unit
        end
    end
    if unit:isHero() then
        local function capture()
            return unit
        end
    end
end
---@param unit Unit
local function capturedWrite(unit)
    local function replace(other)
        unit = other
    end
    if unit:isHero() then
        replace(other)
        return unit
    end
end
]], { 'Unit', 'Hero', 'Unit' })

check([[
function Unit:test()
    if self:isHero() then return self end
    return self
end
---@overload fun(value: Hero): true
---@overload fun(value: Unit): false
---@return boolean
local function open(value) end
---@param unit Unit
local function test(unit)
    if open(unit) then return unit end
    return unit
end
]], { 'Hero', 'table', 'Unit', 'Unit' })

do
    local declarations = [=[
---@alias(transparent) Matches<T, C> { [C]: true, [T - C]: false }[T]
---@generic T: Unit
---@param value T
---@return Matches<T, Hero>
local function matches(value) end
---@generic T: Unit
---@param self T
---@return Matches<T, Hero>
function Unit:isChampion() end
]=]
    for _, call in ipairs { 'matches(x)', 'x:isChampion()', 'Unit.isChampion(x)' } do
        check(declarations .. ([=[
---@param x Knight | Pet
local function test(x)
    if {} then return x else return x end
end
---@param x Hero | Pet
local function inverted(x)
    if {} == false then return x end
    return x
end
]=]) % { call, call }, { 'Knight', 'Pet', 'Pet', 'Hero' })
    end
    check(declarations .. [=[
---@generic T
---@param value T
---@return Matches<T, Hero | Pet>
local function supported(value) end
---@param x Knight | Pet | nil
local function test(x)
    if not supported(x) then return x end
    return x
end
---@param box { value: Hero | Pet }
local function field(box)
    if matches(box.value) then return box.value else return box.value end
end
]=], { 'nil', 'Knight | Pet', 'Hero', 'Pet' })
    check(declarations .. [=[
---@generic T
---@param value T
---@return Matches<T, Hero | string>
local function mixed(value) end
---@param x Hero | string
local function outside(x)
    if matches(x) then return x end
end
---@param x Hero | Pet
local function uncertain(x)
    if mixed(x) then return x end
    if matches(x, 'extra') then return x end
    if matches(x) == 'yes' then return x end
end
]=], { 'Hero | string', 'Hero | Pet', 'Hero | Pet', 'Hero | Pet' })
end

do
    local declarations = [=[
---@alias(transparent) Matches<Value, Class> { [Class]: true, [Value - Class]: false }[Value]
---@alias ByKind { hero: Hero, pet: Pet }
---@generic T: Unit, K: 'hero' | 'pet'
---@param self T
---@param kind K
---@return Matches<T, ByKind[K]>
function Unit:is(kind) end
---@generic T, C = any
---@param obj T
---@param name `C`
---@return Matches<T, C>
local function belongs(obj, name) end
]=]
    for _, call in ipairs { "x:is('hero')", "Unit.is(x, 'hero')", "belongs(x, 'Hero')" } do
        check(declarations .. ([=[
---@param x Knight | Pet
local function test(x)
    if {} then return x else return x end
end
---@param x Hero | Pet
local function inverted(x)
    if {} == false then return x end
    return x
end
---@param x Unit
local function open(x)
    if not {} then return x end
    return x
end
]=]) % { call, call, call }, { 'Knight', 'Pet', 'Pet', 'Hero', 'Unit', 'Hero' })
    end
    check(declarations .. [=[
---@param x Unit | nil
local function optional(x)
    if belongs(x, 'Unit') then return x else return x end
end
---@param x any
local function wide(x)
    if belongs(x, 'Hero') then return x else return x end
end
---@param box { value: Hero | Pet }
---@param other Hero | Pet
local function field(box, other)
    if belongs(box.value, 'Hero') then
        box.value = other
        return box.value
    end
    return box.value
end
]=], { 'Unit', 'nil', 'Hero', 'any', 'Hero | Pet', 'Pet' })
    check(declarations .. [=[
---@param x Hero | Pet
---@param tag string
---@param other Hero | Pet
local function uncertain(x, tag, other)
    if belongs(x, tag) then return x end
    if belongs(x, 'Missing') then return x end
    if x:is('bad') then return x end
    if belongs(x, 'Hero', 1) then return x end
    local ok = belongs(x, 'Hero')
    if ok then return x end
    if belongs(x, 'Hero') then
        x = other
        return x
    end
end
]=], { 'Hero | Pet', 'Hero | Pet', 'Hero | Pet', 'Hero | Pet', 'Hero | Pet', 'Hero | Pet' })
end

check([=[
---@alias ByKind { hero: Hero, pet: Pet }
---@generic T: Unit, K: 'hero' | 'pet'
---@param self T
---@param kind K
---@return { [ByKind[K]]: true, [Unit]: false }[T]
function Unit:canUse(kind) end
---@param x Hero | Pet
local function test(x)
    if x:canUse('hero') then return x else return x end
end
]=], { 'Hero', 'Hero | Pet' })

check([=[
---@generic T, C = any
---@param x T
---@param class `C`
---@return { [C]: true, [Pet]: false }[T]
local function incomplete(x, class) end
---@param x Unit
local function test(x)
    if incomplete(x, 'Hero') then return x else return x end
end
]=], { 'Unit', 'Unit' })

do
    local vm = ls.vm.create()
    local ast = parser.parse(types .. [[
---@generic T, C = any
---@param x T
---@param name `C`
---@return Check<T, C>
local function matches(x, name) end
---@param x Hero | Pet
local function test(x)
    if matches(x, 'Hero') then return x end
end
]])
    vm:publish('main', ast)
    local read
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' then read = ast.first[node] end
    end
    ---@async
    local function update(text, expected)
        vm:publish('guard', parser.parse(text))
        local value, complete = vm:evaluate('main', assert(read))
        lt.assertEquals(complete, true)
        lt.assertEquals(ls.vm.viewValue(value), expected)
    end
    local indexed = '---@alias(transparent) Check<T, C> { [C]: true, [T - C]: false }[T]'
    update(indexed, 'Hero')
    update('---@alias Check<T, C> boolean', 'Hero | Pet')
    update(indexed, 'Hero')
    update('', 'Hero | Pet')
    update(indexed, 'Hero')
end

check([=[
---@generic T, C = any
---@param x T
---@param name `C` | table
---@return { [C]: true, [T - C]: false }[T]
local function checkMixed(x, name) end
---@param x Hero | Pet
local function test(x)
    if checkMixed(x, 'Hero') then return x end
end
]=], { 'Hero | Pet' })

do
    local vm = ls.vm.create()
    vm:publish('tools', parser.parse(assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/tools.lua'))))
    ---@async
    local function result(input, name, expected)
        local code = types .. ([[
---@generic T, C = any
---@param x T
---@param name `C`
---@return Is<T, C>
local function belongs(x, name) end
---@type {}
local x
---@type string
local dynamic
return belongs(x, {})
]]) % { input, name }
        vm:publish('main', parser.parse(code))
        local value, complete = vm:getMainReturn('main')
        lt.assertEquals(complete, true, code)
        local expanded, ready = ls.vm.expandAliases(value)
        lt.assertEquals(ready, true, code)
        lt.assertEquals(ls.vm.viewValue(expanded), expected, code)
    end
    result('nil', "'Hero'", 'false')
    result('Pet | nil', "'Hero'", 'false')
    result('Hero | Pet', "'UnknownClass'", 'true | false')
    result('Hero | Pet', 'dynamic', 'true | false')

    vm:publish('main', parser.parse(types .. [[
---@alias Input Hero | Pet
---@generic T: Input?
---@param value T
---@return Is<T, Hero>
local function matches(value) end
---@type Input?
local value
return matches(value)
]]))
    local value, complete = vm:getMainReturn('main')
    lt.assertEquals(complete, true)
    local expanded, ready = ls.vm.expandAliases(value)
    lt.assertEquals(ready, true)
    lt.assertEquals(ls.vm.viewValue(expanded), 'true | false')
end

do
    ---@async
    local function wrapper(expression, success, before, after)
        local source = [[
local function ready(x) return true end
]] .. (before or '') .. 'local function matches(x) return ' .. expression .. ' end\n' .. (after or '') .. [[
---@param unit Unit
local function use(unit)
    if not matches(unit) then return unit end
    return unit
end
]]
        check(source, { 'Unit', success }, 'unit')
    end
    wrapper('x and x.isHero and x:isHero() and x.id == 5', 'Hero')
    wrapper('ready(x) and (x:isHero() and x.id == 5)', 'Hero')
    wrapper('x:isHero() or x.id == 5', 'Unit')
    wrapper('not x:isHero()', 'Unit')
    wrapper('other:isHero() and x.id == 5', 'Unit', '---@type Unit\nlocal other\n')
    wrapper('x:isHero()', 'Unit', '---@return boolean\n')
    wrapper('x:isHero()', 'Unit', nil, 'matches = replacement\n')
    wrapper('inner(x)', 'Unit', 'local function inner(y) return y:isHero() end\n')
    wrapper('x:isHero(), true', 'Unit')
    wrapper(('ready(x) and '):rep(12) .. 'x:isHero()', 'Unit')
    wrapper('x:isHero() and matches(x)', 'Hero')
    wrapper('matches(x)', 'Unit')
    wrapper('matched(x)', 'Hero', [[
---@generic T: Unit
---@param value T
---@return { [Hero]: true, [Unit]: false }[T]
local function matched(value) end
]])
end

check([[
local function matches(x) return isHero(x) and x.id == 5 end
---@param unit Knight | Pet
local function use(unit)
    if matches(unit) == true then return unit end
    return unit
end
]], { 'Knight', 'Knight | Pet' }, 'unit')

check([[
local function matches(x) return x:isHero() and x.tag end
---@param unit Unit
local function use(unit)
    if matches(unit) ~= false then return unit end
    return unit
end
]], { 'Unit', 'Unit' }, 'unit')

do
    local vm = ls.vm.create()
    ---@async
    local function verify(operator, expected, reverse)
        local source = types .. ([[
local function matches(x) return x:isHero() {} x.id == 5 end
---@param unit Unit
local function use(unit)
    if matches(unit) then return unit end
    return unit
end
]]) % { operator }
        local ast = parser.parse(source)
        vm:publish('wrapper', ast)
        local reads = {}
        for node, kind in ipairs(ast.kind) do
            if kind == 'return' and ast.data[ast.first[node]] == 'unit' then
                reads[#reads+1] = ast.first[node]
            end
        end
        for _, index in ipairs(reverse and { 2, 1 } or { 1, 2 }) do
            local value, ready = vm:evaluate('wrapper', assert(reads[index]))
            lt.assertEquals(ready, true)
            lt.assertEquals(ls.vm.viewValue(value), index == 1 and expected or 'Unit')
        end
    end
    verify('and', 'Hero', true)
    verify('or', 'Unit', false)
    verify('and', 'Hero', false)
end

do
    local partial = [[
---@overload fun(v: boolean): 'flag'
---@overload fun(v: string): 'text'
---@overload fun(v: table): 'object'
---@overload fun(v: function): 'call'
---@overload fun(v: thread): 'task'
]]
    local domain = partial .. "---@overload fun(v: userdata): 'handle'\n"
    local classify = [[
local function tag(v) end
---@param data any
---@param fallback number
local function read(data, fallback)
    local x = data or fallback
    if tag(x) == 'text' then return x end
end
]]
    local numbers = "---@overload fun(v: number): 'num'\n"
    local integers = "---@overload fun(v: integer): 'int'\n"
    local floats = "---@overload fun(v: float): 'float'\n"
    check(domain .. numbers .. classify, { 'string' })
    check(domain .. integers .. floats .. classify, { 'string' })
    check(domain .. integers .. classify, { 'number | truly' })
    check(partial .. numbers .. classify, { 'number | truly' })
    check(domain .. numbers .. classify:gsub('fallback number', 'fallback number?'), { 'nil | number | truly' })
    check(domain .. numbers .. classify, { 'number | truly' }, nil, { version = 'Lua 5.1', jit = true })
    check(domain .. numbers .. [[
---@overload fun(v: nil): 'empty'
local function tag(v) end
---@param data any
---@param fallback string | boolean | nil
local function read(data, fallback)
    local x = data or fallback
    if tag(x) ~= 'text' then return x end
end
---@param data any
---@param fallback string | nil
local function present(data, fallback)
    local x = data or fallback
    if tag(x) == 'empty' then return x end
    return x
end
---@param data any
local function flag(data)
    local x = data or false
    if tag(x) ~= 'flag' then return x end
    return x
end
]], { 'boolean | nil | truly', 'nil', 'string | truly', 'truly', 'false | true' })
    check([[
---@overload fun(v: boolean): false
---@overload fun(v: string): true
---@overload fun(v: table): false
---@overload fun(v: function): false
---@overload fun(v: thread): false
---@overload fun(v: userdata): false
---@overload fun(v: number): false
local function isText(v) end
local function wrapped(v) return isText(v) end
---@param data any
local function inspect(data)
    local x = data or 1
    if wrapped(x) then return x end
end
]], { 'string' }, 'x')
    check(domain .. numbers .. [[
local function tag(v) end
---@param v truly
local function test(v)
    if tag(v) == 'flag' then return v end
    if tag(v) == 'object' then return v end
end
---@param v any
local function either(v)
    local x = v or false
    if tag(x) == 'text' then return x end
end
]], { 'true', 'table', 'string' })
end
