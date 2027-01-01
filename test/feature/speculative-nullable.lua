TEST_FRAME([[
---@class Widget
---@field label string
local Widget = {}
---@param count integer
---@return boolean
function Widget:draw(count) end
---@return Widget?
local function get() end
local <?a?> = get():<?draw?>(1)
local <?b?> = get().label
local item = get()
local <?c?> = item:draw(1)
local <?d?> = item.label
local <?e?> = get()?:draw(1)
if item then
    local <?f?> = item:draw(1)
    local <?g?> = item.label
end
]], function (marks, uri, scope)
    local doc = assert(scope:getDocument(uri))
    ---@async
    local function diagnostics()
        local result = {}
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code:match('^type%-') then
                result[#result+1] = d.code .. '/' .. doc.text:sub(d.start+1, d.finish)
            end
        end
        table.sort(result)
        return result
    end
    local before = diagnostics()
    lt.assertEquals(table.concat(before, ' '), 'type-need-check-nil/get() type-need-check-nil/get() type-need-check-nil/item type-need-check-nil/item')
    local seen = {}
    for i, offsets in ipairs(marks['?']) do
        seen[i] = assert(ls.feature.hover(uri, offsets[1])).items[1].label
    end
    local offset = marks['?'][2][1]
    local definitions = ls.feature.definition(uri, offset)
    lt.assertEquals(#definitions, 1)
    lt.assertEquals(definitions[1].uri, uri)
    local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), doc.text, offset + 5))
    assert(help.signatures[1].label:find('count: integer', 1, true))
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        if item.label:match('^draw') then found = true end
    end
    assert(found)
    lt.assertEquals(diagnostics(), before)
    lt.assertEquals(seen, {
        'local a: boolean~',
        '(method) get().draw: function',
        'local b: string~',
        'local c: boolean~',
        'local d: string~',
        'local e: boolean | nil',
        'local f: boolean',
        'local g: string',
    })
end)

TEST_FRAME([[
---@class Widget
---@field label string
---@field private hidden string
local Widget = {}
---@class Other
---@field label boolean
---@param item Widget?
---@param either Widget | Other | nil
---@param invalid Widget | false | nil
---@param plain { name: string }?
local function check(item, either, invalid, plain)
    local <?name?> = plain.name
    local <?missing?> = item.missing
    local <?hidden?> = item.hidden
    local <?ambiguous?> = either.label
    local <?blocked?> = invalid.label
    if not item then
        local <?none?> = item.label
    end
end
]], function (marks, uri)
    local labels = {}
    for i, offsets in ipairs(marks['?']) do
        labels[i] = assert(ls.feature.hover(uri, offsets[1])).items[1].label
    end
    lt.assertEquals(labels, {
        'local name: string~',
        'local missing: any',
        'local hidden: any',
        'local ambiguous: any',
        'local blocked: any',
        'local none: any',
    })
end)

TEST_FRAME([[
---@return Popup?
local function get() end
local <?label?> = get():caption()
]], function (marks, uri, scope)
    local source = scope.uri / 'gui.lua'
    local parse = require 'parser'.parse
    ---@async
    local function check(result, expected)
        scope.vm:publish(source, parse([[
---@class Base
local Base = {}
---@return ]] .. result .. '\n' .. [[
function Base:caption() end
---@class Popup: Base
]]))
        local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
        lt.assertEquals(hover.items[1].label, 'local label: ' .. expected)
    end
    check('string', 'string~')
    check('integer', 'integer~')
    scope.vm:publish(source, nil)
    local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
    lt.assertEquals(hover.items[1].label, 'local label: any')
end)

TEST_FRAME([[
---@class Entry
---@field id integer
---@class Shelf
local Shelf = {}
---@return Entry[]
function Shelf:list() end
---@return table<string, Entry>
function Shelf:all() end
---@return Shelf?
local function lookup() end
---@generic T
---@param entries T[]
---@return T, integer
local function pick(entries) end
---@type table<integer, Entry>
local byId
---@param input Entry?
local function resolve(input)
    local <?key?> = input.id
    local <?item?> = byId[input.id]
    local <?known?> = byId[1]
    local empty = {}
    local <?nothing?> = empty[input.id]
    ---@type table<integer, any>
    local untyped
    local <?unknown?> = untyped[input.id]
    ---@type { [integer]: Entry, [string]: boolean }
    local union
    ---@type integer~ | string
    local both
    local <?combined?> = union[both]
end
local list = lookup():list()
local <?dictionary?> = lookup():all()
local <?first?>, <?count?> = pick(list)
for index, row in ipairs(list) do
    local <?pos?> = index
    local <?element?> = row
end
for code, row in pairs(lookup():all()) do
    local <?name?> = code
    local <?record?> = row
end
---@type table<string, Entry>
local definite
for name, entry in pairs(definite) do
    local <?actualName?> = name
    local <?actualEntry?> = entry
end
]], function (marks, uri, scope)
    scope:buildRoots({})
    local dir = scope.roots[2].uri
    local basic <close> = test.openBuiltin(scope, dir / 'basic.lua')
    local tools <close> = test.openBuiltin(scope, dir / 'tools.lua')
    local labels = {}
    for i, offsets in ipairs(marks['?']) do
        labels[i] = assert(ls.feature.hover(uri, offsets[1])).items[1].label
    end
    lt.assertEquals(labels, {
        'local key: integer~',
        'local item: Entry~',
        'local known: Entry',
        'local nothing: nil',
        'local unknown: any',
        'local combined: Entry~ | boolean',
        'local dictionary: { [string]: Entry }~',
        'local first: Entry~',
        'local count: integer',
        'local pos: integer',
        'local element: Entry~',
        'local name: string~',
        'local record: Entry~',
        'local actualName: string',
        'local actualEntry: Entry',
    })
    scope.roots = {}
end)

TEST_FRAME([=[
---@class Payload
---@field id integer
---@class Box<T>
---@field item T
---@class Result
---@field box Box<Payload>
---@field record { item: Payload }
---@field tuple [Payload, string]
---@field values Payload[]
---@field alternative (Payload | string)[]
---@generic T
---@param input Box<T>
---@return T
local function unbox(input) end
---@generic T
---@param input { item: T }
---@return T
local function read(input) end
---@generic T
---@param input [T, string]
---@return T
local function first(input) end
---@generic T
---@param a T[]
---@param b T[]
---@return T
local function choose(a, b) end
---@param result Result?
---@param values Payload[]
---@param other string[]
---@param alternative (string | Payload)[]
local function check(result, values, other, alternative)
    local <?a?> = unbox(result.box)
    local <?b?> = read(result.record)
    local <?c?> = first(result.tuple)
    local <?d?> = choose(result.values, values)
    local <?e?> = choose(values, result.values)
    local <?f?> = choose(result.values, result.values)
    local <?g?> = choose(result.values, other)
    local <?h?> = choose(result.alternative, alternative)
end
]=], function (marks, uri)
    local labels = {}
    for i, offsets in ipairs(marks['?']) do
        labels[i] = assert(ls.feature.hover(uri, offsets[1])).items[1].label
    end
    lt.assertEquals(labels, {
        'local a: Payload~',
        'local b: Payload~',
        'local c: Payload~',
        'local d: Payload',
        'local e: Payload',
        'local f: Payload~',
        'local g: any',
        'local h: Payload | string',
    })
end)

TEST_FRAME([[
---@class Container
local Container = {}
---@return string
function Container:get() end
---@return Container?
local function create() end
local cache = {}
---@param key integer~
local function resolve(key)
    local value = cache[key]
    if value == nil then
        value = create() or false
        cache[key] = value
    end
    return value or nil
end
local row = resolve(1)
local <?text?> = row and row:get()
]], function (marks, uri)
    local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
    lt.assertEquals(hover.items[1].label, 'local text: nil | string')
end)

TEST_FRAME([[
---@type any~
local <?raw?>
---@type string~
local <?text?>
---@type any~
local value
local <?wrapped?> = { data = value, name = text }
---@class Params
---@field callback fun(data: any~)
---@type Params
local opts = { callback = function(<?data?>) end }
---@generic T = any
---@param name Kind.`T`
---@param handler fun(arg: T~)
local function on(name, handler) end
---@class Kind.created
---@field title string
on('created', function(<?known?>) end)
on('other', function(<?fallback?>) end)
]], function (marks, uri)
    local results = {}
    for i, mark in ipairs(marks['?']) do
        results[i] = assert(ls.feature.hover(uri, mark[1])).items[1].label
    end
    lt.assertEquals(results, {
        'local raw: any',
        'local text: string~',
        'local wrapped: {\n    data: any,\n    name: string~,\n}',
        '(parameter) data: any',
        '(parameter) known: Kind.created~',
        '(parameter) fallback: any',
    })
end)
