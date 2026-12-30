local parser = require 'parser'
local vm = ls.vm.create()
local version = 0

---@async
---@param uri Uri
---@param text string
local function publish(uri, text)
    version = version + 1
    vm:setParseState(uri, version, 1)
    assert(vm:parseSnapshot({
        awaitRequest = function () return parser.parse(text) end,
    }, uri, { text = text, version = version, configRevision = 1 }))
end

local original = [[
---@class Catalog
local api = {}
function api:read() return 1 end
return api
]]

publish('api', original)
publish('direct', '---@type Catalog\nlocal c\nreturn c:read()')
publish('derived', '---@class Special: Catalog\nlocal C = {}')
publish('useDerived', '---@type Special\nlocal c\nreturn c:read()')
publish('indirect', 'return 1')
publish('import', 'return 2')
publish('unrelated', 'return 3')
vm:observeFile('import', 'api')
vm:observeFile('indirect', 'import')

local unchanged = vm:diagnosticRevision('unrelated')
for _, text in ipairs {
    (original:gsub('return 1', 'return false')),
    (original:gsub(':read', ':find')),
    (original:gsub('function api:read%(%) return 1 end', 'api.active = true')),
    'local api = {}\nreturn api',
    original,
} do
    local before = vm.generation
    publish('api', text)
    for _, uri in ipairs { 'api', 'direct', 'derived', 'useDerived', 'import', 'indirect' } do
        assert(vm:diagnosticRevision(uri) > before, uri)
    end
    lt.assertEquals(vm:diagnosticRevision('unrelated'), unchanged, text)
end

for _, text in ipairs {
    'function api:read() end',
    'local api = other\nfunction api:read() end',
    'local api = {}\napi = other\nfunction api:read() end',
    'local api = {}\nfunction api.sub:read() end',
    'local api = {}\nfunction api:read() end\nfunction other:read() end',
    'local api = {}\nfunction api:write() self.field = true end',
    '---@type Catalog\nlocal api = {}\nfunction api:read() end',
} do
    local before = vm.generation
    publish('api', text)
    assert(vm:diagnosticRevision('unrelated') > before, text)
    before = vm.generation
    publish('api', original)
    assert(vm:diagnosticRevision('unrelated') > before, text)
end
