---@diagnostic disable: invisible

local function createRoot(scope, uri, fs)
    local root = New 'Scope.Root' (scope, 'workspace', uri, fs, scope.config)
    scope.roots[#scope.roots+1] = root
    return root
end

-- 关闭工作区后，轮询列表不应继续持有根目录。
do
    local roots = setmetatable({}, { __mode = 'v' })
    local function openAndClose()
        local uri = ls.env.ROOT_URI / 'test' / 'project'
        local scope <close> = ls.scope.create('watch-lifetime', uri)
        local root = createRoot(scope, uri, scope.fs)
        root:startWatch()
        roots[1] = root
    end
    openAndClose()
    collectgarbage('collect')
    collectgarbage('collect')
    lt.assertEquals(roots[1], nil)
end

do
    local files = {
        ['file:///ignore-root/root.lua']         = '',
        ['file:///ignore-root/meta/x.lua']        = '---@class IgnoredLibraryType',
        ['file:///ignore-root/script/y.lua']      = '',
        ['file:///ignore-root/script/meta/x.lua'] = '---@class VisibleLibraryType',
    }
    local dirs = {
        ['file:///ignore-root']             = { 'file:///ignore-root/root.lua', 'file:///ignore-root/meta', 'file:///ignore-root/script' },
        ['file:///ignore-root/meta']        = { 'file:///ignore-root/meta/x.lua' },
        ['file:///ignore-root/script']      = { 'file:///ignore-root/script/y.lua', 'file:///ignore-root/script/meta' },
        ['file:///ignore-root/script/meta'] = { 'file:///ignore-root/script/meta/x.lua' },
    }
    local fs = {}
    function fs.getType(uri)
        if dirs[uri] then
            return 'directory'
        end
        return 'file'
    end
    function fs.getChilds(uri)
        return dirs[uri]
    end
    function fs.read(uri)
        return files[uri]
    end

    local scope <close> = ls.scope.create('ignore-test', 'file:///ignore-root', fs)
    scope.config:set('file:///ignore-root', 'Lua.workspace.ignoreDir', { '/meta' })

    local root = createRoot(scope, 'file:///ignore-root', fs)

    local found = {}
    root:load(root.uri, {}, function (event, _, uri)
        if event == 'finding' then
            found[#found+1] = uri
        end
    end)

    table.sort(found)
    lt.assertEquals(found, {
        'file:///ignore-root/root.lua',
        'file:///ignore-root/script/meta/x.lua',
        'file:///ignore-root/script/y.lua',
    })

    scope.config:set('file:///ignore-root', 'Lua.workspace.ignoreDir', { 'meta' })

    local root2 = createRoot(scope, 'file:///ignore-root', fs)

    local found2 = {}
    root2:load(root2.uri, {}, function (event, _, uri)
        if event == 'finding' then
            found2[#found2+1] = uri
        end
    end)

    table.sort(found2)
    lt.assertEquals(found2, {
        'file:///ignore-root/root.lua',
        'file:///ignore-root/script/y.lua',
    })

    scope.config:set('file:///ignore-root', 'Lua.workspace.ignoreDir', { '/meta' })
    scope.config:set('file:///ignore-root', 'Lua.workspace.library', { 'meta', 'script/meta', 'meta', '.' })
    scope:buildRoots({})

    local foundByKind = { workspace = {}, library = {} }
    for _, configured in ipairs(scope.roots) do
        local foundInRoot = foundByKind[configured.kind]
        if foundInRoot then
            configured:load(configured.uri, {}, function (event, _, uri)
                if event == 'finding' then
                    foundInRoot[#foundInRoot+1] = uri
                end
            end)
        end
    end
    table.sort(foundByKind.workspace)
    table.sort(foundByKind.library)
    lt.assertEquals(foundByKind.workspace, {
        'file:///ignore-root/root.lua',
        'file:///ignore-root/script/y.lua',
    })
    lt.assertEquals(foundByKind.library, {
        'file:///ignore-root/meta/x.lua',
        'file:///ignore-root/script/meta/x.lua',
    })
    for _, uri in ipairs(foundByKind.library) do
        lt.assertEquals(scope:testUri(uri), 'include')
        lt.assertEquals(scope:isIgnored(uri), false)
    end
    assert(scope.vm:getClassDeclarations('IgnoredLibraryType'))
    assert(scope.vm:getClassDeclarations('VisibleLibraryType'))

    local generated = New 'Scope.Root' (scope, 'meta', scope.uri / 'meta' / 'generated', fs, scope.config)
    scope.roots[#scope.roots+1] = generated
    generated:initGlob({})
    lt.assertEquals(scope:isIgnored(generated.uri / 'basic.lua'), true)
end
