TEST_FRAME([[
---@type Example
local item
return item.x, item.y, item.tag
]], function (_, uri, scope)
    scope:buildRoots({})
    local root = scope.roots[1]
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
        assert(diag.code ~= 'doc-field-no-class')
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
    for _, path in ipairs { builtin, factory, globals, source } do
        scope.vm:publish(path, nil)
    end
    scope.roots = {}
end)
