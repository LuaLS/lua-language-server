---@diagnostic disable: await-in-sync

for _, case in ipairs {
    { 'xx', 'pcall', 'pcall(xx$1)$0' },
    { 'xx()', 'pcall', 'pcall(xx)' },
    { 'xx(1, 2, 3)', 'pcall', 'pcall(xx, 1, 2, 3)' },
    { 'xx', 'xpcall', 'xpcall(xx, ${1:debug.traceback}$2)$0' },
    { 'xx()', 'xpcall', 'xpcall(xx, ${1:debug.traceback})$0' },
    { 'xx(1, 2, 3)', 'xpcall', 'xpcall(xx, ${1:debug.traceback}, 1, 2, 3)$0' },
    { 'xx', 'function', 'function xx($1)\n\t$0\nend' },
    { 'xx.yy', 'method', 'function xx:yy($1)\n\t$0\nend' },
    { 'xx:yy', 'method', 'function xx:yy($1)\n\t$0\nend' },
    { 'xx', 'ifcall', 'if xx then xx($1) end$0' },
    { 'xx()', 'ifcall', 'if xx then xx() end$0' },
    { 'xx(1, 2)', 'ifcall', 'if xx then xx(1, 2) end$0' },
    { 'xx', 'local', 'local $1 = xx$0' },
    { 'xx', 'ipairs', 'for ${1:i}, ${2:v} in ipairs(xx) do\n\t$0\nend' },
    { 'xx', 'pairs', 'for ${1:k}, ${2:v} in pairs(xx) do\n\t$0\nend' },
    { 'xx', 'unpack', 'unpack(xx)' },
    { 'xx', 'insert', 'table.insert(xx, $0)' },
    { 'xx', 'remove', 'table.remove(xx, $0)' },
    { 'xx', 'concat', 'table.concat(xx, $0)' },
    { [[f('$name')]], 'pcall', [[pcall(f, '\$name')]] },
} do
    local expression, name, snippet = table.unpack(case)
    local prefix = 'local function wrapper()\n    '
    local code = prefix .. expression .. '@' .. name .. '<??>\nend'
    TEST_FRAME(code, function (marks, uri)
        local offset = marks['?'][1][1]
        local items = ls.feature.completion(uri, offset)
        local expressionEnd = #prefix + #expression
        lt.assertEquals(items, { {
            label = name,
            kind = ls.spec.CompletionItemKind.Snippet,
            insertTextFormat = 2,
            textEdit = { start = expressionEnd, finish = offset, newText = snippet },
            additionalTextEdits = { { start = #prefix, finish = expressionEnd, newText = '' } },
        } }, code)
    end)
end

for _, trigger in ipairs { '@', '%', '!', '。' } do
    for _, prefix in ipairs { '', 'pc' } do
        TEST_FRAME('xx' .. trigger .. prefix .. '<??>', function (marks, uri)
            local offset = marks['?'][1][1]
            local items = ls.feature.completion(uri, offset)
            for _, item in ipairs(items) do
                if item.label == 'pcall' then
                    lt.assertEquals(item.textEdit, { start = 2, finish = offset, newText = 'pcall(xx$1)$0' })
                    return
                end
            end
            error('missing pcall: ' .. trigger .. prefix)
        end, { ['Lua.completion.postfix'] = trigger })
    end
end

TEST_FRAME('xx++<??>', function (marks, uri)
    local items = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#items, 2)
    for index, expected in ipairs { { '++', 'xx = xx + 1' }, { '++?', 'xx = (xx or 0) + 1' } } do
        lt.assertEquals(items[index], {
            label = expected[1],
            kind = ls.spec.CompletionItemKind.Snippet,
            insertTextFormat = 2,
            textEdit = { start = 2, finish = 4, newText = expected[2] },
            additionalTextEdits = { { start = 0, finish = 2, newText = '' } },
        })
    end
end)

for _, code in ipairs {
    '-- xx@pcall<??>',
    "local text = 'xx@pcall<??>'",
    'xx@method<??>',
} do
    TEST_FRAME(code, function (marks, uri)
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            assert(item.kind ~= ls.spec.CompletionItemKind.Snippet, code)
        end
    end)
end

for _, code in ipairs {
    'return self.results.list[#<??>]',
    'local b = fff.kkk[#<??>]',
    'local c = fff.kkk[#<??>].yy',
    'return fff[#ff<??>]',
} do
    TEST_FRAME('local ffield\n' .. code, function (marks, uri)
        local found = false
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            assert(item.label ~= 'fff')
            if item.label == 'ffield' then
                found = true
            end
        end
        assert(found, code)
    end)
end

TEST_FRAME([[
fff(function ()
    xx@xpcall<??>
end)
]], function (marks, uri)
    local offset = marks['?'][1][1]
    local items = ls.feature.completion(uri, offset)
    lt.assertEquals(#items, 1)
    lt.assertEquals(items[1], {
        label = 'xpcall',
        kind = ls.spec.CompletionItemKind.Snippet,
        insertTextFormat = 2,
        textEdit = {
            start = 22,
            finish = offset,
            newText = 'xpcall(xx, ${1:debug.traceback}$2)$0',
        },
        additionalTextEdits = {
            {
                start = 20,
                finish = 22,
                newText = '',
            },
        },
    })
end)
