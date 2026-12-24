local class = require 'class'

local received
---@class Test.Tools.SetterBase: Class.Base
local base = class.declare 'Test.Tools.SetterBase'
assert(class.get('Test.Tools.SetterBase') == base)
assert(class.get('Test.Tools.Missing') == nil)

function base.__setter:value(value)
    received = value
end

---@class Test.Tools.SetterChild: Test.Tools.SetterBase
---@field value integer
class.declare 'Test.Tools.SetterChild'
class.extends('Test.Tools.SetterChild', 'Test.Tools.SetterBase')

local child = class.new 'Test.Tools.SetterChild' ()
child.value = 1
assert(received == 1)

assert(class.declare('Test.Tools.SetterBase') == base)
child.value = 2
assert(received == 2)

do
    local group = New 'GC' ()
    local first = ls.gc.node(function () end)
    local middle = ls.gc.node(function () end)
    local last = ls.gc.node(function () end)
    group:add(first)
    group:add(middle)
    group:add(last)
    Delete(middle)
    group:zip()
    local objects = rawget(group, 'objects')
    assert(#objects == 2)
    assert(objects[1] == first and objects[2] == last)
    group:remove()
end
