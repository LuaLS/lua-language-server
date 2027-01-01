local resources = require 'metaprogram.resources'
local runtime = require 'metaprogram.runtime'
local registry = require 'metaprogram.registry'

TEST_FRAME([=[
--[[@@@ alias(transparent) SkillName
return lua.value(loadSkill())
]]
--[[@@@function loadSkill()
return workspace:readServerText('data/../skills.json')
]]
--[[@@@hover help
push(loadSkill())
]]
---@type SkillName
local skill
return skill
]=], function (_, uri, scope)
    local fs = scope.fs
    local name, reads = 'Fireball', 0
    local path = scope.uri / 'skills.json'
    local pause, resume
    scope.fs = { readResource = function (target, root) ---@async
        assert(target == path and root == scope.uri)
        reads = reads + 1
        if pause then
            ls.await.yield(function (wake) resume = wake end)
        end
        return { allowed = true, bytes = name }
    end }
    local vm = scope.vm
    ---@async
    local function hover()
        return assert(ls.feature.hover(uri, 0)).value
    end
    ---@async
    local function typeName()
        local value, complete = vm:getMainReturn(uri)
        assert(complete)
        return ls.vm.expandAliases(value)
    end
    assert(hover():find(name, 1, true))
    local initial = assert(vm.resources?[path])
    assert(not initial.affectsTypes)
    local old = vm.values
    resources.changed(scope, path)
    assert(vm.values == old)
    assert(hover():find(name, 1, true))
    lt.assertEquals(typeName(), name)
    lt.assertEquals(reads, 2)
    assert(vm.resources?[path]?.affectsTypes)
    assert(not ls.file.get(path) and not scope.documents[path])
    name = 'IceBolt'
    resources.changed(scope, path)
    assert(old ~= vm.values)
    pause = true
    local thread
    local query = ls.task.create():executeSync(function () ---@async
        thread = coroutine.running()
        return vm:withEvaluation(typeName)
    end)
    assert(not query.resolved and resume and thread)
    assert(vm.evaluations[thread])
    resume()
    lt.assertEquals(query:await(), name)
    assert(not vm.evaluations[thread])
    lt.assertEquals(reads, 3)
    assert(hover():find(name, 1, true))
    scope.fs = fs
end)

TEST_FRAME('', function (_, uri, scope)
    local fs = scope.fs
    local vm = scope.vm
    local path = scope.uri / 'skills.json'
    local request = { uri = uri, expired = function () return false end }
    local view = resources.view(vm, uri, request)
    local calls, finish = 0, {}
    scope.fs = { readResource = function () ---@async
        calls = calls + 1
        local data = ls.await.yield(function (resume)
            finish[#finish+1] = resume
        end)
        return { allowed = true, bytes = data }
    end }
    local function get(background, raw)
        return ls.task.create { background = background }:executeSync(function ()
            if raw then return view:readDiskBytes('skills.json') end
            return view:readServerText('./skills.json')
        end)
    end
    for i = 1, 2 do
        local diagnostic = get(true)
        local completion = get(false)
        lt.assertEquals(calls, i)
        assert(not completion.resolved and not diagnostic.resolved)
        local cancelled = i == 1 and diagnostic or completion
        local survivor = i == 1 and completion or diagnostic
        cancelled:cancel()
        ls.await.sleep(0)
        assert(not survivor.resolved)
        finish[i]('Fireball')
        lt.assertEquals(survivor:await(), 'Fireball')
        lt.assertEquals(view:readDiskBytes('skills.json'), 'Fireball')
        resources.changed(scope, path)
    end
    local stale = get(false)
    resources.changed(scope, path)
    local fresh = get(false, true)
    finish[3]('old')
    assert(not fresh.resolved and not stale:await())
    local bytes = '\255\254X\0\0\0'
    finish[4](bytes)
    lt.assertEquals(fresh:await(), bytes)
    lt.assertEquals(view:readServerText('skills.json'), 'X\0')
    local file <close> = ls.file.setClientText(path, 'unsaved', 1)
    lt.assertEquals(view:readServerText('skills.json'), 'unsaved')
    assert(not scope.documents[path])
    lt.assertEquals(view:readDiskBytes('skills.json'), bytes)
    assert(view:readServerText('../outside') == nil)
    lt.assertEquals(calls, 4)
    scope.fs = fs
end)

TEST_FRAME([=[
--[[@@@hover guarded
cache.phase = 'busy'
local text = workspace:readServerText('data.json')
push(text)
]]
]=], function (_, uri, scope)
    local fs = scope.fs
    local wake
    scope.fs = { readResource = function () ---@async
        return ls.await.yield(function (resume) wake = resume end)
    end }
    local entry = assert(registry.get(scope.vm)).hover.guarded[1]
    local function start()
        return ls.task.create():executeSync(function ()
            local output
            local ok = runtime.run(scope.vm, entry, uri, { push = function (text) output = text end })
            if ok then return output end
            return nil
        end)
    end
    local a, b = start(), start()
    assert(entry.owner and next(entry.waiters))
    local cache = entry.cache
    a:cancel()
    ls.await.sleep(0)
    lt.assertEquals(entry.callback, nil)
    wake { allowed = true, bytes = 'ok' }
    lt.assertEquals(b:await(), 'ok')
    lt.assertEquals(entry.callback.count, 1)
    assert(cache == entry.cache and not entry.owner)
    scope.fs = fs
end)

TEST_FRAME('', function (_, uri, scope)
    local vm, fs, roots = scope.vm, scope.fs, scope.roots
    local a, b = test.rootUri / 'libraryA', test.rootUri / 'libraryB'
    local scriptA, scriptB = a / 'a.lua', b / 'b.lua'
    scope.roots = { { uri = a, config = scope.config }, { uri = b, config = scope.config } }
    local reads = 0
    scope.fs = { readResource = function (target, root)
        reads = reads + 1
        assert(root == a and target == a / 'only.txt')
        return { allowed = true, bytes = 'local to A' }
    end }
    local request = { uri = uri, expired = function () return false end }
    local path = ls.uri.decode(a / 'only.txt')
    local fromA = resources.view(vm, scriptA, request)
    lt.assertEquals(fromA:readServerText(path), 'local to A')
    assert(not resources.view(vm, scriptB, request):readDiskBytes(path))
    assert(not resources.view(vm, uri, request):readServerText(path))
    request.fileOnly = true
    assert(not fromA:readDiskBytes(path))
    lt.assertEquals(reads, 1)
    scope.fs, scope.roots = fs, roots
end)

TEST_FRAME('', function (_, uri, scope)
    local vm, fs = scope.vm, scope.fs
    local folder = scope.uri / 'Assets'
    local target = folder / 'names.json'
    local changes = ls.env.IGNORE_CASE and scope.uri / 'assets' or folder
    local reads, content = 0, nil
    scope.fs = { readResource = function (path)
        assert(path == target)
        reads = reads + 1
        return { allowed = true, bytes = content }
    end }
    local request = { uri = uri, expired = function () return false end, types = true }
    local view = resources.view(vm, uri, request)
    local old = vm.values
    assert(not view:readDiskBytes('Assets/names.json'))
    assert(vm.resources?[target]?.affectsTypes)
    content = 'added'
    resources.changed(scope, changes)
    assert(old ~= vm.values)
    lt.assertEquals(view:readDiskBytes('Assets/names.json'), content)
    request.types = false
    lt.assertEquals(view:readServerText('Assets/./names.json'), content)
    assert(vm.resources?[target]?.affectsTypes)
    resources.clear(vm, false)
    local retained = assert(vm.resources?[target])
    assert(retained.affectsTypes and not retained.bytes)
    old = vm.values
    resources.changed(scope, changes / 'names.json')
    assert(vm.values ~= old)
    lt.assertEquals(reads, 2)
    resources.clear(vm, true)
    local epoch = vm.metaEpoch
    resources.changed(scope, folder)
    assert(epoch == vm.metaEpoch)
    scope.fs = fs
end)

TEST_FRAME([=[
--[[@@@hover paths
return fromA(false)
]]
--[[@@@diagnostic restricted { fileOnly = true, status = 'Any' }
assert(fromA(true) == 'blocked')
]]
]=], function (_, uri, scope)
    local vm, fs, roots = scope.vm, scope.fs, scope.roots
    local a, b = test.rootUri / 'libraryA', test.rootUri / 'libraryB'
    local scriptA, scriptB = a / 'a.lua', b / 'b.lua'
    local previous = vm.resolveTypeRoot
    local layer = { priority = 0 }
    vm.resolveTypeRoot = function () return layer end
    scope.roots = { { uri = a, config = scope.config }, { uri = b, config = scope.config } }
    local reads = 0
    scope.fs = { readResource = function (target, root)
        reads = reads + 1
        assert(target == root / 'data')
        return { allowed = true, bytes = root == a and 'A' or 'B' }
    end }
    local parse = require 'parser'.parse
    vm:publish(scriptA, parse([=[
--[[@@@function fromA(restricted: boolean)
local a = path.join(scriptDir, 'data')
local b = path.join(scriptDir, '../libraryB/data')
local first = workspace:readServerText(a)
local second = fromB(a)
assert(not workspace:readDiskBytes(b))
if restricted then
    assert(not first and not second)
    return 'blocked'
end
assert(workspace:readDiskBytes(a) == first)
return first .. second
]]
]=]))
    vm:publish(scriptB, parse([=[
--[[@@@function fromB(a: string)
assert(not workspace:readServerText(a))
return workspace:readDiskBytes(path.join(scriptDir, 'data'))
]]
]=]))
    ---@async
    local function restricted()
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            assert(diag.code ~= 'metaprogram', diag.message)
        end
    end
    restricted()
    assert(reads == 0)
    assert(ls.feature.hover(uri, 0)?.value:find('AB', 1, true))
    restricted()
    lt.assertEquals(reads, 2)
    vm:publish(scriptA, nil)
    vm:publish(scriptB, nil)
    vm.resolveTypeRoot = previous
    scope.fs, scope.roots = fs, roots
end)

TEST_FRAME([=[
--[[@@@hover delayed
push(workspace:readServerText('delayed.json'))
]]
]=], function (_, uri, scope)
    local clock = require 'luals.native'
    local wall, fs = clock.wall, scope.fs
    local restore <close> = ls.gc.node(function ()
        clock.wall, scope.fs = wall, fs
    end)
    local now, wake = 0, nil
    clock.wall = function () return now end
    scope.fs = { readResource = function () ---@async
        now = now + 10000
        return ls.await.yield(function (resume) wake = resume end)
    end }
    local entry = assert(registry.get(scope.vm)).hover.delayed[1]
    local cost = 3000
    local function start()
        return ls.task.create { background = true }:executeSync(function ()
            local ok = runtime.run(scope.vm, entry, uri, {
                push = function () now = now + cost end,
            })
            return ok
        end)
    end
    local task = start()
    ls.await.call(function () now = now + 60000 end)
    wake { allowed = true, bytes = 'done' }
    assert(not task.resolved)
    now = now + 20000
    assert(task:await())
    lt.assertEquals(entry.callback, { count = 1, running = 3000, wall = 93000, peak = 0, slow = 0 })

    cost = 30000
    assert(start():await())
    assert(start():await())
    local titles = {}
    local locale = ls.args.LOCALE
    local restoreLocale <close> = ls.gc.node(function ()
        ls.args.LOCALE = locale
        ls.locale.select()
    end)
    ls.args.LOCALE = 'zh-cn'
    ls.locale.select()
    require 'metaprogram.performance'.lenses(scope.vm, uri, function (_, title)
        titles[#titles+1] = title
    end)
    lt.assertEquals(titles, { '回调 · 执行次数 3 | CPU 耗时 63.000 ms（平均 21.000 ms） | 真实时间 153.000 ms（平均 51.000 ms）' })
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'slow-metaprogram', diag.message)
    end

    resources.changed(scope, scope.uri / 'delayed.json')
    local pending = start()
    assert(not pending.resolved)
    local document = assert(scope:getDocument(uri))
    document.file:setServerText((document.text:gsub('delayed.json', 'updated.json')))
    assert(scope:awaitSnapshot(uri))
    local fresh = assert(registry.get(scope.vm)).hover.delayed[1]
    assert(fresh ~= entry)
    wake { allowed = true, bytes = 'late' }
    assert(not pending:await())
    lt.assertEquals(fresh.callback, nil)
end)
