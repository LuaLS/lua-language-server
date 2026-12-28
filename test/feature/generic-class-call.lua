local config = {
    ['Lua.diagnostics.neededFileStatus'] = {
        ['type-param-mismatch'] = 'Any',
        ['cats-type-argument-count'] = 'Any',
        ['missing-parameter'] = 'Any',
    },
}

---@async
local function diagnostics(uri, source)
    local errors = {}
    for _, issue in ipairs(ls.feature.diagnostic(uri)) do
        if config['Lua.diagnostics.neededFileStatus'][issue.code] then
            errors[#errors+1] = { issue.code, source:sub(issue.start+1, issue.finish) }
        end
    end
    table.sort(errors, function (a, b) return a[1] < b[1] end)
    return errors
end

TEST_FRAME([[
---@class Box<T>
---@overload fun(value: T): Box<T>
---@overload fun(): Box<T>
local make = {}
local one = make(1<??>)
local other = make('ok')
local empty = make(<??>)
---@type Box<integer>
local fixed
fixed('bad')
---@type Box
local invalid
]], function (marks, uri, scope)
    local ast = assert(scope:awaitSnapshot(uri))
    local source = scope:getDocument(uri).text
    for i, mark in ipairs(marks['?']) do
        local help = assert(ls.feature.calls.help(scope, uri, ast, source, mark[1]))
        lt.assertEquals(#help.signatures, 2)
        local active = help.signatures[help.activeSignature+1]
        lt.assertEquals(#active.parameters, 2-i)
    end
    lt.assertEquals(diagnostics(uri, source), {
        { 'cats-type-argument-count', 'Box' },
        { 'type-param-mismatch', "'bad'" },
    })
end, config)

TEST_FRAME([[
---@class Child<T: number = integer>: Parent<T>
local make = {}
local a = make(1<??>)
local b = make('bad')
local c = make()
]], function (marks, uri, scope)
    scope:buildRoots({})
    local parent = scope.roots[1].uri / 'parent.lua'
    local library <close> = ls.file.setServerText(parent, [[
---@class Parent<A>
---@overload fun(value: A): self
---@overload fun(): self
local parent = {}
]])
    assert(scope:awaitSnapshot(parent))
    local ast = assert(scope:awaitSnapshot(uri))
    local source = scope:getDocument(uri).text
    local help = assert(ls.feature.calls.help(scope, uri, ast, source, marks['?'][1][1]))
    lt.assertEquals(help.signatures[help.activeSignature+1].parameters[1].label, 'value')
    lt.assertEquals(diagnostics(uri, source), {
        { 'type-param-mismatch', "'bad'" },
    })
    scope.vm:publish(parent, nil)
    scope.vm:flushPublications()
end, config)

TEST_FRAME([[
Alias('bad'<??>)
]], function (marks, uri, scope)
    scope:buildRoots({})
    local factory = scope.roots[1].uri / 'factory.lua'
    local library <close> = ls.file.setServerText(factory, [[
---@meta
---@class Factory
---@overload fun(id: integer): string
Build = {}
Alias = Build
function Build.count() end
]])
    assert(scope:awaitSnapshot(factory))
    local ast = assert(scope:awaitSnapshot(uri))
    local source = scope:getDocument(uri).text
    local help = assert(ls.feature.calls.help(scope, uri, ast, source, marks['?'][1][1]))
    lt.assertEquals(#help.signatures, 1)
    lt.assertEquals(help.signatures[1].parameters[1].label, 'id')
    lt.assertEquals(diagnostics(uri, source), { { 'type-param-mismatch', "'bad'" } })
    scope.vm:publish(factory, nil)
    scope.vm:flushPublications()
end, config)
