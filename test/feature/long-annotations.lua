local semantic = require 'feature.semantic'

---@async
---@param source string
---@param expected table<string, string>
local function check(source, expected)
    TEST_FRAME(source, function (_, uri, scope)
        local text = assert(scope:getDocument(uri)).text
        for name, value in pairs(expected) do
            local start = assert(text:find('local ' .. name, 1, true)) + 6
            local hover = assert(ls.feature.hover(uri, start))
            assert(hover.value:find(name .. ': ' .. value, 1, true), hover.value)
        end
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            assert(diag.code ~= 'type-undefined-field' and diag.code ~= 'type-assign-mismatch', diag.code)
        end
    end)
end

for _, separator in ipairs { ' ', '\n', '' } do
    check(table.concat({
        '--[[@generic T]]',
        '--[=[@param value T]=]',
        '--[[@return T]]',
    }, separator) .. [[

local function identity(value) end
local result = identity(42)
]], { result = '42' })
end

check([====[
--[[@class Example]] --[[@field first string]] --[[@field second integer]]
local Example = {}
local one = Example.first
local two = Example.second
--[===[@param values string[]]===]
local function get(values)
    local item = values[1]
end
]====], { one = 'string', two = 'integer', item = 'string' })

check([==[
---@return any, any
local function get() end
local width --[[@type integer]], name --[[@type string]] = get()
local widthRead = width
local nameRead = name
local plain, flag --[[@type boolean]] = get()
local plainRead = plain
local flagRead = flag
local single --[[@type string]] = get()
local prev
--[[@type integer]]
local nextValue = get()
local prevRead = prev
---@type boolean, integer
local left <const> --[=[ @type string ]=], right = get()
local leftRead = left
local rightRead = right
--[[example @type integer]]
local untyped = get()
local ordinary = untyped --[[@as string]]
]==], {
    widthRead = 'integer', nameRead = 'string', plainRead = 'any', flagRead = 'boolean',
    single = 'string', nextValue = 'integer', prevRead = 'nil',
    leftRead = 'string', rightRead = 'integer', untyped = 'any', ordinary = 'string',
})

TEST_FRAME([=[
local a --[[@type integer]], b --[[@type string]] = false, 12
local c --[[@type number]]
c = 'bad'
]=], function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local found = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-assign-mismatch' then
            found[#found+1] = text:sub(diag.start+1, diag.finish)
        end
    end
    table.sort(found)
    lt.assertEquals(found, { "'bad'", '12', 'false' })
end)

TEST_FRAME([====[
---@generic T
---@param a `T`[]?Comment []?|
---@return T|integer?, string?~
local function example(a) end
--[===[@param values string[]]===]
local function consume(values) end
--[[ordinary @type T[]?]]
--[[@notALuaCatsTag T[]?]]
---@type 'a|b[]?'
local value
]====], function (_, uri, scope)
    local document = assert(scope:getDocument(uri))
    local ast = assert(document.ast)
    local text = document.text
    local tokens = semantic.tokens(scope, uri, ast, text, 0, #text)
    local operators, byText = {}, {}
    local last = 0
    for _, token in ipairs(tokens) do
        local word = text:sub(token.start + 1, token.finish)
        local kind = semantic.legend[token.token + 1]
        assert(token.start >= last, word)
        last = token.finish
        byText[word] = kind
        if kind == 'operator' then operators[#operators+1] = word end
    end
    lt.assertEquals(operators, { '[]', '?', '|', '?', '?~', '[]' })
    lt.assertEquals(byText['`T`'], 'type')
    lt.assertEquals(byText['string'], 'type')
    lt.assertEquals(byText['--[===['], 'comment')
    lt.assertEquals(byText[']===]'], 'comment')
    lt.assertEquals(byText['--[[ordinary @type T[]?]]'], 'comment')
    lt.assertEquals(byText['--[[@notALuaCatsTag T[]?]]'], 'comment')
    lt.assertEquals(byText['consume'], 'function')
end)
