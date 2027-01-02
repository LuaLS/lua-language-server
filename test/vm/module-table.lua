local parser = require 'parser'
local returnRead = require 'test.vm.return-read'
local vm = ls.vm.create()
local uri = 'module.lua'
local version = 0

---@async
local function loadModule(text)
    local ast = parser.parse(text)
    lt.assertEquals(ast.errors, {}, text)
    version = version + 1
    vm:setParseState(uri, version, 1)
    assert(vm:parseSnapshot({
        awaitRequest = function () return ast end,
    }, uri, { text = text, version = version, configRevision = 1 }))
    return vm:getModuleReturn(uri)
end

---@async
local function checkField(module, key, expected)
    local value, complete, status = ls.vm.evaluateTypeField(vm, module, key, 'use.lua')
    local label = tostring(key)
    assert(complete, label)
    lt.assertEquals(status, 'found', label)
    lt.assertEquals(ls.vm.viewValue(value), expected, label)
end

do
    local parent, ready = loadModule([[
---@class Shape
---@field x integer
local Shape = {}
function Shape:move() end
---@class Circle: Shape
local Circle = {}
function Circle:draw() end
---@class Shapes
local shapes = { Circle = Circle }
return shapes
]])
    assert(ready)
    local child, known = ls.vm.evaluateTypeField(vm, parent, 'Circle', 'use.lua')
    assert(known)
    lt.assertEquals(ls.vm.viewValue(child), 'Circle')
    checkField(child, 'x', 'integer')
    for _, key in ipairs { 'move', 'draw' } do
        local member, complete = ls.vm.evaluateTypeField(vm, child, key, 'use.lua')
        assert(complete and ls.vm.isFunctionSignature(member), key)
    end
end

do
    local code = [[
local api = {}
api.slots = {}
api.alias = api.slots
for i = 1, 4 do
    api.slots[i] = i + 1
end
function api.lookup(id) return api.slots[id] end
]]
    local partial, complete = loadModule(code .. 'return api')
    assert(complete)
    checkField(partial, 'slots', 'any')
    checkField(partial, 'alias', 'any')
    local lookup, resolved = ls.vm.evaluateTypeField(vm, partial, 'lookup', 'use.lua')
    assert(resolved and ls.vm.isFunctionSignature(lookup))
    assert(not rawequal(vm:getModuleReturn(uri), partial))
    local overwritten, ready = loadModule(code .. 'local key = ...\napi[key] = nil\nreturn api')
    assert(not ready or not ls.vm.isFunctionSignature(ls.vm.evaluateTypeField(vm, overwritten, 'lookup', 'use.lua')))
end

local body = [[
local api = { good = 42, bad = unavailable(), overwritten = 0 }
local alias = api
alias.overwritten = false
api.added = 'ok'
api.derived = api.good == 42
]]
for _, declaration in ipairs {
    '',
    '---@type table',
    '---@alias Open table\n---@type Open',
    '---@class Partial\n---@field title string',
} do
    local module, complete = loadModule(declaration .. '\n' .. body .. 'return (alias)')
    assert(complete, declaration)
    checkField(module, 'good', '42')
    checkField(module, 'derived', 'boolean')
    checkField(module, 'bad', 'any')
    checkField(module, 'overwritten', 'false')
    checkField(module, 'added', '"ok"')
    if declaration:find('Partial') then
        lt.assertEquals(ls.vm.viewValue(module), 'Partial')
        checkField(module, 'title', 'string')
    end
    lt.assertEquals(vm.observedModules[uri], true)
end

local direct, complete = loadModule([[return { good = true, ['bad'] = unavailable() }]])
assert(complete)
checkField(direct, 'good', 'true')
checkField(direct, 'bad', 'any')

local edited = loadModule(body .. 'alias.bad = 3\napi.added = nil\nreturn api')
checkField(edited, 'bad', '3')
local _, _, missing = ls.vm.evaluateTypeField(vm, edited, 'added', 'use.lua')
lt.assertEquals(missing, 'missing')

for _, text in ipairs {
    'return { good = true, [unavailable()] = false }',
    'return { good = true, unavailable() }',
    'return { good = true, bad = unavailable(), ... }',
    body .. 'api[unavailable()] = false\nreturn api',
    body .. 'if flag then return {} end\nreturn api',
} do
    local _, ready = loadModule(text)
    lt.assertEquals(ready, false, text)
end

local merged = loadModule(body .. 'if flag then api = {} end\nreturn api')
checkField(merged, 'good', '42 | nil')
local captured = loadModule(body .. 'local function reset() api = {} end\nif flag then reset() end\nreturn api')
lt.assertEquals(ls.vm.viewValue(captured), 'any')
local replaced = loadModule(body .. 'api = { good = 1 }\nreturn api')
checkField(replaced, 'good', '1')
local updated = loadModule((body:gsub('unavailable%(%)', 'true')) .. 'return api')
checkField(updated, 'bad', 'true')

local aliasBody = body .. [[
local sub = { api = api }
sub.api.overwritten = 7
local ref = api
ref.added = nil
ref = {}
]]
local changed = loadModule(aliasBody .. 'return alias')
checkField(changed, 'overwritten', '7')
local _, _, removed = ls.vm.evaluateTypeField(vm, changed, 'added', 'use.lua')
lt.assertEquals(removed, 'missing')

local nested = loadModule([[
local api = {
    bad = unavailable(),
    options = { name = 'old', bad = unavailable() },
    inner = { index = 1 },
}
local other = api
other.options.name = 2
api.inner.index = 9
other.inner.extra = true
return api
]])
local options = ls.vm.evaluateTypeField(vm, nested, 'options', 'use.lua')
local inner = ls.vm.evaluateTypeField(vm, nested, 'inner', 'use.lua')
checkField(options, 'name', '2')
checkField(options, 'bad', 'any')
checkField(inner, 'index', '9')
checkField(inner, 'extra', 'true')

local partial = loadModule(body .. 'return api')
checkField(partial, 'bad', 'any')
vm:publish('provider.lua', parser.parse('function unavailable() return 81 end'))
checkField(vm:getModuleReturn(uri), 'bad', '81')
vm:publish('provider.lua', nil)
checkField(vm:getModuleReturn(uri), 'bad', 'any')

local indexed = loadModule('local data = { [0] = 7, [false] = 9 }\nreturn data')
checkField(indexed, 0, '7')
checkField(indexed, false, '9')
lt.assertEquals(rawequal(indexed, vm:getModuleReturn(uri)), true)
local refreshed = loadModule('local data = { [0] = 8, [false] = true }\nreturn data')
checkField(refreshed, 0, '8')
checkField(refreshed, false, 'true')
lt.assertEquals(rawequal(indexed, refreshed), false)
local sparse = loadModule('return { [1000000000] = 1, bad = unavailable() }')
checkField(sparse, 1000000000, '1')
checkField(sparse, 'bad', 'any')
lt.assertEquals(vm.observedModules[uri], true)
vm:publish('provider.lua', parser.parse('function unavailable() return 82 end'))
checkField(vm:getModuleReturn(uri), 'bad', '82')
vm:publish('provider.lua', nil)
checkField(vm:getModuleReturn(uri), 'bad', 'any')

local incomplete = loadModule('return { [false] = unavailable(), [3] = 4, name = "ok" }')
checkField(incomplete, false, 'any')
checkField(incomplete, 3, '4')
checkField(incomplete, 'name', '"ok"')
lt.assertEquals(vm.observedModules[uri], true)
local unresolved = loadModule('return { [0] = unavailable(), [1] = true }')
checkField(unresolved, 0, 'any')
checkField(unresolved, 1, 'true')
vm:publish('provider.lua', parser.parse('function unavailable() return 83 end'))
checkField(vm:getModuleReturn(uri), 0, '83')
vm:publish('provider.lua', nil)
checkField(vm:getModuleReturn(uri), 0, 'any')

local numbers = {}
for i = 1, 24 do numbers[i] = { key = i * 2, value = i } end
local list = ls.vm.createMultiIndexTable(numbers)
checkField(list, 42, '21')
checkField(list, 42.0, '21')
local changedNumbers = ls.util.tableMerge({}, numbers)
changedNumbers[21] = { key = 42, value = false }
list.indexers = changedNumbers
checkField(list, 42, 'false')
local duplicates = ls.util.tableMerge({}, numbers)
duplicates[#duplicates+1] = { key = 42.0, value = true }
local _, valid = ls.vm.findIndexField(ls.vm.createMultiIndexTable(duplicates), 42)
lt.assertEquals(valid, false)
local fallback = ls.util.tableMerge({}, numbers)
fallback[#fallback+1] = { key = ls.vm.typeValue('number'), value = 'default' }
local dictionary = ls.vm.createMultiIndexTable(fallback)
checkField(dictionary, 42, '21')
checkField(dictionary, 43, '"default"')

local global = [[
Registry = {}
Registry.tools = {}
Registry.tools.ready = true
Registry.tools.pending = queryPending()
]]
for _, result in ipairs { 'Registry.tools', '(Registry["tools"])', 'Registry' } do
    local module, ready = loadModule(global .. 'return ' .. result)
    assert(ready, result)
    if result == 'Registry' then
        module = ls.vm.evaluateTypeField(vm, module, 'tools', 'use.lua')
    end
    checkField(module, 'ready', 'true')
    checkField(module, 'pending', 'any')
    lt.assertEquals(vm.observedModules[uri], true)
    local node = returnRead(assert(vm:getCurrentSnapshot(uri)))
    local _, evaluated = vm:evaluate(uri, node)
    lt.assertEquals(evaluated, false, result)
end

local partialGlobal = loadModule(global .. 'return Registry.tools')
checkField(partialGlobal, 'pending', 'any')
vm:publish('pending.lua', parser.parse('function queryPending() return 12 end'))
local refreshedGlobal = vm:getModuleReturn(uri)
checkField(refreshedGlobal, 'pending', '12')
vm:publish('pending.lua', nil)
vm:publish('extra.lua', parser.parse('Registry.tools.extra = 13'))
checkField(vm:getModuleReturn(uri), 'extra', '13')
vm:publish('extra.lua', parser.parse('Registry.tools.extra = 14'))
checkField(vm:getModuleReturn(uri), 'extra', '14')
vm:publish('extra.lua', nil)
checkField(vm:getModuleReturn(uri), 'pending', 'any')

for _, declaration in ipairs { '', '---@type table\n', '---@alias OpenRegistry table\n---@type OpenRegistry\n' } do
    local library = declaration .. global .. 'local api = Registry\nreturn (api)'
    local exports, complete = loadModule(library)
    assert(complete, library)
    local tools = ls.vm.evaluateTypeField(vm, exports, 'tools', 'use.lua')
    checkField(tools, 'ready', 'true')
    checkField(tools, 'pending', 'any')
    lt.assertEquals(vm.observedModules[uri], true)
end

local folded = loadModule(global .. 'Registry.tools.pending = 1\nreturn Registry.tools')
checkField(folded, 'pending', '1')
local fixed = loadModule('Index = { one = true }\nIndex[false] = queryPending()\nreturn Index')
checkField(fixed, 'one', 'true')
checkField(fixed, false, 'any')

for _, text in ipairs {
    global .. 'Registry.tools[key] = false\nreturn Registry.tools',
    global .. 'return Registry[key]',
    global .. 'if flag then Registry.tools.ready = false end\nreturn Registry.tools',
    global .. 'local function update() Registry.tools.ready = false end\nreturn Registry.tools',
    global .. 'local Registry = {}\nreturn Registry.tools',
    global .. 'local alias = Registry.tools\nalias.ready = false\nreturn alias',
    global .. 'local alias = Registry\nRegistry.tools.ready = false\nreturn alias',
    global .. 'local alias = Registry.tools\nlocal function replace() alias = {} end\nreturn alias',
} do
    local module, ready = loadModule(text)
    assert(not ready or not module or not ls.vm.asType(module)?.fields, text)
end

vm.resolveEnvironment = function (context, source, _, name) ---@async
    if name == 'Cycle' then
        return ls.vm.evaluateNode(context, source, returnRead(assert(vm:getCurrentSnapshot(source))))
    end
end
local _, recursive = loadModule('Registry = { ready = true }\nRegistry.value = Cycle\nreturn Registry')
lt.assertEquals(recursive, false)
for _, expression in ipairs { 'not Cycle', 'Cycle == 1', '1 ~= Cycle', 'not (Cycle > 0)' } do
    local _, ready = loadModule('return ' .. expression)
    lt.assertEquals(ready, false, expression)
end
vm.resolveEnvironment = nil

for _, result in ipairs { 'api', 'api.sub', 'alias' } do
    local exports, ready = loadModule([[
local api = {}
---@type table
api.sub = { first = 1, pending = unavailable() }
local alias = api.sub
alias.extra = 42
return ]] .. result)
    assert(ready, result)
    if result == 'api' then
        exports = ls.vm.evaluateTypeField(vm, exports, 'sub', 'use.lua')
    end
    checkField(exports, 'first', '1')
    checkField(exports, 'pending', 'any')
    checkField(exports, 'extra', '42')
    local _, _, status = ls.vm.evaluateTypeField(vm, exports, 'missing', 'use.lua')
    lt.assertEquals(status, 'unknown', result)
    lt.assertEquals(vm.observedModules[uri], true, result)
end

do
    local unnamed, complete = loadModule([[
local name, data = ...
return { name = name, data = data }
]])
    assert(complete)
    checkField(unnamed, 'name', 'any')
    local a, ready = vm:getModuleReturn(uri, 'one')
    assert(ready)
    checkField(a, 'name', '"one"')
    checkField(a, 'data', 'any')
    local b = vm:getModuleReturn(uri, 'two')
    checkField(b, 'name', '"two"')
    checkField(vm:getModuleReturn(uri, 'one'), 'name', '"one"')
    checkField(vm:getModuleReturn(uri), 'name', 'any')
    vm:releaseValues()
    checkField(vm:getModuleReturn(uri, 'two'), 'name', '"two"')
    checkField(vm:getModuleReturn(uri, 'one'), 'name', '"one"')
    checkField(vm:getModuleReturn(uri), 'name', 'any')
end

do
    loadModule([[
do
    local prefix = (...) .. '.'
    return { path = prefix .. 'Button' }
end
]])
    local ui = vm:getModuleReturn(uri, 'ui')
    checkField(ui, 'path', '"ui.Button"')
    assert(rawequal(vm:getModuleReturn(uri, 'ui'), ui))
end

do
    local ordinary = loadModule([[
local function inner(...) return ... end
return { run = inner }
]])
    assert(rawequal(vm:getModuleReturn(uri, 'one'), ordinary))
    assert(rawequal(vm:getModuleReturn(uri, 'two'), ordinary))
end
