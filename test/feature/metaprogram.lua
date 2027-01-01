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
--[[@@@diagnostic duplicate-id { status = 'Any', severity = 'Hint' }
push(document:range(0, 1), 'a')
push(document:range(2, 3), 'second')
return 'ignored'
]]
]=]
    local other = [=[
--[[@@@diagnostic duplicate-id { status = 'Any', severity = 'Information' }
push(document:range(0, 1), 'b')
]]
]=]
    ---@async
    local function check(expected, duplicate)
        local entries = assert(registry.get(vm)).diagnostic['duplicate-id']
        assert(entries and not not entries[1].conflict == duplicate)
        if duplicate then
            assert(entries[2].conflict and entries[1].options.severity == 'Hint')
        else
            assert(not entries[2] and entries[1].options.severity == 'Information')
        end
        local results = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'duplicate-id' then results[#results+1] = { diag.message, diag.level } end
        end
        lt.assertEquals(results, expected)
        assert(ls.feature.hover(uri, 0)?.value:find('help', 1, true))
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
    assert(ls.feature.hover(uri, 4)?.value:find('answer42', 1, true))
    local entry = state.hover.help[1]
    lt.assertEquals(entry.callback.count, 2)
    lt.assertEquals(entry.initialization.count, 1)
    local titles = {}
    require 'metaprogram.performance'.lenses(scope.vm, uri, function (_, title)
        titles[#titles+1] = title
    end)
    assert(titles[1]:find('Initialization · Executions 1', 1, true))
    assert(titles[2]:find('Callback · Executions 2 | CPU time', 1, true))
    assert(titles[2]:find(' | Wall time ', 1, true))
    local cache, child = entry.cache, { saved = true }
    cache.child = child
    local other = scope.uri / 'unrelated.lua'
    scope.vm:publish(other, require('parser').parse('return 10'))
    local current = assert(registry.get(scope.vm))
    assert(entry == current.hover.help[1])
    assert(cache == entry.cache and next(cache) == nil and child.saved)
    assert(ls.feature.hover(uri, 4)?.value:find('answer41', 1, true) and cache.i == 1)
    scope.vm:publish(other, nil)
    local def = ls.feature.definition(uri, 4)[1]
    lt.assertEquals(def.range, {0, 2})
    lt.assertEquals(def.originRange, {3, 8})
end)

TEST_FRAME([=[
--[[@@@diagnostic inspect-tail { status = 'Any' }
for call in callsWithTag('Tail') do
    local min, max = call:argCount()
    assert(min == 1 and max == 2)
    local arg = call:arg(2)
    local count = 0
    local missing, present = false, false
    for value in arg:each() do
        count = count + 1
        if value:valueType() == 'nil' then missing = true end
        if value:viewLiteral() == 'hello' then present = true end
    end
    assert(missing and present and count == 2, count)
    assert(not call:arg(3))
    push(arg:range(), 'checked')
end
]]
---@tag Tail
local function accept(...) end
local function maybe(x)
    if x then return 1 end
    return 1, 'hello'
end
accept(maybe(...))
]=], function (_, uri)
    local messages = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'inspect-tail' or diag.code == 'metaprogram' then
            messages[#messages+1] = diag.message
        end
    end
    lt.assertEquals(messages, { 'checked' })
end)

TEST_FRAME([=[
--[[@@@diagnostic format-argument(Options)
for call, tag in callsWithTag('Lua.Format') do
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
---@tag Lua.Format fmt
local function printf(fmt, ...) end
local fmt = '%s = \x25s'
printf(fmt, 'x')
]=], function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local found
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'format-argument' then
            lt.assertEquals(diag.level, 3)
            lt.assertEquals(text:sub(diag.start+1, diag.finish), 'fmt')
            local related = assert(diag.related)[1]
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
    local document = assert(scope:getDocument(uri))
    local unknown = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'unknown-diag-code' then
            unknown[#unknown+1] = document.text:sub(diag.start+1, diag.finish)
        end
    end
    lt.assertEquals(unknown, { 'unknown-to-all' })
    local state = assert(registry.get(scope.vm))
    assert(next(state.diagnostic.broken[1].cache) == nil)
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
    ---@param file Uri
    ---@param code? string
    ---@return table
    local function publish(file, code)
        vm:publish(file, code and require('parser').parse(code))
        return assert(registry.get(vm))
    end
    local initial = assert(registry.get(vm))
    assert(not initial.diagnostic['shared-options'])
    local registered = publish(lib, valid).diagnostic['shared-options'][1]
    assert(registered.options.status == 'Any')
    local options = registered.options
    local function entry(source)
        return assert(vm.meta?.files[source]?[1])
    end
    local constant = entry(lib).exports
    assert(ls.feature.hover(uri, 0)?.value:find('private', 1, true))
    publish(lib, valid .. '\nlocal x = 1')
    assert(constant == entry(lib).exports and options == registered.options)
    publish(prefer, valid:gsub('Any', 'Opened'))
    assert(registered.options.status == 'Opened')
    assert(entry(lib).conflict and entry(prefer).conflict)
    publish(prefer, valid:gsub("status = 'Any'", 'status = Later'))
    assert(registered.options.status == 'Any' and not entry(lib).conflict)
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
    local text = assert(scope:getDocument(uri)).text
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
    local first, second = assert(accepted[1]), assert(accepted[2])
    assert(not first.related and second.related?[1]?.uri == lib)
    local vm = scope.vm
    local request = { expired = function () return false end }
    local generation = vm.generation
    request.expired = function () return vm.generation ~= generation end
    local document = assert(scope:getDocument(uri))
    local node = require 'metaprogram.node'.create({ scope = scope, uri = uri, text = document.text }, request)
    local ast = assert(vm.files[uri])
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

TEST_FRAME([=[
---@alias PathKey string
---@alias OtherKey string
---@generic T: PathKey
---@param path T
local function loadPath(path) end
local api = {}
---@param path PathKey
function api:load(path) end
---@param path OtherKey
local function other(path) end
---@overload fun<...P>(callback: fun(...P), ...P): boolean
local function invoke(...) end
invoke(loadPath, 'one')
invoke(api.load, api, 'two')
invoke(other, 'other')
---@generic T: PathKey
---@param ... T
local function batch(...) end
---@type fun(tag: integer, ...: PathKey)
local inline
---@param ... PathKey
function api:batch(...) end
batch('a', 'b')
inline(0)
inline(1, 'c', 'd')
api:batch('e', 'f')
api.batch(api, 'g', 'h')
invoke(api.batch, api, 'i', 'j')
invoke(invoke, batch, 'k', 'l')
invoke(invoke, loadPath, 'm')
---@type fun<T: PathKey>(...T[])
local spread
---@type fun<T: PathKey>(...: T[])
local arrays
---@type fun<T: PathKey>(v: T?)
local nullable
spread('n', 'o')
arrays({'p'}, {'q'})
nullable('r')
---@type fun<...P, ...R>(fn: fun(...P): (...R)): fun(...P): (...R)
local make
local saved = make(batch)
local savedPath = make(loadPath)
local savedMethod = make(api.load)
local savedOther = make(other)
saved('s', 't')
savedPath('u')
savedMethod(api, 'v')
savedOther('w')
--[[@@@diagnostic forwarded-paths { status = 'Any' }
for call, index in callsWithType('PathKey') do
    local arg = call:arg(index)
    local value = arg:viewLiteral()
    if value == 'u' or value == 'v' then
        local path, slot = call:arg('path')
        assert(slot == index and path:viewLiteral() == value)
        assert(not call:arg('other'))
    elseif value == 't' then
        local min, max = call:argCount()
        assert(min == 2 and max == 2)
    end
    push(arg:range(), index .. '/' .. value)
end
]]
]=], function (_, uri)
    local found = {}
    for _, item in ipairs(ls.feature.diagnostic(uri)) do
        assert(item.code ~= 'metaprogram', item.message)
        if item.code == 'forwarded-paths' then found[#found+1] = item.message end
    end
    table.sort(found)
    lt.assertEquals(found, {
        '1/a', '1/n', '1/r', '1/s', '1/u',
        '2/b', '2/c', '2/e', '2/g', '2/o', '2/one', '2/t', '2/v',
        '3/d', '3/f', '3/h', '3/i', '3/k', '3/m', '3/two',
        '4/j', '4/l',
    })
end)

do
    local clock = require 'luals.native'
    local wall = clock.wall
    local restore <close> = ls.gc.node(function () clock.wall = wall end)
    local now, duration = 0, 510000
    clock.wall = function ()
        now = now + duration
        return now
    end

    TEST_FRAME([=[
--[[@@@alias(transparent) Resolve

    local result = 42
    return result
]]
]=], function (_, uri, scope)
        local vm = scope.vm
        local ast = assert(vm.files[uri])
        local id = assert(next(assert(ast.customOffsets)))
        local text = assert(scope:getDocument(uri)).text
        assert(require('metaprogram.runtime').alias(vm, uri, id, 'value', ast.data[id], uri, {}))
        local reports = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'slow-metaprogram' then
                reports[#reports+1] = text:sub(diag.start+1, diag.finish)
            end
        end
        lt.assertEquals(reports, { 'local result = 42' })
    end)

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
        ---@async
        local function reports()
            local text = assert(scope:getDocument(uri)).text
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
        ---@async
        local function hover(cost)
            duration = cost
            assert(ls.feature.hover(uri, 0))
        end

        hover(600000)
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
            lt.assertEquals(entry.callback, { count = 3, running = 630000, wall = 630000, peak = 600000, slow = 1 })
        end
        local titles = {}
        require 'metaprogram.performance'.lenses(vm, uri, function (_, title)
            titles[#titles+1] = title
        end)
        local init = 'Initialization · Executions 1 | CPU time 510.000 ms (avg 510.000 ms) | Wall time 510.000 ms (avg 510.000 ms)'
        local call = 'Callback · Executions 3 | CPU time 630.000 ms (avg 210.000 ms) | Wall time 630.000 ms (avg 210.000 ms)'
        lt.assertEquals(titles, { init, init, call, call })

        local document = assert(scope:getDocument(uri))
        local text = document.text
        ---@param source string
        ---@async
        local function edit(source)
            document.file:setServerText(source)
            assert(scope:awaitSnapshot(uri))
        end
        edit((text:gsub("return 'timed'", "return 'edited'")))
        local updated = assert(registry.get(vm))
        local edited = updated.hover.timed[1]
        assert(edited ~= timed and not edited.callback)
        assert(updated.hover.other[1] == other)
        lt.assertEquals(reports(), {
            { options.block.start, 'const' },
            { other.block.bodyStart, "return 'other'" },
        })
        hover(500001)
        lt.assertEquals(edited.callback.slow, 1)
        lt.assertEquals(other.callback.slow, 2)
        duration = 1000
        edit('')
        edit(text)
        local fresh = assert(registry.get(vm)).hover.timed[1]
        assert(fresh ~= timed and not fresh.callback)
        lt.assertEquals(reports(), {})
    end)
end

TEST_FRAME([=[
--[[@@@hover shared
assert(api.type(type) == 'string')
assert(api.type(api.push) == 'function')
api.push(type .. label())
]]
--[[@@@function label()
assert(api.push == nil and push == nil)
return api.type(Options)
]]
--[[@@@const(local)
type = 'shadow'
Options = { status = 'Any' }
]]
--[[@@@diagnostic enabled(Options)
]]
]=], function (_, uri, scope)
    local vm = scope.vm
    local other = scope.uri / 'global.lua'
    vm:publish(other, require('parser').parse([=[
--[[@@@function Options()
return false
]]
]=]))
    local state = assert(registry.get(vm))
    assert(state.diagnostic.enabled[1].options.status == 'Any')
    local text = assert(ls.feature.hover(uri, 0)).value
    assert(text:find('shadowtable', 1, true), text)
    vm:publish(other, nil)
end)

TEST_FRAME([=[
--[[@@@const
Options = {}
]]
--[[@@@function(local) Options()
return false
]]
--[[@@@diagnostic masked(Options)
]]
--[[@@@function Options()
return true
]]
]=], function (_, uri, scope)
    local state = assert(registry.get(scope.vm))
    assert(not state.diagnostic.masked)
    local list = assert(scope.vm.meta).files[uri]
    assert(list[1].conflict and list[4].conflict and not list[2].conflict)
    assert(list[3].invalidOptions and list[3].optionKey == 'Options')
end)

TEST_FRAME([=[
--[[@@@hover cached
if cache.send then
    cache.send()
else
    local first = push
    cache.send = function () first('expired') end
    push('initial')
end
]]
--[[@@@hover reusable
cache.send = cache.send or function (send) send('current') end
cache.send(api.push)
]]
]=], function (_, uri, scope)
    local first = assert(ls.feature.hover(uri, 0))
    assert(first.value:find('initial') and first.value:find('current'))
    local second = assert(ls.feature.hover(uri, 0))
    assert(second.value:find('current') and not second.value:find('expired'))
    local entry = assert(registry.get(scope.vm)).hover.cached[1]
    assert(entry.runtimeError and next(entry.cache) == nil)
end)

TEST_FRAME([=[
--[[@@@function sharedFailure(message: string)
error(message)
]]
]=], function (_, uri, scope)
    local vm = scope.vm
    local parser = require 'parser'
    local faults = require 'metaprogram.faults'
    local a, b = scope.uri / 'a-fault.lua', scope.uri / 'b-fault.lua'
    vm:publish(a, parser.parse("--[[@@@hover one\nsharedFailure('first')\n]]"))
    vm:publish(b, parser.parse("--[[@@@hover two\nsharedFailure('second')\n]]"))
    local function collect()
        local errors = {}
        faults.diagnostics(vm, uri, function (d) errors[#errors+1] = d end)
        return errors
    end
    ls.feature.hover(uri, 0)
    ls.feature.hover(uri, 0)
    local errors = collect()
    lt.assertEquals(#errors, 1)
    local fault = assert(errors[1])
    lt.assertEquals(fault.message, 'first')
    local text = assert(scope:getDocument(uri)).text
    lt.assertEquals(text:sub(fault.start+1, fault.finish), 'error(message)')
    lt.assertEquals(#assert(fault.related), 2)
    vm:publish(a, nil)
    errors = collect()
    lt.assertEquals(errors[1].message, 'first')
    lt.assertEquals(#assert(errors[1].related), 1)
    assert(faults.clear(vm, uri, fault.start))
    lt.assertEquals(#collect(), 0)
    ls.feature.hover(uri, 0)
    lt.assertEquals(collect()[1].message, 'second')
    assert(faults.clear(vm))
    ls.feature.hover(uri, 0)
    vm:publish(b, nil)
    lt.assertEquals(#collect(), 0)
end)

TEST_FRAME([==[
--[=[@@@hover outer
--[[@@@function hidden()
return 42
]]
return 'visible'
]=]
--[[@@@alias Example string
@hover
error('alias failure')
]]
]==], function (_, uri, scope)
    local vm = scope.vm
    local document = assert(scope:getDocument(uri))
    local text = document.text
    assert(not vm:tryWhitespaceEdit(uri, document.version + 1, scope.configRevision, text, 0, 0, '\n'))
    local inner = registry.editor(vm).vm
    assert(not inner.files[uri].metaBlocks)
    assert(not registry.lookup(vm, uri, 'hidden'))
    ---@async
    local function check(source)
        local ast = assert(vm.files[uri])
        local id = assert(next(assert(ast.customOffsets)))
        local body = ast.customSections[id].hover
        local ok = require('metaprogram.runtime').alias(vm, uri, id, 'hover', body, uri, {})
        assert(not ok)
        local errors = {}
        require('metaprogram.faults').diagnostics(vm, uri, function (d) errors[#errors+1] = d end)
        lt.assertEquals(#errors, 1)
        lt.assertEquals(source:sub(errors[1].start + 1, errors[1].finish), "error('alias failure')")
        local entry = assert(vm.metaAliases)[ast]['hover' .. id]
        local prefix = source:sub(1, errors[1].start)
        lt.assertEquals(entry.firstLine, 1 + select(2, prefix:gsub('\n', '')))
    end
    check(text)
    vm:publish(uri, require('parser').parse('\n\n' .. text))
    check('\n\n' .. text)
end)

TEST_FRAME([=[
--[[@@@alias Example
return 42
]]
]=], function (_, uri, scope)
    local vm = scope.vm
    local performance = require 'metaprogram.performance'
    local parse = require 'parser'.parse
    local text = assert(scope:getDocument(uri)).text
    local function check(expected)
        local titles = {}
        performance.lenses(vm, uri, function (_, title)
            titles[#titles+1] = title
        end)
        lt.assertEquals(#titles, 1)
        assert(titles[1]:find('Evaluation · Executions ' .. expected .. ' |', 1, true), titles[1])
    end
    check(0)
    local ast = assert(vm.files[uri])
    assert(not vm.metaAliases?[ast])
    local id = assert(next(assert(ast.customOffsets)))
    assert(require('metaprogram.runtime').alias(vm, uri, id, 'value', ast.data[id], uri, {}))
    check(1)
    vm:publish(uri, parse('local unrelated = true\n' .. text))
    check(1)
    local moved = assert(vm.files[uri])
    local movedId = assert(next(assert(moved.customOffsets)))
    local retained = assert(vm.metaAliases)[moved]['value' .. movedId]
    assert(not retained.fn and not next(retained.cache))
    assert(require('metaprogram.runtime').alias(vm, uri, movedId, 'value', moved.data[movedId], uri, {}))
    check(2)
    vm:publish(uri, parse((text:gsub('42', '43'))))
    check(0)
    local changed = assert(vm.files[uri])
    local changedId = assert(next(assert(changed.customOffsets)))
    assert(require('metaprogram.runtime').alias(vm, uri, changedId, 'value', changed.data[changedId], uri, {}))
    check(1)
    vm:publish(uri, parse((text:gsub('42', '43'):gsub('Example', 'Another'))))
    check(0)
end)
