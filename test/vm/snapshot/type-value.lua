local snapshot   = require 'parser'
local newVM      = ls.vm.create
local returnRead = require 'test.vm.snapshot.return-read'

local function publishCode(vm, code, options)
    local ast = snapshot.parse(code, options)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('test.lua', ast)
    return ast
end

local function expectReturnView(code, expected, options)
    local vm = newVM()
    local ast = publishCode(vm, code, options)
    local value, complete = vm:evaluate('test.lua', returnRead(ast))
    lt.assertEquals(complete, true, code)
    value, complete = ls.vm.expandAliases(value)
    lt.assertEquals(complete, true, code)
    lt.assertEquals(ls.vm.viewValue(value), expected, code)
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
