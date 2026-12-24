TEST_FRAME([=[
--[[@@@diagnostic count-args
for call in callsWithTag('Test') do
    local min, max = call:argCount()
end
]]
]=], function (_, uri, scope)
    local text = scope:getDocument(uri).text
    local offset = assert(text:find('argCount', 1, true))
    local previous = ls.locale.resolve()
    for language, expected in pairs { ['en-us'] = 'loop limit', ['zh-cn'] = '循环上限' } do
        ls.locale.select(language)
        local hover = assert(ls.feature.hover(uri, offset)).value
        local help
        for _, item in ipairs(ls.feature.completion(uri, offset)) do
            if item.label == 'argCount' then
                help = item.documentation
                break
            end
        end
        ls.locale.select(previous)
        assert(hover:find('math.huge', 1, true) and hover:find(expected, 1, true), hover)
        lt.assertEquals(help, assert(hover:match('\n```\n(.+)$')))
    end
end)

TEST_FRAME([=[
local outside = 1
--[[@@@function(local) plus(amount: integer)
local temp = amount
return temp + Limit
]]
--[[@@@const
Limit = 9
]]
--[[@@@hover example
local v = plus(2)
return workspace:readServerText('x')
]]
]=], function (_, uri, scope)
    local text = scope:getDocument(uri).text
    local function offset(name)
        return assert(text:find(name, 1, true)) - 1
    end
    ---@async
    local function target(position)
        local result = assert(ls.feature.definition(uri, position)[1])
        return text:sub(result.range[1]+1, result.range[2])
    end
    lt.assertEquals(target(offset('plus(2)')+1), 'plus')
    lt.assertEquals(target(offset('temp +')+2), 'temp')
    lt.assertEquals(target(offset('Limit\n')+2), 'Limit')
    assert(ls.feature.hover(uri, offset('plus(2)')+1).value:find('amount: integer', 1, true))
    ---@param pos integer
    ---@return table<string, boolean>
    ---@async
    local function labels(pos)
        local names = {}
        for _, item in ipairs(ls.feature.completion(uri, pos)) do names[item.label] = true end
        return names
    end
    local shared = labels(offset('return temp'))
    assert(shared.amount and shared.temp and shared.Limit and not shared.push and not shared.outside)
    assert(labels(offset('readServerText')+4).readServerText)
    local entry = labels(offset('return workspace'))
    assert(entry.push and entry.plus and not entry.amount and not entry.temp)
end)

TEST_FRAME([=[
--[[@@@function lua()
return false
]]
--[[@@@alias Label string
@hover
local found = lua.findModules(lua.text)
return found
@completion
local choices = lua.completeModules(lua.prefix)
return choices
]]
]=], function (_, uri, scope)
    local text = scope:getDocument(uri).text
    ---@param name string
    ---@param shift integer
    ---@return table<string, boolean>
    ---@async
    local function labels(name, shift)
        local pos = assert(text:find(name, 1, true)) - 1 + shift
        local names = {}
        for _, item in ipairs(ls.feature.completion(uri, pos)) do names[item.label] = true end
        return names
    end
    assert(labels('lua.find', 4).findModules and not labels('lua.find', 4).completeModules)
    assert(labels('lua.complete', 4).completeModules and not labels('lua.complete', 4).findModules)
    local context = assert(ls.feature.hover(uri, assert(text:find('lua.complete', 1, true))))
    assert(context.value:find('lua: table', 1, true), context.value)
    local visible = labels('return choices', 0)
    assert(visible.choices and visible.lua and not visible.c and not visible.found and not visible.push)
    local offset = assert(text:find('return choices', 1, true)) + 8
    local result = assert(ls.feature.definition(uri, offset)[1])
    lt.assertEquals(text:sub(result.range[1]+1, result.range[2]), 'choices')
end)

TEST_FRAME([=[
--[[@@@alias Inspect<T>
@value
local lua = ...
local t = lua.args.T
local child = lua.args.T:get('id')
lua.member(t, 'id')
for field in t:fields() do
    field:optional()
end
local other = lua.args[1]:raw()
other = {}
other:unknown()
t:chain():every():result()
t:parameters():slice(2):len()
local a
local b = a
a = b
a:cycle()
return child:array()
@hover
return lua.text:sub(1)
]]
]=], function (_, uri, scope)
    local text = scope:getDocument(uri).text
    local function offset(name)
        return assert(text:find(name, 1, true)) - 1
    end
    ---@param name string
    ---@param shift? integer
    ---@return table<string, boolean>
    ---@async
    local function labels(name, shift)
        local names = {}
        for _, item in ipairs(ls.feature.completion(uri, offset(name) + (shift or 0))) do names[item.label] = true end
        return names
    end
    local context = labels('args.T')
    assert(context.args and context.table and context.field and context.record)
    assert(context.fileReturn and context.fileReturns)
    assert(not context.member and labels('member(t', 2).member)
    local direct = labels("get('id')")
    assert(direct.get and direct.len and direct.literal and direct.valueType and direct.raw and direct.fields)
    local node = labels('fields()')
    lt.assertEquals(node, direct)
    assert(node.signature and node.parameters and node.slice and node.fallback and node.array and node.every and node.chain and node.addField)
    assert(not node.optional and not node.viewCode)
    local field = labels('optional()')
    assert(field.optional and field.required and field.readonly and field.matchesKey and not field.get)
    assert(labels('array()').get)
    assert(labels('len()').slice)
    local slice = ls.feature.hover(uri, offset('slice(2)')+1).value
    assert(slice:find('first: integer', 1, true) and slice:find('last?: integer', 1, true), slice)
    assert(labels('raw()').get)
    assert(labels('result()').eachField)
    assert(not labels('unknown()').get and not labels('sub(1)').get and not labels('cycle()').get)
    local get = ls.feature.hover(uri, offset("get('id')")+1).value
    assert(get:find('Node?', 1, true) and get:find('missing') and get:find('unknown'))
    assert(ls.feature.hover(uri, offset('optional()')+1).value:find('Field', 1, true))
end)

TEST_FRAME([=[
--[[@@@ alias(transparent) Inspect<S, I = 1>
@value
local text = S:literal()
local first = I:literal()
local copy = S
local item = copy:get(1)
local S = { own = 1 }
return S.own
@hover
return lua.text
]]
]=], function (_, uri, scope)
    local text = scope:getDocument(uri).text
    local function at(token)
        return assert(text:find(token, 1, true)) - 1
    end
    ---@async
    ---@param token string
    ---@return table<string, string?>
    local function labels(token)
        local result = {}
        for _, item in ipairs(ls.feature.completion(uri, at(token))) do
            result[item.label] = item.detail
        end
        return result
    end
    local names = labels('S:literal')
    lt.assertEquals(names.S, 'S: Node')
    lt.assertEquals(names.I, 'I: Node')
    assert(labels('literal()').literal and labels('get(1)').get)
    local hover = assert(ls.feature.hover(uri, at('I:literal')))
    assert(hover.value:find('I: Node', 1, true), hover.value)
    local function range(token)
        local start = at(token)
        return { start, start + 1 }
    end
    ---@async
    local function target(token)
        return assert(ls.feature.definition(uri, at(token))[1]).range
    end
    lt.assertEquals(target('S:literal'), range('S, I'))
    lt.assertEquals(target('I:literal'), range('I = 1'))
    lt.assertEquals(target('S.own'), range('S = {'))
    local locals = labels('own\n')
    assert(locals.own and not locals.literal)
    local other = labels('return lua.text')
    assert(not other.S and not other.I)
end)

for _, body in ipairs { 'local t = lua.args.T\nreturn t:', 'return T:' } do
    TEST_FRAME('--[[@@@alias Inspect<T>\n' .. body .. '\n]]', function (_, uri, scope)
        local text = scope:getDocument(uri).text
        local _, offset = text:find(body, 1, true)
        local names = {}
        for _, item in ipairs(ls.feature.completion(uri, assert(offset))) do names[item.label] = true end
        assert(names.get)
    end)
end

TEST_FRAME([=[
--[[@@@hover example
return count('bad')
]]
--[[@@@function count(n: integer): integer
return 'actual'
]]
]=], function (_, uri, scope)
    local text = scope:getDocument(uri).text
    local types = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        types[diag.code] = text:sub(diag.start+1, diag.finish)
    end
    lt.assertEquals(types['type-return-mismatch'], "'actual'")
    lt.assertEquals(types['type-param-mismatch'], "'bad'")
    assert(ls.feature.hover(uri, 0).value:find('actual'))
    local editor = require 'metaprogram.registry'.editor(scope.vm)
    assert(editor.vm.files[uri] ~= scope.vm.files[uri])
    assert(editor.vm.files[uri].version == 'Lua 5.5')
end, {
    ['Lua.diagnostics.neededFileStatus'] = {
        ['type-return-mismatch'] = 'Any',
        ['type-param-mismatch'] = 'Any',
    },
})

TEST_FRAME([=[
print('project')
--[[@@@hover first
---@diagnostic disable: undefined-global
print('a')
]]
--[[@@@hover second
---@diagnostic disable-next-line: undefined-global
print('b')
print('c')
local x = string.format('%s', 'ok')
return math.random()
]]
]=], function (_, uri, scope)
    local text = scope:getDocument(uri).text
    local issues = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'undefined-global' or diag.code == 'type-undefined-field' then
            issues[diag.start+1] = diag.code
        end
    end
    lt.assertEquals(issues, {
        [text:find("print('c')", 1, true)] = 'undefined-global',
        [text:find('random', 1, true)] = 'type-undefined-field',
    })
end, {
    ['Lua.diagnostics.disable'] = { 'undefined-global' },
    ['Lua.diagnostics.neededFileStatus'] = { ['type-undefined-field'] = 'Any' },
})

TEST_FRAME([=[
--[[@@@diagnostic example
local id, label = getPair()
push(document:range(0, 1), id)
api.push(document:range(0, 1), label)
]]
]=], function (_, uri, scope)
    local other = scope.uri / 'helpers.lua'
    ---@async
    local function check(signature, expected)
        scope.vm:publish(other, require('parser').parse([=[
--[[@@@function getPair(): ]=] .. signature .. [=[

return 1, 'ok'
]]
]=]))
        local text = scope:getDocument(uri).text
        local actual = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'type-param-mismatch' then
                actual[#actual+1] = text:sub(diag.start+1, diag.finish)
            end
        end
        lt.assertEquals(actual, expected)
    end
    check('integer, string', { 'id' })
    check('string, integer', { 'label' })
    check('string, string', {})
    scope.vm:publish(other, nil)
end, {
    ['Lua.diagnostics.neededFileStatus'] = { ['type-param-mismatch'] = 'Any' },
})

TEST_FRAME([=[
--[[@@@hover needsQuery
first()
second()
guarded()
shadowed(function () end)
]]
--[[@@@diagnostic supportsQuery
first()
second()
]]
]=], function (_, uri, scope)
    local text = scope:getDocument(uri).text
    local source = scope.uri / 'wrapped.lua'
    ---@async
    local function inspect(query)
        scope.vm:publish(source, require('parser').parse([=[
--[[@@@function first()
]=] .. query .. [=[

]]
--[[@@@function second()
first()
]]
--[[@@@function guarded()
if callsWithTag then callsWithTag('Guarded') end
]]
--[[@@@function shadowed(callsWithTag)
callsWithTag('Local')
]]
]=]))
        local found = {}
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code == 'metaprogram' and d.message:find('callsWithTag', 1, true) then
                found[d.start+1] = text:sub(d.start+1, d.finish)
            end
        end
        return found
    end
    local wanted = {
        [text:find('first()', 1, true)] = 'first',
        [text:find('second()', 1, true)] = 'second',
    }
    lt.assertEquals(inspect("api.callsWithTag('A')"), wanted)
    lt.assertEquals(inspect("callsWithTag('A')"), wanted)
    lt.assertEquals(inspect("local callsWithTag = function () end callsWithTag('A')"), {})
    lt.assertEquals(inspect("callsWithTag?('A')"), {})
    lt.assertEquals(inspect("return 'ok'"), {})
    scope.vm:publish(source, nil)
end)

TEST_FRAME([=[
---@class InnerData
---@field outer boolean
local project
--[[@@@function readData(data: InnerData)
return data.id
]]
--[[@@@function shadow()
local api = { localMember = 'here' }
return api.localMember
]]
--[[@@@function types()
---@class InnerData
---@field id integer
local subject
]]
]=], function (_, uri, scope)
    local text = scope:getDocument(uri).text
    ---@param pos integer
    ---@return table<string, boolean>
    ---@async
    local function labels(pos)
        local names = {}
        for _, item in ipairs(ls.feature.completion(uri, pos)) do names[item.label] = true end
        return names
    end
    local id = assert(text:find('data.id', 1, true)) + 4
    local names = labels(id)
    assert(names.id and not names.outer)
    local shadow = labels(assert(text:find('api.localMember', 1, true)) + 3)
    assert(shadow.localMember and not shadow.push)
    local param = assert(text:find('data: InnerData', 1, true)) + 6
    assert(labels(param).InnerData)
    local class = assert(ls.feature.definition(uri, param)[1])
    assert(class.range[1] > id)
    local field = assert(ls.feature.definition(uri, id+1)[1])
    lt.assertEquals(text:sub(field.range[1]+1, field.range[2]), 'id')
    assert(ls.feature.hover(uri, id+1).value:find('integer', 1, true))
end)
