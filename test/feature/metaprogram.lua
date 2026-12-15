local registry = require 'metaprogram.registry'

TEST_FRAME([=[
--[[@@@hover duplicate-id
return 'help'
]]
]=], function (_, uri, scope)
    local vm = scope.vm
    local a, b = scope.uri / 'a.lua', scope.uri / 'b.lua'
    local parse = require 'parser'.parse
    local first = [=[
--[[@@@diagnostic duplicate-id { status = 'Any', severity = 'Hint', group = 'first' }
push(document:range(0, 1), 'a')
push(document:range(2, 3), 'second')
return 'ignored'
]]
]=]
    local other = [=[
--[[@@@diagnostic duplicate-id { status = 'Any', severity = 'Information', group = 'other' }
push(document:range(0, 1), 'b')
]]
]=]
    local function check(expected, duplicate)
        local entries = registry.get(vm).diagnostic['duplicate-id']
        assert(entries and not not entries[1].conflict == duplicate)
        if duplicate then
            assert(entries[2].conflict and entries[1].options.group == 'first')
        else
            assert(not entries[2] and entries[1].options.group == 'other')
        end
        local results = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'duplicate-id' then results[#results+1] = { diag.message, diag.level } end
        end
        lt.assertEquals(results, expected)
        assert(ls.feature.hover(uri, 0).value:find('help', 1, true))
    end
    vm:publish(b, parse(other))
    vm:publish(a, parse(first))
    check({ { 'a', 4 }, { 'second', 4 } }, true)
    vm:publish(a, parse((first:gsub("return 'ignored'", "error('failed')"))))
    check({}, true)
    vm:publish(a, parse((first:gsub("return 'ignored'", "if then"))))
    check({ { 'b', 3 } }, false)
    assert(#registry.diagnosticNames(vm)['duplicate-id'] == 2)
    vm:publish(b, nil)
    vm:publish(a, parse(first))
    vm:publish(b, parse(other))
    check({ { 'a', 4 }, { 'second', 4 } }, true)
    vm:publish(a, nil)
    check({ { 'b', 3 } }, false)
    vm:publish(b, nil)
    assert(not registry.diagnosticNames(vm)['duplicate-id'])
end)

TEST_FRAME([=[
-- hello
--[[@@@hover help {
    links = { docs = 'https://example.org/manual' },
}
cache.i = (cache.i or 0) + 1
push(markdown.concat(markdown.bold('doc'), markdown.link('open', markdown.links.docs)), document:range(0, 8))
push(answer(cache.i), document:range(3, 8))
]]
--[[@@@definition help
push(document:range(0, 2), document:range(3, 8))
]]
--[[@@@function(local) answer(i: integer)
assert(push == nil and coroutine == nil and io == nil and debug == nil)
return 'answer' .. (Limit + i)
]]
--[[@@@const(local)
local base = 20
Limit = 2 * base
]]
]=], function (_, uri, scope)
    local state = assert(registry.get(scope.vm))
    assert(#state.entries == 4)
    assert(state.entries[1].fn and not state.entries[1].invalidOptions)
    local hover = assert(ls.feature.hover(uri, 4))
    lt.assertEquals(hover.start, 3)
    lt.assertEquals(hover.finish, 8)
    assert(hover.value:find('answer41', 1, true), hover.value)
    assert(hover.value:find('https://example.org/manual', 1, true))
    assert(ls.feature.hover(uri, 4).value:find('answer42', 1, true))
    local entry = state.hover.help[1]
    lt.assertEquals(entry.callback.count, 2)
    lt.assertEquals(entry.initialization.count, 1)
    local titles = {}
    require 'metaprogram.performance'.lenses(scope.vm, uri, function (_, title)
        titles[#titles+1] = title
    end)
    assert(titles[1]:find('初始化 1 次', 1, true))
    assert(titles[2]:find('回调 2 次', 1, true))
    assert(titles[2]:find('协程运行', 1, true) and titles[2]:find('wall'))
    local cache, child = entry.cache, { saved = true }
    cache.child = child
    local other = scope.uri / 'unrelated.lua'
    scope.vm:publish(other, require('parser').parse('return 10'))
    assert(entry == registry.get(scope.vm).hover.help[1])
    assert(cache == entry.cache and next(cache) == nil and child.saved)
    assert(ls.feature.hover(uri, 4).value:find('answer41', 1, true) and cache.i == 1)
    scope.vm:publish(other, nil)
    local def = ls.feature.definition(uri, 4)[1]
    lt.assertEquals(def.range, {0, 2})
    lt.assertEquals(def.originRange, {3, 8})
end)

TEST_FRAME([=[
--[[@@@diagnostic format-argument(Options)
for call, tag in callsWithTag('$Format') do
    local arg, index = call:arg(tag.text)
    assert(index == 1)
    local low, high = call:argCount()
    assert(low == 2 and high == 2)
    local source = arg:asString():literalSource()
    assert(arg:viewCode() == 'fmt')
    assert(source:viewLiteral() == '%s = %s')
    push(arg:range(), 'missing argument'):related(source:literalRange(6, 7), 'placeholder')
end
]]
--[[@@@const
Options = { status = 'Any', severity = 'Information' }
]]
---@tag $Format fmt
local function printf(fmt, ...) end
local fmt = '%s = \x25s'
printf(fmt, 'x')
]=], function (_, uri, scope)
    local text = scope:getDocument(uri).text
    local found
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'format-argument' then
            lt.assertEquals(diag.level, 3)
            lt.assertEquals(text:sub(diag.start+1, diag.finish), 'fmt')
            local related = diag.related[1]
            lt.assertEquals(text:sub(related.start+1, related.finish), '\\x25s')
            found = true
        end
        assert(diag.code ~= 'metaprogram', diag.message)
    end
    assert(found)
end)

TEST_FRAME([=[
---@diagnostic disable: default-off, unknown-to-all
--[[@@@diagnostic default-off
push(document:range(0, 1), 'off')
]]
--[[@@@diagnostic broken { status = 'Any' }
push(document:range(0, 1), 'partial')
cache.partial = true
error('fail')
]]
--[[@@@diagnostic valid { status = 'Any' }
assert(not cache.partial)
push(document:range(0, 1), 'ok')
]]
]=], function (_, uri, scope)
    local ids = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do ids[diag.code] = true end
    assert(ids.valid and ids.metaprogram and not ids['default-off'] and not ids.broken)
    local unknown = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'unknown-diag-code' then
            unknown[#unknown+1] = scope:getDocument(uri).text:sub(diag.start+1, diag.finish)
        end
    end
    lt.assertEquals(unknown, { 'unknown-to-all' })
    assert(next(registry.get(scope.vm).diagnostic.broken[1].cache) == nil)
end)

TEST_FRAME([=[
--[[@@@diagnostic shared-options(Options)
push(document:range(0, 1), 'first')
]]
--[[@@@hover constant
return formatValue()
]]
--[[@@@const(local)
Label = 'private'
]]
--[[@@@function(local) formatValue()
return Label
]]
]=], function (_, uri, scope)
    local vm = scope.vm
    local previous = vm.resolveTypeRoot
    local root = { priority = 0 }
    local restore <close> = ls.gc.node(function ()
        vm.resolveTypeRoot = previous
    end)
    vm.resolveTypeRoot = function () return root end
    local lib = scope.uri / 'z-options.lua'
    local prefer = scope.uri / 'a-options.lua'
    local valid = [=[
--[[@@@const
Options = { status = 'Any' }
Label = 'global'
]]
--[[@@@function formatValue()
return Label
]]
]=]
    local function publish(file, code)
        vm:publish(file, code and require('parser').parse(code))
        return registry.get(vm)
    end
    assert(not registry.get(vm).diagnostic['shared-options'])
    local registered = publish(lib, valid).diagnostic['shared-options'][1]
    assert(registered.options.status == 'Any')
    local options = registered.options
    local constant = vm.meta.files[lib][1].exports
    assert(ls.feature.hover(uri, 0).value:find('private', 1, true))
    publish(lib, valid .. '\nlocal x = 1')
    assert(constant == vm.meta.files[lib][1].exports and options == registered.options)
    publish(prefer, valid:gsub('Any', 'Opened'))
    assert(registered.options.status == 'Opened')
    assert(vm.meta.files[lib][1].conflict and vm.meta.files[prefer][1].conflict)
    publish(prefer, valid:gsub("status = 'Any'", 'status = Later'))
    assert(registered.options.status == 'Any' and not vm.meta.files[lib][1].conflict)
    assert(not publish(lib, nil).diagnostic['shared-options'])
    assert(publish(prefer, valid).diagnostic['shared-options'][1] == registered)
    publish(prefer, nil)
end)

TEST_FRAME([=[
--[[@@@hover same
return 'first'
]]
--[[@@@hover same
return 'second'
]]
--[[@@@hover invalid
push('partial')
error('broken')
]]
--[[@@@hover multiline {
    links = {
        data = 'https://example.org/doc' -- )
    },
}
return markdown.link('ok', markdown.links.data)
]]
]=], function (_, uri)
    local result = assert(ls.feature.hover(uri, 0)).value
    assert(result:find('first') and result:find('example.org'))
    assert(not result:find('partial') and not result:find('second'))
    local warnings = 0
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'metaprogram' then warnings = warnings + 1 end
    end
    assert(warnings == 3, tostring(warnings))
end)

TEST_FRAME([=[
--[[@@@diagnostic origins { status = 'Any' }
for call in callsWithTag('Example') do
    local arg = call:arg(1)
    local source = arg:literalSource()
    local count = 0
    for value in source:each() do
        count = count + 1
        assert(value:viewLiteral() == '%s')
        local range = value:literalRange(1, 1)
        push(range, 'origin')
    end
    assert(count == 2)
    assert(source:viewCode() == "'%s'")
    assert(source:codeRange(1, 2)[1] == source:range()[1])
end
]]
---@tag Example
local function accept(fmt) end
local fmt = cond and '%s' or '\x25s'
accept(fmt)
]=], function (_, uri, scope)
    local text = scope:getDocument(uri).text
    local spans = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'metaprogram', diag.message)
        if diag.code == 'origins' then spans[#spans+1] = text:sub(diag.start+1, diag.finish) end
    end
    lt.assertEquals(spans, { '%', '\\x25' })
end)

TEST_FRAME([=[
--[[@@@diagnostic location { status = 'Any' }
for call, tag in callsWithTag('External') do
    push(call:range(), 'accepted')
    push(tag, 'wrong file'):related(tag, 'ignored'):related(tag, 'ignored')
    push(call:arg(1):range(), 'second'):related(tag, 'origin')
end
]]
external('x')
]=], function (_, uri, scope)
    local lib = scope.uri / 'tag-provider.lua'
    local source <close> = ls.file.setServerText(lib, '---@tag External name\nfunction external(name) end')
    assert(scope:awaitSnapshot(lib))
    local accepted, warnings = {}, 0
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'location' then accepted[#accepted+1] = diag end
        if diag.code == 'metaprogram' then warnings = warnings + 1 end
    end
    assert(warnings == 1 and #accepted == 2)
    assert(not accepted[1].related and accepted[2].related[1].uri == lib)
    local vm = scope.vm
    local request = { expired = function () return false end }
    local generation = vm.generation
    request.expired = function () return vm.generation ~= generation end
    local node = require 'metaprogram.node'.create({ scope = scope, uri = uri, text = scope:getDocument(uri).text }, request)
    local ast = vm.files[uri]
    local old = node(uri, ast.root)
    assert(old:viewCode())
    vm:publish(lib, nil)
    assert(not pcall(old.viewCode))
end)

TEST_FRAME([=[
---@alias AssetId string
---@alias OtherId string
---@generic T: AssetId
---@param path T
local function loadAsset(path) end
---@param path OtherId
local function showAsset(path) end
loadAsset('a')
showAsset('b')
--[[@@@diagnostic assets { status = 'Any' }
for call, index in callsWithType('AssetId') do
    assert(call:arg('path'):viewLiteral() == 'a')
    push(call:arg(index):range(), 'asset')
end
]]
]=], function (_, uri)
    local count = 0
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'metaprogram', diag.message)
        if diag.code == 'assets' then count = count+1 end
    end
    assert(count == 1)
end)

do
    local clock = require 'luals.native'
    local wall = clock.wall
    local restore <close> = ls.gc.node(function () clock.wall = wall end)
    local now, duration = 0, 51000
    clock.wall = function ()
        now = now + duration
        return now
    end

    TEST_FRAME([=[
--[[@@@const
Options = { links = {} }
]]
--[[@@@hover timed(Options)
return 'timed'
]]
--[[@@@hover other
return 'other'
]]
]=], function (_, uri, scope)
        local vm = scope.vm
        local state = assert(registry.get(vm))
        local options = state.constants.Options[1]
        local timed = state.hover.timed[1]
        local other = state.hover.other[1]
        local function reports()
            local text = scope:getDocument(uri).text
            local results = {}
            for _, diag in ipairs(ls.feature.diagnostic(uri)) do
                if diag.code == 'slow-metaprogram' then
                    lt.assertEquals(diag.level, 3)
                    results[#results+1] = { diag.start, text:sub(diag.start+1, diag.finish) }
                end
            end
            table.sort(results, function (a, b) return a[1] < b[1] end)
            return results
        end
        ---@param cost integer
        local function hover(cost)
            duration = cost
            assert(ls.feature.hover(uri, 0))
        end

        hover(60000)
        lt.assertEquals(reports(), {
            { options.block.start, 'const' },
            { timed.block.start, 'timed' },
            { timed.block.bodyStart, "return 'timed'" },
            { other.block.bodyStart, "return 'other'" },
        })
        local parse = require 'parser'.parse
        local ordinary = scope.uri / 'ordinary.lua'
        vm:publish(ordinary, parse('return 1'))
        hover(20000)
        registry.invalidate(vm)
        hover(10000)
        vm:publish(ordinary, nil)
        for _, entry in ipairs { timed, other } do
            lt.assertEquals(entry.callback, { count = 3, running = 90000, wall = 90000, peak = 60000, slow = 1 })
        end
        local titles = {}
        require 'metaprogram.performance'.lenses(vm, uri, function (_, title)
            titles[#titles+1] = title
        end)
        local init = '初始化 1 次 · 协程运行 51.000 ms（均 51.000） · wall 51.000 ms（均 51.000）'
        local call = '回调 3 次 · 协程运行 90.000 ms（均 30.000） · wall 90.000 ms（均 30.000）'
        lt.assertEquals(titles, { init, init, call, call })

        local document = scope:getDocument(uri)
        local text = document.text
        ---@param source string
        local function edit(source)
            document.file:setServerText(source)
            assert(scope:awaitSnapshot(uri))
        end
        edit((text:gsub("return 'timed'", "return 'edited'")))
        local edited = registry.get(vm).hover.timed[1]
        assert(edited ~= timed and not edited.callback)
        assert(registry.get(vm).hover.other[1] == other)
        lt.assertEquals(reports(), {
            { options.block.start, 'const' },
            { other.block.bodyStart, "return 'other'" },
        })
        hover(50001)
        lt.assertEquals(edited.callback.slow, 1)
        lt.assertEquals(other.callback.slow, 2)
        duration = 1000
        edit('')
        edit(text)
        local fresh = registry.get(vm).hover.timed[1]
        assert(fresh ~= timed and not fresh.callback)
        lt.assertEquals(reports(), {})
    end)
end
