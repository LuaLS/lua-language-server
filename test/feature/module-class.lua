TEST_FRAME('', function (_, uri, scope)
    scope:buildRoots({})
    local root, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local packageUri = meta.uri / 'package.lua'
    local library <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    assert(scope:awaitSnapshot(packageUri))
    local source = root.uri / 'exports.lua'
    root.uriSet[source] = true
    root.uriSet[uri] = true
    local text = [[
---@class ModuleBase: { [string]: table }
---@field Named string
---@class ModuleOwner: ModuleBase
---@field ["Exact"] number
local mod = {}
---@class ExportedLogger
mod.Logger = {}
---@param id integer
---@return boolean
function mod.Logger.send(id) end
---@class ShadowedName
mod.Named = {}
---@class ShadowedKey
mod.Exact = {}
---@class OldLogger
mod.Replaced = {}
mod.Replaced = {}
mod.Other = {}
local inside = mod.Logger
local alias = mod
return alias
]]
    local code = [[
local api = require "exports"
local logger = api.Logger
local sent = api["Logger"].send(false)
local name = api.Named
local exact = api.Exact
local old = api.Replaced
local other = api.Other
---@type ModuleOwner
local item
local instance = item.Logger
]]
    local module <close> = ls.file.setServerText(source, text)
    local user <close> = ls.file.setServerText(uri, code)
    assert(scope:awaitSnapshot(source))
    assert(scope:awaitSnapshot(uri))
    local function hover(name, kind) ---@async
        local start = assert(code:find('local ' .. name .. ' =', 1, true)) + 6
        local label = assert(ls.feature.hover(uri, start)).value
        assert(label:find(name .. ': ' .. kind, 1, true), label)
    end
    local function target(needle, match) ---@async
        local offset = assert(code:find(needle, 1, true))
        local definitions = ls.feature.definition(uri, offset)
        lt.assertEquals(#definitions, 1, needle)
        lt.assertEquals(definitions[1].uri, source)
        lt.assertEquals(definitions[1].range[1], assert(text:find(match, 1, true)) - 1, needle)
    end
    local internal = assert(text:find('inside', 1, true))
    local inside = assert(ls.feature.hover(source, internal)).value
    assert(inside:find('inside: table', 1, true), inside)
    hover('logger', 'ExportedLogger')
    hover('sent', 'boolean')
    hover('name', 'string')
    hover('exact', 'number')
    hover('old', 'table')
    hover('other', 'table')
    hover('instance', 'table')
    target('Logger', 'Logger = {}')
    target('Logger"]', 'Logger = {}')
    target('send(false)', 'send(id)')
    target('Named', 'Named string')
    local found = false
    local position = assert(code:find('send(false)', 1, true))
    for _, item in ipairs(ls.feature.completion(uri, position)) do
        if item.label:match('^[%w_]+') == 'send' then found = true end
    end
    lt.assertEquals(found, true)
    local errors = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code:find('^type%-') then errors[diag.start+1] = diag.code end
    end
    lt.assertEquals(errors, {
        [code:find('false', 1, true)] = 'type-param-mismatch',
    })
    text = text:gsub('return alias', 'mod.Logger = {}\nreturn alias')
    module:setServerText(text)
    assert(scope:awaitSnapshot(source))
    hover('logger', 'table')
end)

TEST_FRAME('', function (_, uri, scope)
    scope:buildRoots({})
    local root, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local packageUri = meta.uri / 'package.lua'
    local library <close> = ls.file.setServerText(packageUri, assert(ls.afs.read(packageUri)))
    assert(scope:awaitSnapshot(packageUri))
    local source = root.uri / 'global_class.lua'
    local other = root.uri / 'external.lua'
    for _, path in ipairs { uri, source, other } do root.uriSet[path] = true end
    local text = [[
---@class PublicApi: { [any]: table }
PublicApi = {}
---@class ExportedTools: { [string]: table }
PublicApi["Tools"] = {}
---@class ToolInfo
---@field id integer
PublicApi.Tools.Info = {}
---@class ReplacedTools
PublicApi.Saved = {}
local alias = PublicApi
alias.Saved = {}
return PublicApi
]]
    local code = [[
local api = require 'global_class'
local tools = api.Tools
local id = api.Tools.Info.id
local saved = api.Saved
---@type string
local key
local dynamic = api[key]
]]
    local module <close> = ls.file.setServerText(source, text)
    local extra <close> = ls.file.setServerText(other, 'PublicApi.Other = {}')
    local user <close> = ls.file.setServerText(uri, code)
    for _, path in ipairs { source, other, uri } do assert(scope:awaitSnapshot(path)) end
    local function hover(name, kind) ---@async
        local start = assert(code:find('local ' .. name .. ' =', 1, true)) + 6
        local label = assert(ls.feature.hover(uri, start)).value
        assert(label:find(name .. ': ' .. kind, 1, true), label)
    end
    hover('tools', 'ExportedTools')
    hover('id', 'integer')
    hover('saved', 'table')
    hover('dynamic', 'table')
    local position = assert(code:find('Tools', 1, true))
    local declarations = ls.feature.declaration(uri, position)
    lt.assertEquals(#declarations, 1)
    lt.assertEquals(declarations[1].uri, source)
    lt.assertEquals(declarations[1].range[1], assert(text:find('"Tools"', 1, true)) - 1)
    extra:setServerText('PublicApi.Tools = {}')
    assert(scope:awaitSnapshot(other))
    hover('tools', 'table')
    extra:setServerText('')
    assert(scope:awaitSnapshot(other))
    hover('id', 'integer')
    for _, change in ipairs {
        'if ... then PublicApi.Tools = {} end',
        '---@type string\nlocal key\nPublicApi[key] = {}',
        'local copy = PublicApi\ncopy.Tools = {}\ncopy = {}',
        'SavedApi = PublicApi\nSavedApi.Tools = {}',
    } do
        module:setServerText((text:gsub('return PublicApi', change .. '\nreturn PublicApi')))
        assert(scope:awaitSnapshot(source))
        hover('tools', 'table')
    end
    module:setServerText((text:gsub('return PublicApi', [[
---@class NewTools: { [string]: table }
PublicApi.Tools = {}
return PublicApi]])))
    assert(scope:awaitSnapshot(source))
    hover('tools', 'NewTools')
    hover('id', 'any')
    for _, prefix in ipairs { '', 'local ' } do
        module:setServerText((text:gsub('^.-PublicApi =', prefix .. 'PublicApi =')))
        assert(scope:awaitSnapshot(source))
        hover('id', 'integer')
    end
end)

local uncertain = [[
local mod = {}
---@class Worker
mod.Worker = {}
---@async
function mod.Worker:run() end
local alias = mod
local function reset()
    alias = {}
end
reset()
alias.other = true
---@type Worker
local worker
worker:run()
]]

TEST_FRAME(uncertain, function (_, uri, scope)
    local ast = assert(scope:awaitSnapshot(uri))
    local task <close> = ls.task.create()
    local hints = ls.feature.calls.hints(scope, uri, ast, 0, #uncertain, task)
    local offsets = {}
    for _, hint in ipairs(hints) do
        if hint.text == 'await' then offsets[#offsets+1] = hint.offset end
    end
    lt.assertEquals(offsets, { assert(uncertain:find('worker:run()', 1, true)) - 1 })
end, {
    ['Lua.hint.await'] = true,
    ['Lua.hint.awaitPropagate'] = true,
})
