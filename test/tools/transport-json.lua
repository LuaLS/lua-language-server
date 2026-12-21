local native = require 'luals.native'
local encode = require 'transport.encode'
local json = require 'tools.json'
local objectMt = getmetatable(json.createEmptyObject())

local function check(value)
    local expected = json.encode(value)
    lt.assertEquals(native.encodeJSON(value, json.null, objectMt), expected)
    lt.assertEquals(encode(value), expected)
end

check({})
check(json.createEmptyObject())
check { empty = {}, object = json.createEmptyObject(), missing = json.null }
check { math.mininteger, math.maxinteger, 0, -1, true, false, json.null }
check { ['键\0名'] = '中文🎯', ['quoted"'] = '"\r\n\b\f\t\\/\0\26\31' }
local item = { label = 'test', range = { start = 1, finish = 3 } }
check { id = 1, result = { isIncomplete = true, items = { item, item } } }

local numbers = { 1.5, 1 / 3, 1e-120, math.pi }
lt.assertEquals(json.decode(assert(native.encodeJSON(numbers, json.null, objectMt))), numbers)

local function unsupported(value)
    assert(not native.encodeJSON(value, json.null, objectMt))
end

local sparse = { [1] = true, [3] = false }
unsupported(sparse)
lt.assertEquals(encode(sparse), '[true,null,false]')
unsupported { [1] = true, key = 0 }
unsupported { [0] = 1 }
unsupported { 0 / 0 }
unsupported { math.huge }
unsupported { '\xC2' }
unsupported { coroutine.running() }
local cyclic = {}
cyclic.self = cyclic
unsupported(cyclic)
local deep = {}
for _ = 1, 80 do deep = { deep } end
unsupported(deep)
lt.assertEquals(encode(deep), json.encode(deep))
check { ok = true }
