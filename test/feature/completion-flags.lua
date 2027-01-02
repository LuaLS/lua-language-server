TEST_FRAME([[
local flags = { READ = 1, WRITE = 2 }
---@alias Access
---| `flags.READ` # read access
---| `flags.WRITE` # write access
---@param bits Access | integer | 'auto' | fun()
---@param mode? 'next'
local function grant(bits, mode) end
grant(flags.READ | <??>)
grant(flags.READ | flags.W<??>)
grant((flags.READ | 4 | <??>), 'next')
grant(flags.READ | (flags.WR<??>))
grant(flags.READ | 4, <??>)
grant(flags.READ + <??>)
grant(flags.READ << <??>)
grant(flags.READ or <??>)
grant(flags.READ | other(<??>))
]], function (marks, uri)
    for index, mark in ipairs(marks['?']) do
        local candidates = {}
        local offset = mark[1]
        for _, item in ipairs(ls.feature.completion(uri, offset)) do
            if item.kind == ls.spec.CompletionItemKind.EnumMember then
                candidates[item.label] = item
            end
        end
        if index <= 4 then
            local prefix = index == 2 and 'flags.W' or index == 4 and 'flags.WR' or ''
            local item = assert(candidates['flags.WRITE'], index)
            lt.assertEquals(item.documentation, 'write access')
            lt.assertEquals(item.textEdit, { start = offset - #prefix, finish = offset, newText = 'flags.WRITE' })
            lt.assertEquals(candidates['flags.READ'] ~= nil, prefix == '')
            assert(not candidates['"auto"'])
        elseif index == 5 then
            assert(candidates['"next"'])
            assert(not candidates['flags.WRITE'])
        else
            lt.assertEquals(candidates, {}, index)
        end
    end
end, { ['Lua.completion.showWord'] = 'Disable' })

for _, expression in ipairs {
    'FIRST | <??>',
    'FIRST&<??>',
    'FIRST ~ <??>',
    'FIRST | S<??> | FIRST',
    'FIRST | (FIRST & <??>)',
    'FIRST |\n    <??>',
} do
    TEST_FRAME([[
local FIRST, SECOND = 1, 2
---@alias Bit
---| `FIRST`
---| `SECOND` # second
---@param bits Bit|integer
local function set(bits) end
set(]] .. expression .. ')', function (marks, uri)
        local count = 0
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.label == 'SECOND' then
                count = count + 1
                lt.assertEquals(item.kind, ls.spec.CompletionItemKind.EnumMember)
                lt.assertEquals(item.documentation, 'second')
            end
        end
        lt.assertEquals(count, 1, expression)
    end)
end
