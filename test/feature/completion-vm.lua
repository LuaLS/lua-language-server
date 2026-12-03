---@diagnostic disable: await-in-sync

---@async
---@param script string
---@param expected string[]
---@param kind integer
local function expectCompletion(script, expected, kind)
    local results = TEST_FRAME(script, function (catched, uri)
        local cursor = catched['?'][1][1]
        return ls.feature.completion(uri, cursor)
    end)

    lt.assertEquals(#results, #expected, script)
    for index, label in ipairs(expected) do
        lt.assertEquals(results[index].label, label, script)
        lt.assertEquals(results[index].kind, kind, script)
    end
end

expectCompletion([[
local t = {}
t.abc = 1
t.abd = 2
t.<??>
]], { 'abc', 'abd' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = {}
t.abc = 1
t.abd = 2
t.ab<??>
]], { 'abc', 'abd' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = {}
t.a = {}
t.b = {}
t.   <??>
]], { 'a', 'b' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local zabcdefg
local zabcde
zabcde<??>
]], { 'zabcde', 'zabcdefg' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local zabcde
za<??>
]], { 'zabcde' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local fa = 1
local function myfunc(x) end
myfunc(fa<??>)
]], { 'fa' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local abc
ab<??>c
]], { 'abc' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
function myfunc() end
local myfunc = 1
myf<??>
]], { 'myfunc' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local xxxx = {}
local t = {
    x<??>
}
]], { 'xxxx' }, ls.spec.CompletionItemKind.Variable)
