---@diagnostic disable: await-in-sync

TEST_FRAME('', function (_, caller, scope)
    scope:buildRoots({})
    local workspace = assert(scope.roots[1])
    local meta = assert(scope.roots[2])
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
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
    ---@async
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
    local function updateTarget(text)
        one:setServerText(text)
        assert(scope:awaitSnapshot(first))
    end
    local function updateCaller(text)
        assert(ls.file.get(caller)):setServerText(text)
        local ast = assert(scope:awaitSnapshot(caller))
        lt.assertEquals(ast.errors, {}, text)
        return ast
    end
    ---@async
    local function checkReturns(ast, expected, variadic)
        local statement = ast.first[ast.root]
        while statement and ast.kind[statement] ~= 'return' do
            statement = ast.next[statement]
        end
        local pack, complete = scope.vm:evaluateReturns(caller, ast.first[assert(statement)])
        assert(complete and pack)
        local actual = {}
        for i = 1, pack.n do
            actual[i] = ls.vm.viewValue(pack[i])
        end
        lt.assertEquals(actual, expected)
        lt.assertEquals(not not pack.variadic, not not variadic)
    end
    local direct = "return dofile('config/game.lua')"
    updateTarget('return 1, 2, nil, false')
    local call = updateCaller(direct)
    checkReturns(call, { '1', '2', 'nil', 'false' })
    updateTarget('return 1, 3, nil, false')
    local expected = { '1', '3', 'nil', 'false' }
    checkReturns(call, expected)
    checkReturns(updateCaller([[
---@generic T: Lua.FilePath
---@param path T
---@return ...Lua.FileReturns<T>
local function execute(path) end
return execute('config/game.lua')
]]), expected)
    checkReturns(updateCaller([[
---@generic T: Lua.FilePath
---@param path T
---@return Lua.FileReturn<T>
local function read(path) end
return read('config/game.lua')
]]), { '1' })
    local loaded = updateCaller([[
local chunk, err = loadfile('config/game.lua')
if not chunk then return err end
local successError = err
return chunk()
]])
    local errors = {}
    for id, kind in ipairs(loaded.kind) do
        if kind == 'read' and loaded.data[id] == 'err' then
            local value, complete = scope.vm:evaluate(caller, id)
            assert(complete)
            errors[#errors+1] = ls.vm.viewValue(value)
        end
    end
    lt.assertEquals(errors, { 'string', 'nil' })
    checkReturns(loaded, expected)
    updateTarget('return 1, 4, nil, false')
    checkReturns(loaded, { '1', '4', 'nil', 'false' })
    do
        local other <close> = ls.scope.create('file-path-other', test.rootUri / 'file-path-other')
        other:buildRoots({})
        assert(other:awaitSnapshot(tools.uri))
        assert(other:awaitSnapshot(basic.uri))
        local target = other.uri / 'config/game.lua'
        local source = other.uri / 'main.lua'
        local module <close> = ls.file.setServerText(target, 'return 1, 99')
        local main <close> = ls.file.setServerText(source, "local _, id = dofile('config/game.lua') return id")
        other.roots[1].uriSet[target] = true
        assert(other:awaitSnapshot(target))
        assert(other:awaitSnapshot(source))
        lt.assertEquals(other.vm:getMainReturn(source), 99)
        checkReturns(updateCaller(direct), { '1', '4', 'nil', 'false' })
    end
    updateTarget('local function pair() return 2, 3 end return 1, pair()')
    call = updateCaller(direct)
    checkReturns(call, { '1', '2', '3' })
    updateTarget('return 1, { id = 2 }')
    updateCaller("local _, item = dofile('config/game.lua') return item.id")
    lt.assertEquals(scope.vm:getMainReturn(caller), 2)
    updateTarget('if ... then return true, 1 end return false, 2')
    updateCaller("local ok, item = dofile('config/game.lua') if not ok then return end return item")
    lt.assertEquals(scope.vm:getMainReturn(caller), 1)
    updateTarget('return 1, ...')
    checkReturns(updateCaller(direct), { '1', 'any' }, true)
    updateTarget('return')
    checkReturns(updateCaller(direct), {})
    updateTarget('local x = 1')
    call = updateCaller(direct)
    checkReturns(call, {})
    updateTarget('return nil')
    checkReturns(call, { 'nil' })
    updateTarget(direct)
    checkReturns(call, { 'any' }, true)
    updateTarget('return 5, 6')
    checkReturns(call, { '5', '6' })
    local function loadedWith(args)
        return updateCaller("local chunk = loadfile('config/game.lua', " .. args .. ") if not chunk then return end return chunk()")
    end
    checkReturns(loadedWith("'t'"), { '5', '6' })
    checkReturns(loadedWith("'bt', nil"), { '5', '6' })
    checkReturns(loadedWith("'b'"), { 'any' }, true)
    checkReturns(updateCaller("return dofile('missing.lua')"), { 'any' }, true)
    checkReturns(updateCaller([[
---@type string
local path
return dofile(path)
]]), { 'any' }, true)
    checkReturns(updateCaller([[
---@type table
local env
local chunk = loadfile('config/game.lua', 't', env)
if not chunk then return end
return chunk()
]]), { 'any' }, true)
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
