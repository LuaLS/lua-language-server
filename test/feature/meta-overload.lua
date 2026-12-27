TEST_FRAME([[
listen('ready', function(ids)
    consume(ids)
end)
local count = Events.count('items')
]], function (_, uri, scope)
    local source = scope.uri / 'events.lua'
    local file <close> = ls.file.setServerText(source, [[
---@meta
---@param event string
---@param callback function
---@type fun(event: 'ready', callback: fun(ids: userdata))
function listen(event, callback) end
---@type fun(event: string, callback: fun(text: string))
function listen(event, callback) end
---@param ids userdata
function consume(ids) end
Events = {}
---@param key 'items'
---@return integer
function Events.count(key) end
---@param key string
---@return string
function Events.count(key) end
]])
    assert(scope:awaitSnapshot(source))
    local doc = assert(scope:getDocument(uri))
    local function pos(text)
        return assert(doc.text:find(text, 1, true))
    end
    local hover = assert(ls.feature.hover(uri, pos('ids')))
    assert(hover.value:find('ids: userdata', 1, true), hover.value)
    for _, case in ipairs { { 'listen', 'ready' }, { 'count', 'items' } } do
        local name, literal = case[1], case[2]
        local offset = pos(name .. '(')
        local active = assert(ls.feature.hover(uri, offset))
        assert(active.value:find("'" .. literal .. "'", 1, true), active.value)
        local definitions = ls.feature.definition(uri, offset)
        lt.assertEquals(#definitions, 2, name)
        local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, offset + #name + 2))
        lt.assertEquals(#help.signatures, 2, name)
        lt.assertEquals(help.activeSignature, 0, name)
        local items = 0
        for _, item in ipairs(ls.feature.completion(uri, offset + 2)) do
            if item.label == name then
                items = items + 1
            end
        end
        lt.assertEquals(items, 1, name)
    end
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'type-param-mismatch', diag.message)
    end
    scope.vm:publish(source, nil)
    scope.vm:flushPublications()
end, { ['Lua.completion.callSnippet'] = 'Disable', ['Lua.completion.showParams'] = false })

TEST_FRAME([[
Events.add('ready', function(count) print(count) end)
Events.add('leave', function(text) print(text) end)
Events.add('', function() end)
]], function (_, uri, scope)
    local a = scope.uri / 'base.lua'
    local b = scope.uri / 'extra.lua'
    local function source(event, name, kind)
        return '---@meta\nEvents = {}\n' .. [[
---@param event string
---@param fn function
---@overload fun(event: '{}', fn: fun({}: {}))
function Events.add(event, fn) end
]] % { event, name, kind }
    end
    local base <close> = ls.file.setServerText(a, source('ready', 'count', 'integer'))
    local extra <close> = ls.file.setServerText(b, source('leave', 'text', 'string'))
    assert(scope:awaitSnapshot(a))
    assert(scope:awaitSnapshot(b))
    local doc = assert(scope:getDocument(uri))
    local function pos(text)
        local offset = assert(doc.text:find(text, 1, true))
        return offset
    end
    for _, case in ipairs { { 'ready', 'count', 'integer' }, { 'leave', 'text', 'string' } } do
        local event, name, kind = case[1], case[2], case[3]
        local hover = assert(ls.feature.hover(uri, pos(name)))
        assert(hover.value:find(name .. ': ' .. kind, 1, true), hover.value)
        local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, pos(event)))
        lt.assertEquals(#help.signatures, 3)
        local active = help.signatures[help.activeSignature + 1]
        assert(active.label:find("'" .. event .. "'", 1, true), active.label)
    end
    local labels = {}
    for _, item in ipairs(ls.feature.completion(uri, pos("''"))) do
        labels[item.label] = (labels[item.label] or 0) + 1
    end
    lt.assertEquals(labels["'ready'"], 1)
    lt.assertEquals(labels["'leave'"], 1)
    local locations = {}
    for _, loc in ipairs(ls.feature.definition(uri, pos('add'))) do
        if loc.range[2] - loc.range[1] == 3 then
            locations[loc.uri] = true
        end
    end
    assert(locations[a] and locations[b])
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        assert(diag.code ~= 'type-param-mismatch' and diag.code ~= 'undefined-field', diag.message)
    end
    scope.vm:publish(a, nil)
    scope.vm:publish(b, nil)
    scope.vm:flushPublications()
end)
