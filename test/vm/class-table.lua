local parser = require 'parser'
local returnRead = require 'test.vm.return-read'
local vm = ls.vm.create()

local function publish(uri, text)
    local ast = parser.parse(text)
    lt.assertEquals(ast.errors, {}, text)
    vm:publish(uri, ast)
    return ast
end

local consumer = publish('use', [[
---@type Box
local box
return box.env.external, box.env.id, box.env.sub.ok, box.env.self.id, box.unknown
]])
---@async
local function check(index, status, view)
    local node = assert(returnRead(consumer))
    for _ = 2, index do node = assert(consumer.next[node]) end
    lt.assertEquals(vm:getFieldStatus('use', node), status, index)
    local value, complete = vm:evaluate('use', node)
    if view then
        assert(complete)
        lt.assertEquals(ls.vm.viewValue(value), view, index)
    end
end

local prefix = [[
---@class Box
local Box = {}
function Box:setup()
    local env = {}
    self.env = env
]]
local code = prefix .. [[
    local before = env.id
    env.self = env
    env.id = 1
    env.sub = {}
    env.sub.ok = false
end
]]
local ast = publish('box', code)
check(1, 'unknown', 'any')
check(2, 'found', '1')
check(3, 'found', 'false')
check(4, 'found', '1')
check(5, 'missing')
local checkedBefore = false
for node, kind in ipairs(ast.kind) do
    if kind == 'field' and ast.data[ast.next[ast.first[node]]] == 'id' then
        lt.assertEquals(vm:getFieldStatus('box', node), 'missing')
        checkedBefore = true
        break
    end
end
assert(checkedBefore)

assert(vm:releaseValues())
check(3, 'found', 'false')
check(1, 'unknown', 'any')
publish('box', prefix .. 'end')
check(1, 'missing')
publish('box', (code:gsub('env.id = 1', 'env.id = 2')))
check(2, 'found', '2')
publish('box', (prefix:gsub('local env = {}', 'local env = { id = 3 }')) .. [[
    env.sub = { ok = true }
    env.sub = {}
    env.sub.ok = false
end
]])
check(2, 'found', '3')
check(3, 'found', 'false')
publish('box', (code:gsub('local env = {}', '---@type { id?: integer }\n    local env = {}')))
check(1, 'missing')
publish('box', (code:gsub('self.env = env', '---@type { id?: integer }\n    self.env = env')))
check(1, 'missing')
publish('box', (code:gsub('local Box = {}', '---@field env { id: integer }\nlocal Box = {}')))
check(1, 'missing')
check(2, 'found', 'integer')
publish('box', prefix .. [[
    env = {}
    env.id = 3
end
]])
check(1, 'missing')
check(2, 'missing')
publish('box', prefix .. [[
    local other = {}
    other.id = 1
end
]])
check(1, 'missing')
publish('box', prefix .. [[
    env[key] = 42
end
]])
check(1, 'unknown', 'any')
