---@async
---@param uri Uri
---@param offset integer
---@param name string
---@param order? string[]
---@return CompletionItem
local function member(uri, offset, name, order)
    local labels, found = {}, nil
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        labels[#labels+1] = item.label
        if item.label == name then found = item end
    end
    if order then lt.assertEquals(labels, order) end
    return assert(found, name)
end

---@async
---@param uri Uri
---@param offset integer
---@return string
local function description(uri, offset)
    return assert(ls.feature.hover(uri, offset)).items[1].description or ''
end

local aliases = [[
---@alias Chat { type: 'chat', target: string, msg: string }
---@alias Notify { type: 'notify', msg: string, colour: number }
---@alias Action Chat | Notify
]]

TEST_FRAME(aliases .. [[
---@param action Action
local function handle(action)
    print(action.<?target?>)
    print(action.<?msg?>)
    if action.type == 'chat' then print(action.<?target?>) end
    print(action['<?target?>'])
end
]], function (marks, uri)
    local pos = marks['?']
    local target = member(uri, pos[1][1], 'target', { 'msg', 'type', 'colour', 'target' })
    local branch = ~'Only in {}' % { 'Chat' }
    lt.assertEquals(target.detail, 'string | nil · ' .. branch)
    lt.assertEquals(description(uri, pos[1][1]+1), branch)
    lt.assertEquals(member(uri, pos[2][1], 'msg').detail, 'string')
    lt.assertEquals(description(uri, pos[2][1]+1), '')
    lt.assertEquals(member(uri, pos[3][1], 'target', { 'msg', 'target', 'type' }).detail, 'string')
    lt.assertEquals(description(uri, pos[3][1]+1), '')
    lt.assertEquals(description(uri, pos[4][1]+1), branch)
    lt.assertEquals(member(uri, pos[4][1], 'target').detail, target.detail)
end)

TEST_FRAME([[
---@class Base
---@field both string
---@class First: Base
---@field extra? integer
---@class Second: Base
---@field alt number
---@param obj First | Second
---@param tagged {kind: 'a', x: number} | {kind: 'b', y: number}
---@param untagged {x: number} | {y: number}
local function use(obj, tagged, untagged)
    print(obj.<?extra?>)
    print(tagged.<?x?>)
    print(untagged.<?y?>)
end
]], function (marks, uri)
    local pos = marks['?']
    local extra = member(uri, pos[1][1], 'extra', { 'both', 'alt', 'extra' })
    lt.assertEquals(extra.detail, 'integer | nil · ' .. (~'Only in {}' % { 'First' }))
    local x = member(uri, pos[2][1], 'x', { 'kind', 'x', 'y' })
    lt.assertEquals(x.detail, 'number | nil · ' .. (~'Only in {}' % { 'kind = "a"' }))
    lt.assertEquals(member(uri, pos[3][1], 'y').detail, 'number | nil · ' .. ~'Only in some branches')
end)

TEST_FRAME(aliases .. [[
---@return ...[true, Chat] | ...[false, Notify]
local function getAction() end
local <?ok?>, <?data?> = getAction()
print(<?ok?>, <?data?>.<?target?>)
if ok then print(<?data?>.<?target?>) end
do
    local ok = false
    print(<?data?>.<?target?>)
end
local replaced, entry = getAction()
replaced = false
print(<?entry?>.<?target?>)
]], function (marks, uri)
    local pos = marks['?']
    for i = 1, 4 do
        local text = description(uri, pos[i][1])
        assert(text:find('ok: true, data: Chat', 1, true), text)
        assert(text:find('ok: false, data: Notify', 1, true), text)
    end
    local branch = ~'Only in {}' % { 'Chat (ok = true)' }
    lt.assertEquals(member(uri, pos[5][1], 'target').detail, 'string | nil · ' .. branch)
    lt.assertEquals(description(uri, pos[5][1]+1), branch)
    lt.assertEquals(description(uri, pos[6][1]), '')
    lt.assertEquals(member(uri, pos[7][1], 'target').detail, 'string')
    for _, i in ipairs { 8, 10 } do
        lt.assertEquals(description(uri, pos[i][1]), '')
        lt.assertEquals(description(uri, pos[i+1][1]+1), ~'Only in {}' % { 'Chat' })
    end
end)

TEST_FRAME(aliases .. [[
---@overload fun(event: 'chat', item: Chat)
---@param event 'notify'
---@param item Notify
local function handle(event, item)
    print(<?event?>, <?item?>.<?colour?>)
    if event == 'chat' then print(<?item?>.target) end
end
---@return ...[true, Chat] | ...[true, Notify] | ...[false, Chat] | ...[false, Notify]
local function independent() end
local ok, data = independent()
print(<?ok?>, <?data?>)
]], function (marks, uri)
    local pos = marks['?']
    for i = 1, 2 do
        local text = description(uri, pos[i][1])
        assert(text:find('event: "chat", item: Chat', 1, true), text)
    end
    local branch = ~'Only in {}' % { 'Notify (event = "notify")' }
    lt.assertEquals(member(uri, pos[3][1], 'colour').detail, 'number | nil · ' .. branch)
    lt.assertEquals(description(uri, pos[3][1]+1), branch)
    for i = 4, 6 do lt.assertEquals(description(uri, pos[i][1]), '') end
end)

TEST_FRAME([[
---@alias Record { value: string }
---@alias Dictionary { [string]: string }
---@param source Record | Dictionary
local function use(source)
    print(source.<?value?>)
end
]], function (marks, uri)
    local offset = marks['?'][1][1]
    local item = member(uri, offset, 'value')
    assert(not item.detail or not item.detail:find('·', 1, true), item.detail)
    lt.assertEquals(description(uri, offset+1), '')
end)
