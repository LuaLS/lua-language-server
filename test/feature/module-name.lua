local valueCache = require 'vm.value-cache'

TEST_FRAME('', function (_, _, scope)
    scope:buildRoots({})
    local root, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local packageFile <close> = test.openBuiltin(scope, meta.uri / 'package.lua')
    local basic <close> = test.openBuiltin(scope, meta.uri / 'basic.lua')
    local vm = scope.vm
    local uris = {}
    ---@async
    local function open(path, code)
        local uri = root.uri / path
        local file = ls.file.setServerText(uri, code)
        root.uriSet[uri] = true
        uris[#uris+1] = uri
        assert(scope:awaitSnapshot(uri))
        return file
    end
    local source = [[
local prefix = (...) .. '.'
return { Button = require(prefix .. 'Button'), id = ... }
]]
    local entry <close> = open('src/ui/init.lua', source)
    local left <close> = open('ui/Button.lua', 'return { left = 42 }')
    local right <close> = open('src/ui/Button.lua', "return { right = 'ok' }")
    local first = [[
local a = require 'ui'
return a.Button.left
]]
    local second = [[
---@generic T: Lua.ModName
---@param name T
---@return Lua.Module<T>
local function loadUI(name) end
local b = loadUI 'src.ui'
return b.Button.right
]]
    local a <close> = open('a.lua', first)
    local b <close> = open('b.lua', second)
    local plain <close> = open('plain.lua', "local m = dofile('src/ui/init.lua')\nreturn m.id")
    ---@async
    local function check(file, text, key, expected, target)
        local offset = assert(text:find('Button.', 1, true)) + #'Button'
        local result, complete = vm:getMainReturn(file.uri)
        assert(complete)
        lt.assertEquals(result, expected)
        local items = ls.feature.completion(file.uri, offset)
        lt.assertEquals(#items, 1)
        lt.assertEquals(items[1].label, key)
        lt.assertEquals(ls.feature.definition(file.uri, offset+1)[1]?.uri, target.uri)
    end
    ---@async
    local function unnamed()
        local result, ready = vm:getMainReturn(plain.uri)
        assert(ready)
        lt.assertEquals(ls.vm.viewValue(result), 'any')
        local prefix = assert(ls.feature.hover(entry.uri, 7))
        lt.assertEquals(prefix.items[1].label, 'local prefix: string')
    end
    unnamed()
    check(a, first, 'left', 42, left)
    check(b, second, 'right', 'ok', right)
    unnamed()
    vm:resetValues()
    do
        local guard <close> = valueCache.beginDiagnostic(vm)
        lt.assertEquals((vm:getMainReturn(b.uri)), 'ok')
        lt.assertEquals((vm:getMainReturn(a.uri)), 42)
    end
    check(b, second, 'right', 'ok', right)
    check(a, first, 'left', 42, left)
    unnamed()
    left:setServerText('return { left = 77 }')
    assert(scope:awaitSnapshot(left.uri))
    check(a, first, 'left', 77, left)
    check(b, second, 'right', 'ok', right)
    left:setServerText('return { left = 42 }')
    assert(scope:awaitSnapshot(left.uri))
    check(a, first, 'left', 42, left)
    left:setServerText('return { left = (...) }')
    assert(scope:awaitSnapshot(left.uri))
    check(a, first, 'left', 'ui.Button', left)
    check(b, second, 'right', 'ok', right)
    local annotated <close> = open('annotated.lua', [[
---@type Lua.Module<'ui'>
local ui
return ui.id
]])
    lt.assertEquals((vm:getMainReturn(annotated.uri)), 'ui')
    local loop <close> = open('cycle.lua', [[
local name = ...
return { inner = require(name), name = name }
]])
    local cycle <close> = open('cycle-user.lua', "local obj = require 'cycle'\nreturn obj.name")
    lt.assertEquals((vm:getMainReturn(cycle.uri)), 'cycle')
    unnamed()
    for _, uri in ipairs(uris) do
        vm:publish(uri, nil)
        root.uriSet[uri] = nil
    end
end, {
    ['Lua.runtime.path'] = { '?.lua', '?/init.lua', 'src/?/init.lua' },
    ['Lua.runtime.pathStrict'] = true,
})
