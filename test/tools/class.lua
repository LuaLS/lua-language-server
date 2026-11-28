local class = require 'class'

local received
---@class Test.Tools.SetterBase: Class.Base
local base = class.declare 'Test.Tools.SetterBase'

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

class.declare 'Test.Tools.SetterBase'
child.value = 2
assert(received == 2)

