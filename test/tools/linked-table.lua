---@type LinkedTable<string>
local list = require 'tools.linked-table'.create()
assert(list:pushTail('first'))
assert(list:pushTail('second'))

assert(not list:replace('first', 'second'))
assert(not list:replace('first', 'first'))
assert(list:getSize() == 2)
assert(list:getAfter('first') == 'second')
assert(list:getBefore('second') == 'first')

assert(list:replace('first', 'third'))
assert(list:getSize() == 2)
assert(list:getHead() == 'third')
assert(list:getBefore('second') == 'third')
assert(not list:has('first'))

