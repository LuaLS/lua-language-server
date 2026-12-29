local catalog = require 'addon.catalog'
local files = require 'addon.files'
local inflate = require 'addon.inflate'
local digest = require 'addon.sha256'.digest
local selection = require 'addon.selection'

do
    local windows = require 'addon.windows-download'
    assert(windows.retry(35, 'schannel: CRYPT_E_NO_REVOCATION_CHECK (0x80092012)'))
    assert(not windows.retry(35, 'schannel: CRYPT_E_REVOKED (0x80092010)'))
    assert(not windows.retry(60, '0x80092012'))
    assert(not windows.retry(35, nil))
    local request = windows.request('https://example.com/', 123)
    lt.assertEquals(request.env?.LUALS_DOWNLOAD_URL, 'https://example.com/')
    lt.assertEquals(request.env?.LUALS_DOWNLOAD_LIMIT, '123')
end

do
    local root = 'untitled:///virtual-addon'
    local scope <close> = ls.scope.create('virtual-addon', root)
    scope.config:applyRC(root / '.luarc.json', {
        ['workspace.addons'] = { 'penlight' },
        ['workspace.addonOptions'] = { penlight = { path = './libs' } },
    })
    assert(require 'addon.workspace'.prepare(scope) == nil)
    assert(not scope.addonStore)
    assert(not scope.config.addonSettings)
end

lt.assertEquals(digest(''), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855')
lt.assertEquals(digest('abc'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad')
lt.assertEquals(digest(('a'):rep(64)), 'ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb')
lt.assertEquals(inflate.decode('\1\3\0\252\255abc', 3), 'abc')
lt.assertEquals(inflate.decode('\x4b\x4c\x4a\x06\0', 3), 'abc')
assert(not inflate.decode('\x4b\x4c\x4a\x06\0', 2))
assert(not inflate.decode('\x4b\x4c\x4a\x06', 3))
assert(not inflate.decode('\1\3\0\0\0abc', 3))
assert(not inflate.decode('\7', 0))
assert(files.member('library/目录/abc.lua'))
for _, path in ipairs {
    '..', '/tmp/a', 'library/../config.json', 'library/./x.lua', 'library//a.lua',
    'library\\file.lua', 'C:/x.lua', 'library/CON.lua', 'lib/aux', 'lib/x.lua.',
    'library/lpt1.txt', 'x./foo', 'x /foo', 'lib/x.lua:extra', 'lib/\0.lua',
} do
    assert(not files.member(path), path)
end

do
    ---@param revision integer
    ---@param minimum string
    ---@return Addon.Revision
    local function record(revision, minimum)
        return {
            revision = revision,
            minimum = minimum,
            release = 'v' .. revision,
            sha256 = ('a'):rep(64),
            size = 120,
            dependencies = {},
        }
    end
    local a, b, c = record(1, '4.0.7'), record(2, '4.0.7'), record(3, '4.0.10')
    assert(catalog.valid(a))
    local history = { c, a, b }
    assert(catalog.select(history, '4.0.10-preview') == c)
    assert(catalog.select(history, '4.0.9') == b)
    assert(not catalog.select(history, '4.0.6'))
    assert(not catalog.select(history, '<Unknown>'))
    assert(catalog.covers(b, a))
    assert(not catalog.covers(c, a))
    assert(not catalog.covers(a, b))
    assert(not catalog.valid(record(1, '4.invalid')))
    a.release = '../another'
    assert(not catalog.valid(a))
    local shipped = assert(catalog.read(true))
    assert(catalog.select(shipped.packages.bee))
    for _, revisions in pairs(shipped.packages) do
        local selected = catalog.select(revisions)
        if selected then
            for _, dependency in ipairs(selected.dependencies) do
                assert(catalog.select(shipped.packages[dependency]))
            end
        end
    end
end

do
    local seen = {}
    ---@param name string
    ---@return Addon.Package
    local function get(name)
        seen[#seen+1] = name
        local dependencies = name == 'dep' and { 'indirect' } or { 'dep' }
        return { name = name, path = '', features = {}, base = {}, directories = {}, dependencies = dependencies }
    end
    local entries = selection.collect({ 'a', 'b' }, {}, get)
    lt.assertEquals(seen, { 'a', 'b', 'dep' })
    lt.assertEquals(entries[3]?.parents, { 'a', 'b' })
    assert(not entries[3]?.explicit)
    local more = selection.collect({ 'a', 'dep' }, {}, get)
    assert(more[2]?.explicit)
    lt.assertEquals(more[3]?.name, 'indirect')
end

do
    local uri = test.rootUri / 'addon-layers'
    local config = ls.config.create(uri)
    config:applyRC(uri / '.luarc.json', {
        ['runtime.version'] = 'Lua 5.4',
        ['runtime.libraryVersions'] = { game = '1.0' },
        ['diagnostics.globals'] = { 'User', 'Shared' },
        ['workspace.addons'] = { 'a', 'a', 'b' },
        ['workspace.addonOptions'] = { dep = { features = { globals = false, limit = 0, title = '' } } },
    })
    local first = {
        ['Lua.diagnostics.globals'] = { 'One', 'Shared' },
        ['Lua.runtime.version'] = 'Lua 5.1',
        ['Lua.runtime.libraryVersions'] = { game = '2.0', other = '3' },
        ['[**/manifest.lua]'] = { ['runtime.environment'] = 'ManifestEnv' },
    }
    local second = { ['Lua.diagnostics.globals'] = { 'Shared', 'Two' } }
    config:setAddonSettings { first, second }
    lt.assertEquals(config:get(uri, 'Lua.workspace.addons'), { 'a', 'b' })
    lt.assertEquals(config:get(uri, 'Lua.workspace.addonOptions').dep.features, { globals = false, limit = 0, title = '' })
    lt.assertEquals(config:get(uri, 'Lua.runtime.version'), 'Lua 5.4')
    lt.assertEquals(config:get(uri, 'Lua.runtime.libraryVersions'), { game = '1.0', other = '3' })
    lt.assertEquals(config:get(uri, 'Lua.diagnostics.globals'), { 'One', 'Shared', 'Two', 'User' })
    local manifest = uri / 'test/manifest.lua'
    lt.assertEquals(config:get(manifest, 'Lua.runtime.environment'), 'ManifestEnv')
    assert(config:get(uri / 'test/a.lua', 'Lua.runtime.environment') ~= 'ManifestEnv')
    local worker = ls.config.create(uri)
    worker:setAddonSettings(ls.util.deepCopy(assert(config.addonSettings)))
    lt.assertEquals(worker:get(manifest, 'Lua.runtime.environment'), 'ManifestEnv')
    config:setAddonSettings { second }
    lt.assertEquals(config:get(uri, 'Lua.diagnostics.globals'), { 'Shared', 'Two', 'User' })
    assert(config:get(manifest, 'Lua.runtime.environment') ~= 'ManifestEnv')
    config:setAddonSettings(nil)
    lt.assertEquals(config:get(uri, 'Lua.diagnostics.globals'), { 'User', 'Shared' })
    lt.assertEquals(config:get(uri, 'Lua.runtime.libraryVersions'), { game = '1.0' })
end
