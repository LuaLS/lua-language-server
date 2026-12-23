local await   = require 'await'
local config  = require 'config'
local fs      = require 'bee.filesystem'
local furi    = require 'file-uri'
local json    = require 'json'
local lclient = require 'lclient'
local scope   = require 'workspace.scope'
local util    = require 'utility'
local ws      = require 'workspace'

local root = LOGPATH .. '/library-trust/workspace'
local defs = LOGPATH .. '/library-trust/definitions'
local uri = furi.encode(root)
fs.create_directories(fs.path(root))
fs.create_directories(fs.path(defs .. '/data'))
fs.create_directories(fs.path(defs .. '/legacy'))
util.saveFile(defs .. '/data/config.json', '{"name":"Test JSON library"}')
util.saveFile(defs .. '/legacy/config.lua', 'name = "Test Lua library"')
util.saveFile(root .. '/main.lua', 'local x = 1')
util.saveFile(root .. '/.luarc.json', json.encode {
    ['workspace.userThirdParty'] = { defs },
    ['runtime.version'] = 'Lua 5.3',
})

local function check(options, allowExternal, mode)
    mode = mode or 'ApplyInMemory'
    ---@async
    lclient():start(function (client)
        client:registerFakers()
        client:register('workspace/configuration', function ()
            return { { ['workspace.checkThirdParty'] = mode } }
        end)
        local prompts = 0
        client:register('window/showMessageRequest', function ()
            prompts = prompts + 1
        end)
        client:initialize {
            rootUri = uri,
            initializationOptions = options,
        }
        ws.awaitReady(uri)

        local function checkDefinitions()
            assert(config.get(uri, 'Lua.runtime.version') == 'Lua 5.3')
            assert(config.get(uri, 'Lua.workspace.checkThirdParty') == mode)
            local configs = assert(scope.getScope(uri):get 'thirdConfigsCache')
            local names = {}
            for _, cfg in ipairs(configs) do
                names[cfg.name] = true
            end
            assert(names.Example) -- bundled JSON definition
            assert((names['Test JSON library'] ~= nil) == allowExternal)
            assert((names['Test Lua library'] ~= nil) == allowExternal)
        end
        await.sleep(1.1)
        checkDefinitions()
        if not allowExternal then
            client:notify('workspace/didChangeConfiguration', {})
            await.sleep(1.1)
            checkDefinitions()
            assert(prompts == 0)
        end
    end)
end

check({ workspaceTrusted = false }, false, 'Apply')
check({ workspaceTrusted = 'true' }, false)
check({ trustByClient = true }, false)
check({ workspaceTrusted = true }, true)
check({ workspaceTrusted = false, trustByClient = true }, false)
check({}, true) -- Clients without workspace trust retain their existing behavior.
