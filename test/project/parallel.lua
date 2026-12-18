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

do
    local scope <close> = ls.scope.create('parallel', test.rootUri / 'parallel')
    local vm = scope.vm
    local batch = begin(scope)
    local a, b, c = scope.uri / 'a.lua', scope.uri / 'b.lua', scope.uri / 'c.lua'
    local text = 'local t = {}\nput(t, "id", 42)\nreturn t.id'
    parse(batch, a, text)
    parse(batch, b, 'return 2')
    parse(batch, c, 'return 3')
    vm:publish('lib', parser.parse('---@writes target key value\nfunction put(target, key, value) end'))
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
