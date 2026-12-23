---@diagnostic disable: await-in-sync

local code = [[
local function helper() end
---[登录](lua://Player.login) [标识](lua://Player.id)
---[内部](lua://helper) [入口](lua://StartGame)
---[服务](lua://Game.open) [记录](lua://Player)
---[退出](lua://Game.close)
---[其他](lua://Missing) [手册](https://example.com/)
local function run() end
return run
]]

TEST_FRAME(code, function (_, caller, scope)
    local uri = scope.uri / 'players.lua'
    local source = [[
---@class Player
---@field id integer
local Player = {}
function Player:login() end
function StartGame() end
Game = {}
function Game.open() end
Game.close = function () end
]]
    local file <close> = ls.file.setServerText(uri, source)
    assert(scope:awaitSnapshot(uri))
    ---@async
    local function check(name, path, target)
        local start = assert(code:find('lua://' .. name .. ')', 1, true)) + 5
        local finish = start + #name
        local definitions = ls.feature.definition(caller, finish - 1)
        lt.assertEquals(#definitions, 1, name)
        lt.assertEquals(definitions[1].uri, path)
        lt.assertEquals(definitions[1].originRange, { start, finish })
        local range = definitions[1].range
        local text = path == caller and code or source
        lt.assertEquals(text:sub(range[1] + 1, range[2]), target)
        local found = false
        for _, item in ipairs(ls.feature.completion(caller, finish - 1)) do
            if item.label == name then
                lt.assertEquals(item.textEdit, { start = start, finish = finish, newText = name })
                found = true
            end
        end
        assert(found, name)
    end
    check('Player.login', uri, 'login')
    check('Player.id', uri, 'id')
    check('helper', caller, 'helper')
    check('StartGame', uri, 'StartGame')
    check('Player', uri, 'Player')
    check('Game.open', uri, 'open')
    check('Game.close', uri, 'close')
    lt.assertEquals(#ls.feature.definition(caller, assert(code:find('登录', 1, true))), 0)
    ---@async
    local function hover()
        return assert(ls.feature.hover(caller, #code - 2)).value
    end
    local view = hover()
    assert(view:find('[登录](' .. uri .. '#4)', 1, true), view)
    assert(view:find('[内部](' .. caller .. '#1)', 1, true), view)
    assert(view:find('[手册](https://example.com/)', 1, true), view)
    assert(view:find('[其他](lua://Missing)', 1, true), view)
    do
        local vm = scope.vm
        local original = rawget(vm, 'getTypeDeclarations')
        local lookup = vm.getTypeDeclarations
        local restore <close> = ls.gc.node(function ()
            rawset(vm, 'getTypeDeclarations', original)
        end)
        local waited = false
        rawset(vm, 'getTypeDeclarations', function (...) ---@async
            if not waited then
                assert(coroutine.isyieldable())
                ls.await.sleep(0)
                waited = true
            end
            return lookup(...)
        end)
        local links = '前[登录](lua://Player.login)[空](lua://)[其他](lua://Missing)[玩家](lua://Player)后'
        local rendered = require 'feature.symbol-link'.render(scope, caller, assert(vm.files[caller]).root, links)
        assert(waited)
        lt.assertEquals(rendered, '前[登录](' .. uri .. '#4)[空](lua://)[其他](lua://Missing)[玩家](' .. uri .. '#1)后')
    end
    file:setServerText('\n' .. source)
    assert(scope:awaitSnapshot(uri))
    assert(hover():find('[登录](' .. uri .. '#5)', 1, true))
    scope.vm:publish(uri, nil)
end)

local shadow = [[
local function step() end
local util = {}
function util.run() end
---[上一层](lua://step) [执行](lua://util.run)
local function step() end
return step
]]
TEST_FRAME(shadow, function (_, uri)
    local link = assert(shadow:find('lua://step', 1, true)) + 7
    local method = assert(shadow:find('lua://util.run', 1, true)) + 12
    local view = assert(ls.feature.hover(uri, #shadow - 2)).value
    assert(view:find('[上一层](' .. uri .. '#1)', 1, true), view)
    lt.assertEquals(ls.feature.definition(uri, link)[1]?.range, { 15, 19 })
    assert(view:find('[执行](' .. uri .. '#3)', 1, true), view)
    local start = assert(shadow:find('run()', 1, true)) - 1
    lt.assertEquals(ls.feature.definition(uri, method)[1]?.range, { start, start + 3 })
    local found = false
    for _, item in ipairs(ls.feature.completion(uri, method)) do
        if item.label == 'util.run' then found = true end
    end
    assert(found)
end)

local literal = [[local url = '[登录](lua://print)']]
TEST_FRAME(literal, function (_, uri)
    lt.assertEquals(#ls.feature.definition(uri, assert(literal:find('print', 1, true))), 0)
end)
