local parser = require 'parser'
local namespaceField = require 'vm.namespace-field'
local vm = ls.vm.create()
local uri = 'weather.lua'

local function publish(text)
    local ast = parser.parse(text)
    lt.assertEquals(ast.errors, {}, text)
    vm:publish(uri, ast)
    return ast, assert(vm:getGraph(uri))
end

for _, header in ipairs { '', '---@meta\n---@class Climate\n' } do
    for _, key in ipairs { '[1]', '[-2]', '[false]', '[true]', '.first' } do
        local source = [[
Climate = {}
Climate.days = {}
Climate.daysKEY = {}
Climate.daysKEY.low = -5
Climate.daysKEY.high = 20
return Climate.daysKEY.high
]]
        local ast, graph = publish(header .. source:gsub('KEY', key))
        local write = graph.fieldWrites[#graph.fieldWrites].target
        local receiver = assert(ast.first[write])
        local item = assert(ast.first[receiver])
        lt.assertEquals(vm:getFieldStatus(uri, item), 'found', key)
        lt.assertEquals(vm:getFieldWriteStatus(uri, write, 'high'), 'unknown', key)
        assert(vm.namespaceFields.Climate)
        lt.assertEquals(vm.values[uri]?[receiver], nil, key)
        lt.assertEquals(vm.values[uri]?[item], nil, key)
        local read = ast.first[assert(graph.returnFlows[ast.root]).returns[1]]
        lt.assertEquals(vm:evaluate(uri, read), 20, key)
    end
end

local ast, graph = publish([[
Climate = {}
Climate[false] = {}
Climate[false].scale = { 'low', 'high' }
return Climate[false].scale[2]
]])
local write = graph.fieldWrites[#graph.fieldWrites].target
lt.assertEquals(namespaceField(vm, uri, write), 'unknown')
local read = ast.first[assert(graph.returnFlows[ast.root]).returns[1]]
lt.assertEquals(vm:evaluate(uri, read), 'high')
vm:resetValues()
lt.assertEquals(vm.namespaceFields.Climate, nil)

for _, middle in ipairs {
    '---@type { high?: integer }\nClimate.days[1] = {}',
    'Climate.days[1] = {}\nClimate.days[1] = {}',
    'Climate.days[1] = {}\nClimate.days = {}',
    'if flag then Climate.days[1] = {} end',
    'Climate.days[1] = {}\nClimate.days[i] = {}',
    'Climate.days[1] = {}\nOther = Climate\nOther.days = {}',
    'Climate.days[1] = {}\n---@cast Climate.days { [1]: { high: integer } }',
} do
    local _, bindings = publish('Climate = {}\nClimate.days = {}\n' .. middle .. '\nClimate.days[1].high = 42')
    local target = bindings.fieldWrites[#bindings.fieldWrites].target
    lt.assertEquals(namespaceField(vm, uri, target), nil, middle)
end

local _, stable = publish('Climate = {}\nClimate.days = {}\nClimate.days[1] = {}\nClimate.days[1].high = 42')
local target = stable.fieldWrites[#stable.fieldWrites].target
lt.assertEquals(namespaceField(vm, uri, target), 'unknown')
vm:publish('other.lua', parser.parse('Climate.days = {}'))
lt.assertEquals(namespaceField(vm, uri, target), nil)
vm:publish('other.lua', nil)
lt.assertEquals(namespaceField(vm, uri, target), 'unknown')
