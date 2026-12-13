local lclient = require 'lclient'
local fs      = require 'bee.filesystem'
local furi    = require 'file-uri'
local util    = require 'utility'
local ws      = require 'workspace'
local plugin  = require 'plugin'

local oldLogPath = LOGPATH
LOGPATH = oldLogPath .. '/plugin-trust'
local root = LOGPATH .. '/workspace'
local uri = furi.encode(root)
local trustedFile = LOGPATH .. '/trusted'
fs.create_directories(fs.path(root))
util.saveFile(trustedFile, '')
util.saveFile(root .. '/.luarc.json', [[
{
    "runtime.plugin": "plugin.lua",
    "workspaceTrusted": true
}
]])
util.saveFile(root .. '/plugin.lua', 'loaded = true')

local function check(options, answer, shouldLoad)
    local oldPath = package.path
    local prompts = 0
    ---@async
    lclient():start(function (client)
        client:registerFakers()
        client:register('window/showMessageRequest', function (params)
            prompts = prompts + 1
            return params.actions[answer]
        end)
        client:initialize {
            rootUri = uri,
            initializationOptions = options,
        }
        ws.awaitReady(uri)
    end)

    assert(prompts == (answer and 1 or 0))
    local interfaces = assert(plugin.getPluginInterfaces(uri))
    if shouldLoad then
        assert(#interfaces == 1 and interfaces[1].loaded)
    else
        assert(#interfaces == 0)
        assert(package.path == oldPath)
    end
    package.path = oldPath
end

check({ workspaceTrusted = false }, nil, false)
check({ workspaceTrusted = 'true' }, nil, false)
check({ trustByClient = true }, nil, false)
check({ workspaceTrusted = true }, nil, true)
-- Clients without workspace trust use the server's plugin prompt.
check({}, 2, false)
check({}, 0, false) -- dismissed
assert(util.loadFile(trustedFile) == '')
check({}, 1, true)
check({}, nil, true) -- previously approved
check({ workspaceTrusted = false }, nil, false)
check({ workspaceTrusted = false, trustByClient = true }, nil, false)
LOGPATH = oldLogPath
