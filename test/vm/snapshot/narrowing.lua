local snapshot = require 'parser.snapshot'
local newVM    = require 'vm.snapshot'.new

local function expectReadTypes(code, expected)
    local vm = newVM()
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('test.lua', ast)
    local index = 0
    for nodeId, kind in ipairs(ast.kind) do
        if kind == 'read' and ast.data[nodeId] == 'value' then
            index = index + 1
            local value, complete = vm:evaluate('test.lua', nodeId)
            lt.assertEquals(complete, true, code)
            assert(type(value) == 'table')
            lt.assertEquals(value.type, expected[index], code)
        end
    end
    lt.assertEquals(index, #expected, code)
end

expectReadTypes([[
---@alias Maybe string
---@alias Maybe nil
---@type Maybe
local value
use(value)
if value ~= nil then
    use(value)
else
    use(value)
end
return value
]], { 'string | nil', 'string | nil', 'string', 'string | nil', 'string | nil' })

expectReadTypes([[
---@alias Maybe boolean
---@alias Maybe nil
---@type Maybe
local value
if value ~= nil then
    use(value)
    local function capture()
        return value
    end
    do
        ---@type Maybe
        local value
        value = nil
        use(value)
    end
    use(value)
end
]], { 'boolean | nil', 'boolean', 'boolean | nil', 'boolean | nil', 'boolean | nil', 'boolean' })

expectReadTypes([[
---@alias Maybe string
---@alias Maybe nil
---@type Maybe
local value
if value ~= nil then
    use(value)
    value = value
    use(value)
end
]], { 'string | nil', 'string', 'string', 'string', 'string | nil' })

expectReadTypes([[
---@alias Maybe string
---@alias Maybe nil
---@type Maybe
local value
if value ~= nil then
    if condition then
        value = nil
    else
        use(value)
    end
    use(value)
end
]], { 'string | nil', 'string', 'string', 'string | nil' })

expectReadTypes([[
---@alias Maybe string
---@alias Maybe nil
---@type Maybe
local value
local function clear()
    value = nil
end
if value ~= nil then
    clear()
    use(value)
end
]], { 'string | nil', 'string | nil', 'string | nil' })

expectReadTypes([[
---@alias Maybe string
---@alias Maybe nil
---@type Maybe
local value
if value ~= nil then
    ::again::
    use(value)
    value = nil
    goto again
end
]], { 'string | nil', 'string | nil', 'string | nil' })
