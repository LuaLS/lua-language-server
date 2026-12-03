local lclient = require 'lclient'
local fs      = require 'bee.filesystem'
local util    = require 'utility'
local furi    = require 'file-uri'
local ws      = require 'workspace'
local files   = require 'files'

local rootPath = LOGPATH .. '/gitignore-negation'
local rootUri = furi.encode(rootPath)

fs.create_directories(fs.path(rootPath .. '/sub/deep'))
fs.create_directories(fs.path(rootPath .. '/blocked'))
util.saveFile(rootPath .. '/.gitignore', '*\n!*/\n!*.lua\nblocked/\n')
util.saveFile(rootPath .. '/root.lua', 'return 1')
util.saveFile(rootPath .. '/sub/deep/keep.lua', 'return 2')
util.saveFile(rootPath .. '/sub/drop.txt', '')
util.saveFile(rootPath .. '/blocked/drop.lua', 'return 3')

---@async
lclient():start(function (client)
    client:registerFakers()
    client:initialize { rootUri = rootUri }
    ws.awaitReady(rootUri)

    -- Both the initial scan and subsequent ignored-file checks must agree,
    -- even after directory types have been cached by the scan.
    for _, path in ipairs { '/root.lua', '/sub/deep/keep.lua' } do
        local uri = rootUri .. path
        assert(files.exists(uri))
        assert(not ws.isIgnored(uri))
    end
    for _, path in ipairs { '/sub/drop.txt', '/blocked/drop.lua' } do
        local uri = rootUri .. path
        assert(not files.exists(uri))
        assert(ws.isIgnored(uri))
    end
end)
