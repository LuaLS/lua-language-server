---@async
local function checkVersions(text, versions, expected)
    TEST_FRAME(text, function (_, uri, scope)
        local source = assert(scope:getDocument(uri)).text
        local actual = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'version-mismatch' then
                actual[#actual+1] = source:sub(diag.start + 1, diag.finish)
            end
        end
        table.sort(actual)
        lt.assertEquals(actual, expected)
    end, { ['Lua.runtime.libraryVersions'] = versions })
end

local source = [[
---@version love >=11.4
local function play() end
---@version love >=11.4
function render() end
local api = {}
---@version love >=11.4
function api.update() end
play()
render()
api.update()
local render = function () end
render()
local other = { update = function () end }
other.update()
]]
checkVersions(source, { love = '11.3' }, { 'play', 'render', 'update' })
checkVersions(source, { love = '11.4.0' }, {})
checkVersions(source, { love = '11.10' }, {})
checkVersions(source, { unknown = '1.0' }, {})
checkVersions(source, {}, {})

checkVersions([[
---@version sdk >=2
function replaced() end
function replaced() end
replaced()
]], { sdk = '1' }, {})

checkVersions([[
local api = {}
---@version sdk >=2
function api.start() end
api['start']()
]], { sdk = '1' }, { "'start'" })

---@async
local function checkRuntime(version, options, text, expected, expectedUnknown)
    TEST_FRAME(text, function (_, uri, scope)
        scope:buildRoots({})
        local root
        for _, item in ipairs(scope.roots) do
            if item.kind == 'builtin' then root = item break end
        end
        local dir = assert(root).uri
        local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
        local lib <close> = test.openBuiltin(scope, dir / 'table.lua')
        local debugger <close> = test.openBuiltin(scope, dir / 'debug.lua')
        local file = assert(ls.file.get(uri))
        ls.file.setClientText(uri, assert(file.serverText), file.clientVersion + 1)
        assert(scope:awaitSnapshot(uri))
        local actual, unknown = {}, {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'version-mismatch' then
                lt.assertEquals(diag.level, ls.spec.DiagnosticSeverity.Warning)
                assert(diag.message:find(version, 1, true))
                actual[#actual+1] = text:sub(diag.start + 1, diag.finish)
            elseif diag.code == 'undefined-global' or diag.code == 'type-undefined-field' then
                unknown[#unknown+1] = text:sub(diag.start + 1, diag.finish)
            end
        end
        table.sort(actual)
        lt.assertEquals(actual, expected)
        if expectedUnknown then
            table.sort(unknown)
            lt.assertEquals(unknown, expectedUnknown)
        end
        scope.roots = {}
    end, {
        ['Lua.runtime.version'] = version,
        ['Lua.runtime.builtin'] = options,
    })
end

checkRuntime('Lua 5.4', {}, [[
table.create(1)
getfenv()
local table = {}
table.create(1)
]], { 'create', 'getfenv' })
checkRuntime('Lua 5.5', {}, 'table.create(1)', {})
local fallback = [[
local getuservalue = debug.getuservalue or debug.getfenv
local unpack = (table.unpack) or unpack
]]
checkRuntime('Lua 5.5', {}, fallback, {}, {})
checkRuntime('Lua 5.1', {}, fallback, {}, {})
checkRuntime('Lua 5.1', {}, [[
local unpacked = table['unpack'] or unpack
if table['unpack'] then table.unpack({}) end
local missing = table["unpack"]
local typo = table['unpakk']
]], { '"unpack"' }, { "'unpakk'" })
checkRuntime('Lua 5.4', {}, [[
if table.create then table['create'](10) end
if table['create'] ~= nil then table['create'](10) end
]], {}, {})
checkRuntime('Lua 5.5', {}, [[
local get = debug.getfenv
local result = debug.getfenv(1) or {}
local old = getfenv
---@diagnostic disable-next-line: version-mismatch
debug.getfenv(1)
---@diagnostic disable-next-line: type-undefined-field
debug.getfenv(1)
local typo = debug.getfenx or getfenx
]], { 'getfenv', 'getfenv', 'getfenv', 'getfenv' }, { 'getfenx', 'getfenx' })
checkRuntime('Lua 5.4', {}, [[
if table.create then table.create(10) end
local lib = table
if lib.create ~= nil then lib.create(10) end
if getfenv then getfenv(1) end
if not getfenv then print(1) else getfenv(1) end
if print and table.create then table.create(10) end
if getfenv and print then getfenv(1) end
if print and getfenv then getfenv(1) end
local env = getfenv and getfenv(1)
local t = table.create and table.create(10)
]], {}, {})
checkRuntime('Lua 5.4', {}, [[
if not table.create then table.create(10) end
if getfenv == nil then getfenv(1) end
if table.create or getfenv then table.create(10) end
if table.create or getfenv then getfenv(1) end
getfenv(1)
table.create(10)
]], { 'create', 'create', 'create', 'getfenv', 'getfenv', 'getfenv' }, {})

checkVersions([[
---@version sdk >=2
local function title() end
local name = title or tostring
]], { sdk = '1' }, { 'title' })
checkRuntime('Lua 5.4', {}, 'jit.on()\nffi.new()', { 'jit' })
checkRuntime('Lua 5.4', { jit = 'disable' }, 'jit.on()', {})
checkRuntime('Lua 5.4', { table = 'disable' }, 'table.create(1)', {})
checkRuntime('Lua 5.4', {}, [[
local lib = table
lib = {}
lib.create(1)
]], {})
checkRuntime('Lua 5.4', { ['table.create'] = 'enable' }, 'table.create(1)', {})
checkRuntime('Lua 5.4', { ['table.create'] = 'disable' }, 'table.create(1)', {})
checkRuntime('Lua 5.4', {}, [[
function table.create(n) return {} end
table.create(1)
]], {})

checkRuntime('Lua 5.4', {}, [[
local lib = table
lib.create(1)
]], { 'create' })

checkVersions([[
---@class Engine
---@version sdk >=2.1
---@field title string
---@type Engine
local object
print(object.title)
]], { sdk = '2.0' }, { 'title' })

checkVersions([[
---@version sdk <2.0
local function old() end
---@version sdk <=2
local function current() end
---@version sdk >2
local function nextVersion() end
---@version sdk 2.0.0
local function exact() end
old()
current()
nextVersion()
exact()
]], { sdk = '2' }, { 'nextVersion', 'old' })

do
    local root = test.rootUri / 'version-workspaces'
    local shared = root / 'shared'
    local uri = shared / 'main.lua'
    local api = shared / 'api.lua'
    local server <close> = ls.scope.create('version-server', root / 'server')
    local client <close> = ls.scope.create('version-client', root / 'client')
    local source = 'table.create(1)\nrender()\nengine.draw()'
    local file <close> = ls.file.setClientText(uri, source, 1)
    local definitions <close> = ls.file.setServerText(api, [[
---@version love >=11.4
function render() end
engine = {}
---@version love >=11.4
function engine.draw() end
]])

    ---@async
    local function mount(scope, runtime, version)
        scope.config:set(scope.uri, 'Lua.runtime.version', runtime)
        scope.config:set(scope.uri, 'Lua.runtime.libraryVersions', { love = version })
        scope:buildRoots({})
        scope.roots[#scope.roots+1] = New 'Scope.Root' (scope, 'shared', shared, scope.fs, scope.config)
        scope.config:setRoots(scope.uri, { shared })
        for _, item in ipairs(scope.roots) do
            if item.kind == 'builtin' then
                return test.openBuiltin(scope, item.uri / 'table.lua')
            end
        end
    end

    local a <close> = mount(server, 'Lua 5.4', '11.10')
    local b <close> = mount(client, 'Lua 5.5', '11.3')
    ---@async
    local function check(scope, expected)
        assert(ls.scope.selectContext(uri, scope.uri))
        assert(ls.scope.find(uri) == scope)
        lt.assertEquals(scope.config:get(uri, 'Lua.runtime.version'), scope.config:get(scope.uri, 'Lua.runtime.version'))
        lt.assertEquals(scope.config:get(uri, 'Lua.runtime.libraryVersions'), scope.config:get(scope.uri, 'Lua.runtime.libraryVersions'))
        assert(scope:awaitSnapshot(api))
        local snapshot = assert(scope:awaitSnapshot(uri))
        local actual = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'version-mismatch' then
                actual[#actual+1] = source:sub(diag.start + 1, diag.finish)
            end
        end
        table.sort(actual)
        lt.assertEquals(actual, expected)
        for node, name in pairs(snapshot.data) do
            if name == 'render' and snapshot.kind[node] == 'read' then
                assert(scope.vm:getDefinitions(uri, node)?[api])
            end
        end
    end

    check(server, { 'create' })
    check(client, { 'draw', 'render' })
    check(server, { 'create' })
    client.config:set(client.uri, 'Lua.runtime.libraryVersions', { love = '11.4' })
    check(client, {})
    client.config:set(client.uri, 'Lua.runtime.libraryVersions', { love = '11.3' })
    ls.file.setServerText(api, 'function render() end\nengine = {}\nfunction engine.draw() end')
    check(client, {})
end
