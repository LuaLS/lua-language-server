---@diagnostic disable: await-in-sync

---@async
---@param script string
---@param expected string[]
---@param kind integer
---@param config? table<string, any>
local function expectCompletion(script, expected, kind, config)
    local results = TEST_FRAME(script, function (catched, uri)
        local cursor = catched['?'][1][1]
        return ls.feature.completion(uri, cursor)
    end, config)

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
do
    unknown.<??>
end
]], {}, ls.spec.CompletionItemKind.Field)

expectCompletion([[
debug = {}
debug.x = 1
debug.<??>
]], { 'x' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
t = {}
do
    local t = {}
    t.hidden = 1
end
t.<??>
]], {}, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local other = {}
do
    local _ENV = other
    hidden = 1
end
hidden.<??>
]], {}, ls.spec.CompletionItemKind.Field)

expectCompletion([[
do
    local inner = 1
    in<??>
end
]], { 'inner' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local outer = 1
do
    local inner = 1
    ou<??>
end
]], { 'outer' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local outer = 1
do
    local inner = 1
end
ou<??>
]], { 'outer' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local value = 1
do
    local value = 2
    val<??>
end
]], { 'value' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local xxxx
xxxx<??>
]], { 'xxxx' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local index = 1
local tbl = {}
tbl[inde<??>]
]], { 'index' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local arg = 1
local function f(x) end
f(<??>)
]], { 'arg' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local localName = 1

<??>
]], { 'localName' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local visible = 1; -- comment<??>
]], {}, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local tbl = {}
-- tbl.<??>
]], {}, ls.spec.CompletionItemKind.Field)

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

expectCompletion([[
local t = {
    a = {},
}
t.<??>
xxxx()
]], { 'a' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
inxx = 1
local log
log.in<??>
]], {}, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local x
x.y.z = xxx
x.other.sibling = xxx
local other
other.y.unrelated = xxx
x.y.<??>
]], { 'z' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local m = {}
function m.f() end
m.f()
m.<??>
]], { 'f' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
io = {}
io.stdout = {}
io.stderr = {}
print(io.<??>)
]], { 'stderr', 'stdout' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local fff
local function f(ff<??>)
end
]], { 'fff' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
io = { x = 1 }
print(io.<??>)
]], { 'x' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local original = {}
original.nested = {}
original.nested.child = {}
original.nested.child.value = 1
local alias = original
print(alias.nested.<??>)
]], { 'child' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = {}
t.ab = {}
t.ab<??>.c
]], { 'ab' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local index
tbl[inde<??>]
]], { 'index' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local xxxx = {
    xxyy = 1,
    xxzz = 2,
}
local t = {
    x<??>
}
]], { 'xxxx' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local x
x.y.z = xxx

x.y.<??>
]], { 'z' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = {}
t.loc<??>
]], {}, ls.spec.CompletionItemKind.Keyword)

local legacyCompletionConfig = { ['Lua.completion.callSnippet'] = 'Both' }

expectCompletion('local s = "a:<??>"', {}, ls.spec.CompletionItemKind.Text, legacyCompletionConfig)

expectCompletion([[
local function f(a, <??>)
end
]], {}, ls.spec.CompletionItemKind.Variable, legacyCompletionConfig)

for _, script in ipairs {
    [[
local t = x[<??>]
]],
    [[
local x = {
<??>
})
]],
} do
    local results = TEST_FRAME(script, function (catched, uri)
        return ls.feature.completion(uri, catched['?'][1][1])
    end, legacyCompletionConfig)
    for _, result in ipairs(results) do
        assert(result.label ~= 'do')
    end
end
