require 'luals'
require 'runtime.make-args'
require 'runtime.make-env'
require 'filesystem.sync'
require 'config'

local files = require 'addon.files'
local home = assert(os.getenv('LUALS_ADDON_TEST_ASSETS'))
local catalog = require 'addon.catalog'
local prefix = 'https://github.com/LuaLS/LLS-Addons/releases/'

--- 记录实际的官方 URL，回放测试发行物。
---@param url string
---@param limit integer
---@return string?
---@return string?
---@return boolean? invalid
function catalog.fetch(url, limit)
    local logFile <close> = assert(io.open(home .. '/requests.txt', 'ab'))
    logFile:write(url, '\n')
    if url:sub(1, #prefix) ~= prefix then return nil, 'unexpected repository' end
    local remote = os.getenv('LUALS_ADDON_TEST_REMOTE')
    if not remote then return nil, 'offline test' end
    local asset = url:sub(#prefix+1)
    if asset == 'latest/download/index.json' then return files.read(home .. '/' .. remote .. '/index.json', limit) end
    local path = asset:match('^download/(.+)$')
    if not path or not files.member(path) then return nil, 'unexpected download' end
    local bytes, err = files.read(home .. '/' .. path)
    if bytes and #bytes > limit then return nil, 'Download size limit exceeded', true end
    return bytes, err
end

if arg[1] == 'hold' then
    local store <close> = require 'addon.store'.create(true, print)
    local pkg = assert(store:get(arg[2], 'local'))
    io.stdout:write(pkg.path, '\n')
    io.stdout:flush()
    local _ = io.stdin:read('l')
else
    os.exit(require 'cli'.run() or 2, true)
end
