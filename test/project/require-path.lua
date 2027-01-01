---@param scope Scope
---@param kind 'workspace' | 'library' | 'builtin'
---@param uri Uri
---@return Scope.Root
local function createRoot(scope, kind, uri)
    local root = New 'Scope.Root' (scope, kind, uri, scope.fs, scope.config)
    scope.roots[#scope.roots+1] = root
    return root
end

do
    local scope <close> = ls.scope.create('require-path-meta', 'file:///root')
    local root = createRoot(scope, 'library', 'file:///root')
    scope.config:set('file:///root', 'Lua.runtime.pathStrict', true)
    local uri = 'file:///root/time.lua'
    root.uriSet[uri] = true
    local parser = require 'parser'
    lt.assertEquals(scope:searchFiles('bee.time'), {})
    lt.assertEquals(scope:getVisiblePath(uri)[1].name, 'time')
    local ordinary = createRoot(scope, 'workspace', 'file:///src')
    ordinary.uriSet['file:///src/bee/time.lua'] = true
    scope.vm:publish(uri, parser.parse('---@meta bee.time # native'))
    local files, searchers = scope:searchFiles('bee.time')
    lt.assertEquals(files, { uri })
    lt.assertEquals(searchers, { '[[meta]]' })
    lt.assertEquals(scope:searchFiles('bee.time', uri), {})
    lt.assertEquals(scope:searchFiles('time'), {})
    lt.assertEquals(scope:searchFilesByPartial('bee.'), {
        { name = 'bee.time', uri = uri, searcher = '[[meta]]' }
    })
    scope.vm:publish(uri, parser.parse('---@meta renamed'))
    lt.assertEquals(scope:searchFiles('bee.time'), { 'file:///src/bee/time.lua' })
    lt.assertEquals(scope:getVisiblePath(uri)[1].name, 'renamed')
    scope.vm:publish(uri, parser.parse('---@meta _'))
    lt.assertEquals(scope:searchFiles('_'), {})
    lt.assertEquals(scope:searchFiles('time'), {})
    lt.assertEquals(scope:searchFilesByPartial('renamed'), {})
    lt.assertEquals(scope:getVisiblePath(uri), {})
    scope.vm:publish(uri, parser.parse('---@meta'))
    lt.assertEquals(scope:searchFiles('time'), { uri })
    lt.assertEquals(scope:getVisiblePath(uri)[1].name, 'time')
end

do
    local scope <close> = ls.scope.create('require-path-test-1', 'file:///root')
    local root = createRoot(scope, 'workspace', 'file:///root')
    root.uriSet['file:///root/a.lua'] = true
    root.uriSet['file:///root/a/b.lua'] = true
    root.uriSet['file:///root/a/b/init.lua'] = true
    root.uriSet['file:///root/other.lua'] = true

    -- 默认 searcher：?.lua 与 ?/init.lua
    lt.assertEquals(scope:searchFiles('a'), { 'file:///root/a.lua' })
    scope.vm:publish('file:///root/a.lua', require 'parser'.parse('return 0'))
    lt.assertEquals(scope:searchFiles('a'), { 'file:///root/a.lua' })
    local hit = scope.visiblePathCache.modules?.a
    assert(hit)
    scope.vm:publish('file:///root/a.lua', require 'parser'.parse('return 1'))
    lt.assertEquals(scope:searchFiles('a'), { 'file:///root/a.lua' })
    assert(scope.visiblePathCache.modules?.a == hit)
    -- a.b 同时命中 a/b.lua（?.lua）与 a/b/init.lua（?/init.lua）
    local results, searchers = scope:searchFiles('a.b')
    lt.assertEquals(#results, 2)
    lt.assertEquals(ls.util.arrayHas(results, 'file:///root/a/b.lua'), true)
    lt.assertEquals(ls.util.arrayHas(results, 'file:///root/a/b/init.lua'), true)
    -- searchers 与 uris 一一对应
    for i, uri in ipairs(results) do
        if uri == 'file:///root/a/b.lua' then
            lt.assertEquals(searchers[i], '?.lua')
        elseif uri == 'file:///root/a/b/init.lua' then
            lt.assertEquals(searchers[i], '?/init.lua')
        end
    end
    lt.assertEquals(scope:searchFiles('a.b.c'), {})
    root.uriSet['file:///root/a/b/c.lua'] = true
    scope:invalidateVisiblePaths()
    lt.assertEquals(scope:searchFiles('a.b.c'), { 'file:///root/a/b/c.lua' })
    root.uriSet['file:///root/a/b/c.lua'] = nil
    scope:invalidateVisiblePaths()
    lt.assertEquals(scope:searchFiles('a.b.c'), {})
end

do
    local scope <close> = ls.scope.create('require-path-test-2', 'file:///root')
    local root = createRoot(scope, 'workspace', 'file:///root')
    root.uriSet['file:///root/a.lua'] = true
    root.uriSet['file:///root/x/a.lua'] = true
    root.uriSet['file:///root/x/y/a.lua'] = true

    -- 默认 pathStrict=false：任意层级都匹配
    local results = scope:searchFiles('a')
    lt.assertEquals(#results, 3)

    -- pathStrict=true：只匹配第一层
    scope.config:set('file:///root', 'Lua.runtime.pathStrict', true)
    results = scope:searchFiles('a')
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1], 'file:///root/a.lua')
end

do
    local scope <close> = ls.scope.create('require-path-test-3', 'file:///root')
    local root = createRoot(scope, 'workspace', 'file:///root')
    root.uriSet['file:///root/a/b.lua'] = true
    root.uriSet['file:///root/a/b/init.lua'] = true

    -- 自定义 searcher：?/init.lua
    scope.config:set('file:///root', 'Lua.runtime.path', { '?/init.lua' })
    lt.assertEquals(scope:searchFiles('a.b'), { 'file:///root/a/b/init.lua' })

    -- 自定义 requireSeparator
    scope.config:set('file:///root', 'Lua.completion.requireSeparator', '/')
    lt.assertEquals(scope:searchFiles('a/b'), { 'file:///root/a/b/init.lua' })
end

do
    local scope <close> = ls.scope.create('require-path-test-4', 'file:///root')
    local root = createRoot(scope, 'workspace', 'file:///root')
    root.uriSet['file:///root/a.lua'] = true
    root.uriSet['file:///root/b.lua'] = true

    -- 传入当前 uri 时排除自身
    lt.assertEquals(scope:searchFiles('a', 'file:///root/a.lua'), {})
    lt.assertEquals(scope:searchFiles('a', 'file:///root/b.lua'), { 'file:///root/a.lua' })
end

do
    local scope <close> = ls.scope.create('require-path-test-5', 'file:///root')
    local root = createRoot(scope, 'workspace', 'file:///root')
    root.uriSet['file:///root/aaa.lua'] = true
    root.uriSet['file:///root/x/aaa.lua'] = true
    root.uriSet['file:///root/x/y/aaa.lua'] = true
    root.uriSet['file:///root/x/y/z/aaa.lua'] = true

    -- 按距离当前 uri 排序：同层优先
    local suri = 'file:///root/x/y/aaa.lua'
    local results, searchers = scope:searchFiles('aaa', suri)
    -- 排除自身后剩 3 个：x/aaa.lua（上 1 层）、aaa.lua（上 2 层）、x/y/z/aaa.lua（下 1 层）
    lt.assertEquals(#results, 3)
    lt.assertEquals(results[1], 'file:///root/x/aaa.lua')
    lt.assertEquals(results[2], 'file:///root/x/y/z/aaa.lua')
    lt.assertEquals(results[3], 'file:///root/aaa.lua')
    local other = scope:searchFiles('aaa', 'file:///root/x/main.lua')
    lt.assertEquals(#other, 4)
    lt.assertEquals(other[1], 'file:///root/x/aaa.lua')
    -- 排序后 searchers 与 uris 仍一一对应（均命中默认 ?.lua）
    for i = 1, #results do
        lt.assertEquals(searchers[i], '?.lua')
    end
end

do
    local scope <close> = ls.scope.create('require-path-test-6', 'file:///root')
    local root = createRoot(scope, 'workspace', 'file:///root')
    root.uriSet['file:///root/x/y/a.lua'] = true
    root.uriSet['file:///root/x/y/z/a.lua'] = true

    -- 同目录文件优先于子目录文件
    local results = scope:searchFiles('a', 'file:///root/x/y/main.lua')
    lt.assertEquals(results, { 'file:///root/x/y/a.lua', 'file:///root/x/y/z/a.lua' })
end

do
    -- 反向推导：getRequireNameByPath
    local scope <close> = ls.scope.create('require-path-test-7', 'file:///root')
    createRoot(scope, 'workspace', 'file:///root')

    lt.assertEquals(scope:getRequireNameByPath('a.lua', '?.lua'), 'a')
    lt.assertEquals(scope:getRequireNameByPath('a/b.lua', '?.lua'), 'a.b')
    lt.assertEquals(scope:getRequireNameByPath('a/b/init.lua', '?/init.lua'), 'a.b')
    lt.assertEquals(scope:getRequireNameByPath('a/b/init.lua', '?.lua'), 'a.b.init')
    -- 前缀不匹配返回 nil
    lt.assertEquals(scope:getRequireNameByPath('b/a.lua', 'c/?.lua'), nil)
end

do
    -- getVisiblePath：文件 -> 可能的 require 名（含 searcher）
    local scope <close> = ls.scope.create('require-path-test-8', 'file:///root')
    createRoot(scope, 'workspace', 'file:///root')

    lt.assertEquals(scope:getVisiblePath('file:///root/a.lua'), {
        { name = 'a', searcher = '?.lua' },
    })
    -- pathStrict=false：多级尝试
    lt.assertEquals(scope:getVisiblePath('file:///root/Folder/a.lua'), {
        { name = 'Folder.a', searcher = '?.lua' },
        { name = 'a',        searcher = 'Folder/?.lua' },
    })
    -- pathStrict=true：只第一层
    scope.config:set('file:///root', 'Lua.runtime.pathStrict', true)
    lt.assertEquals(scope:getVisiblePath('file:///root/Folder/a.lua'), {
        { name = 'Folder.a', searcher = '?.lua' },
    })
end

do
    -- searchFilesByPartial：部分字符 -> 匹配文件（含 searcher）
    local scope <close> = ls.scope.create('require-path-test-9', 'file:///root')
    local root = createRoot(scope, 'workspace', 'file:///root')
    root.uriSet['file:///root/abc.lua'] = true
    root.uriSet['file:///root/abc/init.lua'] = true
    root.uriSet['file:///root/abc/bbc.lua'] = true
    root.uriSet['file:///root/zzz.lua'] = true

    local function names(results)
        return ls.util.map(results, function (r)
            return r.name
        end)
    end

    lt.assertEquals(names(scope:searchFilesByPartial('abc')), {
        'abc',      -- abc.lua（?.lua）
        'abc.bbc',  -- abc/bbc.lua（?.lua）
        'abc.init', -- abc/init.lua（?.lua）
    })
    -- 大小写不敏感
    lt.assertEquals(names(scope:searchFilesByPartial('ABC')), {
        'abc',
        'abc.bbc',
        'abc.init',
    })
    -- 无匹配
    lt.assertEquals(names(scope:searchFilesByPartial('xyz')), {})
end

for _, strict in ipairs { false, true } do
    local scope <close> = ls.scope.create('template-order', 'file:///root')
    local root = createRoot(scope, 'workspace', scope.uri)
    local first, second = scope.uri / 'lib/config.lua', scope.uri / 'config.lua'
    root.uriSet[second], root.uriSet[first] = true, true
    scope.config:setClient('Lua.runtime.path', { '?.lua', '?/init.lua' })
    scope.config:set(scope.uri, 'Lua.runtime.pathStrict', strict)
    scope.config:set(scope.uri, 'Lua.runtime.path', { 'lib/?.lua', '?.lua' })
    for _, current in ipairs { 'main.lua', 'lib/main.lua', 'main.lua' } do
        local files, templates = scope:searchFiles('config', scope.uri / current)
        lt.assertEquals(files, { first, second })
        lt.assertEquals(templates, { 'lib/?.lua', '?.lua' })
        lt.assertEquals(scope:searchFilesByPartial('config', scope.uri / current)[1].uri, first)
    end
    lt.assertEquals(scope:searchFiles('config', first), { second })
    lt.assertEquals(scope:searchFilesByPartial('config', first)[1].uri, second)
    scope.config:set(scope.uri, 'Lua.runtime.path', { '?.lua', 'lib/?.lua' })
    lt.assertEquals(scope:searchFiles('config', scope.uri / 'main.lua'), { second, first })
    lt.assertEquals(scope:searchFilesByPartial('config', scope.uri / 'main.lua')[1].uri, second)
end

do
    local scope <close> = ls.scope.create('completion-extension', 'file:///root')
    local root = createRoot(scope, 'workspace', scope.uri)
    local lua, luau = scope.uri / 'config.lua', scope.uri / 'lib/config.luau'
    root.uriSet[lua], root.uriSet[luau] = true, true
    scope.config:set(scope.uri, 'Lua.runtime.pathStrict', false)
    for _, paths in ipairs { { '?.luau', '?.lua' }, { '?.lua', '?.luau' } } do
        scope.config:set(scope.uri, 'Lua.runtime.path', paths)
        local caller = scope.uri / 'main.lua'
        local files = scope:searchFiles('config', caller)
        local found = scope:searchFilesByPartial('config', caller)
        lt.assertEquals(found[1].uri, files[1])
        lt.assertEquals(found[1].searcher, files[1] == lua and '?.lua' or 'lib/?.luau')
    end
end

do
    local scope <close> = ls.scope.create('completion-order', 'file:///root')
    local root = createRoot(scope, 'workspace', scope.uri)
    local a, b = scope.uri / 'a/config/init.lua', scope.uri / 'b/config/init.lua'
    scope.config:set(scope.uri, 'Lua.runtime.path', { '?/init.lua', '?.lua' })
    scope.config:set(scope.uri, 'Lua.runtime.pathStrict', false)
    for _, order in ipairs { { a, b }, { b, a } } do
        root.uriSet = {}
        for _, uri in ipairs(order) do root.uriSet[uri] = true end
        scope:invalidateVisiblePaths()
        for _, path in ipairs { 'b/main.lua', 'main.lua', 'a/main.lua', 'b/main.lua' } do
            local caller = scope.uri / path
            local files = scope:searchFiles('config', caller)
            local found = scope:searchFilesByPartial('CONFIG', caller)
            lt.assertEquals(found[1].uri, files[1])
            lt.assertEquals(found[1].searcher, files[1] == a and 'a/?/init.lua' or 'b/?/init.lua')
        end
    end
end

do
    local scope <close> = ls.scope.create('require-suffix', 'file:///project')
    local root = createRoot(scope, 'workspace', 'file:///project')
    local nested = 'file:///project/nested/pkg/init.lua'
    local top = 'file:///project/pkg/init.lua'
    local other = 'file:///project/other/init.lua'
    root.uriSet[nested], root.uriSet[top], root.uriSet[other] = true, true, true
    lt.assertEquals(scope:searchFiles('pkg', 'file:///project/main.lua'), { top, nested })
    lt.assertEquals(scope:searchFiles('nested.pkg'), { nested })
    lt.assertEquals(scope:searchFiles('other'), { other })
    lt.assertEquals(scope:searchFiles('PKG'), {})
    lt.assertEquals(#scope:searchFiles('init'), 3)
    scope.config:set(scope.uri, 'Lua.runtime.pathStrict', true)
    lt.assertEquals(scope:searchFiles('pkg'), { top })
    root.uriSet[top] = nil
    scope:invalidateVisiblePaths()
    lt.assertEquals(scope:searchFiles('pkg'), {})
    lt.assertEquals(scope:searchFiles('nested.pkg'), { nested })
end

do
    local scope <close> = ls.scope.create('require-escaped-paths', 'file:///root')
    local root = createRoot(scope, 'workspace', scope.uri)
    local uri = ls.uri.encode('/root/原目录/子 目录/文件%20名.lua')
    local name = '原目录.子 目录.文件%20名'
    root.uriSet[uri] = true
    lt.assertEquals(scope:searchFiles(name), { uri })
    lt.assertEquals(scope:getVisiblePath(uri)[1].name, name)
    lt.assertEquals(scope:searchFilesByPartial('原目录.'), {
        { name = name, uri = uri, searcher = '?.lua' },
    })
end
