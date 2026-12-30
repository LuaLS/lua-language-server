local snapshot = require 'parser'
local returnRead = require 'test.vm.return-read'

local prefix = [[
---@type string | false | nil
local original
---@type string
local other
---@type boolean
local maybe
---@type boolean
local choose
]]

---@async
local function check(binding, body, expected)
    local text = prefix .. binding .. '\n' .. body .. '\nreturn item'
    local vm = test.newIndexVM()
    local ast = snapshot.parse(text)
    lt.assertEquals(#ast.errors, 0, text)
    vm:publish('test.lua', ast)
    local value, complete = vm:evaluate('test.lua', returnRead(ast))
    lt.assertEquals(complete, true, text)
    lt.assertEquals(ls.vm.viewValue(value), expected, text)
end

---@async
local function expect(initial, body, expected)
    check('local item = ' .. initial, body, expected)
end

local guard = 'if not item then return end\n'
local replace = 'if maybe then item = other end'
expect('maybe and other', guard .. replace, 'string')
expect('original', guard .. 'if maybe then item = item end', 'string')
expect('original', guard .. 'while maybe do item = other end', 'string')
expect('original', guard .. 'repeat if maybe then item = other end until choose', 'string')
expect('original', guard .. 'if maybe then item = false end', 'string | false')
expect('original', guard .. 'if maybe then item = nil end', 'string | nil')
expect('original', guard .. 'if maybe then item = original end', 'string | false | nil')
expect('original', guard .. 'item = original\n' .. replace, 'string | false | nil')
expect('original', 'if item == nil then return end\n' .. replace, 'string | false')
expect('original', 'if item == false then return end\n' .. replace, 'string | nil')
expect('original', 'if item == false or item == nil then return end\n' .. replace, 'string')
expect('original', 'if item == nil or false == item then return end\n' .. replace, 'string')
expect('original', 'if not item then item = other end', 'string')
expect('original', 'if item then return end\nif maybe then item = false end', 'false | nil')
expect('original', 'if maybe and not item then return end\nif choose then item = other end', 'string | false | nil')
expect('original', [[
if choose then
    if not item then return end
elseif item == nil then
    return
end
]] .. replace, 'string | false')
expect('original', [[
if choose then
    if not item then return end
elseif item == false then
    return
end
]] .. replace, 'string | nil')
expect('choose', guard .. 'if maybe then item = true end', 'true')

do
    local function declared(annotation, body, expected) ---@async
        check('---@type ' .. annotation .. '\nlocal item', body, expected)
    end
    local annotation = 'string | false | nil'
    declared(annotation, guard .. replace, 'string')
    declared(annotation, guard .. 'if maybe then item = "abc" end', 'string')
    declared(annotation, guard .. 'if maybe then item = nil end', 'string | nil')
    declared(annotation, guard .. 'if maybe then item = false end', 'string | false')
    declared(annotation, 'if item == nil then return end\n' .. replace, 'string | false')
    declared(annotation, replace, annotation)
    declared(annotation, guard .. 'if maybe then item = original end', annotation)
    declared(annotation, guard .. 'if maybe then item = 3 end', 'string | false')
    declared(annotation, guard .. 'if maybe then item = missing() end', annotation)
    declared(annotation, 'if maybe then item = original; if not item then return end else item = other end', 'string')
    declared(annotation, guard .. 'if maybe then item = original; if not item then return end end', 'string')
    declared(annotation, guard .. '---@cast item string | false | nil\n' .. replace, annotation)
    declared(annotation, guard .. replace .. [[

local function change() item = false end
if choose then change() end
]], annotation)
    declared('boolean', guard .. 'if maybe then item = true end', 'true')
    declared('string?~', [[
---@type string?
local candidate
if maybe then
    item = candidate
    if item == nil then return end
end
]], 'string?~')
    declared('string?~', [[
---@type string?
local candidate
if maybe then item = candidate end
]], 'string | nil')
end

-- 同一读点可见多个批次的实参，循环回边只影响传入的表。
do
    local vm = ls.vm.create()
    local ast = snapshot.parse([[
local a, b = {}, {}
local before = a.x
while more do
    local previous = a.x
    fill(a)
end
local after = a.x
local other = b.x
]] .. ('fill(b)\n'):rep(65) .. 'return b.x')
    lt.assertEquals(#ast.errors, 0)
    vm:publish('arguments.lua', ast)
    local graph = assert(vm:getGraph('arguments.lua'))
    local counts = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'field' then
            local batch = graph.tableArguments?[ast.first[node]]
            local count = 0
            while batch do
                for i = 1, #batch.steps do
                    if batch.mask & (1 << (i - 1)) ~= 0 then count = count + 1 end
                end
                batch = batch.previous
            end
            counts[#counts+1] = count
        end
    end
    lt.assertEquals(counts, { 0, 1, 1, 0, 65 })
end
