local imports = require 'feature.module-import'

TEST_FRAME('', function (_, uri, scope)
    scope:buildRoots({})
    local root = assert(scope.roots[1])
    ---@async
    local function open(path, text)
        local target = root.uri / path
        local file = ls.file.setServerText(target, text)
        root.uriSet[target] = true
        assert(scope:awaitSnapshot(target))
        return file
    end
    local module <close> = open('src/myclass.lua', [[
---@class Internal
local Other = {}
---@class MyClass
local M = {}
function M.run() end
return M
]])
    local first <close> = open('left/util.lua', 'return {}')
    local second <close> = open('right/util.lua', 'return function() end')
    local script <close> = open('launch.lua', 'print(1)')
    local packageFile <close> = open('bundle/init.lua', 'return {}')
    local caller = assert(ls.file.get(uri))
    local document = assert(scope:getDocument(uri))
    ---@async
    local function change(text)
        caller:setServerText(text)
        return assert(scope:awaitSnapshot(uri))
    end
    ---@async
    local function complete(text)
        change(text)
        ---@type table<string, CompletionItem>
        local items = {}
        for _, item in ipairs(ls.feature.completion(uri, #text)) do
            if item.kind == ls.spec.CompletionItemKind.Module then items[item.label] = item end
        end
        return items
    end
    ---@async
    local function fixes(text, name)
        local ast = change(text)
        local start = assert(text:find(name, 1, true)) - 1
        return imports.fixes(scope, document, ast, start, start + #name)
    end
    lt.assertEquals(complete('local x = MyCl'), {})
    local quick = fixes('MyClass.run()', 'MyClass')
    lt.assertEquals(#quick, 1)
    lt.assertEquals(quick[1].text, 'local MyClass = require("src.myclass")\n')
    lt.assertEquals(quick[1].offset, 0)
    lt.assertEquals(fixes('Internal.run()', 'Internal'), {})
    lt.assertEquals(fixes('launch()', 'launch'), {})
    lt.assertEquals(fixes('local MyClass = {}\nMyClass.run()', 'MyClass'), {})
    lt.assertEquals(fixes('local _ENV = {}\nMyClass.run()', 'MyClass'), {})
    lt.assertEquals(fixes('local m = require "src.myclass"\nMyClass.run()', 'MyClass'), {})
    lt.assertEquals(fixes('bundle.run()', 'bundle')[1].path, 'bundle')
    local choices = fixes('util.run()', 'util')
    lt.assertEquals(#choices, 2)
    lt.assertEquals(choices[1].path, 'left.util')
    lt.assertEquals(choices[2].path, 'right.util')
    scope.config:set(scope.uri, 'Lua.completion.autoRequire', true)
    local items = complete('local x = MyCl')
    local item = assert(items['MyClass (require "src.myclass")'])
    lt.assertEquals(item.filterText, 'MyClass')
    lt.assertEquals(item.textEdit, { start = 10, finish = 14, newText = 'MyClass' })
    lt.assertEquals(item.additionalTextEdits, { { start = 0, finish = 0, newText = quick[1].text } })
    assert(items['myclass (require "src.myclass")'])
    local head = assert(complete('MyCl')['MyClass (require "src.myclass")'])
    lt.assertEquals(head.textEdit?.newText, quick[1].text .. 'MyClass')
    lt.assertEquals(head.additionalTextEdits, nil)
    lt.assertEquals(complete('local x = obj.MyCl'), {})
    lt.assertEquals(complete('-- MyCl'), {})
    lt.assertEquals(complete('local MyCl'), {})
    lt.assertEquals(complete('local x = "MyCl'), {})
    lt.assertEquals(complete('local x = Intern'), {})
    lt.assertEquals(complete('local x = launch'), {})
    lt.assertEquals(complete('local MyClass = {}\nlocal x = MyCl')['MyClass (require "src.myclass")'], nil)
    scope.config:set(scope.uri, 'Lua.completion.requireFunction', 'import')
    local header = '#!/usr/bin/lua\r\nlocal a = import("a")\r\nlocal b = import("b") -- b\r\n'
    local picked = assert(complete(header .. 'local x = MyCl')['MyClass (import "src.myclass")'])
    local edit = assert(picked.additionalTextEdits?[1])
    lt.assertEquals(edit.start, #header)
    lt.assertEquals(edit.newText, 'local MyClass = import("src.myclass")\r\n')
    local fix = fixes(header .. 'MyClass.run()', 'MyClass')[1]
    lt.assertEquals(fix.offset, #header)
    lt.assertEquals(fix.text, edit.newText)
    local offset, text = ls.feature.edits.import(scope, document, { name = 'MyClass', target = module.uri })
    lt.assertEquals(offset, #header)
    lt.assertEquals(text, edit.newText)
    lt.assertEquals(fixes("local a = import 'a';\nMyClass.run()", 'MyClass')[1].text, "local MyClass = import 'src.myclass';\n")
    lt.assertEquals(fixes('#!/usr/bin/lua\nMyClass.run()', 'MyClass')[1].offset, 15)
    local loader = 'local import = getLoader()\n'
    lt.assertEquals(fixes(loader .. 'MyClass.run()', 'MyClass')[1].offset, #loader)
    lt.assertEquals(fixes('local a = import("a") --[[\ncomment\n]]\nMyClass.run()', 'MyClass')[1].offset, 0)
    lt.assertEquals(fixes('local function f(import)\nMyClass.run()\nend', 'MyClass'), {})
    scope.config:set(scope.uri, 'Lua.completion.requireFunction', 'load()')
    lt.assertEquals(fixes('MyClass.run()', 'MyClass'), {})
    scope.config:set(scope.uri, 'Lua.completion.requireFunction', 'app.load')
    scope.config:set(scope.uri, 'Lua.completion.requireSeparator', '/')
    lt.assertEquals(fixes('MyClass.run()', 'MyClass')[1].text, 'local MyClass = app.load("src/myclass")\n')
    module:setServerText('---@class Updated\nlocal M = {}\nreturn M')
    assert(scope:awaitSnapshot(module.uri))
    lt.assertEquals(fixes('MyClass.run()', 'MyClass'), {})
    lt.assertEquals(#fixes('Updated.run()', 'Updated'), 1)
    for _, file in ipairs { module, first, second, script, packageFile } do
        root.uriSet[file.uri] = nil
        scope.vm:publish(file.uri, nil)
    end
    scope:invalidateVisiblePaths()
end, {
    ['Lua.completion.autoRequire'] = false,
    ['Lua.completion.requireFunction'] = 'require',
    ['Lua.completion.requireSeparator'] = '.',
})
