local function setup(path)
    local root = 'file:///addon-project'
    ---@type FileSystem
    local fs = {}
    function fs.getType()
        return 'directory'
    end
    local scope = ls.scope.create('addons', root, fs)
    scope.config:setClient('Lua.addonRepositoryPath', path)
    scope.config:applyRC(root / '.luarc.json', {
        ['workspace.library'] = { '${addons}/love2d/library', '${addons}/../outside', '${addons}/%2E%2E/库 1', './lib' },
    })
    return scope
end

do
    local a <close> = setup('file:///first')
    local b <close> = setup('file:///second')
    a:buildRoots({})
    b:buildRoots({})
    lt.assertEquals(a.includeUris, { 'file:///first/love2d/library', ls.uri.encode('/first/%2E%2E/库 1'), 'file:///addon-project/lib' })
    lt.assertEquals(b.includeUris, { 'file:///second/love2d/library', ls.uri.encode('/second/%2E%2E/库 1'), 'file:///addon-project/lib' })
    a.config:setClient('Lua.addonRepositoryPath', nil)
    a:buildRoots({})
    lt.assertEquals(a.includeUris, { 'file:///addon-project/lib' })
end

do
    local saved = ls.server
    local options = { storagePath = 'file:///user' }
    ls.server = { client = { params = { initializationOptions = options } } } --[[@as LanguageServer]]
    local scope <close> = setup(nil)
    scope:buildRoots({})
    lt.assertEquals(scope.includeUris[1], 'file:///user/addonManager/addons/love2d/library')
    options.addonsPath = 'file:///other'
    scope:buildRoots({})
    ls.server = saved
    lt.assertEquals(scope.includeUris[1], 'file:///other/love2d/library')
end

do
    local scope <close> = setup('file:///first')
    scope.config.workspaceFolderNames = { ['file:///other'] = 'Team' }
    scope.config:applyRC(scope.uri / '.luarc.json', {
        ['workspace.library'] = {
            Local = '${workspaceFolder}/sdk',
            Team = { path = '${workspaceFolder:Team}/api', imports = { 'Local' }, ignoreDir = { 'test' } },
            Unknown = '$LUALS_TEST_UNDEFINED_LIBRARY_4217/absent',
        },
    })
    scope:buildRoots({})
    lt.assertEquals(scope.includeUris, { scope.uri / 'sdk', 'file:///other/api' })
    lt.assertEquals(scope.typeLibraries, {
        Local = { uri = scope.uri / 'sdk' },
        Team = { uri = 'file:///other/api', imports = { 'Local' } },
    })
    lt.assertEquals(assert(scope:findRoot('file:///other/api')).libraryIgnores, { 'test' })
end
