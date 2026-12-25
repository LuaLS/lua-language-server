TEST_FRAME([[
---@type Example
local item
return item.x, item.y, item.tag, item.title
]], function (_, uri, scope)
    scope:buildRoots({})
    local root = scope.roots[1]
    local helpers <close> = test.openBuiltin(scope, scope.roots[2].uri / 'tools.lua')
    local tools <close> = test.openBuiltin(scope, scope.roots[2].uri / 'tools-lua.lua')
    local builtin = scope.roots[2].uri / 'package.lua'
    local library <close> = ls.file.setServerText(builtin, assert(ls.afs.read(builtin)))
    local factory = root.uri / 'factory.lua'
    local factoryFile <close> = ls.file.setServerText(factory, [[
local api = {}
---@declareclass name
---@field private __getter table
---@field private __setter table
---@field tag string
---@generic T
---@param name `T`
---@return T
function api.declare(name) end
return api
]])
    local globals = root.uri / 'globals.lua'
    local globalFile <close> = ls.file.setServerText(globals, "Class = require 'factory'.declare")
    local source = root.uri / 'example.lua'
    local sourceText = [[
local M = Class('Example')
---@type integer
M.x = nil
function M:__init()
    ---@type integer
    self.y = 10
end
return M
]]
    local sourceFile <close> = ls.file.setServerText(source, sourceText)
    for _, path in ipairs { builtin, factory, globals, source } do
        root.uriSet[path] = true
        assert(scope:awaitSnapshot(path))
    end
    local text = assert(scope:getDocument(uri)).text
    local results = ls.feature.definition(uri, assert(text:find('Example', 1, true)))
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].uri, source)
    for _, name in ipairs { 'x', 'y', 'tag' } do
        local pos = assert(text:find('item.' .. name, 1, true)) + 5
        local hover = assert(ls.feature.hover(uri, pos))
        assert(hover.value:find(name == 'tag' and 'string' or 'integer', 1, true), hover.value)
        local refs = ls.feature.definition(uri, pos)
        lt.assertEquals(#refs, 1, name)
        lt.assertEquals(refs[1].uri, name == 'tag' and factory or source)
    end
    ---@async
    ---@param path Uri
    ---@param offset integer
    ---@return table<string, true>
    local function completions(path, offset)
        local names = {}
        for _, item in ipairs(ls.feature.completion(path, offset)) do
            names[item.label] = true
        end
        return names
    end
    local names = completions(uri, assert(text:find('item.x', 1, true)) + 4)
    assert(names.x and names.y and names.tag)
    assert(not names.__getter and not names.__setter)
    local own = completions(source, assert(sourceText:find('M.x', 1, true)) + 1)
    assert(own.__getter and own.__setter)
    for _, diag in ipairs(ls.feature.diagnostic(factory)) do
        assert(diag.code ~= 'cats-field-no-class')
    end
    local real <close> = assert(io.open('script/class.lua', 'rb'))
    factoryFile:setServerText(assert(real:read('a')))
    assert(scope:awaitSnapshot(factory))
    local declared = scope.vm:getTypeDeclarations(uri, 'Example')
    lt.assertEquals(#declared, 1)
    assert(scope.vm:getClassFieldDefinitions(uri, 'Example', '__getter')?[factory])
    local example = ls.vm.evaluateNamedType(scope.vm, uri, 'Example')
    local getters = ls.vm.evaluateTypeField(scope.vm, example, '__getter', uri)
    local getter = ls.vm.evaluateTypeField(scope.vm, getters, 'value', uri)
    assert(ls.vm.isSignature(getter))
    lt.assertEquals(getter.parameters[1].type, 'Example')
    lt.assertEquals(#getter.returns, 2)
    lt.assertEquals(ls.vm.viewValue(getter.returns[2].value), 'boolean | nil')
    assert(scope.vm:getClassFieldDefinitions(uri, 'Example', 'y')?[source])
    globalFile:setServerText([[
Infrastructure = { types = require 'factory' }
Class = Infrastructure.types.declare
Inherit = Infrastructure.types.extends
]])
    local extended = sourceText:gsub('return M', [[
---@class ParentPanel
---@field title string
local Parent = {}
Inherit('Example', 'ParentPanel')
return M
]])
    sourceFile:setServerText(extended)
    assert(scope:awaitSnapshot(globals))
    assert(scope:awaitSnapshot(source))
    local pos = assert(text:find('item.title', 1, true)) + 5
    assert(completions(uri, pos - 1).title)
    local view = assert(ls.feature.hover(uri, pos))
    assert(view.value:find('string', 1, true), view.value)
    local inherited = ls.feature.definition(uri, pos)
    lt.assertEquals(#inherited, 1)
    lt.assertEquals(inherited[1].uri, source)
    lt.assertEquals(inherited[1].range[1], assert(extended:find('title string', 1, true)) - 1)
    local registered = [[
local M = Class('Example')
---@class ParentPanel
local Parent = {}
Inherit('Example', 'ParentPanel', function(self, super, parent, path)
    super(parent, path)
end)
---@param parent ParentPanel
---@param path? string
function M:__init(parent, path) end
return M
]]
    sourceFile:setServerText(registered)
    assert(scope:awaitSnapshot(source))
    local args = assert(registered:find('super(parent, path)', 1, true))
    local parent = assert(ls.feature.hover(source, args + 6))
    assert(parent.value:find('parent: ParentPanel', 1, true), parent.value)
    local optional = assert(ls.feature.hover(source, args + 14))
    assert(optional.value:find('string', 1, true) and optional.value:find('nil', 1, true), optional.value)
    for _, path in ipairs { builtin, factory, globals, source } do
        scope.vm:publish(path, nil)
    end
    scope.roots = {}
end)

TEST_FRAME([[
---@class Account
local Account = MakeAccount 'Account'
function Account.__getter:balance() end
function Account:hooks()
    return self.__getter
end
---@type Account
local item
UseBase(item)
return item.id, item.<?__getter?>
]], function (marks, uri, scope)
    local source = scope.uri / 'factory-base.lua'
    local file <close> = ls.file.setServerText(source, [[
---@class Class.Base
---@field id integer
---@field(protected, package) __getter table

---@declareclass name: Class.Base
---@param name string
function MakeAccount(name) end

---@param value Class.Base
function UseBase(value)
    return value.__getter
end
]])
    assert(scope:awaitSnapshot(source))
    local declaration = assert(scope:getDocument(source)).text
    local pos = assert(declaration:find('name: Class.Base', 1, true)) + #'name: Class.' - 1
    local offered = false
    for _, item in ipairs(ls.feature.completion(source, pos)) do
        if item.label == 'Class.Base' then offered = true end
    end
    assert(offered)
    local found = {}
    for _, path in ipairs { uri, source } do
        for _, diag in ipairs(ls.feature.diagnostic(path)) do
            if diag.code == 'invisible' then
                assert(path == uri)
                found[#found+1] = { diag.start, diag.finish }
            end
            assert(diag.code ~= 'type-param-mismatch' and diag.code ~= 'type-undefined-field', diag.message)
        end
    end
    lt.assertEquals(found, marks['?'])
    local text = assert(scope:getDocument(uri)).text
    ---@async
    ---@param pattern string
    ---@return table<string, boolean>
    local function members(pattern)
        local pos = assert(text:find(pattern, 1, true)) + assert(pattern:find('.', 1, true)) - 1
        local names = {}
        for _, item in ipairs(ls.feature.completion(uri, pos)) do
            names[item.label] = true
        end
        return names
    end
    local own = members('Account.__getter')
    local external = members('item.id')
    assert(own.__getter and external.id and not external.__getter)
    local fieldPos = assert(text:find('item.id', 1, true)) + 5
    local hover = assert(ls.feature.hover(uri, fieldPos))
    assert(hover.value:find('integer', 1, true), hover.value)
    local refs = ls.feature.definition(uri, fieldPos)
    lt.assertEquals(#refs, 1)
    lt.assertEquals(refs[1].uri, source)
    scope.vm:publish(source, nil)
end)

for _, factory in ipairs { 'Create', 'unknownFactory' } do
    local code = [[
---@type any
local unknownFactory
---@class LocalService
local M = ]] .. factory .. [[('LocalService')

---@param id integer
---@return string
function M.lookup(id) end
---@return integer
function M:count() end

function M.run()
    local name = M.lookup(1)
    local count = M:count()
    M.lookup('bad')
    return name, count
end
return M
]]
    TEST_FRAME(code, function (_, uri, scope)
        local first = scope.uri / 'first.lua'
        local second = scope.uri / 'second.lua'
        local original <close> = ls.file.setServerText(first, 'function Create(name) return {} end')
        local mock <close> = ls.file.setServerText(second, 'function Create(name) return nil end')
        assert(scope:awaitSnapshot(first))
        assert(scope:awaitSnapshot(second))
        ---@async
        local function expect(at, label)
            local pos = assert(code:find(at, 1, true))
            local hover = assert(ls.feature.hover(uri, pos))
            assert(hover.value:find(label, 1, true), factory .. ' ' .. hover.value)
            return pos
        end
        local pos = expect('lookup(1)', 'integer')
        local detail
        for _, item in ipairs(ls.feature.completion(uri, pos - 1)) do
            if item.filterText == 'lookup' then detail = item.detail end
        end
        assert(detail and detail:find('id: integer', 1, true), detail)
        expect('count =', 'integer')
        expect('name =', 'string')
        local definitions = ls.feature.definition(uri, pos)
        lt.assertEquals(#definitions, 1)
        lt.assertEquals(definitions[1].uri, uri)
        local errors = {}
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if d.code == 'type-param-mismatch' then
                errors[#errors+1] = code:sub(d.start + 1, d.finish)
            end
        end
        lt.assertEquals(errors, { "'bad'" })
        scope.vm:publish(first, nil)
        scope.vm:publish(second, nil)
    end)
end

TEST_FRAME([[
---@return { id: integer }
local function create() end
---@class KnownResult
local M = create()
return M.id
]], function (_, uri, scope)
    local value, complete = scope.vm:getMainReturn(uri)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(value), 'integer')
end)

for _, declaration in ipairs { 'local M', '---@type DeferredService\nlocal M', '---@type DeferredService?\nlocal M' } do
    local code = [[
---@generic T
---@param name `T`
---@return T
local function make(name) end
]] .. declaration .. '\n' .. [[
local function getClass() return M end
---@class DeferredService
M = make('DeferredService')
function M:setup()
    self.count = 1
end
---@return string
function M:report() return 'ok' end

---@param value DeferredService
local function use(value)
    return value:report(), value.count
end
return getClass(), use
]]
    TEST_FRAME(code, function (_, uri)
        for _, name in ipairs { 'value:report()', 'value.count' } do
            local pos = assert(code:find(name, 1, true)) + 6
            lt.assertEquals(#ls.feature.definition(uri, pos), 1, name)
        end
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            assert(d.code ~= 'type-undefined-field' and d.code ~= 'type-inject-field', d.code)
        end
    end)
end

for _, code in ipairs {
    'local M\n---@class Deferred\nM = {}\nM = {}\nM.other = 1',
    'local M\nif test then\n---@class Deferred\nM = {}\nend\nM.other = 1',
    'local M = {}\n---@class Deferred\nM = {}\nM.other = 1',
    'local M\n---@class Deferred\nM = {}\ndo local M = {}\nM.other = 1 end',
    'local M\nM.other = 1\n---@class Deferred\nM = {}',
    'local M\n---@class Deferred\nM = {}\n---@class Other\nM = {}\nM.other = 1',
} do
    local source = code .. '\n---@param v Deferred\nlocal function use(v) return v.other end'
    TEST_FRAME(source, function (_, uri)
        local pos = assert(source:find('v.other', 1, true)) + 2
        lt.assertEquals(#ls.feature.definition(uri, pos), 0, code)
    end)
end
