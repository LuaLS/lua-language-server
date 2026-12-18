---@diagnostic disable: invisible

local function createRoot(scope, uri, fs)
    local root = New 'Scope.Root' (scope, 'workspace', uri, fs, scope.config)
    scope.roots[#scope.roots+1] = root
    return root
end

-- 重命名可能先收到新路径通知，稍后才能读取。新事件必须能撤销旧读取。
do
    local folder = 'file:///watch-retry'
    local uri = folder / 'moved.lua'
    local scope <close> = ls.scope.create('watch-retry', folder)
    local attempts = 0
    local responses = { [2] = 'return 42' }
    local fs = {}
    function fs.read()
        attempts = attempts + 1
        return responses[attempts]
    end
    local root = createRoot(scope, folder, fs)
    root:_onFileCreate(uri)
    lt.assertEquals(ls.file.get(uri):getText(), 'return 42')
    lt.assertEquals(attempts, 2)
    root:_onFileDelete(uri)

    attempts = 0
    responses = {}
    root:_onFileCreate(uri)
    lt.assertEquals(attempts, 3)
    lt.assertEquals(ls.file.get(uri), nil)

    attempts = 0
    ls.await.call(function ()
        root:refreshFile(uri)
    end)
    root:_onFileDelete(uri)
    ls.await.sleep(0.04)
    lt.assertEquals(attempts, 1)
    lt.assertEquals(ls.file.get(uri), nil)

    ls.await.call(function ()
        root:_onFileCreate(uri)
    end)
    responses[3] = ''
    root:refreshFile(uri)
    ls.await.sleep(0.04)
    lt.assertEquals(attempts, 3)
    lt.assertEquals(ls.file.get(uri):getText(), '')
    root:_onFileDelete(uri)
end

-- 默认编码在首次加载和监听重读时都要修复非法 UTF-8。
do
    local folder = 'file:///source-encoding'
    local uri = folder / 'text.lua'
    local content = '-- A\xFFB'
    ---@type FileSystem
    local fs = {}
    function fs.getType(path)
        return path == folder and 'directory' or 'file'
    end
    function fs.getChilds()
        return { uri }
    end
    function fs.read(path)
        if path == uri then
            return content
        end
        return nil
    end
    local scope <close> = ls.scope.create('source-encoding', folder, fs)
    local root = createRoot(scope, folder, fs)
    root:load(folder, {}, function () end)
    lt.assertEquals(ls.file.get(uri):getText(), '-- A�B')

    content = '-- 中\xE4\xB8'
    root:refreshFile(uri)
    lt.assertEquals(ls.file.get(uri):getText(), '-- 中�')
end

-- 关闭工作区后，轮询列表不应继续持有根目录。
do
    ---@type Scope.Root[]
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
    ---@type FileSystem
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

    lt.assertEquals(scope.roots[1].priority, 0)
    lt.assertEquals(scope.roots[2].kind, 'builtin')
    lt.assertEquals(scope.roots[2].priority, -100)
    local library = assert(scope:findRoot('file:///ignore-root/meta/x.lua'))
    lt.assertEquals(library.kind, 'library')
    lt.assertEquals(library.priority, 0)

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

    local generated = New 'Scope.Root' (scope, 'builtin', scope.uri / 'meta' / 'generated', fs, scope.config)
    scope.roots[#scope.roots+1] = generated
    generated:initGlob({})
    lt.assertEquals(scope:isIgnored(generated.uri / 'basic.lua'), true)
end
