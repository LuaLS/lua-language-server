local now, since, loop = 0, 0, 0
local heap, collections = 128, 0
local compacted = 0
local compactMS, stepMS, steps, wait = 0, 0, 0, 0
local trims = 0
local native = {
    trimHeap = function ()
        trims = trims + 1
        assert(trims == collections)
        return trims == 1
    end,
}
local loading = {
    ready = false,
    vm = {
        compactIdle = function (_, checkpoint)
            compacted = compacted + 1
            now = now + compactMS
            checkpoint()
        end,
    },
}
local server = { status = 'initialized', scopes = { { ready = true }, loading }, pendingFullGC = true }
local defaults = { pause = 131, stepmul = 156 }
local writes = 0
local function param(name, value)
    local old = assert(defaults[name])
    defaults[name] = assert(value)
    writes = writes + 1
    return old
end
local check
local env = setmetatable({
    Class = function () return server end,
    require = function (name)
        if name == 'luals.native' then
            return native
        end
        if name == 'class' or name == 'parser.shared-snapshot' then return require(name) end
        assert(name == 'bee.time')
        return { monotonic = function () return now end }
    end,
    ls = {
        file = { get = function (uri) return ls.file.get(uri) end },
        task = { idleSince = function () return since end },
        eventLoop = { idleSince = function () return loop end },
        timer = { wait = function (interval, callback)
            wait = interval
            check = callback
        end },
    },
    collectgarbage = function (option, name, value)
        if option == 'param' then return param(name, value) end
        if option == 'count' then
            return heap * 1024
        end
        assert(option == 'step')
        steps = steps + 1
        now = now + stepMS
        if steps % 4 == 0 then
            collections = collections + 1
        end
        return steps % 2 == 0
    end,
    log = { info = function () end },
}, { __index = _ENV })
assert(loadfile('script/language-server/idle.lua', 't', env))()
server:startIdleGC()

heap = 383
check()
assert(writes == 0)
heap = 384
check()
assert(defaults.pause == 100 and defaults.stepmul == 200 and writes == 2)
heap = 500
check()
heap = 257
check()
assert(writes == 2 and collections == 0)
heap = 256
check()
assert(defaults.pause == 131 and defaults.stepmul == 156 and writes == 4)
heap = 128

now = 5000
assert(server:getIdleTime() == 0)
check()
loading.ready = true
since = nil
assert(server:getIdleTime() == 0)
check()
since = now
loop = nil
assert(server:getIdleTime() == 0)
loop = 0
now = 9999
assert(server:getIdleTime() == 4.999)
check()
now, loop = 10000, 6000
assert(server:getIdleTime() == 4)
check()
assert(collections == 0 and trims == 0 and server.pendingFullGC)
now = 11000
assert(server:getIdleTime() == 5)
check()
assert(collections == 1 and compacted == 1 and trims == 1 and not server.pendingFullGC)

-- 同一次空闲不反复触发。堆增长须同时达到绝对和相对门槛。
now, heap = 30000, 512
check()
assert(collections == 1)
since, heap = 20000, 191
check()
assert(collections == 1)
since, heap = 21000, 512
check()
assert(collections == 2)
since, heap = 22000, 639
check()
assert(collections == 2)
since, heap = 23000, 640
check()
assert(collections == 3)
assert(compacted == 3)
server.status = 'shutdown'
server.pendingFullGC = true
since = 24000
check()
assert(collections == 3 and trims == 3)

-- 旧宿主和未提供系统堆回收的平台仍完成 Lua GC。
native.trimHeap = nil
server.status = 'initialized'
check()
assert(collections == 4 and trims == 3 and not server.pendingFullGC)

-- 同一毫秒的滞后计时器不连做多段。压缩中进入任务，等下次空闲再从当前图开始。
local done = steps
compactMS = 10
since, now = 30000, 35000
server.pendingFullGC = true
check()
assert(wait < 1 and compacted == 5 and steps == done)
check()
assert(wait < 1 and compacted == 5 and steps == done)
since, now = nil, now + 10
check()
assert(wait == 1 and server.pendingFullGC and steps == done)
compactMS = 0
since = now
now = now + 4999
check()
assert(steps == done)
now = now + 1
check()
assert(compacted == 6 and steps == done + 4 and not server.pendingFullGC and wait == 1)

-- 分步收集也要检查事件循环是否继续空闲。中断后不能提前归还系统堆。
done = steps
stepMS = 10
local releases = 0
native.trimHeap = function () releases = releases + 1 end
loop, now = now, now + 5000
server.pendingFullGC = true
check()
assert(steps == done + 1 and server.pendingFullGC and wait < 1)
loop = now
now = now + 10
check()
assert(steps == done + 1 and wait == 1 and releases == 0)
now = loop + 5000
check()
assert(steps == done + 2 and wait < 1)
for _ = 1, 4 do
    now = now + 10
    check()
end
assert(not server.pendingFullGC and wait == 1 and releases == 1)
now = now + 25000
check()
assert(releases == 1)

-- 关闭到达后不再调度新的回收片段。
since = now - 5000
server.pendingFullGC = true
check()
local removed = 0
server.idleGCTimer = { remove = function () removed = removed + 1 end }
assert(defaults.pause == 100 and defaults.stepmul == 200)
server:stopIdleGC()
server:stopIdleGC()
assert(removed == 1 and defaults.pause == 131 and defaults.stepmul == 156)
local count = steps
assert(wait < 1)
server.status = 'shutdown'
now = now + 10
check()
assert(steps == count and releases == 1)

-- 只释放关闭文件派生的缓存。活动求值、受信任快照和仍有引用的快照各自保留。
if require 'luals.native'.packColdData then
    require 'config'
    require 'scope'
    local uri = test.rootUri / 'idle-document.lua'
    local prefix = 'local sample = "世界'
    local line = prefix .. '"\n'
    local text = line:rep(150)
    local file <close> = ls.file.setServerText(uri, text)
    local doc = New 'Document' (file)
    local ast = require 'parser'.parse(text)
    local vm = ls.vm.create()
    vm:publish(uri, ast)
    local root = { kind = 'workspace' }
    local scope = {
        vm = vm,
        ready = true,
        loaded = true,
        uris = { uri },
        documents = { [uri] = doc },
        findRoot = function () return root end,
    }
    native.packColdData = require 'luals.native'.packColdData
    server.status = 'initialized'
    server.scopes = { scope }
    stepMS = 0
    server:startIdleGC()
    local function run()
        loop, since = now, now
        now = now + 5000
        server.pendingFullGC = true
        assert(check)()
        assert(not server.pendingFullGC)
    end
    local pos, words = doc.positionConverter, doc.words
    local point = { line = 1, character = 18 }
    local offset = doc:makeLSPConverter('utf-16'):at(point)
    assert(offset == #line + #prefix)
    file:setClientText(text, 1)
    run()
    assert(doc.positionConverter == pos and doc.words == words)
    file:removeByClient()
    vm:withEvaluation(run)
    assert(doc.positionConverter == pos and doc.words == words)
    vm.trustedCustomSnapshots[ast] = true
    run()
    assert(doc.positionConverter == pos and doc.words == words)
    vm.trustedCustomSnapshots[ast] = nil
    root.kind = 'library'
    run()
    assert(doc.positionConverter == pos and doc.words == words)
    root.kind = 'workspace'
    local reader = test.rootUri / 'reader.lua'
    vm:publish(reader, require 'parser'.parse(''))
    vm:observeFile(reader, uri)
    run()
    assert(rawget(ast, 'kind') and not rawget(doc, 'positionConverter') and not rawget(doc, 'words'))
    vm:publish(reader, nil)
    run()
    assert(not next(ast) and doc.text == text and doc.words.sample)
    assert(doc.positionConverter ~= pos and doc:makeLSPConverter('utf-16'):at(point) == offset)
    assert(vm.files[uri] == ast and #ast.kind > 150 and doc.version == 1)
end
