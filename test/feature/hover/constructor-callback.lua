TEST_FRAME([[
---@param text string
local function show(text) end
---@type CallbackOptions
local options = { listeners = { function(<?item?>)
    show(<?item?>.<??>name)
end } }
register { listeners = { function(<?entry?>)
    show(<?entry?>.<??>name)
end } }
---@return CallbackOptions
local function factory()
    return { listeners = { function(<?value?>)
        show(<?value?>.<??>name)
    end } }
end
]], function (marks, uri, scope)
    local library = scope.uri / 'callback-types.lua'
    local file <close> = ls.file.setServerText(library, '')
    local function verify(class, member, errors, entries) ---@async
        local text = ''
        if class then
            text = [[
---@class Word
---@field name string
---@field wordOnly boolean
---@class Count
---@field name integer
---@field countOnly boolean
---@alias Listener fun(item: {class})
---@class CallbackOptions
---@field listeners {entries}
---@param opts CallbackOptions
function register(opts) end
]] % { class = class, entries = entries or 'Listener[]' }
        end
        file:setServerText(text)
        assert(scope:awaitSnapshot(library))
        local count = 0
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'type-param-mismatch' then count = count + 1 end
        end
        lt.assertEquals(count, errors, class)
        for i, mark in ipairs(marks['?']) do
            if i % 3 == 0 then
                local found = {}
                for _, item in ipairs(ls.feature.completion(uri, mark[1])) do
                    found[item.label] = true
                end
                lt.assertEquals(found.wordOnly or false, member == 'wordOnly')
                lt.assertEquals(found.countOnly or false, member == 'countOnly')
            else
                local hover = assert(ls.feature.hover(uri, mark[1] + 1))
                assert(hover.value:find(': ' .. (class or 'any'), 1, true), hover.value)
            end
        end
    end
    verify('Word', 'wordOnly', 0)
    verify('Count', 'countOnly', 3)
    verify('Word', 'wordOnly', 0, '(string | Listener)[]')
    verify('Count', 'countOnly', 3, '(Listener | string)[]')
    verify(nil, nil, 0)
    verify('Word', 'wordOnly', 0)
    scope.vm:publish(library, nil)
end)
