local trigger = { triggerKind = 2, triggerCharacter = '(' }

for _, case in ipairs {
    { 'local function ping() end\nping(<??>)', true },
    { 'local function ping() end\nping(<??>', true },
    { '---@type fun()\nlocal ping\nping (<??>)', true },
    { 'local t = {}\nfunction t:ping() end\nt:ping(<??>)', true },
    { 'local t = {}\nfunction t:ping() end\nt.ping(<??>)', false },
    { 'local t = {}\nfunction t.ping(self) end\nt:ping(<??>)', true },
    { 'local t = {}\nfunction t:ping(value) end\nt:ping(<??>)', false },
    { '---@param mode? string\nlocal function ping(mode) end\nping(<??>)', false },
    { 'local function ping(...) end\nping(<??>)', false },
    { '---@overload fun(mode: string)\nlocal function ping() end\nping(<??>)', false },
    { '---@type any\nlocal ping\nping(<??>)', false },
    { 'unknown(<??>)', false },
    { '---@alias Zero (fun(): string) | (fun(): integer)\n---@type Zero\nlocal ping\nping(<??>)', true },
    { '---@type (fun()) | any\nlocal ping\nping(<??>)', false },
    { '---@overload fun(): string\n---@return integer\nlocal function ping() end\nping(<??>)', true },
    { '---@type (fun(): string) | (fun(): integer)\nlocal ping\nping(<??>)', true },
    { '---@class Callable\n---@overload fun(): integer\nlocal ping = {}\nping(<??>)', true },
    { '---@type fun()?\nlocal ping\nping?(<??>)', true },
    { '---@alias Ping fun()\n---@type Ping\nlocal ping\nping(<??>)', true },
    { '---@type (fun()) | (fun(mode: string))\nlocal ping\nping(<??>)', false },
    { 'local t = {}\nfunction t:ping(...) end\nt:ping(<??>)', false },
    { 'local function ping() end\nreturn send(ping(<??>))', true },
    { 'local function ping() end\nping(<??>other())', true },
    { 'local function ping() end\nlocal f = function(<??>) end', false },
    { 'local function ping() end\nping((<??>))', false },
    { 'local function ping() end\nping(1, (<??>))', false },
} do
    local script, empty = case[1], case[2]
    TEST_FRAME('local visible = 1\n' .. script, function (marks, uri)
        local offset = marks['?'][1][1]
        local function check(context, hidden) ---@async
            local items = ls.feature.completion(uri, offset, { context = context })
            if hidden then
                lt.assertEquals(#items, 0, script)
                return
            end
            local found
            for _, item in ipairs(items) do
                if item.label == 'visible' then found = true end
            end
            assert(found, script)
        end
        check(trigger, empty)
        check({ triggerKind = 1 }, false)
        check({ triggerKind = 3 }, false)
    end)
end

local plain = 'do'
local block = 'do .. end'
local snippet = 'do\n\t$0\nend'

---@async
local function expect(script, forms, mode, snippets)
    TEST_FRAME('local dofile = 1\n' .. script, function (marks, uri)
        local items = ls.feature.completion(uri, marks['?'][1][1], { snippetSupport = snippets })
        lt.assertEquals(#items, #forms, script)
        for i, text in ipairs(forms) do
            local item = items[i]
            lt.assertEquals(item.label, text == plain and plain or block, script)
            lt.assertEquals(item.kind, text == plain and ls.spec.CompletionItemKind.Keyword or ls.spec.CompletionItemKind.Snippet, script)
            lt.assertEquals(item.insertTextFormat, text ~= plain and 2 or nil, script)
            lt.assertEquals(item.textEdit, { start = marks['!'][1][1], finish = marks['!'][1][2], newText = text }, script)
        end
    end, { ['Lua.completion.keywordSnippet'] = mode or 'Replace' })
end

for _, head in ipairs { 'for k, v in iter(t)', 'for i = 1, n', 'for i = 1, n, 2', 'while ready' } do
    for _, prefix in ipairs { 'd', 'do' } do
        local script = head .. ' <!' .. prefix .. '!><??>'
        expect(script, { snippet })
        expect(script, { plain, snippet }, 'Both')
        expect(script, { plain }, 'Disable')
        expect(script, { plain }, 'Both', false)
        expect(script .. '\nend', { plain })
        expect(script .. '\n    work()\nend', { plain })
    end
end

expect('while ready <!!><??>', { snippet })
expect('for k in ... <!d!><??>', { snippet })
expect('while ... <!do!><??>', { snippet })
expect('while check(t.x) and enabled <!d!><??>', { snippet })
expect('while ready <!d!><??>\n    print(1)\nend', { plain })
expect('while ready <!!><??>', { plain }, 'Disable')
expect('while ready <!d!><??>\n\n', { snippet })
expect('for k in iter(t) <!d<??>o!>', { snippet })
expect('do\n    while ready <!d!><??>\nend', { 'do\n    \t$0\n    end' })
expect('do\n    while ready <!do!><??>\nend', { 'do\n    \t$0\n    end' })
expect('do\n    while ready <!do!><??>\n    end\nend', { plain })
expect('while ready <!do!><??> end', { plain })
expect('while ready <!d!><??> end', { plain })
expect('while ready <!!><??>\nend', { plain })
expect('while ready and\n    check() <!d!><??>', { snippet })
expect('for k in iter, state, key <!do!><??>', { snippet })
expect('for k in iter(t) <!d!><??>\r\nend', { plain })
expect('    while ready <!d!><??>\nend', { plain })

for _, script in ipairs {
    'while d<??>',
    'while ready and d<??>',
    'for k in d<??>',
    'for k in iter, d<??>',
    'for i = 1, d<??>',
    'for i = 1 d<??>',
    'local result = d<??>',
    'd<??>ofile',
    'd<??>x',
    'while test(d<??>)',
    'while ready and d<??>ofile',
    'for i = 1, 5, d<??>',
} do
    TEST_FRAME('local dofile = 1\n' .. script, function (marks, uri)
        local found
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            assert(item.label ~= block, script)
            if item.label == 'dofile' then found = true end
        end
        assert(found, script)
    end)
end
