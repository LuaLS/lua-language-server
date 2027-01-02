local types = [[
---@class Detail
---@field name string
---@field count? integer
---@class Other
---@field active boolean
---@class Options
---@field data? Detail?
---@field list Detail[]
---@alias Wrap<T> { data: T }
---@alias Make fun(): Options
---@type fun(options: Options)
local register
---@type fun(items: Options[])
local registerAll
---@type string
local key
]]

---@async
---@param code string
---@param expected boolean
local function check(code, expected)
    local script = types .. code:gsub('@here', '{ <?name?> = "ok" }')
    TEST_FRAME(script, function (marks, uri)
        local pos = marks['?'][1][1] + 1
        local count = 0
        for _, item in ipairs(ls.feature.completion(uri, pos)) do
            if item.kind == ls.spec.CompletionItemKind.Property and item.label == 'name' then
                count = count + 1
                lt.assertEquals(assert(item.textEdit).newText, 'name', code)
            end
        end
        lt.assertEquals(count, expected and 1 or 0, code)
        local definitions = ls.feature.definition(uri, pos)
        lt.assertEquals(#definitions, expected and 1 or 0, code)
        if expected then
            lt.assertEquals(definitions[1].uri, uri)
            lt.assertEquals(definitions[1].range[1], assert(types:find('name string', 1, true)) - 1, code)
        end
    end)
end

for _, code in ipairs {
    '---@class Detail\nlocal Detail = {}\n---@type fun<T>(first: T, second: T)\nlocal set\nset(Detail, @here)',
    '---@class Detail\nlocal Detail = {}\n---@type fun<T>(first: T, second: T)\nlocal set\nset(@here, Detail)',
    'register { data = @here }',
    'register(({ [("data")] = (@here) }))',
    'registerAll { { list = { {}, @here } } }',
    '---@type Options?\nlocal x = { data = @here }',
    '---@type Options\nlocal x\nx.list = { @here }',
    '---@type table<boolean, Detail>\nlocal x = { [false] = @here }',
    '---@type [integer, Detail]\nlocal x = { 1, @here }',
    'local x = {}\n---@type Options\nx.field = { data = @here }',
    '---@type { item: Other }\nlocal x = {\n---@type Detail\nitem = @here }',
    '---@type fun(...: Options)\nlocal set\nset({}, { data = @here })',
    '---@type fun<T>(item: T, opts: Wrap<T>)\nlocal set\n---@type Detail\nlocal item\nset(item, {data = @here})',
    '---@class Client\n---@field set fun(self: Client, opts: Options)\n---@type Client\nlocal c\nc:set { data = @here }',
    '---@overload fun(k: "a", x: Options)\n---@overload fun(k: "b", x: Wrap<Other>)\nlocal function set(...) end\nset("a", {data = @here})',
    '---@return Detail\nlocal function build() return @here end',
    '---@return string, Options\nlocal function build() return "", { data = @here } end',
    '---@type Make\nlocal build = function() return { list = { @here } } end',
    '---@type { build: Make }\nlocal obj\nobj.build = function() return { data = @here } end',
    '---@param create Make\nlocal function set(create) end\nset(function() return { data = @here } end)',
    '---@param create Make\nlocal function set(create) end\nlocal function build() return { data = @here } end\nset(build)',
} do
    check(code, true)
end

for _, code in ipairs {
    'register { missing = @here }',
    'register { [key] = @here }',
    '---@type table<string, Detail>\nlocal x = { [key] = @here }',
    '---@type table<string, Detail>\nlocal x\nx[key] = @here',
    '---@type Options | Other\nlocal x = { data = @here }',
    '---@type Options | Wrap<Other>\nlocal x = { data = @here }',
    '---@type Options | any\nlocal x = { data = @here }',
    '---@type Options\nlocal x = {\n---@type Other\ndata = @here }',
    '---@overload fun(x: Options)\n---@overload fun(x: Wrap<Other>)\nlocal function set(...) end\nset({data = @here})',
    'local x = { data = @here }\nregister(x)',
    'local function f() return @here end',
    '---@return Detail\nlocal function f() return {}, @here end',
    '---@return Detail\nlocal function f() return function() return @here end end',
    '---@return Detail\nlocal function f() return other(@here) end',
    '---@type fun(create: Make)\nlocal set\nlocal function build() return { data = @here } end\nset(build)\nother(build)',
} do
    check(code, false)
end

TEST_FRAME([[
register { items = { { name = 'ok', <??> } } }
register { items = { { <?count?> = 2 } } }
]], function (marks, uri, scope)
    local library = scope.uri / 'table-types.lua'
    local file <close> = ls.file.setServerText(library, '')
    local function verify(member) ---@async
        local text = member and [[
---@class Entry
---@field name string
---@field ]] .. member .. [[

---@param data { items: Entry[] }
function register(data) end
]] or ''
        file:setServerText(text)
        assert(scope:awaitSnapshot(library))
        local labels = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.kind == ls.spec.CompletionItemKind.Property then
                labels[#labels+1] = item.label
            end
        end
        local count = member == 'count? integer'
        lt.assertEquals(labels, member and { count and 'count?' or 'active' } or {})
        local definitions = ls.feature.definition(uri, marks['?'][2][1] + 1)
        lt.assertEquals(#definitions, count and 1 or 0)
        if count then lt.assertEquals(definitions[1].uri, library) end
    end
    verify('count? integer')
    verify('active boolean')
    verify(nil)
    verify('count? integer')
    scope.vm:publish(library, nil)
end)

for _, part in ipairs {
    'register { data = { <??>',
    'registerAll { { list = { {\n    <??>',
    '---@return Options\nlocal function build() return { data = { <??>',
    '---@type Options\nlocal x = { data = { <??>',
} do
    TEST_FRAME(types .. part, function (marks, uri)
        local labels = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            labels[#labels+1] = item.label
        end
        table.sort(labels)
        lt.assertEquals(labels, { 'count?', 'name' }, part)
    end)
end

TEST_FRAME(types .. 'register { data = { ["name"] = "ok", <??>', function (marks, uri)
    local items = ls.feature.completion(uri, marks['?'][1][1])
    lt.assertEquals(#items, 1)
    lt.assertEquals(items[1].label, 'count?')
    lt.assertEquals(items[1].textEdit.newText, 'count')
end)

TEST_FRAME([[
---@type { child: { id: string } } | { child: { id: string } }
local x = { child = { <?id?> = "ok" } }
]], function (marks, uri)
    local items = ls.feature.definition(uri, marks['?'][1][1] + 1)
    lt.assertEquals(#items, 2)
    assert(items[1].range[1] ~= items[2].range[1])
end)

TEST_FRAME([[
Registry.check { bounds = { <??> } }
Registry.check { bounds = { <?x1?> = 1 } }
local n = Registry.check { bounds = { x1 = 1 } }
]], function (marks, uri, scope)
    local library = scope.uri / 'factory.lua'
    local text = [[
---@meta
---@class Base
Base = {}
---@return Base
function Base:derive() end
---@class Bounds
---@field x1 number
---@class Zone
---@field bounds Bounds
---@class Registry: Base
Registry = Base:derive()
---@param zone Zone
---@return integer
function Registry.check(zone) end
]]
    local file <close> = ls.file.setServerText(library, text)
    assert(scope:awaitSnapshot(library))
    local labels = {}
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
        if item.kind == ls.spec.CompletionItemKind.Property then labels[#labels+1] = item.label end
    end
    lt.assertEquals(labels, { 'x1' })
    local definitions = ls.feature.definition(uri, marks['?'][2][1] + 1)
    lt.assertEquals(#definitions, 1)
    lt.assertEquals(definitions[1].uri, library)
    lt.assertEquals(definitions[1].range[1], assert(text:find('x1 number', 1, true)) - 1)
    local source = assert(scope:getDocument(uri)).text
    local hover = assert(ls.feature.hover(uri, assert(source:find('n =', 1, true)) - 1))
    assert(hover.value:find('n: integer', 1, true), hover.value)
    scope.vm:publish(library, nil)
end)

local variants = [[
---@class Named: Detail
---@field category 'detail'|'named'
---@field enabled true
---@class Active: Other
---@field category 'other'
---@field enabled false
---@alias Choice Named|Active
---@param items Choice[]
local function list(items) end
---@param item Choice
local function take(item) end
]]

for _, code in ipairs {
    "list { { category = 'other' }, { category = 'detail', <?name?> = 'x' } }",
    "take { category = 'named', <?name?> = 'x' }",
    "---@type Choice\nlocal item = { ['category'] = 'detail', <?name?> = 'x' }",
    "---@return Choice\nlocal function make() return { enabled = true, <?name?> = 'x' } end",
    "---@type { kind: 1, data: Detail } | { kind: 2, data: Other }\nlocal item = { kind = 1, data = @here }",
} do
    check(variants .. code, true)
end

for _, code in ipairs {
    "list { { category = 'other', <?name?> = 'x' } }",
    "list { { enabled = false, <?name?> = 'x' } }",
    "list { { category = 'detail', enabled = false, <?name?> = 'x' } }",
    "list { { category = 'detail', category = 'other', <?name?> = 'x' } }",
    "list { { category = 'detail', [key] = value, <?name?> = 'x' } }",
    "list { { category = key, <?name?> = 'x' } }",
    "list { { category = 'missing', <?name?> = 'x' } }",
    "---@type Named|{ category: string }\nlocal item = { category = 'detail', <?name?> = 'x' }",
} do
    check(variants .. code, false)
end

---@async
---@param body string
---@param expected string[]
local function choices(body, expected)
    TEST_FRAME(types .. variants .. 'take { ' .. body .. ', <??> }', function (marks, uri)
        local labels = {}
        for _, item in ipairs(ls.feature.completion(uri, marks['?'][1][1])) do
            if item.kind == ls.spec.CompletionItemKind.Property then
                labels[#labels+1] = item.label
                if item.label == 'count?' then
                    lt.assertEquals(assert(item.textEdit).newText, 'count')
                end
            end
        end
        table.sort(labels)
        lt.assertEquals(labels, expected, body)
    end)
end

choices("category = 'named', enabled = true", { 'count?', 'name' })
choices("['category'] = 'other'", { 'active', 'enabled' })
choices("category = 'other', enabled = true", { 'active', 'count?', 'name' })
choices("category = 'named', [key] = 1", { 'active', 'count?', 'enabled', 'name' })
choices("category = 'other', category = 'named'", { 'active', 'count?', 'enabled', 'name' })

local registryTypes = [[
---@class Entry<T>
---@field callback fun(self: T, id: string) # Handle one item
---@class Registry<T>
---@field entries Entry<T>[] # Registered items
--- In priority order
---@class MyObject
---@field name string
---@param options Registry<MyObject>
local function register(options) end
]]

for _, prefix in ipairs {
    '---@type Registry<MyObject>\nlocal registry = ',
    'register ',
    '---@return Registry<MyObject>\nlocal function build() return ',
} do
    TEST_FRAME(registryTypes .. prefix .. [[
{
    <?entries?> = {
        { <?callback?> = function(<?self?>, id) end }
    }
}
]] .. (prefix:find('build') and 'end' or ''), function (marks, uri)
        local entries = assert(ls.feature.hover(uri, marks['?'][1][1] + 1))
        lt.assertEquals(entries.items[1].label, '(field) entries: Entry<MyObject>[]')
        lt.assertEquals(entries.items[1].description, 'Registered items\nIn priority order')
        local callback = assert(ls.feature.hover(uri, marks['?'][2][1] + 1))
        lt.assertEquals(callback.items[1].description, 'Handle one item')
        lt.assertEquals(callback.items[2].label, 'function (self: MyObject, id: string)')
        local receiver = assert(ls.feature.hover(uri, marks['?'][3][1] + 1))
        lt.assertEquals(receiver.items[1].label, '(parameter) self: MyObject')
    end)
end

TEST_FRAME(registryTypes .. [[
---@type Registry<MyObject>
local registry = {
    ---@type boolean
    <?entries?> = false
}
local raw = { <?entries?> = 12 }
]], function (marks, uri)
    local typed = assert(ls.feature.hover(uri, marks['?'][1][1] + 1))
    lt.assertEquals(typed.items[1].label, '(field) entries: boolean')
    lt.assertEquals(typed.items[1].description, nil)
    local raw = assert(ls.feature.hover(uri, marks['?'][2][1] + 1))
    lt.assertEquals(raw.items[1].label, '(field) entries: 12')
    lt.assertEquals(raw.items[1].description, nil)
end)

TEST_FRAME(registryTypes .. [[
---@class OtherRegistry
---@field entries string[] # Other items
---@type Registry<MyObject> | OtherRegistry
local unknown = { <?entries?> = {} }
---@overload fun(value: Registry<MyObject>)
---@overload fun(value: OtherRegistry)
local function load(...) end
load { <?entries?> = {} }
]], function (marks, uri)
    for _, mark in ipairs(marks['?']) do
        local entries = assert(ls.feature.hover(uri, mark[1] + 1))
        lt.assertEquals(entries.items[1].label, '(field) entries: {}')
        lt.assertEquals(entries.items[1].description, nil)
    end
end)
