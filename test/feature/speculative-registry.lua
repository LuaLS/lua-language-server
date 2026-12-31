local registry = [[
---@class Panels
local Panels = {}
function Panels:init()
    self.byName = {}
end
function Panels:add(panel)
    self.byName[panel:name()] = panel
end
function Panels:get(key)
    return self.byName[key]
end
]]
local pages = [[
---@class Entity
local Entity = {}
---@return string
function Entity:name() end
---@class Window
local Window = {}
---@return string
function Window:name() end
---@class Page: Window
local Page = {}
---@return string
function Page:show() end
---@class Settings: Window
local Settings = {}
---@return integer
function Settings:show() end
]]
TEST_FRAME([[
---@type Panels
local panels
local <?a?> = panels:get("Page"):<?show?>()
local <?b?> = panels:get("Settings"):show()
local <?c?> = panels:get("Page")
local <?d?> = panels:get("Other"):show()
]], function (marks, uri, scope)
    local parse = require 'parser'.parse
    scope.vm:publish(scope.uri / 'registry.lua', parse(registry))
    scope.vm:publish(scope.uri / 'pages.lua', parse(pages))
    local seen = {}
    for i, offsets in ipairs(marks['?']) do
        seen[i] = assert(ls.feature.hover(uri, offsets[1])).items[1].label
    end
    lt.assertEquals(seen, {
        'local a: string~',
        '(method) panels:get("Page").show: function',
        'local b: integer~',
        'local c: any',
        'local d: any',
    })
    scope.vm:publish(scope.uri / 'registry.lua', nil)
    scope.vm:publish(scope.uri / 'pages.lua', nil)
end)

TEST_FRAME(pages .. registry .. [[
---@type Panels
local panels
local <?value?> = panels:get("Page"):<?show?>()
local <?bare?> = panels:get("Settings")
local key = "Page"
local <?variable?> = panels:get(key):show()
local <?extra?> = panels:get("Page", true):show()
local <?field?> = panels:get("Page").show
local <?other?> = panels:get("Window"):show()
]], function (marks, uri, scope)
    ---@async
    local function view(index)
        return assert(ls.feature.hover(uri, marks['?'][index][1])).items[1].label
    end
    ---@async
    local function diagnostics()
        local codes = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            codes[#codes+1] = { diag.code, diag.start, diag.finish, diag.message }
        end
        return codes
    end
    local initial = diagnostics()
    lt.assertEquals(view(1), 'local value: string~')
    lt.assertEquals(view(3), 'local bare: any')
    lt.assertEquals(view(4), 'local variable: any')
    lt.assertEquals(view(5), 'local extra: any')
    lt.assertEquals(view(6), 'local field: any')
    lt.assertEquals(view(7), 'local other: any')
    local offset = marks['?'][2][1]
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    local definitions = ls.feature.definition(uri, offset)
    lt.assertEquals(#definitions, 1)
    local declaration = definitions[1].range[1]
    lt.assertEquals(#ls.feature.references(uri, declaration, false), 0)
    local target = assert(ls.feature.rename.target(scope, ast, doc.text, declaration))
    local edits = assert(ls.feature.rename.locations(scope, uri, target, 'changed', ls.task.create()))
    lt.assertEquals(#edits, 1)
    lt.assertEquals(edits[1].range, definitions[1].range)
    local help = assert(ls.feature.calls.help(scope, uri, ast, doc.text, offset + 5))
    assert(help.signatures[1].label:find('string', 1, true))
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        if item.label:match('^name') then found = true end
    end
    assert(found)
    lt.assertEquals(diagnostics(), initial)
end)

TEST_FRAME([[
---@type Panels
local panels
local <?target?> = panels:get("Page"):show()
]], function (marks, uri, scope)
    local parse = require 'parser'.parse
    local owner = scope.uri / 'registry.lua'
    local types = scope.uri / 'pages.lua'
    local extra = scope.uri / 'other.lua'
    ---@async
    local function check(expected, label)
        local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
        lt.assertEquals(hover.items[1].label, 'local target: ' .. expected, label)
    end
    scope.vm:publish(types, parse(pages))
    scope.vm:publish(owner, parse(registry))
    check('string~', 'original')
    for _, pair in ipairs {
        { 'self.byName = {}', 'self.byName = { fixed = {} }' },
        { 'self.byName = {}', 'self.byName = {}\n    self.byName = {}' },
        { 'class Panels', 'class Panels\n---@field byName table' },
        { 'self.byName = {}', 'if ok then self.byName = {} end' },
        { 'self.byName = {}', 'self.byName = {}\n    self.byName.other = {}' },
        { 'self.byName%[panel:name%(%)%] = panel', 'self.byName[panel:name()] = panel\n    self.byName[key] = other' },
        { 'self.byName = {}', 'self.byName = {}\n    local map = self.byName\n    map.old = {}' },
        { 'self.byName%[panel:name%(%)%] = panel', 'self.byName[panel:name()] = {}' },
        { 'panel:name%(%)', 'panel:name(1)' },
        { 'panel:name%(%)', 'panel.id' },
        { 'panel:name%(%)', 'panel:unavailable()' },
        { 'function Panels:add%(panel%)', '---@param panel any\nfunction Panels:add(panel)' },
        { 'function Panels:get%(key%)', '---@return any\nfunction Panels:get(key)' },
        { 'function Panels:get%(key%)', '---@return unknown?\nfunction Panels:get(key)' },
        { 'function Panels:get%(key%)', 'function Panels:get(key, extra)' },
        { 'return self.byName%[key%]', 'return self.byName[key .. "suffix"]' },
    } do
        local changed, count = registry:gsub(pair[1], pair[2])
        lt.assertEquals(count, 1)
        scope.vm:publish(owner, parse(changed))
        check('any', pair[2])
    end
    scope.vm:publish(owner, parse(registry))
    check('string~', 'restored registry')
    scope.vm:publish(extra, parse('other.byName[key] = other'))
    check('any', 'foreign write')
    scope.vm:publish(extra, nil)
    check('string~', 'restored writes')
    for _, pair in ipairs {
        { 'class Page: Window', 'class(local) Page: Window' },
        { 'class Page: Window', 'class Page<T>: Window' },
        { 'class Page: Window', 'class Page' },
        { 'function Window:name', '---@private\nfunction Window:name' },
        { 'function Page:show', '---@private\nfunction Page:show' },
        { 'return string\nfunction Window:name', 'return integer\nfunction Window:name' },
        { 'function Window:name%(%)', 'function Window:name(index)' },
        { '%-%-%-@return string\nfunction Window:name%(%) end', 'function Window:name() return 123 end' },
        { 'return string\nfunction Window:name', 'return "Settings"\nfunction Window:name' },
    } do
        local changed, count = pages:gsub(pair[1], pair[2])
        lt.assertEquals(count, 1)
        scope.vm:publish(types, parse(changed))
        check('any', pair[2])
    end
    scope.vm:publish(types, parse((pages:gsub('return string\nfunction Page:show', 'return boolean\nfunction Page:show'))))
    check('boolean~', 'replaced method')
    scope.vm:publish(types, nil)
    check('any', 'removed declaration')
    scope.vm:publish(owner, nil)
end)

TEST_FRAME(pages .. registry .. [[
---@type Panels
local panels
local row = panels:get("Page")
local <?first?> = row:show()
local <?maybe?> = row
if row then
    local <?present?> = row
    local <?second?> = row:show()
end
local other = panels:get("Page")
other = panels:get("Settings")
local <?assigned?> = other:show()
local extra = panels:get("Page")
extra:missing()
local <?conflict?> = extra:show()
]], function (marks, uri)
    local labels = {}
    for i, offsets in ipairs(marks['?']) do
        labels[i] = assert(ls.feature.hover(uri, offsets[1])).items[1].label
    end
    lt.assertEquals(labels, {
        'local first: string~',
        'local maybe: (Page?)~',
        'local present: Page~',
        'local second: string~',
        'local assigned: any',
        'local conflict: any',
    })
end)

TEST_FRAME([[
---@type Panels
local panels
local <?value?> = panels:get("Page"):show()
]], function (marks, uri, scope)
    local parse = require 'parser'.parse
    local owner = scope.uri / 'panels.lua'
    local source = scope.uri / 'window.lua'
    scope.vm:publish(owner, parse(registry .. [[
---@generic T
---@param name `T`
---@declareclass T: Window
---@return T
function Define(name) end
---@generic T, Parent
---@param child `T`
---@param parent `Parent`
---@declareclass T: Parent
function Extend(child, parent) end
]]))
    local declaration = pages:gsub('local Page = {}', [[local Page = Define('Page')
Extend('Page', 'Window')]])
    ---@async
    local function check(code, expected)
        scope.vm:publish(source, parse(code))
        local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
        lt.assertEquals(hover.items[1].label, 'local value: ' .. expected)
    end
    check(declaration, 'string~')
    local classes = scope.vm:getTypeDeclarations(uri, 'Page')
    lt.assertEquals(#classes, 3)
    check(declaration .. "local copy = Define('Page')", 'any')
    check(declaration .. '---@class Page\nlocal other = {}', 'any')
    check(declaration, 'string~')
    scope.vm:publish(source, nil)
    scope.vm:publish(owner, nil)
end)

TEST_FRAME(pages .. registry .. [[
---@param panels Panels?
---@param unrelated boolean
---@param other Panels
local function open(panels, unrelated, other)
    local ui = panels and panels:get("Page")
    if ui then
        local <?value?> = ui:show()
        local <?item?> = ui
    end
    local mixed = unrelated and other:get("Page")
    local <?mismatch?> = mixed:show()
end
]], function (marks, uri)
    local results = {}
    for i, offsets in ipairs(marks['?']) do
        results[i] = assert(ls.feature.hover(uri, offsets[1])).items[1].label
    end
    lt.assertEquals(results, {
        'local value: string~',
        'local item: Page~',
        'local mismatch: any',
    })
end)
