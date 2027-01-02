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
    lt.assertEquals(assert(ls.file.get(uri)):getText(), 'return 42')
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
    lt.assertEquals(assert(ls.file.get(uri)):getText(), '')
    root:_onFileDelete(uri)
end

-- 监听刷新返回时，磁盘变更已经发布，未保存的客户端正文仍优先。
do
    local folder = 'file:///watch-snapshot'
    local uri = folder / 'module.lua'
    local scope <close> = ls.scope.create('watch-snapshot', folder)
    local content = 'return 1'
    local root = createRoot(scope, folder, {
        read = function () return content end,
    })
    root:_onFileCreate(uri)
    local first = assert(scope.vm:getCurrentSnapshot(uri))
    content = 'return 2'
    root:refreshFile(uri)
    local second = assert(scope.vm:getCurrentSnapshot(uri))
    assert(first ~= second)

    local file = ls.file.setClientText(uri, 'return 3', 1)
    local edited = assert(scope:awaitSnapshot(uri))
    content = 'return 4'
    root:refreshFile(uri)
    assert(scope.vm:getCurrentSnapshot(uri) == edited)
    lt.assertEquals(file:getText(), 'return 3')
    lt.assertEquals(file.serverText, content)
    ls.file.removeByClient(uri)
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
    lt.assertEquals(assert(ls.file.get(uri)):getText(), '-- A�B')

    content = '-- 中\xE4\xB8'
    root:refreshFile(uri)
    lt.assertEquals(assert(ls.file.get(uri)):getText(), '-- 中�')
end

-- Linux 的监控按项目复用，只包含扫描实际访问的目录，作用域关闭时同步释放。
do
    local native = require 'bee.filewatch'
    local create = native.create
    local restore <close> = ls.gc.node(function () native.create = create end)
    local created, closed = 0, 0
    local watched = {}
    local recursive
    local eventPath
    function native.create()
        created = created + 1
        local watcher = setmetatable({}, { __close = function () closed = closed + 1 end })
        function watcher:set_recursive(value)
            recursive = value
            return true
        end
        function watcher:set_follow_symlinks()
            return true
        end
        function watcher:add(path)
            watched[ls.uri.encode(path)] = true
        end
        function watcher:select()
            local path = eventPath
            eventPath = nil
            if path then return 'modify', path end
            return nil, nil
        end
        return watcher
    end

    local folder = test.rootUri / 'watch-dirs'
    local source = folder / 'src'
    local library = test.rootUri / 'external-directory'
    ---@type FileSystem
    local fs = {}
    function fs.getType()
        return 'directory'
    end
    function fs.getChilds(dir)
        if dir == folder then return { source, folder / '.git', folder / 'cache', folder / 'skip' } end
        return {}
    end
    function fs.read(uri)
        if uri == folder / '.gitignore' then return 'skip/' end
        return nil
    end
    local scope <close> = ls.scope.create('watch-dirs', folder, fs)
    scope.config:set(folder, 'Lua.workspace.ignoreDir', { 'cache/' })
    local root = createRoot(scope, folder, fs)
    local extra = New 'Scope.Root' (scope, 'library', library, fs, scope.config)
    scope.roots[#scope.roots+1] = extra
    scope:load({ watch = false }, function () end)
    lt.assertEquals(created, 0)
    scope:load({}, function () end)
    if require 'bee.platform'.os == 'linux' then
        lt.assertEquals(created, 1)
        lt.assertEquals(recursive, false)
        lt.assertEquals(watched, { [folder] = true, [source] = true, [library] = true })
        root:_expandDirCreate(source / 'new')
        root:_expandDirCreate(folder / 'cache' / 'new')
        lt.assertEquals(watched[source / 'new'], true)
        lt.assertEquals(watched[folder / 'cache/new'], nil)
        local changed
        function extra:refreshFile(uri)
            changed = uri
        end
        local uri = library / 'file.lua'
        extra.uriSet[uri] = true
        eventPath = ls.uri.decode(uri)
        root:pollWatch()
        lt.assertEquals(changed, uri)
    else
        lt.assertEquals(created, 2)
        lt.assertEquals(recursive, true)
    end
    scope:stopWatchers()
    lt.assertEquals(closed, created)
    scope:stopWatchers()
    lt.assertEquals(closed, created)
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
    local folder = 'file:///ignore-vcs'
    local nested = folder / 'src'
    local visited = {}
    ---@type FileSystem
    local fs = {}
    function fs.getType()
        return 'directory'
    end
    function fs.read()
        return nil
    end
    function fs.getChilds(uri)
        visited[#visited+1] = uri
        if uri ~= folder and uri ~= nested then return {} end
        local dirs = { uri / '.git', uri / '.hg', uri / '.svn', uri / 'CVS', uri / '.vscode', uri / '.github' }
        if uri == folder then dirs[#dirs+1] = nested end
        return dirs
    end
    local scope <close> = ls.scope.create('ignore-vcs', folder, fs)
    scope.config:set(folder, 'Lua.workspace.useGitIgnore', false)
    local root = createRoot(scope, folder, fs)
    root:load(folder, {}, function () end)
    table.sort(visited)
    lt.assertEquals(visited, { folder, folder / '.github', nested, nested / '.github' })

    visited = {}
    scope.config:set(folder, 'Lua.workspace.ignoreDir', { 'src', '.vscode' })
    local custom = createRoot(scope, folder, fs)
    custom:load(folder, {}, function () end)
    table.sort(visited)
    lt.assertEquals(visited, { folder, folder / '.github', folder / 'CVS' })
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

-- 恢复标签页时，项目先匹配忽略目录，随后才知道当前版本生成的标准库路径。
do
    local folder = ls.env.META_URI
    local scope <close> = ls.scope.create('restored-builtin', folder)
    scope.config:set(folder, 'Lua.runtime.version', 'Lua 5.5')
    scope:buildRoots({})
    local builtin = scope.roots[2].uri
    local generated = builtin / 'package.lua'
    local template = folder / 'template' / 'package.lua'
    local version = assert(ls.uri.relativePath(ls.fs.parent(builtin), folder))
    scope.config:set(folder, 'Lua.workspace.ignoreDir', { '/' .. version, '/template' })
    ls.file.setClientText(generated, assert(ls.fs.read(generated)), 1)
    ls.file.setClientText(template, 'TemplateOnly = true', 1)

    scope:buildRoots({})
    lt.assertEquals(scope:testUri(generated), 'include')
    lt.assertEquals(scope:testUri(template), nil)
    assert(scope:awaitSnapshot(generated))
    assert(not scope:getDocument(template))

    scope.config:set(folder, 'Lua.runtime.version', 'Lua 5.4')
    scope:buildRoots({})
    lt.assertEquals(scope:testUri(generated), nil)
    ls.file.removeByClient(template)
    ls.file.removeByClient(generated)
end

-- 后台生成目录和配置的监听范围应和首次扫描一致，显式库使用自己的忽略规则。
do
    local folder = ls.env.ROOT_URI / 'test' / 'project'
    local build = folder / 'build'
    local nested = build / 'generated'
    local source = folder / 'source'
    local visited, changes = {}, {}
    ---@type FileSystem
    local fs = {}
    function fs.getType()
        return 'directory'
    end
    function fs.getChilds(uri)
        visited[#visited+1] = uri
        return {}
    end
    function fs.read(uri)
        if uri == folder / '.gitignore' then return '/build/' end
        return nil
    end
    local scope <close> = ls.scope.create('watch-ignore', folder, fs)
    scope.config:set(folder, 'Lua.workspace.ignoreDir', { '.luarc.json', '/dist/' })
    local root = createRoot(scope, folder, fs)
    root:initGlob({})
    local function record(_, _event, _path, uri)
        changes[#changes+1] = uri
    end
    root._onRCEvent = record
    root:_expandDirCreate(nested)
    root:_onWatchEvent('modify', ls.uri.decode(folder / '.luarc.jsonc'))
    root:_onWatchEvent('rename', ls.uri.decode(nested / '.luarc.json'))
    root:_onWatchEvent('modify', ls.uri.decode(folder / 'dist' / '.luarc.jsonc'))
    root:_onWatchEvent('modify', ls.uri.decode(source / '.luarc.json'))
    lt.assertEquals(visited, {})
    lt.assertEquals(changes, { folder / '.luarc.jsonc', source / '.luarc.json' })

    local library = New 'Scope.Root' (scope, 'library', build, fs, scope.config)
    scope.roots[#scope.roots+1] = library
    library:initGlob({})
    library._onRCEvent = record
    library:_expandDirCreate(nested)
    library:_onWatchEvent('modify', ls.uri.decode(nested / '.luarc.json'))
    lt.assertEquals(visited, { nested })
    lt.assertEquals(changes, { folder / '.luarc.jsonc', source / '.luarc.json', nested / '.luarc.json' })
end

do
    local base = 'file:///ignore-negation'
    local sub = base / 'src'
    local deep = sub / 'deep'
    local blocked = sub / 'blocked'
    local dirs = {
        [base] = { base / 'root.lua', sub },
        [sub] = { deep, blocked, sub / 'hidden.txt', sub / 'nested.txt' },
        [deep] = {
            deep / 'keep.lua',
            deep / 'literal.lua',
            deep / 'literala.lua',
            deep / 'literal%7Ba%2Cb%7D.lua',
            deep / 'literal%2Ccomma.lua',
            deep / 'nested.txt',
        },
        [blocked] = { blocked / 'drop.lua' },
    }
    ---@type FileSystem
    local fs = {}
    function fs.getType(uri)
        return dirs[uri] and 'directory' or 'file'
    end
    function fs.getChilds(uri)
        return dirs[uri]
    end
    function fs.read(uri)
        if uri == base / '.gitignore' then
            return '*\n!*/\n!*.lua\nblocked/\nliteral{a,b}.lua\nliteral,comma.lua\n'
        elseif uri == deep / '.gitignore' then
            return '!nested.txt\n'
        end
    end
    local scope <close> = ls.scope.create('ignore-negation', base, fs)
    local root = createRoot(scope, base, fs)
    root:initGlob({})
    local glob = assert(root.glob)
    local found = {}
    glob:scan(base, function (uri)
        found[#found+1] = uri
    end)
    lt.assertEquals(found, {
        base / 'root.lua', deep / 'keep.lua', deep / 'literal.lua', deep / 'literala.lua', deep / 'nested.txt',
    })
    lt.assertEquals(glob:check(sub / 'nested.txt'), true)
    lt.assertEquals(glob:check(deep / 'nested.txt'), false)
    local fromBlocked = {}
    glob:scan(blocked, function (uri)
        fromBlocked[#fromBlocked+1] = uri
    end)
    lt.assertEquals(fromBlocked, {})
    lt.assertEquals(glob:check(deep / 'new.lua'), false)
    lt.assertEquals(glob:check(sub / 'hidden.txt'), true)
    lt.assertEquals(glob:check(blocked / 'new.lua'), true)
    lt.assertEquals(glob:check(deep / 'literal%2Ccomma.lua'), true)
    lt.assertEquals(glob:check(deep / 'literal%7Ba%2Cb%7D.lua'), true)
    lt.assertEquals(ls.glob.glob('literal{a,b}.lua'):check('literala.lua'), true)
end

do
    local base = 'file:///named-ignore'
    local a, b, ext = base / 'A', base / 'B', 'file:///external-sdk'
    local dirs, files = {}, {}
    for _, folder in ipairs { base, a, b, ext } do
        dirs[folder] = { folder / 'keep.lua' }
        files[folder / 'keep.lua'] = ''
        for _, name in ipairs { 'test', 'common', 'private' } do
            local dir = folder / name
            dirs[folder][#dirs[folder]+1] = dir
            dirs[dir] = { dir / 'file.lua' }
            files[dir / 'file.lua'] = ''
        end
    end
    local baseFiles = assert(dirs[base])
    baseFiles[#baseFiles+1] = a
    baseFiles[#baseFiles+1] = b
    ---@type FileSystem
    local fs = {}
    function fs.getType(uri)
        return dirs[uri] and 'directory' or 'file'
    end
    function fs.getChilds(uri)
        return dirs[uri]
    end
    function fs.read(uri)
        return files[uri]
    end
    local scope <close> = ls.scope.create('named-ignore', base, fs)
    local function configure(ignores) ---@async
        scope.config:applyRC(base / '.luarc.json', {
            ['workspace.library'] = {
                A = { path = './A', imports = { 'B' }, ignoreDir = ignores },
                B = './B',
                External = { path = '../external-sdk', ignoreDir = { 'test' } },
            },
            ['workspace.ignoreDir'] = { 'common' },
        })
        scope:buildRoots({})
    end
    scope.config:applyRC(ext / '.luarc.json', { ['workspace.ignoreDir'] = { 'private' } })
    configure({ '/test' })
    local found = {}
    for _, root in ipairs(scope.roots) do
        if root.kind ~= 'builtin' then
            root:load(root.uri, {}, function (event, _, uri)
                if event == 'finding' then found[#found+1] = uri end
            end)
        end
    end
    table.sort(found)
    local expected = {
        base / 'keep.lua', base / 'test/file.lua', base / 'private/file.lua',
        a / 'keep.lua', a / 'private/file.lua',
        b / 'keep.lua', b / 'test/file.lua', b / 'private/file.lua',
        ext / 'keep.lua',
    }
    table.sort(expected)
    lt.assertEquals(found, expected)
    local hidden = a / 'test/file.lua'
    lt.assertEquals(scope:isIgnored(hidden), true)
    lt.assertEquals(scope:isIgnored(a / 'nested/test/file.lua'), false)
    lt.assertEquals(scope:isIgnored(ext / 'nested/test/file.lua'), true)
    lt.assertEquals(scope:isIgnored(b / 'test/file.lua'), false)
    scope:checkOpenedUri(hidden)
    lt.assertEquals(scope:testUri(hidden), nil)
    local root = assert(scope:findRoot(hidden))
    root:_expandDirCreate(a / 'test')
    lt.assertEquals(root.uriSet[hidden], nil)
    local opened <close> = ls.file.setServerText(hidden, '')
    opened:setClientText('return 1', 1)
    configure({})
    lt.assertEquals(scope:testUri(hidden), 'include')
    configure({ '/test' })
    lt.assertEquals(scope:testUri(hidden), nil)
    lt.assertEquals(scope.config:getLibraryBindings().A.imports, { 'B' })
end

do
    local base = 'file:///encoded-ignore'
    local folder = base / 'space%20here'
    local child = folder / '%5Bchild%5D'
    local addon = base / '%5Baddon%5D'
    local module = base / '%5Bmodule%5D'
    local bracket = base / '%5Bexample%5D'
    local chinese = base / '%E6%B5%8B%E8%AF%95'
    local dirs = {
        [base] = { bracket, base / 'e', base / 'p1', base / 'px', base / '%255Bexample%255D', chinese, folder, addon, module },
        [bracket] = { bracket / 'bad.lua' },
        [chinese] = { chinese / 'bad.lua' },
        [addon] = { addon / 'bad.lua' },
        [module] = { module / 'bad.lua' },
        [folder] = { child, folder / 'good.lua', folder / 'file%20name.lua', folder / '%5Ba%5D.lua' },
        [child] = { child / 'bad.lua' },
    }
    ---@type FileSystem
    local fs = {}
    function fs.getType(uri)
        return dirs[uri] and 'directory' or 'file'
    end
    function fs.getChilds(uri)
        return dirs[uri]
    end
    function fs.read(uri)
        if uri == base / '.gitmodules' then
            return 'path = [module]\n'
        end
        if uri == folder / '.gitignore' then
            return 'file name.lua\n\\[a\\].lua\n'
        end
    end
    local scope <close> = ls.scope.create('encoded-ignore', base, fs)
    scope.config:set(base, 'Lua.workspace.ignoreSubmodules', true)
    scope.excludedProjects = { child }
    scope.addonIgnores = { '/%5Baddon%5D/' }
    scope.config:set(base, 'Lua.workspace.ignoreDir', { '\\[example\\]/', '测试', 'p[0-9]' })
    local root = createRoot(scope, base, fs)
    root:initGlob({})
    local glob = assert(root.glob)
    local found = {}
    glob:scan(base, function (uri)
        found[#found+1] = uri
    end)
    lt.assertEquals(found, { base / 'e', base / 'px', base / '%255Bexample%255D', folder / 'good.lua' })
    lt.assertEquals(glob:check(bracket), true)
    lt.assertEquals(glob:check(bracket / 'new.lua'), true)
    lt.assertEquals(glob:check(folder / 'file%20name.lua'), true)
    lt.assertEquals(glob:check(folder / '%5Ba%5D.lua'), true)
    lt.assertEquals(glob:check(base / '%255Bexample%255D'), false)
    lt.assertEquals(glob:check(child / 'new.lua'), true)
    lt.assertEquals(glob:check(addon / 'new.lua'), true)
    lt.assertEquals(glob:check(module / 'new.lua'), true)
    lt.assertEquals(ls.glob.glob('\\[example\\]'):check('%5Bexample%5D'), false)
end

-- 保存通知可以单独到达，关闭标签页后必须保留磁盘版本。
do
    local folder = 'file:///save-without-watch'
    local uri = folder / 'foo.lua'
    local ignored = folder / 'generated' / 'skip.lua'
    local excluded = folder / 'large.lua'
    local disk = {}
    local reads = 0
    ---@type FileSystem
    local fs = {}
    function fs.getType(path)
        if path == folder or path == folder / 'generated' then return 'directory' end
        return disk[path] and 'file' or nil
    end
    function fs.read(path)
        if disk[path] then reads = reads + 1 end
        return disk[path]
    end
    local scope <close> = ls.scope.create('save-without-watch', folder, fs)
    scope.config:set(folder, 'Lua.workspace.ignoreDir', { '/generated/' })
    local root = createRoot(scope, folder, fs)
    root:initGlob({})
    lt.assertEquals(scope:searchFiles('foo'), {})
    ls.file.setClientText(uri, 'return 1', 1)
    scope:refreshClientPath(uri, 'save')
    lt.assertEquals(scope:searchFiles('foo'), {})
    disk[uri] = 'return 1'
    scope:refreshClientPath(uri, 'save')
    lt.assertEquals(scope:searchFiles('foo'), { uri })
    lt.assertEquals(reads, 1)
    scope:refreshClientPath(uri, 'save')
    lt.assertEquals(reads, 1)
    ls.file.setClientText(uri, 'return 2', 2)
    disk[uri] = 'return 2'
    scope:refreshClientPath(uri, 'save')
    ls.file.setClientText(uri, 'return 3', 3)
    ls.file.removeByClient(uri)
    lt.assertEquals(assert(ls.file.get(uri)):getText(), 'return 2')
    lt.assertEquals(reads, 2)
    lt.assertEquals(scope.preloaded, 1)
    scope:refreshClientPath(uri, 'delete')
    lt.assertEquals(scope:searchFiles('foo'), { uri })
    disk[uri] = nil
    scope:refreshClientPath(uri, 'delete')
    lt.assertEquals(scope:searchFiles('foo'), {})
    scope:refreshClientPath(uri, 'create')
    lt.assertEquals(scope.preloaded, 0)
    local moved = folder / 'renamed.lua'
    disk[moved] = 'return 5'
    scope:refreshClientPath(moved, 'create')
    scope:refreshClientPath(moved, 'create')
    lt.assertEquals(scope:searchFiles('renamed'), { moved })
    lt.assertEquals(scope.preloaded, 1)
    lt.assertEquals(assert(ls.file.get(moved)):getText(), 'return 5')
    disk[moved] = nil
    scope:refreshClientPath(moved, 'delete')
    local before = reads

    scope.preloadExcluded = { [excluded] = 'size' }
    for _, path in ipairs { ignored, excluded } do
        disk[path] = 'return 4'
        ls.file.setClientText(path, 'return 4', 1)
        scope:refreshClientPath(path, 'save')
        ls.file.removeByClient(path)
        lt.assertEquals(ls.file.get(path), nil)
    end
    lt.assertEquals(reads, before)
    lt.assertEquals(scope.preloaded, 0)
end
