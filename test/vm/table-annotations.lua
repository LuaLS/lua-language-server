local parser = require 'parser'
local returnRead = require 'test.vm.return-read'
local vm = test.newIndexVM()

local function publish(uri, code)
    local ast = parser.parse(code)
    lt.assertEquals(ast.errors, {}, code)
    vm:publish(uri, ast)
    return ast
end

---@async
local function check(uri, ast, expected)
    local node = returnRead(ast)
    for index, view in ipairs(expected) do
        local value, complete = vm:evaluate(uri, assert(node))
        lt.assertEquals(ls.vm.viewValue(value), view, '{} return #{}' % { uri, index })
        assert(complete)
        node = ast.next[node]
    end
end

local plain = publish('local.lua', [[
local info = {
    ---@type string
    name = ...,
}
return info.name
]])
check('local.lua', plain, { 'string' })

local list = publish('list.lua', [[
local function pair() return 1, 2 end
local values = {
    ---@type number
    pair(),
}
return values[1], values[2]
]])
check('list.lua', list, { 'number', '2' })

publish('global.lua', [[
Info = {
    ---@type string
    name = ...,
    ---@type table<string, integer>
    counts = {},
    ---@type table<string, boolean>
    ['flags'] = {},
}
]])
local reads = publish('read.lua', [[
return Info.name, Info.counts['a'], Info.flags['b']
]])
check('read.lua', reads, { 'string', 'integer', 'boolean' })

local source = [[
---@class Box
local Box = {
    ---@type string
    value = ...,
}
return Box.value
]]
local original = publish('box.lua', source)
local instance = publish('use.lua', [[
---@type Box
local box
return box.value
]])
check('box.lua', original, { 'string' })
check('use.lua', instance, { 'string' })
local updated = publish('box.lua', source:gsub('string', 'integer'))
check('box.lua', updated, { 'integer' })
check('use.lua', instance, { 'integer' })

local indexed = [[
---@class Indexed<T>
local Keys = {
    ---@type T
    [0] = ...,
    ---@type boolean
    [false] = true,
    ["false"] = "text",
    [-(2)] = 5,
    [1.5] = 7,
    ---@type number
    1,
}
Keys[true] = 8
Keys[3] = 12
Keys["3"] = "three"
]]
local use = [[
---@class IntKeys: Indexed<integer>
---@type IntKeys
local keys
return keys[0],keys[false],keys["false"],keys[-2],keys[1.5],keys[1],keys[true],keys[3],keys["3"]
]]
publish('keys.lua', indexed)
local indexedRead = publish('index-use.lua', use)
check('index-use.lua', indexedRead, { 'integer', 'boolean', '"text"', '5', '7', 'number', '8', '12', '"three"' })
local field = returnRead(indexedRead)
local receiver = assert(indexedRead.first[field])
local numeric = vm:getNumericFieldCompletionKeys('index-use.lua', receiver)
assert(numeric[0] and numeric[-2] and numeric[1] and numeric[1.5])
local names = vm:getFieldCompletionNames('index-use.lua', receiver)
assert(names['false'] and not names[false] and not names[0])
publish('keys.lua', indexed:gsub('boolean', 'string'):gsub('= 12', '= 13'))
check('index-use.lua', indexedRead, { 'integer', 'string', '"text"', '5', '7', 'number', '8', '13', '"three"' })

local declared = publish('contract.lua', [[
---@class Contract
---@field [0] number
---@field [boolean] string
local C = { [0] = 1, [false] = "ok" }
---@type Contract
local obj
return C[0], C[false], obj[0], obj[false]
]])
check('contract.lua', declared, { 'number', 'string', 'number', 'string' })

local rebound = publish('rebind.lua', [[
---@class Initial
local t = { [1] = 1, x = 1 }
t[2] = 5
t.keep = 5
t = {}
t[1] = 3
t.x = 3
---@type Initial
local other
return t[1], other[1], t.x, other.x, other[2], other.keep
]])
check('rebind.lua', rebound, { '3', '1', '3', '1', '5', '5' })
