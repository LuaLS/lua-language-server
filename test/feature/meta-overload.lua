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
