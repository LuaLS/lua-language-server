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
check(1, 'unknown', 'any')
check(2, 'unknown', 'any')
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
check(1, 'unknown', 'any')
check(2, 'unknown', 'any')
publish('box', prefix .. [[
    env[key] = 42
end
]])
check(1, 'unknown', 'any')

local direct = [[
---@class Box
local Box = {}
function Box:setup()
    self.env = { id = false }
end
]]
publish('box', direct)
check(1, 'unknown', 'any')
check(2, 'found', 'false')
check(5, 'missing')
consumer = publish('use', [[
---@type Box
local box
local env = box.env
env.erased = nil
env.present = 42
return env.external, env.erased, env.present, env[1]
]])
check(1, 'unknown', 'any')
check(2, 'missing', 'nil')
check(3, 'found', '42')
check(4, 'unknown', 'any')

local empty = direct:gsub('{ id = false }', '{}')
publish('box', empty)
consumer = publish('use', [[
---@type Box
local box
---@type string
local key
local env = box.env
return env[key], box.env[key], env.extra
]])
check(1, 'unknown', 'any')
check(2, 'unknown', 'any')
check(3, 'unknown', 'any')
publish('box', (empty:gsub('self.env = {}', '---@type { id: integer }\n    self.env = {}')))
check(3, 'missing')
publish('box', empty)
check(1, 'unknown', 'any')
assert(vm:releaseValues())
check(3, 'unknown', 'any')

local filled = empty .. [[
---@class Entry
---@field id integer
local Entry = {}
---@param key string
---@param entry Entry
function Box:fill(key, entry)
    self.env = {}
    self.env[key] = entry
end
---@class Other
local Other = {}
function Other:fill(key)
    self.env = {}
    self.env[key] = false
end
]]
---@async
local function checkEntry(index)
    local node = assert(returnRead(consumer))
    for _ = 2, index do node = assert(consumer.next[node]) end
    local value, complete = vm:evaluate('use', node)
    assert(complete)
    local union = assert(ls.vm.asUnion(value))
    lt.assertEquals(union.n, 2)
    local names = { ls.vm.viewValue(union[1]), ls.vm.viewValue(union[2]) }
    table.sort(names)
    lt.assertEquals(names, { 'Entry', 'nil~' })
end
publish('box', filled)
checkEntry(1)
checkEntry(2)
checkEntry(3)
publish('box', empty)
check(1, 'unknown', 'any')

publish('box', empty .. [[
---@param key string
function Box:fill(key)
    self.env = {}
    local row = {}
    self.env[key] = row
    row.id = 42
end
]])
consumer = publish('use', [[
---@type Box
local box
---@type string
local key
local row = box.env[key]
if not row then return end
return row.id, row.external
]])
check(1, 'found', '42')
check(2, 'unknown', 'any')

publish('box', empty .. [[
---@param key string
function Box:update(key)
    local previous = self.env[key]
    self.env[key] = { changed = true }
end
]])
consumer = publish('use', [[
---@type Box
local box
---@type string
local key
return box.env[key]
]])
check(1, 'unknown', 'any')

local moduleText = [[
---@class Settings
local Settings = {}
Settings.groups = {}
Settings.typed = {} ---@type { id?: integer }
return Settings
]]
vm:setParseState('module', 1, 1)
assert(vm:parseSnapshot({
    awaitRequest = function () return parser.parse(moduleText) end,
}, 'module', { text = moduleText, version = 1, configRevision = 1 }))
local settings, resolved = vm:getModuleReturn('module')
assert(resolved)
local groups, known = ls.vm.evaluateTypeField(vm, settings, 'groups', 'use')
assert(known)
local item, complete, status = ls.vm.evaluateTypeField(vm, groups, ls.vm.typeValue('string'), 'use')
assert(complete)
lt.assertEquals(status, 'unknown')
lt.assertEquals(ls.vm.viewValue(item), 'any')
local typed = ls.vm.evaluateTypeField(vm, settings, 'typed', 'use')
local _, _, typedStatus = ls.vm.evaluateTypeField(vm, typed, 'typo', 'use')
local _, _, outerStatus = ls.vm.evaluateTypeField(vm, settings, 'typo', 'use')
lt.assertEquals(typedStatus, 'missing')
lt.assertEquals(outerStatus, 'missing')
