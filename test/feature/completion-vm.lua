---@diagnostic disable: await-in-sync

---@async
---@param script string
---@param expected string[]
local function expectCompletion(script, expected)
    local results = TEST_FRAME(script, function (catched, uri)
        local cursor = catched['?'][1][1]
        return ls.feature.completion(uri, cursor)
    end)

    lt.assertEquals(#results, #expected, script)
    for index, label in ipairs(expected) do
        lt.assertEquals(results[index].label, label, script)
        lt.assertEquals(results[index].kind, ls.spec.CompletionItemKind.Field, script)
    end
end

expectCompletion([[
local t = {}
t.abc = 1
t.abd = 2
t.<??>
]], { 'abc', 'abd' })

expectCompletion([[
local t = {}
t.abc = 1
t.abd = 2
t.ab<??>
]], { 'abc', 'abd' })

expectCompletion([[
local t = {}
t.a = {}
t.b = {}
t.   <??>
]], { 'a', 'b' })
