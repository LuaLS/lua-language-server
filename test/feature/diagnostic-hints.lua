---@async
---@param uri Uri
---@param expected string[]
local function diagnostics(uri, expected)
    local codes = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-return-mismatch' or diag.code == 'type-need-check-nil'
        or diag.code == 'type-param-mismatch' then
            codes[#codes+1] = diag.code
        end
    end
    table.sort(codes)
    lt.assertEquals(codes, expected)
end

TEST_FRAME([=[
---@class Catalog
local Catalog = {}
function Catalog:init()
    self.words = {}
end
---@param k string
---@param v string
function Catalog:add(k, v)
    self.words[k] = v
end
function Catalog:format(key, data)
    local <?text?> = self.words[key] or key
    for k, v in pairs(data) do
        text = text:gsub(k, v)
    end
    return text
end
---@return [boolean, {message: string}, string[]]
local function reply()
    return {false, {message = Catalog:format('missing')}}
end
]=], function (marks, uri, scope)
    local function checkHover() ---@async
        local h = assert(ls.feature.hover(uri, marks['?'][1][1]))
        assert(h.items[1].label:find('string~', 1, true), h.items[1].label)
    end
    checkHover()
    diagnostics(uri, { 'type-return-mismatch' })
    scope.vm:resetValues()
    diagnostics(uri, { 'type-return-mismatch' })
    checkHover()
end)

TEST_FRAME([=[
---@class Known
---@field text string
local Known = {}
---@type Known~
local guess
---@type Known?
local maybe
---@param n integer
local function integer(n) end
integer(guess.text)
local text = maybe.text
---@type Known
local known
integer(known.text)
]=], function (_, uri)
    diagnostics(uri, { 'type-need-check-nil', 'type-param-mismatch' })
end)

TEST_FRAME([=[
---@type Registry
local registry
local map = registry.entries
map[0] = nil
---@type number | 0
local key
local row = map[key]
local name = row.name
]=], function (_, uri, scope)
    local source = scope.uri / 'registry-clear.lua'
    scope.vm:publish(source, require 'parser'.parse([[
---@class Registry
local Registry = {}
function Registry:init()
    self.entries = {}
end
---@param key number
function Registry:add(key)
    self.entries[key] = { name = 'initial' }
end
]]))
    diagnostics(uri, { 'type-need-check-nil' })
    scope.vm:publish(source, nil)
end)

TEST_FRAME([=[
---@class Writer
local Writer = {}
---@generic K, V
---@param key K
---@param value V
---@writes target[K]: V
function Writer:register(target, key, value) end
local obj = ...
obj:register(_ENV, 'InjectedByGuess', { id = 1 })
return <?InjectedByGuess?>.id
]=], function (marks, uri, scope)
    local function check() ---@async
        local found = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code == 'undefined-global' then
                found[#found+1] = { diag.start, diag.finish }
            end
        end
        lt.assertEquals(found, { marks['?'][1] })
    end
    check()
    assert(ls.feature.hover(uri, marks['?'][1][1]))
    check()
    scope.vm:resetValues()
    assert(ls.feature.hover(uri, marks['?'][1][1]))
    check()
end)

TEST_FRAME([=[
---@return integer
local function read()
    return <?Widget?>:open()
end
]=], function (marks, uri, scope)
    local decl = scope.uri / 'decl.lua'
    local init = scope.uri / 'init.lua'
    local parse = require 'parser'.parse
    scope.vm:publish(decl, parse([[
---@class Builder
local Builder = {}
---@return boolean
function Builder:build() end
---@class Widget
Widget = {}
---@return string
function Widget:open() end
]]))
    scope.vm:publish(init, parse([[
local builder = ...
---@class Widget
Widget = builder:build()
]]))
    diagnostics(uri, { 'type-return-mismatch' })
    scope.vm:resetValues()
    ls.feature.hover(uri, marks['?'][1][1])
    diagnostics(uri, { 'type-return-mismatch' })
    scope.vm:publish(init, nil)
    scope.vm:publish(decl, nil)
end)
