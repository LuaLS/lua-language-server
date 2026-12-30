TEST_FRAME('', function (_, uri, scope)
    scope:buildRoots({})
    local root, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local packageUri = meta.uri / 'package.lua'
    local library <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    assert(scope:awaitSnapshot(packageUri))
    local source = root.uri / 'registry.lua'
    local extension = root.uri / 'extra.lua'
    for _, path in ipairs { uri, source, extension } do root.uriSet[path] = true end
    local text = [[
---@meta
Registry = { version = 1, env = { ready = true, [true] = 9 }, current = 0, [false] = 10 }
Registry.current = 2
Registry.current = 3
Registry.env.path = 'test'
Registry.children = { value = 4 }
Registry['mode'] = 5
Registry[7] = 42
Registry[true] = false
function Registry.run() end
---@class BasePoint
---@field tag string
local Base = {}
---@class Registry.Point : BasePoint
---@field x number
Registry.Point = { x = 1, name = 'point' }
function Registry.Point.create() end
Registry.Point[8] = 7
Registry.nested = {}
---@class Registry.Inner
---@field flag boolean
Registry.nested.inner = {}
function Registry.nested.inner.run() end
return Registry
]]
    local extra = [[
Registry.extra = { valid = true }
]]
    local code = [[
local api = require 'registry'
local alias = api
return api.version, alias.current, api.env.ready, api.env.path, api.children.value,
       api.mode, api.run(), alias.extra.valid, Registry.version, Registry.env.path,
       api.Point.x, api.Point.tag, api.Point.name, api.Point.create(), alias.nested.inner.flag,
       api[7], alias[true], api[false], api.env[true], api.Point[8]
]]
    local file <close> = ls.file.setServerText(source, text)
    local part <close> = ls.file.setServerText(extension, extra)
    local user <close> = ls.file.setServerText(uri, code)
    for _, path in ipairs { source, extension, uri } do assert(scope:awaitSnapshot(path)) end
    local function check(read, target, declaration, key) ---@async
        local start = assert(code:find(read, 1, true)) + #read - 2
        local locations = ls.feature.definition(uri, start)
        lt.assertEquals(#locations, 1, read)
        local targetText = target == source and text or extra
        local offset = assert(targetText:find(declaration, 1, true)) - 1
        lt.assertEquals(locations[1].uri, target, read)
        lt.assertEquals(locations[1].range, { offset, offset + #key }, read)
    end
    check('api.version', source, 'version =', 'version')
    check('alias.current', source, 'current = 3', 'current')
    check('api.env', source, 'env =', 'env')
    check('api.env.ready', source, 'ready =', 'ready')
    check('api.env.path', source, 'path =', 'path')
    check('api.children', source, 'children =', 'children')
    check('api.children.value', source, 'value =', 'value')
    check('api.mode', source, "'mode'", "'mode'")
    check('api.run', source, 'run()', 'run')
    check('api[7', source, '7]', '7')
    check('alias[true', source, 'true] = false', 'true')
    check('api[false', source, 'false]', 'false')
    check('api.env[true', source, 'true] = 9', 'true')
    check('api.Point[8', source, '8]', '8')
    check('alias.extra', extension, 'extra =', 'extra')
    check('alias.extra.valid', extension, 'valid =', 'valid')
    check('Registry.version', source, 'version =', 'version')
    check('Registry.env.path', source, 'path =', 'path')
    check('api.Point.x', source, 'x number', 'x')
    check('api.Point.tag', source, 'tag string', 'tag')
    check('api.Point.name', source, 'name =', 'name')
    check('api.Point.create', source, 'create()', 'create')
    check('alias.nested.inner.flag', source, 'flag boolean', 'flag')
    text = '\n' .. text:gsub('Registry.current = 3\n', '')
    file:setServerText(text)
    assert(scope:awaitSnapshot(source))
    check('alias.current', source, 'current = 2', 'current')
    check('api.env.path', source, 'path =', 'path')
    text = text:gsub('return Registry', 'return Registry.Point')
    file:setServerText(text)
    code = code:gsub('api%.Point%.', 'api.')
    user:setServerText(code)
    assert(scope:awaitSnapshot(source))
    assert(scope:awaitSnapshot(uri))
    check('api.x', source, 'x number', 'x')
    check('api.tag', source, 'tag string', 'tag')
    check('api.name', source, 'name =', 'name')
    local previous = text
    text = text:gsub('%-%-%-@class Registry%.Point : BasePoint\n%-%-%-@field x number\n', '')
    file:setServerText(text)
    assert(scope:awaitSnapshot(source))
    check('api.x', source, 'x = 1', 'x')
    text = previous:gsub('return Registry%.Point', 'return Registry')
    file:setServerText(text)
    assert(scope:awaitSnapshot(source))
    extra = '\n\n' .. extra
    part:setServerText(extra)
    assert(scope:awaitSnapshot(extension))
    check('alias.extra.valid', extension, 'valid =', 'valid')
    text = [[
Timer = {}
---@param date? table
---@return integer
---@nodiscard
function Timer.now(date) end
]]
    extra = [[
local original = Timer.now
local function update()
    Timer.now = function(date) return original(date) end
end
]]
    code = 'local clock = Timer\nreturn Timer.now(), clock.now()'
    file:setServerText(text)
    part:setServerText(extra)
    user:setServerText(code)
    for _, path in ipairs { source, extension, uri } do assert(scope:awaitSnapshot(path)) end
    for _, read in ipairs { 'Timer.now', 'clock.now' } do
        local at = assert(code:find(read, 1, true)) + #read - 2
        local locations = ls.feature.definition(uri, at)
        lt.assertEquals(#locations, 2, read)
        local hover = assert(ls.feature.hover(uri, at))
        local signature = false
        for _, item in ipairs(hover.items) do
            if item.label and item.label:find('date?: table', 1, true) then signature = true end
        end
        assert(signature, read)
        local targets = {
            [source] = assert(text:find('now', 1, true)) - 1,
            [extension] = assert(extra:find('now =', 1, true)) - 1,
        }
        for _, location in ipairs(locations) do
            local offset = assert(targets[location.uri])
            lt.assertEquals(location.range, { offset, offset + 3 }, read)
            targets[location.uri] = nil
        end
    end
    for _, path in ipairs { uri, source, extension } do root.uriSet[path] = nil end
    for _, path in ipairs { packageUri, source, extension } do scope.vm:publish(path, nil) end
end)
