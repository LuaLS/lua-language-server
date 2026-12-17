local utility = require 'utility'

lt.assertEquals(utility.pack({ [1] = 'root' }), 'root')
lt.assertEquals(utility.pack(utility.unpack({ value = 42 })), { value = 42 })

local shared = { value = 1 }
assert(not utility.equal({ shared, shared }, { { value = 1 }, { value = 2 } }))
lt.assertEquals(utility.viewString('中\xff文\x80'), [["中\255文\128"]])
lt.assertEquals(utility.multiTable(3, 42).a.b, 42)
lt.assertEquals(utility.arrayIntersect({ { 3, 2, 3, 1 }, { 1, 2, 3 }, { 1, 3 } }), { 3, 1 })

local merged = utility.mergeStruct({ options = { 1, x = 2 } }, { options = { 3, y = 4 } })
lt.assertEquals(merged, { options = { 1, 3, x = 2, y = 4 } })
local sparse = { [1] = 1, [3] = 3 }
lt.assertEquals(utility.toList(sparse), { sparse })
lt.assertEquals(utility.toList({ 1, 2 }), { 1, 2 })
