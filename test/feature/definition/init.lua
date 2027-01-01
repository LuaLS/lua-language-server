---@diagnostic disable: await-in-sync

local function founded(targets, results)
    if #targets ~= #results then
        return false
    end
    for _, target in ipairs(targets) do
        for _, result in ipairs(results) do
            if target[1] == result[1] and target[2] == result[2] then
                goto NEXT
            end
        end
        do return false end
        ::NEXT::
    end
    return true
end

---@param script string
---@return nil
---@return string? errorMessage
function TEST_DEF(script)
    local ranges, catched = TEST_FRAME(script, function (catched, uri)
        local results = ls.feature.definition(uri, catched['?'][1][1])

        local ranges = ls.util.map(results, function (v, k)
            return v.range
        end)

        return ranges
    end)
    if type(catched) == 'string' then
        return nil, catched
    end
    if not founded(catched['!'], ranges) then
        print('FAILED TEST_DEF:')
        print(script)
        print('Expected:', #catched['!'], 'got:', #(ranges or {}))
        ---@type string?
        local lastCode = rawget(_G, 'LAST_CODE')
        if type(lastCode) == 'string' then
            ls.fs.write(ls.env.ROOT_URI / 'tmp' / 'LAST_CODE', lastCode)
        end
        assert(false)
    end
end

test.require 'test.feature.definition.local'
test.require 'test.feature.definition.set'
test.require 'test.feature.definition.field'
test.require 'test.feature.definition.arg'
test.require 'test.feature.definition.function'
test.require 'test.feature.definition.table'
test.require 'test.feature.definition.method'
test.require 'test.feature.definition.label'
test.require 'test.feature.definition.special'
test.require 'test.feature.definition.bug'
test.require 'test.feature.definition.types'
test.require 'test.feature.definition.record-alias'
test.require 'test.feature.definition.open-table'
test.require 'test.feature.definition.global-table'
test.require 'test.feature.definition.returned-table'
test.require 'test.feature.definition.builtin-tools'

TEST_FRAME([=[
--[[@@@hover meta_bad-id]]
---@diagnostic disable: unused-local, <?meta_bad-id?>
]=], function (marks, uri, scope)
    local source = scope.uri / 'rules.lua'
    local prefix = '--[[@@@diagnostic '
    local file <close> = ls.file.setServerText(source, prefix .. 'meta_bad-id(unavailable())]]')
    assert(scope:awaitSnapshot(source))
    local origin = marks['?'][1]
    local offset = origin[1] + 5
    local targets = ls.feature.definition(uri, offset)
    lt.assertEquals(#targets, 1)
    lt.assertEquals(targets[1].uri, source)
    lt.assertEquals(targets[1].range, { #prefix, #prefix + #'meta_bad-id' })
    lt.assertEquals(targets[1].originUri, uri)
    lt.assertEquals(targets[1].originRange, { origin[1], origin[2] })
    scope.vm:publish(source, nil)
    lt.assertEquals(#ls.feature.definition(uri, offset), 0)
end)

TEST_FRAME('print(<?Channel?>.<?send?>)', function (marks, uri, scope)
    local first = scope.uri / 'channel-a.lua'
    local second = scope.uri / 'channel-b.lua'
    local a <close> = ls.file.setServerText(first, [[
---@class Output
---@field send fun()
---@type Output
---@diagnostic disable-next-line: lowercase-global
Channel = make()
]])
    local b <close> = ls.file.setServerText(second, '---@type Output\nChannel = other()')
    assert(scope:awaitSnapshot(first))
    assert(scope:awaitSnapshot(second))
    ---@async
    local function label(index)
        return assert(ls.feature.hover(uri, marks['?'][index][1])).items[1].label
    end
    lt.assertEquals(label(1), 'global Channel: Output')
    lt.assertEquals(label(2), 'global Channel.send: function')
    lt.assertEquals(#ls.feature.definition(uri, marks['?'][1][1]), 2)
    lt.assertEquals(#ls.feature.definition(uri, marks['?'][2][1]), 1)
    b:setServerText('---@type string\nChannel = other()')
    assert(scope:awaitSnapshot(second))
    lt.assertEquals(label(1), 'global Channel: any')
    scope.vm:publish(first, nil)
    scope.vm:publish(second, nil)
end)

-- 全局根、成员和表内键分别导航到自己的写入，互不借用位置。
TEST_FRAME([[
print(<?App?>.<?config?>.<?enabled?>)
App.<?run?>()
App.service:<?start?>()
local App = { config = { enabled = 42 } }
print(App.config.<?enabled?>)
]], function (marks, uri, scope)
    local root = scope.uri / 'application.lua'
    local part = scope.uri / 'config.lua'
    local rootText = [[
---@class Registry
App = {}
App.unresolved = unknownCall()
function App.config.reload() end
]]
    local partText = [[
---@class Configuration
App.config = {
    ---@type boolean
    enabled = true,
}
function App.run() end
---@class Service
local Service = {}
function Service:start() end
---@return Service
local function create() end
App.service = create()
]]
    local rootFile <close> = ls.file.setServerText(root, rootText)
    local partFile <close> = ls.file.setServerText(part, partText)
    assert(scope:awaitSnapshot(root))
    assert(scope:awaitSnapshot(part))
    ---@async
    local function check(index, source, text, token, label)
        local offset = marks['?'][index][1]
        local definitions = ls.feature.definition(uri, offset)
        lt.assertEquals(#definitions, 1, token)
        lt.assertEquals(definitions[1].uri, source, token)
        local start, finish = text:find(token, 1, true)
        lt.assertEquals(definitions[1].range, { start - 1, finish }, token)
        local hover = assert(ls.feature.hover(uri, offset))
        lt.assertEquals(hover.items[1].label, label, token)
    end
    local declaration = ls.feature.definition(root, assert(rootText:find('App', 1, true)))
    lt.assertEquals(#declaration, 1)
    lt.assertEquals(declaration[1].uri, root)
    local preview = assert(ls.feature.hover(uri, marks['?'][2][1]))
    assert(preview.items[2].label:find('enabled: boolean', 1, true))
    assert(preview.items[2].label:find('reload: function', 1, true))
    local declared = assert(ls.feature.hover(root, assert(rootText:find('App', 1, true))))
    assert(declared.items[2].label:find('config: Configuration', 1, true))
    assert(declared.items[2].label:find('unresolved: any', 1, true))
    check(1, root, rootText, 'App', 'global App: Registry')
    check(2, part, partText, 'config', 'global App.config: Configuration')
    check(3, part, partText, 'enabled', 'global App.config.enabled: boolean')
    check(4, part, partText, 'run', 'global App.run: function')
    check(5, part, partText, 'start', '(method) App.service.start: function')
    local localOffset = marks['?'][6][1]
    lt.assertEquals(assert(ls.feature.hover(uri, localOffset)).items[1].label, '(field) App.config.enabled: 42')
    lt.assertEquals(ls.feature.definition(uri, localOffset)[1].uri, uri)
    partFile:setServerText(partText .. '\nApp.config = { enabled = 3 }')
    assert(scope:awaitSnapshot(part))
    local newField = ls.feature.definition(uri, marks['?'][3][1])
    lt.assertEquals(#newField, 1)
    lt.assertEquals(newField[1].range[1], #partText + #'\nApp.config = { ')
    scope.vm:publish(root, nil)
    scope.vm:publish(part, nil)
end)

TEST_FRAME([[
---@class Person
local Person = {}
---@param other Person
function Person.read(other)
    return other.<?name?>, other.<?age?>
end
]], function (marks, uri, scope)
    local source = scope.uri / 'constructor.lua'
    local text = [[
local function create()
    ---@class Person
    local self = { name = 'Alice', ['age'] = 12 }
    return self
end
---@type Person
local extra = { unrelated = true }
return create
]]
    local file <close> = ls.file.setServerText(source, text)
    assert(scope:awaitSnapshot(source))
    local offset = marks['?'][1][1]
    local view = assert(ls.feature.hover(uri, offset))
    lt.assertEquals(view.items[1].label, "(field) other.name: 'Alice'")
    for i, key in ipairs { 'name', "'age'" } do
        local targets = ls.feature.definition(uri, marks['?'][i][1])
        lt.assertEquals(#targets, 1)
        lt.assertEquals(targets[1].uri, source)
        lt.assertEquals(targets[1].range[1], assert(text:find(key, 1, true)) - 1)
    end
    local names = {}
    for _, item in ipairs(ls.feature.completion(uri, offset)) do
        names[item.label] = true
    end
    assert(names.name and names.age and not names.unrelated)
    for _, diagnostic in ipairs(ls.feature.diagnostic(uri)) do
        assert(diagnostic.code ~= 'type-undefined-field')
    end
    file:setServerText('---@class Person\nlocal second = { name = "Bob" }\n' .. text)
    assert(scope:awaitSnapshot(source))
    lt.assertEquals(#ls.feature.definition(uri, offset), 2)
    file:setServerText((text:gsub('name = ', 'title = ')))
    assert(scope:awaitSnapshot(source))
    lt.assertEquals(#ls.feature.definition(uri, offset), 0)
    scope.vm:publish(source, nil)
end)

-- 标准库 require 读取类绑定的导出契约，保留额外成员及其定义。
TEST_FRAME('', function (_, uri, scope)
    scope:buildRoots({})
    local root, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local packageUri = meta.uri / 'package.lua'
    local library <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    assert(scope:awaitSnapshot(packageUri))
    local source = root.uri / 'contract.lua'
    local caller = uri
    root.uriSet[source] = true
    root.uriSet[caller] = true
    local file <close> = ls.file.setServerText(source, '')
    local user <close> = ls.file.setServerText(caller, '')
    local prefix = [[
---@class ExportContract
---@field x integer
local t = { extra = 8 }
local alias = t
]]
    ---@async
    local function check(body, expression, expected, header)
        file:setServerText((header or prefix) .. body)
        local code = "local result = require 'contract'\nreturn " .. expression
        user:setServerText(code)
        assert(scope:awaitSnapshot(source))
        assert(scope:awaitSnapshot(caller))
        local value, complete = scope.vm:getMainReturn(caller)
        lt.assertEquals(complete, true, body)
        value, complete = ls.vm.expandAliases(value)
        lt.assertEquals(complete, true, body)
        lt.assertEquals(ls.vm.viewValue(value), expected, body)
        return code
    end
    local factory = [[
---@type any
local factory
---@class FactoryExport
local api = factory('FactoryExport')
]]
    check('return api', 'result', 'FactoryExport', factory)
    lt.assertEquals(ls.vm.viewValue(scope.vm:getFileReturns(source)), '[FactoryExport]')
    local call = check([[
---@return integer
function api.version() end
return api]], 'result.version()', 'integer', factory)
    local methods = ls.feature.definition(caller, assert(call:find('version', 1, true)))
    lt.assertEquals(#methods, 1)
    lt.assertEquals(methods[1].uri, source)
    check('api = { x = 2 }\nreturn api', 'result.x', '2', factory)
    local conditional = [[
local api = {}
if fast then api.token = 'x' else api.token = 'y' end
local codec = {}
if fast then codec.mode = 1 end
api.codec = codec
]]
    local result = check('codec.version = 1\nreturn api', 'result.codec.version', '1', conditional)
    local locations = ls.feature.definition(caller, assert(result:find('version', 1, true)))
    lt.assertEquals(#locations, 1)
    lt.assertEquals(locations[1].uri, source)
    file:setServerText(conditional .. 'codec.version = 2\nreturn api')
    assert(scope:awaitSnapshot(source))
    local updated, complete = scope.vm:getMainReturn(caller)
    lt.assertEquals(complete, true)
    lt.assertEquals(ls.vm.viewValue(updated), '2')
    check('return api', 'result.codec.mode', '1 | nil', conditional)
    check('if fast then t.flag = true end\nreturn t', 'result.extra', '8')
    check('if fast then t.x = 1 end\nreturn t', 'result.x', 'integer')
    check('local cfg = {}\nif fast then cfg.flag = true end\nt.cfg = cfg\nreturn t', 'result.cfg.flag', 'true | nil')
    check('return t.x', 'result', 'integer')
    check('t.x = nil\nreturn t.x', 'result', 'integer')
    check('t.x = 3\nreturn alias.x', 'result', 'integer')
    check('return t', 'result', 'ExportContract')
    ---@async
    local function hover(code, name)
        user:setServerText(code)
        assert(scope:awaitSnapshot(caller))
        return assert(ls.feature.hover(caller, assert(code:find(name, 1, true)))).items
    end
    local localView = hover("local api = require 'contract'", 'api')
    lt.assertEquals(localView[1].label, 'local api: ExportContract')
    assert(localView[2].label:find('(class) ExportContract', 1, true))
    file:setServerText(prefix .. [[
function t.start() end
---@private
function t.hidden() end
t.pending = unknown()
return t
]])
    assert(scope:awaitSnapshot(source))
    local fieldView = hover("App = {}\nApp.api = require 'contract'\nreturn App.api.x", 'api.x')
    lt.assertEquals(fieldView[1].label, 'global App.api: ExportContract')
    assert(fieldView[2].label:find('x: integer', 1, true))
    assert(fieldView[2].label:find('start: function', 1, true))
    assert(fieldView[2].label:find('pending: any', 1, true))
    assert(not fieldView[2].label:find('hidden', 1, true))
    ---@async
    ---@param code string
    ---@return table<string, CompletionItem>
    local function fields(code)
        user:setServerText(code)
        assert(scope:awaitSnapshot(caller))
        local items = {}
        for _, item in ipairs(ls.feature.completion(caller, #code, { deferMetadata = true })) do
            items[item.label] = item
        end
        return items
    end
    local rootCode = "---@class AppRoot\nApp = {}\nApp.api = require 'contract'\nApp.absent = require 'missing_module'\n"
    local function label(item)
        return require 'feature.completion.metadata'.labelDescription(item.metadata)
    end
    lt.assertEquals(label(fields(rootCode .. 'return Ap').App), 'AppRoot')
    local members = fields(rootCode .. 'return App.a')
    lt.assertEquals(label(members.api), 'ExportContract')
    lt.assertEquals(label(members.absent), 'any')
    local rootView = hover(rootCode .. 'return App', 'App =')
    assert(rootView[2].label:find('absent: any', 1, true), rootView[2].label)
    assert(rootView[2].label:find('api: ExportContract', 1, true), rootView[2].label)
    local signature = hover("local api = require 'contract'", 'require')
    assert(signature[2].label:find("function require(modname: 'contract')", 1, true), signature[2].label)
    assert(signature[2].label:find('-> ExportContract', 1, true), signature[2].label)
    assert(signature[2].label:find('loaderdata: unknown | nil', 1, true), signature[2].label)
    local wrapped = [[
local old = require
---@type $old
require = function (name)
    local value, path = old(name)
    return value, path
end
local api = require('contract')
return api
]]
    local call = assert(wrapped:find("require('contract')", 1, true))
    local wrappedView = hover(wrapped, "require('contract')")
    lt.assertEquals(wrappedView[2].label, signature[2].label)
    local help = assert(ls.feature.calls.help(scope, caller, assert(scope.vm.files[caller]), wrapped, call + 8))
    lt.assertEquals(help.signatures[1].label, signature[2].label)
    local foundWrapper = false
    for _, target in ipairs(ls.feature.definition(caller, call)) do
        if target.uri == caller and target.range[1] == assert(wrapped:find('require =', 1, true)) - 1 then
            foundWrapper = true
        end
    end
    assert(foundWrapper)
    lt.assertEquals(hover(wrapped, 'api')[1].label, 'local api: ExportContract')
    local loader = "local _, data = require 'contract'\nreturn data.path"
    lt.assertEquals(hover(loader, 'data.path')[1].label, 'local data: unknown | nil')
    user:setClientText(loader, 1)
    local checked = false
    for _, diagnostic in ipairs(ls.feature.diagnostic(caller)) do
        if diagnostic.code == 'type-need-check-nil' then
            lt.assertEquals(diagnostic.start, assert(loader:find('data.path', 1, true)) - 1)
            checked = true
        end
    end
    user:removeByClient()
    assert(checked)
    local reference = hover("local loader = require", 'require')
    assert(reference[2].label:find('Lua.Module<T>', 1, true))
    local unresolved = hover("local api = require 'missing_module'", 'require')
    assert(unresolved[2].label:find('-> any', 1, true), unresolved[2].label)
    local missingCode = "local api = require 'missing_module'"
    local missing = hover(missingCode, 'api')
    lt.assertEquals(missing[1].label, 'local api: any')
    local targets = ls.feature.typeDefinition(caller, assert(missingCode:find('api', 1, true)))
    lt.assertEquals(#targets, 1)
    lt.assertEquals(targets[1].uri, meta.uri / 'tools-lua.lua')
    lt.assertEquals(hover(rootCode .. 'return App.absent', 'absent')[1].label, 'global App.absent: any')
    local codeWithoutExport = "local api = require 'contract'"
    file:setServerText(prefix)
    assert(scope:awaitSnapshot(source))
    lt.assertEquals(hover(codeWithoutExport, 'api')[1].label, 'local api: any')
    file:setServerText(prefix .. 'return t')
    assert(scope:awaitSnapshot(source))
    lt.assertEquals(hover(codeWithoutExport, 'api')[1].label, 'local api: ExportContract')
    check('return alias', 'result.x', 'integer')
    check('t.x = 3\nreturn t', 'result.x', 'integer')
    check('t.x = nil\nreturn t', 'result.x', 'integer')
    check('t = {}\nreturn alias', 'result.x', 'integer')
    check('t.extra = 9\nreturn t', 'result.extra', '9')
    local code = check('return t', 'result.extra', '8')
    local refs = ls.feature.definition(caller, assert(code:find('extra', 1, true)))
    lt.assertEquals(#refs, 1)
    lt.assertEquals(refs[1].uri, source)
    check('t = { x = 7 }\nreturn t.x', 'result', '7')
    check('t = { x = 7 }\nreturn t', 'result.x', '7')
    -- 同一导出类在另一文件扩展的方法应与具名类型共享定义。
    local extension = root.uri / 'extension.lua'
    root.uriSet[extension] = true
    local extensionText = [[
---@class ExportContract
local api = require 'contract'
function api.run() return 42 end
]]
    local part <close> = ls.file.setServerText(extension, extensionText)
    assert(scope:awaitSnapshot(extension))
    code = check('return t', 'result.run()', '42')
    refs = ls.feature.definition(caller, assert(code:find('run', 1, true)))
    lt.assertEquals(#refs, 1)
    lt.assertEquals(refs[1].uri, extension)
    lt.assertEquals(refs[1].range[1], assert(extensionText:find('run', 1, true)) - 1)
    scope.vm:publish(extension, nil)

    -- 多个入口加载同一个类，其中一个入口又写入字段。导航仍能恢复共同的类。
    local first, second = root.uri / 'entry1.lua', root.uri / 'entry2.lua'
    local setup = "---@diagnostic disable-next-line: lowercase-global\nsharedApi = require 'contract'"
    local a <close> = ls.file.setServerText(first, setup .. '\nsharedApi.x = 1')
    local b <close> = ls.file.setServerText(second, setup)
    assert(scope:awaitSnapshot(first))
    assert(scope:awaitSnapshot(second))
    local view = hover('sharedApi.', 'sharedApi')
    lt.assertEquals(view[1].label, 'global sharedApi: ExportContract')
    local fields = ls.feature.completion(caller, #'sharedApi.')
    local found = false
    for _, item in ipairs(fields) do
        if item.label == 'x' then
            found = true
        end
    end
    assert(found)
    b:setServerText('sharedApi = unknown()')
    assert(scope:awaitSnapshot(second))
    lt.assertEquals(hover('sharedApi.', 'sharedApi')[1].label, 'global sharedApi: any')
    for _, path in ipairs { packageUri, source, caller, first, second } do
        scope.vm:publish(path, nil)
    end
end)

TEST_FRAME([=[
--[[@@@ alias Module<T>
return moduleReturn(args.T)
]]
---@generic T: string
---@param name T
---@return Module<T>
function require(name) end

---@generic T: string
---@param name T
---@return Module<T>
function import(name) end
]=], function (_, _, scope)
    local vm = scope.vm

    local left = scope.uri / 'left' / 'sample.lua'
    local right = scope.uri / 'right' / 'sample.lua'
    local leftCaller = scope.uri / 'left' / 'caller.lua'
    local rightCaller = scope.uri / 'right' / 'caller.lua'
    local root = New 'Scope.Root' (scope, 'workspace', scope.uri, scope.fs, scope.config)
    scope.roots[#scope.roots+1] = root
    root.uriSet[left] = true
    root.uriSet[right] = true

    local leftFile <close> = ls.file.setServerText(left, 'return { x = 1 }')
    local rightFile <close> = ls.file.setServerText(right, 'return { x = 2 }')
    local code = [[
local t = import 'sample'
return t.x, t.missing
]]
    local leftCall <close> = ls.file.setServerText(leftCaller, code)
    local rightCode = code:gsub('import', 'require')
    local rightCall <close> = ls.file.setServerText(rightCaller, rightCode)
    for _, uri in ipairs { left, right, leftCaller, rightCaller } do
        assert(scope:awaitSnapshot(uri))
    end

    ---@async
    local function check(caller, target, start)
        local text = assert(scope:getDocument(caller)).text
        local offset = assert(text:find('t.x', 1, true)) + 1
        local results = ls.feature.definition(caller, offset)
        lt.assertEquals(#results, target and 1 or 0)
        if target and start then
            lt.assertEquals(results[1].uri, target)
            lt.assertEquals(results[1].range, { start, start + 1 })
        end
    end
    check(leftCaller, left, 9)
    check(rightCaller, right, 9)
    local leftAnnotation = scope.uri / 'left' / 'annotation.lua'
    local rightAnnotation = scope.uri / 'right' / 'annotation.lua'
    local directCode = [[
---@type Module<'sample'>
local t
return t.x
]]
    local leftDirect <close> = ls.file.setServerText(leftAnnotation, directCode)
    local rightDirect <close> = ls.file.setServerText(rightAnnotation, directCode)
    assert(scope:awaitSnapshot(leftAnnotation))
    assert(scope:awaitSnapshot(rightAnnotation))
    check(leftAnnotation, left, 9)
    check(rightAnnotation, right, 9)
    lt.assertEquals(vm:getMainReturn(leftAnnotation), 1)
    lt.assertEquals(vm:getMainReturn(rightAnnotation), 2)
    local fields = ls.feature.completion(leftAnnotation, assert(directCode:find('t.x', 1, true)) + 1)
    local found = false
    for _, item in ipairs(fields) do
        if item.label == 'x' then found = true end
    end
    assert(found)
    local missing = assert(code:find('t.missing', 1, true)) + 1
    lt.assertEquals(#ls.feature.definition(leftCaller, missing), 0)

    leftFile:setServerText('\nreturn { x = 3 }')
    check(leftCaller)
    assert(scope:awaitSnapshot(left))
    check(leftCaller, left, 10)
    check(leftAnnotation, left, 10)
    lt.assertEquals(vm:getMainReturn(leftAnnotation), 3)
    lt.assertEquals(vm:getMainReturn(rightAnnotation), 2)
    leftFile:setServerText("return import 'sample'")
    rightFile:setServerText("return import 'sample'")
    assert(scope:awaitSnapshot(left))
    assert(scope:awaitSnapshot(right))
    check(leftCaller)
    check(leftAnnotation)
    rightFile:setServerText('return { x = 2 }')
    assert(scope:awaitSnapshot(right))
    vm:publish(left, nil)
    check(leftCaller)
    check(rightCaller, right, 9)

    rightCall:setServerText('local function require() end\n' .. rightCode)
    assert(scope:awaitSnapshot(rightCaller))
    check(rightCaller)

    for _, uri in ipairs { right, leftCaller, rightCaller, leftAnnotation, rightAnnotation } do
        vm:publish(uri, nil)
    end
    table.remove(scope.roots)
end)

TEST_FRAME('', function (_, _, scope)
    scope:buildRoots({})
    local workspace, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local packageUri = meta.uri / 'package.lua'
    local packageText = assert(ls.afs.read(packageUri))
    local packageFile <close> = ls.file.setServerText(packageUri, packageText)
    assert(scope:awaitSnapshot(packageUri))

    local caller = workspace.uri / 'sample.lua'
    local target = workspace.uri / 'sample' / 'init.lua'
    local callerCode = [[
local m = require 'sample'
return m.x
]]
    local callerFile <close> = ls.file.setServerText(caller, callerCode)
    workspace.uriSet[caller] = true
    assert(scope:awaitSnapshot(caller))
    local offset = assert(callerCode:find('m.x', 1, true)) + 1
    lt.assertEquals(#ls.feature.definition(caller, offset), 0)

    local targetFile <close> = ls.file.setServerText(target, 'return { x = 42 }')
    workspace.uriSet[target] = true
    assert(scope:awaitSnapshot(target))
    local results = ls.feature.definition(caller, offset)
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].uri, target)
    lt.assertEquals(results[1].range, { 9, 10 })
    local value, complete = scope.vm:getMainReturn(caller)
    lt.assertEquals(complete, true)
    lt.assertEquals(value, 42)
    local loader = workspace.uri / 'loader.lua'
    local loaderCode = [[
---@generic T: Lua.ModName
---@param name T
---@return Lua.Module<T>
function lazyrequire(name) end
]]
    local loaderFile <close> = ls.file.setServerText(loader, loaderCode)
    assert(scope:awaitSnapshot(loader))
    ---@async
    local function checkLoader(code, uri, file, expectedTarget, expectedValue)
        file:setServerText(code)
        assert(scope:awaitSnapshot(uri))
        local path = assert(code:find("'sample'", 1, true)) + 2
        lt.assertEquals(ls.feature.definition(uri, path)[1]?.uri, expectedTarget)
        lt.assertEquals(ls.feature.hover(uri, path)?.items[2]?.label, '模块')
        lt.assertEquals(ls.feature.completion(uri, path)[1]?.kind, ls.spec.CompletionItemKind.Module)
        local result, resolved = scope.vm:getMainReturn(uri)
        lt.assertEquals(resolved, true)
        lt.assertEquals(result, expectedValue)
    end
    do
        local code = [[
local prefix = (...) .. '.'
---@cast prefix 'sample.'
local module = lazyrequire(prefix .. 'init')
return module.x
]]
        callerFile:setServerText(code)
        assert(scope:awaitSnapshot(caller))
        local field = assert(code:find('module.x', 1, true)) + #'module.'
        lt.assertEquals(ls.feature.definition(caller, field)[1]?.uri, target)
        local result, resolved = scope.vm:getMainReturn(caller)
        lt.assertEquals(resolved, true)
        lt.assertEquals(result, 42)
    end
    local customCode = callerCode:gsub('require', 'lazyrequire')
    checkLoader(customCode, caller, callerFile, target, 42)
    local nested = workspace.uri / 'other' / 'caller.lua'
    local nestedTarget = workspace.uri / 'other' / 'sample.lua'
    local nestedCall <close> = ls.file.setServerText(nested, '')
    local nestedFile <close> = ls.file.setServerText(nestedTarget, 'return { x = 99 }')
    workspace.uriSet[nested] = true
    workspace.uriSet[nestedTarget] = true
    assert(scope:awaitSnapshot(nestedTarget))
    checkLoader(customCode, nested, nestedCall, nestedTarget, 99)
    for _, uri in ipairs { nested, nestedTarget } do
        workspace.uriSet[uri] = nil
        scope.vm:publish(uri, nil)
    end
    loaderFile:setServerText('---@alias Lua.ModName integer\n---@alias Lua.Module<T> boolean\n' .. loaderCode)
    assert(scope:awaitSnapshot(loader))
    ---@async
    local function typeSource(name)
        local text = assert(scope:getDocument(loader)).text
        local start = assert(text:find('generic', 1, true))
        local places = ls.feature.definition(loader, assert(text:find(name, start, true)))
        lt.assertEquals(#places, 1)
        return places[1].uri
    end
    lt.assertEquals(typeSource('Lua.ModName'), loader)
    local document = assert(scope:getDocument(loader))
    local selected = assert(ls.feature.rename.target(scope, assert(document.ast), document.text, assert(document.text:find('Lua.ModName', 1, true))))
    local edits = assert(ls.feature.rename.locations(scope, loader, selected, 'ProjectName', ls.task.create()))
    lt.assertEquals(#edits, 2)
    local qualified = assert(ls.feature.rename.locations(scope, loader, selected, 'Project.ModName', ls.task.create()))
    lt.assertEquals(qualified, edits)
    for _, edit in ipairs(edits) do
        lt.assertEquals(edit.uri, loader)
    end
    checkLoader(callerCode, caller, callerFile, target, 42)
    loaderFile:setServerText(loaderCode)
    assert(scope:awaitSnapshot(loader))
    lt.assertEquals(typeSource('Lua.ModName'), tools.uri)
    lt.assertEquals(typeSource('Lua.Module'), tools.uri)

    loaderFile:setServerText([[
---@generic T: Lua.RequireName
---@param name T
---@return Lua.Module<T>
function lazyrequire(name) end

---@param name Lua.ModName
---@return false
function findOnly(name) end
]])
    assert(scope:awaitSnapshot(loader))
    lt.assertEquals(typeSource('Lua.RequireName'), packageUri)
    lt.assertEquals(typeSource('Lua.ModName'), tools.uri)
    local constraint = assert(packageText:find('generic T: Lua.RequireName', 1, true)) + #'generic T: '
    local declaration = ls.feature.definition(packageUri, constraint)
    lt.assertEquals(#declaration, 1)
    lt.assertEquals(declaration[1].uri, packageUri)
    lt.assertEquals(declaration[1].range[1], assert(packageText:find('Lua.RequireName', 1, true)) - 1)
    checkLoader(customCode, caller, callerFile, target, 42)
    checkLoader("return findOnly 'sample'", caller, callerFile, target, false)
    checkLoader(callerCode, caller, callerFile, target, 42)
    scope.vm:publish(loader, nil)

    local alternate = workspace.uri / 'other' / 'sample' / 'init.lua'
    local alternateFile <close> = ls.file.setServerText(alternate, 'return { x = 99 }')
    workspace.uriSet[alternate] = true
    assert(scope:awaitSnapshot(alternate))
    scope.config:set(caller, 'Lua.runtime.pathStrict', false)
    local moduleOffset = assert(callerCode:find("'sample'", 1, true)) + 2
    results = ls.feature.definition(caller, moduleOffset)
    lt.assertEquals(#results, 2)
    lt.assertEquals(results[1].uri, target)
    lt.assertEquals(results[2].uri, alternate)
    local hover = assert(ls.feature.hover(caller, moduleOffset))
    local line = '* [{}]({}) （搜索路径：`?/init.lua`）'
    local description = (line % { 'sample/init.lua', target }) .. '\n'
                     .. (line % { 'other/sample/init.lua', alternate })
    lt.assertEquals(hover.items, {
        { label = '6 个字节' },
        { label = '模块', description = description },
    })
    assert(hover.value:find(description, 1, true))
    local items = ls.feature.completion(caller, moduleOffset)
    lt.assertEquals(items[1].label, 'sample')
    lt.assertEquals(items[1].kind, ls.spec.CompletionItemKind.Module)
    lt.assertEquals(items[1].detail, 'sample/init.lua')
    lt.assertEquals(items[1].documentation, {
        kind = 'markdown',
        value = line % { 'sample/init.lua', target },
    })
    for _, result in ipairs(results) do
        lt.assertEquals(result.range, { 0, 0 })
        lt.assertEquals(result.originUri, caller)
    end
    value, complete = scope.vm:getMainReturn(caller)
    lt.assertEquals(complete, true)
    lt.assertEquals(value, 42)
    workspace.uriSet[alternate] = nil
    scope.vm:publish(alternate, nil)
    scope.config:set(caller, 'Lua.runtime.pathStrict', nil)

    local uniqueTarget = workspace.uri / 'unique_mod.lua'
    local uniqueFile <close> = ls.file.setServerText(uniqueTarget, 'local x = 1\nreturn x\n')
    workspace.uriSet[uniqueTarget] = true
    assert(scope:awaitSnapshot(uniqueTarget))
    local multiCaller = workspace.uri / 'multi-caller.lua'
    local multiCode = "-- line1\n-- line2\nrequire 'unique_mod'\nrequire 'not-exists'\n"
    local multiFile <close> = ls.file.setServerText(multiCaller, multiCode)
    workspace.uriSet[multiCaller] = true
    assert(scope:awaitSnapshot(multiCaller))
    local modStart = assert(multiCode:find("'unique_mod'", 1, true)) - 1
    local modFinish = modStart + #"'unique_mod'"
    local multiResults = ls.feature.definition(multiCaller, modStart + 2)
    lt.assertEquals(#multiResults, 1)
    lt.assertEquals(multiResults[1].uri, uniqueTarget)
    lt.assertEquals(multiResults[1].range, { 0, 0 })
    lt.assertEquals(multiResults[1].originUri, multiCaller)
    lt.assertEquals(multiResults[1].originRange, { modStart, modFinish })
    local link = assert(scope:makeLSPConverter('utf-16'):locationLink(multiResults[1]))
    lt.assertEquals(link.targetUri, uniqueTarget)
    lt.assertEquals(link.originSelectionRange, {
        start = { line = 2, character = 8 },
        ['end'] = { line = 2, character = 20 },
    })
    local missingOffset = assert(multiCode:find("'not-exists'", 1, true)) + 2
    lt.assertEquals(#ls.feature.definition(multiCaller, missingOffset), 0)
    workspace.uriSet[multiCaller] = nil
    workspace.uriSet[uniqueTarget] = nil
    scope.vm:publish(multiCaller, nil)
    scope.vm:publish(uniqueTarget, nil)

    for _, case in ipairs {
        { code = [[
if true then return { x = 1 } end
return { x = 2 }
]], expected = 1 },
        { code = [[
goto done
do return { x = 1 } end
::done::
return { x = 2 }
]], expected = 2 },
        { code = [[
if flag then return { x = 1 } end
return { x = 2 }
]] },
        { code = [[
if flag then return { x = 1 } end
]] },
    } do
        targetFile:setServerText(case.code)
        assert(scope:awaitSnapshot(target))
        value, complete = scope.vm:getMainReturn(caller)
        lt.assertEquals(value, case.expected, case.code)
        lt.assertEquals(complete, case.expected ~= nil, case.code)
        results = ls.feature.definition(caller, offset)
        lt.assertEquals(#results, case.expected and 1 or 0, case.code)
        if case.expected then
            local start = assert(case.code:find('x = ' .. case.expected, 1, true)) - 1
            lt.assertEquals(results[1].uri, target)
            lt.assertEquals(results[1].range, { start, start + 1 })
        end
    end

    local leaf = workspace.uri / 'leaf.lua'
    local leafFile <close> = ls.file.setServerText(leaf, 'return { x = false }')
    workspace.uriSet[leaf] = true
    assert(scope:awaitSnapshot(leaf))
    targetFile:setServerText("return require 'leaf'")
    lt.assertEquals(#ls.feature.definition(caller, offset), 0)
    assert(scope:awaitSnapshot(target))
    results = ls.feature.definition(caller, offset)
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].uri, leaf)
    lt.assertEquals(results[1].range, { 9, 10 })
    value, complete = scope.vm:getMainReturn(caller)
    lt.assertEquals(complete, true)
    lt.assertEquals(value, false)
    leafFile:setServerText("return require 'sample.init'")
    assert(scope:awaitSnapshot(leaf))
    lt.assertEquals(#ls.feature.definition(caller, offset), 0)
    value, complete = scope.vm:getMainReturn(caller)
    lt.assertEquals(complete, false)
    targetFile:setServerText('return { x = 42 }')
    assert(scope:awaitSnapshot(target))

    leafFile:setServerText('return { x = false }')
    assert(scope:awaitSnapshot(leaf))
    local toolsText = assert(ls.afs.read(tools.uri))
    local changedTools = toolsText:gsub('return lua%.moduleReturn%(T%)', "return lua.moduleReturn('leaf')")
    assert(changedTools ~= toolsText)
    tools.file:setServerText(changedTools)
    assert(scope:awaitSnapshot(tools.uri))
    results = ls.feature.definition(caller, offset)
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].uri, leaf)
    lt.assertEquals(#ls.feature.definition(caller, moduleOffset), 1)
    lt.assertEquals(ls.feature.hover(caller, moduleOffset)?.items[2]?.label, '模块')
    lt.assertEquals(ls.feature.completion(caller, moduleOffset)[1]?.kind, ls.spec.CompletionItemKind.Module)
    value, complete = scope.vm:getMainReturn(caller)
    lt.assertEquals(complete, true)
    lt.assertEquals(value, false)
    tools.file:setServerText(toolsText)
    assert(scope:awaitSnapshot(tools.uri))
    lt.assertEquals(#ls.feature.definition(caller, offset), 1)
    lt.assertEquals(#ls.feature.definition(caller, moduleOffset), 1)

    callerFile:setServerText('local function require() return { x = false } end\n' .. callerCode)
    assert(scope:awaitSnapshot(caller))
    value, complete = scope.vm:getMainReturn(caller)
    lt.assertEquals(complete, true)
    lt.assertEquals(value, false)

    local customFileCode = [=[
--[[@@@ alias(local) WorkspaceCode<T>
return args.T
]]
---@type WorkspaceCode<42>
local x
return x + 1
]=]
    callerFile:setServerText(customFileCode)
    assert(scope:awaitSnapshot(caller))
    value, complete = scope.vm:getMainReturn(caller)
    lt.assertEquals(complete, true)
    lt.assertEquals(value, 43)

    for _, uri in ipairs { caller, target, leaf, packageUri } do
        scope.vm:publish(uri, nil)
    end
    scope.roots = {}
end)

TEST_FRAME([[
---@alias(local) ModName string
---@param path ModName
local function include(path) end
include 'sample'
include('samZZ')
include 'case'
do
    local function include(path) end
    include 'sample'
end
---@param ... ModName
local function many(...) end
---@type fun(...: ModName)
local inline
---@type fun<...P,...R>(fn: fun(...P): (...R), ...P): (...R)
local invoke
local api = {}
---@param path ModName
function api:single(path) end
---@param tag string
---@param ... ModName
function api:paths(tag, ...) end
many(<?'sample'?>, <?'sample'?>)
inline('case', <?'sample'?>)
api:single(<?'sample'?>)
api.single(api, <?'sample'?>)
api:paths('tag', 'case', <?'sample'?>)
invoke(invoke, many, 'case', <?'sample'?>)
---@type fun<T: ModName>(...T[])
local spread
---@type fun<T: ModName>(...: T?)
local optional
spread('case', <?'sample'?>)
invoke(optional, nil, <?'sample'?>)
]], function (marks, caller, scope)
    local root = New 'Scope.Root' (scope, 'workspace', scope.uri, scope.fs, scope.config)
    scope.roots[#scope.roots+1] = root
    local target = scope.uri / 'sample' / 'init.lua'
    local targetFile <close> = ls.file.setServerText(target, 'return {}')
    root.uriSet[target] = true
    root.uriSet[caller] = true
    scope.config:set(scope.uri, 'Lua.runtime.path', { '?.lua' })
    local text = assert(scope:getDocument(caller)).text
    local start = assert(text:find("'sample'", 1, true))
    scope.config:set(caller, 'Lua.runtime.path', { '?/init.lua', '?.lua' })
    lt.assertEquals(#ls.feature.definition(caller, start + 2), 0)
    scope.config:set(caller, 'Lua.runtime.path', nil)
    local ast = assert(scope.vm:getCurrentSnapshot(caller))
    local declaration
    for node, kind in ipairs(ast.kind) do
        if kind == 'cat-alias' then
            declaration = node
            break
        end
    end
    assert(declaration)
    ls.feature.helper.customAlias(ast, declaration)
        : onDefinition(function (lua)
            local match = lua.findModules(lua.text)[1]
            return match and { uri = match.uri, range = { 0, 0 } }
        end)
        : onHover(function (lua)
            local match = lua.findModules(lua.text)[1]
            return match and (match.uri .. ' `' .. match.searcher .. '`')
        end)
        : onCompletion(function (lua)
            local items = {}
            for i, match in ipairs(lua.completeModules(assert(lua.prefix))) do
                items[i] = { label = match.name, detail = match.path, kind = ls.spec.CompletionItemKind.Module }
            end
            return items
        end)
    lt.assertEquals(#ls.feature.definition(caller, start + 2), 0)
    scope.config:set(caller, 'Lua.runtime.path', { '?/init.lua', '?.lua' })
    local results = ls.feature.definition(caller, start + 2)
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].uri, target)
    lt.assertEquals(results[1].range, { 0, 0 })
    lt.assertEquals(results[1].originRange, { start - 1, start + 7 })
    local missing = assert(text:find("'case'", 1, true)) + 2
    lt.assertEquals(#ls.feature.definition(caller, missing), 0)
    local hover = assert(ls.feature.hover(caller, start + 2))
    assert(hover.value:find(target, 1, true))
    assert(hover.value:find('`?/init.lua`', 1, true))

    local partial = assert(text:find("'samZZ'", 1, true))
    local items = ls.feature.completion(caller, partial + 3)
    lt.assertEquals(#items, 2)
    lt.assertEquals(items[1].label, 'sample')
    lt.assertEquals(items[2].label, 'sample.init')
    lt.assertEquals(items[1].kind, ls.spec.CompletionItemKind.Module)
    lt.assertEquals(items[1].detail, 'sample/init.lua')
    lt.assertEquals(items[1].textEdit, { start = partial, finish = partial + 5, newText = 'sample' })
    ---@async
    local function expectBuiltinHover(offset)
        local result = assert(ls.feature.hover(caller, offset))
        lt.assertEquals(#result.items, 1)
        lt.assertEquals(result.items[1].label, '6 个字节')
    end
    local shadowed = assert(text:find("'sample'", start + 8, true)) + 2
    lt.assertEquals(#ls.feature.definition(caller, shadowed), 0)
    expectBuiltinHover(shadowed)
    for _, mark in ipairs(marks['?']) do
        local offset = mark[1] + 3
        local result = assert(ls.feature.definition(caller, offset)[1])
        lt.assertEquals(result.uri, target)
        assert(assert(ls.feature.hover(caller, offset)).value:find(target, 1, true))
        lt.assertEquals(ls.feature.completion(caller, offset)[1].label, 'sample')
    end

    local selfName = assert(caller:match('/([^/]+)%.lua$'))
    local selfPrefix = assert(text:find("'case'", 1, true)) + 4
    for _, item in ipairs(ls.feature.completion(caller, selfPrefix)) do
        assert(item.label ~= selfName)
    end
    local callerFile = assert(ls.file.get(caller))
    callerFile:setServerText('-- 新快照有同一个别名，但没有注册回调\n' .. text)
    assert(scope:awaitSnapshot(caller))
    local updated = assert(callerFile:getText())
    local replaced = assert(updated:find("'sample'", 1, true)) + 2
    lt.assertEquals(#ls.feature.definition(caller, replaced), 0)
    expectBuiltinHover(replaced)

    scope.config:set(caller, 'Lua.runtime.path', nil)
    scope.config:set(scope.uri, 'Lua.runtime.path', nil)
    table.remove(scope.roots)
end)

TEST_FRAME('', function (_, caller, scope)
    local root = New 'Scope.Root' (scope, 'workspace', scope.uri, scope.fs, scope.config)
    scope.roots[#scope.roots+1] = root
    local library = scope.uri / 'library.lua'
    local target = scope.uri / 'target.lua'
    local libraryFile <close> = ls.file.setServerText(library, '')
    local targetFile <close> = ls.file.setServerText(target, 'return {}')
    local callerFile = assert(ls.file.get(caller))
    local code = "open 'target'"
    callerFile:setServerText(code)
    root.uriSet[target] = true
    assert(scope:awaitSnapshot(caller))
    assert(scope:awaitSnapshot(target))
    local offset = assert(code:find('target', 1, true)) - 1
    local function publish(body)
        libraryFile:setServerText([=[
--[[@@@ alias(local) Destination string
@definition
]=] .. body .. [=[

]]
---@param path Destination
function open(path) end
]=])
        assert(scope:awaitSnapshot(library))
    end
    publish([[
return lua.findModules(lua.text):map(lua.definition)
@hover
return { label = 'Destination', description = lua.text }
@completion
return {
    { label = lua.prefix .. 'selected', kind = lua.kind.Keyword },
    { label = lua.prefix .. 'reset', kind = lua.kind.Value },
}
]])
    local hover = assert(ls.feature.hover(caller, offset))
    lt.assertEquals(hover.items, {
        { label = '6 个字节' },
        { label = 'Destination', description = 'target' },
    })
    local remove = ls.feature.provider.completion(function (_, action)
        action.push { label = 'other-provider', kind = ls.spec.CompletionItemKind.Value }
    end)
    local items = ls.feature.completion(caller, offset)
    remove()
    lt.assertEquals(#items, 3)
    lt.assertEquals(items[1].label, 'selected')
    lt.assertEquals(items[1].kind, ls.spec.CompletionItemKind.Keyword)
    lt.assertEquals(items[1].textEdit.newText, 'selected')
    lt.assertEquals(items[2].label, 'reset')
    lt.assertEquals(items[2].kind, ls.spec.CompletionItemKind.Value)
    lt.assertEquals(items[3].label, 'other-provider')
    local results = ls.feature.definition(caller, offset)
    lt.assertEquals(#results, 1)
    lt.assertEquals(results[1].uri, target)

    publish([[
return lua.findModules(path.basename('src' / lua.text)):map(lua.definition)
@hover
local name = path.basename('lib' / lua.text)
path.basename = nil
return { label = 'Path', description = name }
@completion
return { { label = path.basename('lib/choice') } }
]])
    local pathHover = assert(ls.feature.hover(caller, offset))
    lt.assertEquals(pathHover.items[2].description, 'target')
    lt.assertEquals(ls.feature.completion(caller, offset)[1].label, 'choice')
    lt.assertEquals(ls.feature.definition(caller, offset)[1].uri, target)
    lt.assertEquals(ls.path.basename('lib/check'), 'check')

    ---@async
    local function expectLocal(initializer, writes, expectedTarget)
        local text = [=[
--[[@@@ alias(local) LocalDestination string
@definition
local range = lua.node:stringRange(2, 3)
if not range or lua.node:source(range) ~= 'path' then
    return nil
end
return lua.findModules(lua.text):map(lua.definition)
]]
---@type LocalDestination
local path = {}
{}
open(path)
]=]
        text = text % { initializer, writes }
        callerFile:setServerText(text)
        assert(scope:awaitSnapshot(caller))
        local locations = ls.feature.definition(caller, assert(text:find('open(path)', 1, true)) + 4)
        local ranges = {}
        local targets = {}
        for _, location in ipairs(locations) do
            if location.uri == caller then
                ranges[#ranges+1] = text:sub(location.range[1] + 1, location.range[2])
            else
                targets[#targets+1] = location.uri
            end
        end
        lt.assertEquals(ranges, { 'LocalDestination', 'path' })
        lt.assertEquals(targets, expectedTarget and { target } or {})
    end
    expectLocal("'target'", '', true)
    expectLocal("'other'", "path = 'target'", true)
    expectLocal("'target'", "if flag then path = 'other' end", false)
    callerFile:setServerText(code)
    assert(scope:awaitSnapshot(caller))

    for _, body in ipairs {
        'return {}',
        'return lua.findModules(lua.text):map(function (module) lua.definition(module); error() end)',
        'return lua.findModules(lua.text):map(function () return {} end)',
        'return +',
    } do
        publish(body)
        lt.assertEquals(#ls.feature.definition(caller, offset), 0)
    end
    publish([[
return {}
@hover
return { label = 'Invalid', description = false }
@completion
return { { label = 'partial' }, { label = false } }
]])
    lt.assertEquals(ls.feature.hover(caller, offset)?.items, { { label = '6 个字节' } })
    for _, item in ipairs(ls.feature.completion(caller, offset)) do
        assert(item.label ~= 'partial')
    end
    scope.vm:publish(library, nil)
    lt.assertEquals(#ls.feature.definition(caller, offset), 0)
    scope.vm:publish(target, nil)
    table.remove(scope.roots)
end)
