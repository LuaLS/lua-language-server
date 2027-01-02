local text = [[
---@class 玩家档案
---@param profile 玩家档案
local function show(profile)
    ---@type 玩家档案
    local current = profile
    return current
end
show({})
]]

---@async
local function check(limit, expected)
    TEST_FRAME(text, function (_, uri, scope)
        local document = assert(scope:getDocument(uri))
        local ast = assert(document.ast)
        lt.assertEquals(#ast.errors, 0)
        local task <close> = ls.task.create()
        local hints = ls.feature.calls.hints(scope, uri, ast, 0, #text, task)
        local types, names = {}, {}
        for _, hint in ipairs(hints) do
            if hint.kind == 1 and hint.tooltip ~= 'function' then
                types[#types+1] = hint.text
                lt.assertEquals(hint.tooltip, '玩家档案')
            elseif hint.kind == 2 then
                names[#names+1] = hint.text
            end
        end
        lt.assertEquals(types, expected and { expected, expected } or {})
        lt.assertEquals(names, { 'profile:' })
    end, {
        ['Lua.runtime.unicodeName'] = true,
        ['Lua.hint.setType'] = true,
        ['Lua.hint.paramType'] = true,
        ['Lua.hint.paramName'] = 'All',
        ['Lua.hint.maxTypeLength'] = limit,
    })
end

check(nil, ': 玩家档案')
check(-1, ': 玩家档案')
check(7, ': 玩家档案')
check(6, ': 玩家档案')
check(5, ': 玩家…')
check(3, ': …')
check(2, nil)
check(0, nil)
