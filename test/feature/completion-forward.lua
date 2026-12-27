TEST_FRAME([[
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local run
local runner = {}
---@generic ...P, ...R
---@param f fun(...P): (...R)
---@param ...P
---@return ...R
function runner:exec(f, ...) end
---@type Emitter
local emitter
---@type fun<T>(first: T, second: T)
local same
---@type 'one' | 'two'
local choice
run(choose, "<??>")
run(run, choose, "<??>", "left")
run(choose, "first", "<??>")
runner:exec(choose, "second", "<??>")
runner.exec(runner, emitter.on, emitter, '<??>')
run(emitter.on, emitter, '<??>', function() end)
run(same, choice, '<??>')
run(bounded, "<??>")
]], function (marks, uri, scope)
    local library = scope.uri / 'forwarded-choices.lua'
    local file <close> = ls.file.setServerText(library, [[
---@alias First
---|> "left" # from first
---| "right"
---@alias Second
---| "left" # from second
---|> "right"
---@overload fun(kind: 'first', option: First)
---@overload fun(kind: 'second', option: Second)
function choose(kind, option) end
---@class Emitter
---@field on fun(self: Emitter, name: 'start', callback: fun(x: integer))
---@field on fun(self: Emitter, name: 'stop', callback: fun(x: string))
---@type fun<T: First>(value: T)
bounded = nil
]])
    assert(scope:awaitSnapshot(library))
    local function options(i) ---@async
        local items = ls.feature.completion(uri, marks['?'][i][1])
        local labels = {}
        for _, item in ipairs(items) do
            if item.kind == ls.spec.CompletionItemKind.EnumMember then
                labels[#labels+1] = item.label
            end
        end
        return labels, items
    end
    for _, i in ipairs { 1, 2 } do
        lt.assertEquals((options(i)), { '"first"', '"second"' })
    end
    for _, i in ipairs { 3, 4, 8 } do
        local labels, items = options(i)
        if i == 4 then
            lt.assertEquals(labels, { '"right"', '"left"' })
            lt.assertEquals(items[2].documentation, 'from second')
        else
            lt.assertEquals(labels, { '"left"', '"right"' })
            lt.assertEquals(items[1].documentation, 'from first')
        end
        assert(items[1].preselect and not items[2].preselect)
    end
    for _, i in ipairs { 5, 6 } do
        lt.assertEquals((options(i)), { "'start'", "'stop'" })
    end
    lt.assertEquals((options(7)), { "'one'", "'two'" })
    scope.vm:publish(library, nil)
end)

TEST_FRAME([[
---@type fun<...P, ...R>(fn: fun(...P): (...R)): fun(...P): (...R)
local make
---@type fun<...P, ...R>(fn: fun(...P): (...R), ...P): (...R)
local run
local saved = make(selectMode)
local repeated = make(make(selectMany))
local flags = make(chooseFlags)
local code = make(chooseCode)
selectMany("<??>")
selectMany("a", "<??>")
run(run, selectMany, "a", "<??>")
saved("<??>")
repeated("a", "<??>")
chooseFlags("a", "a<??>c")
flags("a<??>c")
code(<??>)
]], function (marks, uri, scope)
    local library = scope.uri / 'parameter-choices.lua'
    local file <close> = ls.file.setServerText(library, [[
---@param mode string
---| "a"
---|> "b" # beta
function selectMode(mode) end
---@param ... string
---| "a"
---|> "b" # beta
function selectMany(...) end
---@param ... string
---|+ "a"
---|+ "b" # insert
---|+ "c"
function chooseFlags(...) end
---@param value
---| `choice.A`
---|> `choice.B` # code
function chooseCode(value) end
]])
    assert(scope:awaitSnapshot(library))
    for i, mark in ipairs(marks['?']) do
        local matches = ls.feature.completion(uri, mark[1])
        local first = assert(matches[1])
        if i <= 5 then
            lt.assertEquals(first.label, '"b"')
            lt.assertEquals(first.documentation, 'beta')
            assert(first.preselect)
            lt.assertEquals(matches[2].label, '"a"')
        elseif i <= 7 then
            lt.assertEquals(#matches, 1)
            lt.assertEquals(first.label, '"b"')
            lt.assertEquals(first.documentation, 'insert')
            lt.assertEquals(first.textEdit, { start = mark[1], finish = mark[1], newText = 'b' })
        else
            lt.assertEquals(first.label, 'choice.B')
            lt.assertEquals(first.documentation, 'code')
            assert(first.preselect)
        end
    end
    file:setServerText([[
---@param mode string
---|> "a" # changed
---| "b"
function selectMode(mode) end
]])
    assert(scope:awaitSnapshot(library))
    local updated = ls.feature.completion(uri, marks['?'][4][1])[1]
    lt.assertEquals(updated.label, '"a"')
    lt.assertEquals(updated.documentation, 'changed')
    assert(updated.preselect)
    scope.vm:publish(library, nil)
end)

TEST_FRAME([[
---@alias ModeChoice
---| "a"
---|> "b" # beta
---@alias Options<T> T[]
---@type fun<T: ModeChoice>(...T[])
local spread
---@type fun<T: ModeChoice>(...Options<T>)
local indirect
---@type fun<T: ModeChoice>(...: T[])
local arrays
spread("<??>")
spread("a", "<??>")
indirect("<??>")
arrays("<??>")
]], function (marks, uri)
    for i, mark in ipairs(marks['?']) do
        local matches = ls.feature.completion(uri, mark[1])
        if i <= 3 then
            lt.assertEquals(#matches, 2)
            lt.assertEquals(matches[1].label, '"b"')
            lt.assertEquals(matches[1].documentation, 'beta')
            assert(matches[1].preselect)
        else
            lt.assertEquals(#matches, 0)
        end
    end
end)
