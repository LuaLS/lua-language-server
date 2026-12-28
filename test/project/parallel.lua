local native = require 'luals.native'
if not native.beginGraphTransfer then return end

local parser = require 'parser'
local pool = ls.async.create('flow-test', 2, 'parser.worker')

---@param scope Scope
---@return Scope.GraphBatch
local function begin(scope)
    local batch = New 'Scope.GraphBatch' (scope, pool)
    scope.graphBatch = batch
    return batch
end

---@async
---@param batch Scope.GraphBatch
---@param uri Uri
---@param text string
local function parse(batch, uri, text)
    local vm = batch.scope.vm
    vm:setParseState(uri, 1, batch.revision)
    assert(vm:parseSnapshot(batch, uri, {
        uri = uri,
        version = 1,
        configRevision = batch.revision,
        text = text,
    }))
    assert(batch.files[uri].ast == vm.files[uri])
end

-- 小工作集保留图，连续浏览超过预算后仍保护大图、编辑器、依赖和受信任文件。
if native.packGraphColumn then
    local scope <close> = ls.scope.create('idle-graphs', test.rootUri / 'idle-graphs')
    local vm = scope.vm
    local top = scope.uri
    local library = top / 'lib'
    scope.roots[1] = New 'Scope.Root' (scope, 'workspace', top, ls.fs, scope.config)
    scope.roots[2] = New 'Scope.Root' (scope, 'library', library, ls.fs, scope.config)
    local large = top / 'large.lua'
    local editing = top / 'editing.lua'
    local consumed = top / 'consumed.lua'
    local observed = top / 'observed.lua'
    local trusted = top / 'custom.lua'
    local external = library / 'external.lua'
    local text = 'local t = { x = 41 }\nreturn t.x'
    local source = ls.file.setServerText(editing, text)
    scope:bindGC(source)
    source:setClientText(text, 1)
    local keep = { editing, consumed, observed, trusted, external, large }
    local graphs = {}
    local ready = parser.parse(('do end\n'):rep(4200))
    assert(#ready.kind >= 4096)
    for _, uri in ipairs(keep) do vm:publish(uri, uri == large and ready or parser.parse(text)) end
    for _, uri in ipairs(keep) do graphs[uri] = assert(vm:getGraph(uri)) end
    scope.loaded = true
    local closed = top / 'closed.lua'
    vm:publish(closed, parser.parse(text))
    local warm = assert(vm:getGraph(closed))
    vm:compactIdle()
    assert(vm.graphs[closed] == warm)
    local candidates = {}
    for i = 1, 280 do
        local uri = top / ('cold-{}.lua' % { i })
        vm:publish(uri, parser.parse(text))
        candidates[uri] = {
            graph = assert(vm:getGraph(uri)),
            snapshot = vm.files[uri],
            declarations = vm.fileDeclarations[uri],
        }
    end
    vm:observeFile(closed, consumed)
    vm:getModuleReturn(observed)
    vm.trustedCustomSnapshots[assert(vm.files[trusted])] = true
    for uri, file in pairs(candidates) do file.revision = vm:diagnosticRevision(uri) end
    vm:withEvaluation(function ()
        vm:compactIdle()
        for uri, file in pairs(candidates) do assert(vm.graphs[uri] == file.graph) end
    end)
    vm:compactIdle()
    for _, uri in ipairs(keep) do assert(vm.graphs[uri] == graphs[uri]) end
    local released = 0
    for uri, file in pairs(candidates) do
        if not vm.graphs[uri] then
            released = released + 1
            assert(vm.files[uri] == file.snapshot and vm.fileDeclarations[uri] == file.declarations)
            assert(vm:diagnosticRevision(uri) == file.revision)
            lt.assertEquals(vm:getMainReturn(uri), 41)
            assert(vm:getGraph(uri) ~= file.graph)
        end
    end
    assert(released > 0 and released < 280)
end

-- 同一语法树的声明和显式权限应与主线程一致。有目录级命名规则时仍按声明文件生效。
do
    local scope <close> = ls.scope.create('parallel-declarations', test.rootUri / 'parallel-declarations')
    local vm = scope.vm
    local names = require 'vm.member-names'
    local folder = scope.uri / 'named'
    scope.config:set(folder, 'Lua.doc.regengine', 'lua')
    scope.config:set(folder, 'Lua.doc.privateName', { '^hidden' })
    local batch = begin(scope)
    batch.shared = true
    local source = [[
---@class Sample
---@field hiddenField integer
local M = {}
---@private
M.secret = 1
---@public
function M:hiddenPublic() end
function M:hiddenMethod() end
]] .. ('local n = M.secret\n'):rep(40) .. 'local unfinished ='
    local ast = parser.parse(source)
    assert(#ast.errors > 0)
    for _, uri in ipairs { scope.uri / 'plain.lua', folder / 'named.lua' } do
        local matcher = names.forFile(scope.config, uri)
        local declarations, permissions = vm:collectDeclarations(ast, matcher)
        assert(permissions and next(permissions) and declarations['restricted:secret'])
        assert(not declarations['restricted:hiddenPublic'])
        assert((declarations['restricted:hiddenField'] ~= nil) == (matcher ~= nil))
        assert((matcher ~= nil) == (uri == folder / 'named.lua'))
        parse(batch, uri, source)
        if native.packColdData then
            assert(not next(assert(vm.files[uri])))
        end
        lt.assertEquals(vm.fileDeclarations[uri], declarations)
        lt.assertEquals(vm.memberPermissions[uri], permissions)
        lt.assertEquals(assert(vm:getCurrentSnapshot(uri)).errors, ast.errors)
    end
    local late = folder / 'late.lua'
    vm:setParseState(late, 1, batch.revision)
    assert(vm:prepareSnapshot(batch, late, {
        uri = late,
        version = 1,
        configRevision = batch.revision,
        text = source,
    }))
    scope.config:set(folder, 'Lua.doc.privateName', { '^other' })
    assert(vm:publishPreparedSnapshot(late))
    assert(not vm.fileDeclarations[late]['restricted:hiddenField'])
    assert(vm.fileDeclarations[late]['restricted:secret'])
    batch:close()
end

-- 共享缓冲仅替换内容相同的服务器文本。迟到的输入不能回滚新版本或覆盖编辑器。
do
    local scope <close> = ls.scope.create('parallel-text', test.rootUri / 'parallel-text')
    local batch = begin(scope)
    batch.shared = true
    local a, b, c = scope.uri / 'a.lua', scope.uri / 'b.lua', scope.uri / 'c.lua'
    local text = 'return {' .. ('42,'):rep(80) .. '}'
    local current <close> = ls.file.setServerText(a, text)
    local changed <close> = ls.file.setServerText(b, 'return 2')
    local editing <close> = ls.file.setServerText(c, 'return 3')
    editing:setClientText(text, 1)
    local events = 0
    current.onDidChange:on(function () events = events + 1 end)
    parse(batch, a, text)
    parse(batch, b, text)
    parse(batch, c, text)
    assert(native.readGraphData(batch.id, batch.files[a].source) == text)
    batch:cancel()
    collectgarbage('collect')
    assert(events == 0 and current:getText() == text)
    assert(changed:getText() == 'return 2')
    assert(editing:getText() == text and editing.serverText == 'return 3')
end

do
    local scope <close> = ls.scope.create('parallel', test.rootUri / 'parallel')
    local vm = scope.vm
    local batch = begin(scope)
    local a, b, c = scope.uri / 'a.lua', scope.uri / 'b.lua', scope.uri / 'c.lua'
    local text = 'local t = {}\nput(t, "id", 42)\nreturn t.id'
    parse(batch, a, text)
    parse(batch, b, 'return 2')
    parse(batch, c, 'return 3')
    vm:publish('lib', parser.parse('---@generic K, V\n---@param key K\n---@param value V\n---@writes target: { [K]: V }\nfunction put(target, key, value) end'))
    batch:start { a, b, c }
    local foreground = assert(vm:getGraph(b))
    assert(vm:tryWhitespaceEdit(c, 2, 0, 'return 3', 0, 0, ' '))
    local _, err = assert(batch.task):await()
    assert(not err and batch.closed and not scope.graphBatch)
    assert(batch.published == 1 and vm.graphs[a].flowReady)
    assert(vm.graphs[b] == foreground and not vm.graphs[c])
    lt.assertEquals(vm:getMainReturn(a), 42)
    lt.assertEquals(vm:getMainReturn(c), 3)
    vm:publish('lib', nil)
    assert(not vm.graphs[a])
    assert(vm:getMainReturn(a) ~= 42)
end

do
    local first <close> = ls.scope.create('first', test.rootUri / 'parallel-first')
    local second <close> = ls.scope.create('second', test.rootUri / 'parallel-second')
    local a, b = begin(first), begin(second)
    local uri = first.uri / 'shared.lua'
    local source = 'local n = 7\nlocal values = {' .. ('n,'):rep(512) .. '}\nreturn n'
    parse(a, uri, source)
    parse(b, uri, source)
    a:start { uri }
    b:start { uri }
    first.vm:publish(uri, parser.parse('return 8'))
    assert(a.closed and not first.graphBatch and not native.endGraphTransfer(a.id))
    assert(b.task):await()
    assert(b.closed and b.published == 1)
    assert(second.vm.graphs[uri].packedColumns)
    lt.assertEquals(first.vm:getMainReturn(uri), 8)
    lt.assertEquals(second.vm:getMainReturn(uri), 7)

    local after = begin(first)
    local nextUri = first.uri / 'next.lua'
    parse(after, nextUri, source)
    after:start { nextUri }
    assert(after.task):cancel()
    assert(after.closed and not native.endGraphTransfer(after.id))
    assert(pool:awaitRequest('parse', { text = 'return 9' }))
    assert(not first.vm.graphs[nextUri])
    lt.assertEquals(first.vm:getMainReturn(nextUri), 7)
end

do
    require 'language-server.progress'
    local folder = 'file:///parallel-load'
    local files, texts = {}, {}
    for i = 1, 40 do
        files[i] = folder / ('file{}.lua' % { i })
        texts[files[i]] = 'return {}' % { i }
    end
    ---@type FileSystem
    local fs = {}
    function fs.getType(uri)
        if uri == folder then return 'directory' end
        if texts[uri] then return 'file' end
        return ls.fs.getType(uri)
    end
    function fs.getChilds(uri)
        if uri == folder then return files end
        return ls.fs.getChilds(uri)
    end
    function fs.fileSizes(uris)
        local sizes = {}
        for i, uri in ipairs(uris) do sizes[i] = #texts[uri] end
        return sizes
    end
    function fs.read(uri)
        return texts[uri] or ls.fs.read(uri)
    end
    local scope <close> = ls.scope.create('parallel-load', folder, fs)
    ---@async
    local function reload()
        return ls.await.yield(function (resume)
            scope.onDidReady:once(function () resume(scope.graphBatch) end)
            scope:reload { watch = false }
        end)
    end
    if ls.args.NUM_THREADS ~= 1 then
        local first = assert(reload())
        local second = assert(reload())
        assert(first.closed and first.id ~= second.id)
        assert(second.task):await()
        assert(second.closed and second.published == #files)
        lt.assertEquals(scope.vm:getMainReturn(assert(files[1])), 1)
    end
    scope.config:setClient('Lua.diagnostics.workspaceDelay', -1)
    assert(not reload())
    ls.await.sleep(0)
    assert(not scope.graphBatch)
end
