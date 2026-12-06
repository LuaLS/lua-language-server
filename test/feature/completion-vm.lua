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

TEST_FRAME([[
local t = {}
function t.myfunc() end
t.my<??>
]], function (catched, uri)
    local results = ls.feature.completion(uri, catched['?'][1][1])
    for _, item in ipairs(results) do
        if item.label == 'myfunc()' and item.kind == ls.spec.CompletionItemKind.Function then
            return
        end
    end
    error('function field completion missing')
end)

TEST_FRAME([[
local t = {}
function t:mymethod() end
t:my<??>
]], function (catched, uri)
    local results = ls.feature.completion(uri, catched['?'][1][1])
    for _, item in ipairs(results) do
        if item.label == 'mymethod()' and item.kind == ls.spec.CompletionItemKind.Method then
            return
        end
    end
    error('method field completion missing')
end)

expectCompletion([[
local t = {}
t.abc = 1
t.abd = 2
t.<??>
]], { 'abc', 'abd' }, ls.spec.CompletionItemKind.Field)

TEST_FRAME([[
local t = { ['a.b.c'] = {} }
t.<??>
]], function (catched, uri)
    local cursor = catched['?'][1][1]
    local results = ls.feature.completion(uri, cursor)
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, "'a.b.c'")
    lt.assertEquals(results[1].kind, ls.spec.CompletionItemKind.Field)
    lt.assertEquals(results[1].textEdit, {
        start = cursor,
        finish = cursor,
        newText = "['a.b.c']",
    })
    lt.assertEquals(results[1].additionalTextEdits, {
        { start = cursor - 1, finish = cursor, newText = '' },
    })
end)

TEST_FRAME([[
local t = { ["a.b'c"] = {} }
t .   a<??>bc
]], function (catched, uri)
    local cursor = catched['?'][1][1]
    local results = ls.feature.completion(uri, cursor)
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].label, "'a.b\\'c'")
    lt.assertEquals(results[1].filterText, "a.b'c")
    lt.assertEquals(results[1].textEdit, {
        start = cursor - 4,
        finish = cursor + 2,
        newText = "['a.b\\'c']",
    })
    lt.assertEquals(results[1].additionalTextEdits, {
        { start = cursor - 5, finish = cursor - 4, newText = '' },
    })
end)

TEST_FRAME([[
local t = { ['a\n.b'] = 1 }
t.<??>
]], function (catched, uri)
    local cursor = catched['?'][1][1]
    local results = ls.feature.completion(uri, cursor)
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].textEdit.newText, "['a\\010.b']")
end)

expectCompletion([[
--!include setmetatable
local mt = {}
mt.__index = mt
local t = setmetatable({}, mt)
t.<??>
]], { '__index' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
--!include setmetatable
local base = { aaa = 1, bbb = 2 }
local mt = { __index = base }
local t = setmetatable({}, mt)
t.a<??>
]], { 'aaa' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = { old = 1 }
t = { new = 2 }
t.<??>
]], { 'new' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = { outer = 1 }
do
    local t = { inner = 2 }
    t.<??>
end
]], { 'inner' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = { outer = 1 }
do
    local t = { inner = 2 }
end
t.<??>
]], { 'outer' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
---@type { inner: integer }?
local t
if t then
    t.<??>
end
]], { 'inner' }, ls.spec.CompletionItemKind.Field)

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

TEST_FRAME([[
do
    local inner = 1
    in<??>
end
]], function (catched, uri)
    local results = ls.feature.completion(uri, catched['?'][1][1])
    local foundVariable, foundKeyword = false, false
    for _, item in ipairs(results) do
        if item.label == 'inner' then foundVariable = true end
        if item.label == 'in' and item.kind == ls.spec.CompletionItemKind.Keyword then foundKeyword = true end
    end
    assert(foundVariable and foundKeyword)
end)

expectCompletion([[
local outer = 1
do
    local inner = 1
    ou<??>
end
]], { 'outer' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local same = 1
do
    local same = 2
    sa<??>
end
]], { 'same' }, ls.spec.CompletionItemKind.Variable)

for _, pair in ipairs {
    { 'loc<??>', 'local' },
    { 'retu<??>', 'return' },
    { 'els<??>', 'else' },
    { 'if<??>', 'if' },
} do
    TEST_FRAME(pair[1], function (catched, uri)
        local results = ls.feature.completion(uri, catched['?'][1][1])
        for _, item in ipairs(results) do
            if item.label == pair[2] and item.kind == ls.spec.CompletionItemKind.Keyword then
                return
            end
        end
        error('keyword missing: ' .. pair[2])
    end)
end

TEST_FRAME([[
local t = { xxxxx = 1 }
xx<??>
]], function (catched, uri)
    local results = ls.feature.completion(uri, catched['?'][1][1])
    for _, item in ipairs(results) do
        if item.label == 'xxxxx' and item.kind == ls.spec.CompletionItemKind.Text then
            return
        end
    end
    error('Text word missing')
end, { ['Lua.completion.showWord'] = 'Enable' })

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
local zabcde
zace<??>
]], { 'zabcde' }, ls.spec.CompletionItemKind.Variable)

TEST_FRAME([[
function myfunc() end
myf<??>
]], function (catched, uri)
    local results = ls.feature.completion(uri, catched['?'][1][1])
    for _, item in ipairs(results) do
        if item.label == 'myfunc()' and item.kind == ls.spec.CompletionItemKind.Function then
            return
        end
    end
    error('global function completion missing')
end)

expectCompletion([[
local function outer(xxx)
    for f in xx<??>
end
]], { 'xxx' }, ls.spec.CompletionItemKind.Variable)

expectCompletion([[
local xxxx
local XXXX
xxxx<??>
]], { 'XXXX', 'xxxx' }, ls.spec.CompletionItemKind.Variable)

TEST_FRAME([[
local fa = 1
local function myfunc(x) end
myfunc(fa<??>)
]], function (catched, uri)
    local results = ls.feature.completion(uri, catched['?'][1][1])
    local foundVariable, foundKeyword = false, false
    for _, item in ipairs(results) do
        if item.label == 'fa' and item.kind == ls.spec.CompletionItemKind.Variable then foundVariable = true end
        if item.label == 'false' and item.kind == ls.spec.CompletionItemKind.Keyword then foundKeyword = true end
    end
    assert(foundVariable and foundKeyword)
end)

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
return function ()
    local t = {
        a = {},
        b = {},
    }
    t.<??>
end
]], { 'a', 'b' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local function f()
    local t = {}
    t.a = 1
    t.<??>
end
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
]], { 'f()' }, ls.spec.CompletionItemKind.Function)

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
local t = {
    a = 1,
}
t .    <??> b
]], { 'a' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = {
    a = 1,
}
t.<??>
]], { 'a' }, ls.spec.CompletionItemKind.Field)

expectCompletion([[
local t = {}
t.ab = {
    c1 = 1,
    c2 = 2,
}
t.ab.<??>c
]], { 'c1', 'c2' }, ls.spec.CompletionItemKind.Field)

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
