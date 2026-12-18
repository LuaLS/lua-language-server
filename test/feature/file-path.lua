---@diagnostic disable: await-in-sync

TEST_FRAME('', function (_, caller, scope)
    scope:buildRoots({})
    local workspace = assert(scope.roots[1])
    local meta = assert(scope.roots[2])
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools.lua')
    local basic <close> = test.openBuiltin(scope, meta.uri / 'basic.lua')
    local first = workspace.uri / 'z/config/game.lua'
    local second = workspace.uri / 'a/config/game.lua'
    local fallback = workspace.uri / 'config/game.lua'
    local function open(uri, number)
        local file = ls.file.setServerText(uri, 'return { id = ' .. number .. ' }')
        workspace.uriSet[uri] = true
        assert(scope:awaitSnapshot(uri))
        return file
    end
    local one <close> = open(first, 11)
    local two <close> = open(second, 22)
    local three <close> = open(fallback, 33)
    local function check(code, expected, id)
        local offset = assert(code:find('config/game.lua', 1, true)) + 9
        assert(ls.file.get(caller)):setServerText(code)
        assert(scope:awaitSnapshot(caller))
        local paths, targets = {}, {}
        for i, item in ipairs(scope:findFilesByPath('config/game.lua')) do
            paths[i] = item.uri
        end
        lt.assertEquals(paths, expected)
        for i, item in ipairs(ls.feature.definition(caller, offset)) do
            targets[i] = item.uri
        end
        lt.assertEquals(targets, expected)
        local hover = assert(ls.feature.hover(caller, offset))
        assert(hover.items[2].description:find(expected[1], 1, true))
        local count = 0
        for _, item in ipairs(ls.feature.completion(caller, offset)) do
            if item.label == 'config/game.lua' then
                lt.assertEquals(item.kind, ls.spec.CompletionItemKind.File)
                lt.assertEquals(item.detail, scope:getRelativePath(expected[1]))
                lt.assertEquals(item.textEdit?.newText, item.label)
                count = count + 1
            end
        end
        lt.assertEquals(count, 1)
        local value, complete = scope.vm:getMainReturn(caller)
        lt.assertEquals(complete, true)
        if id then
            lt.assertEquals(value, id)
        else
            lt.assertEquals(ls.vm.viewValue(value), 'function | nil')
        end
    end
    local code = "return dofile('config/game.lua').id"
    local all = { first, second, fallback }
    check(code, all, 11)
    check("return loadfile('config/game.lua')", all)
    check([[
---@param path Lua.FilePath
local function supports(path) return 77 end
return supports('config/game.lua')
]], all, 77)
    check([[
---@generic T: Lua.FilePath
---@param path T
---@return Lua.FileReturn<T>
local function read(path) end
return read('config/game.lua').id
]], all, 11)
    one:setServerText('return { id = 44 }')
    assert(scope:awaitSnapshot(first))
    lt.assertEquals(scope.vm:getMainReturn(caller), 44)
    check(code, all, 44)
    local function remove(uri)
        workspace.uriSet[uri] = nil
        scope.vm:publish(uri, nil)
        scope:invalidateVisiblePaths()
    end
    remove(first)
    check(code, { second, fallback }, 22)
    remove(second)
    check(code, { fallback }, 33)
    local shadow = "local function dofile(path) return 55 end\nreturn dofile('config/game.lua')"
    assert(ls.file.get(caller)):setServerText(shadow)
    assert(scope:awaitSnapshot(caller))
    lt.assertEquals(#ls.feature.definition(caller, #shadow - 6), 0)
    lt.assertEquals(scope.vm:getMainReturn(caller), 55)
    remove(fallback)
end, { ['Lua.workspace.dofileRoots'] = { 'z', 'a' } })
