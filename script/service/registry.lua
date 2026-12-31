local fs = require 'bee.filesystem'
local platform = require 'bee.platform'
local sys = require 'bee.sys'
local thread = require 'bee.thread'
local time = require 'bee.time'

local M = { protocol = 1 }

local function directory()
    local override = os.getenv('LUALS_SESSION_DIR')
    if override and override ~= '' then
        return fs.absolute(fs.path(override)):string()
    end
    local home = os.getenv(platform.os == 'windows' and 'LOCALAPPDATA' or 'HOME')
    if not home or home == '' then return nil end
    return home .. (platform.os == 'windows' and '/LuaLS/run' or '/.cache/luals/run')
end

--- 取得当前用户的本地会话目录。
---@return string? path
---@return string? reason
function M.root()
    local root = directory()
    if not root or #root > 84 then
        return nil, 'Set LUALS_SESSION_DIR to a short, private directory.'
    end
    local ok, private = pcall(function ()
        local created = fs.create_directories(root)
        if platform.os ~= 'windows' then
            if created then fs.permissions(root, 448) end
            local permissions = fs.permissions(root)
            if not permissions or permissions & 63 ~= 0 then return false end
        end
        return true
    end)
    if not ok or not private then return nil, 'Cannot prepare private session directory: ' .. root end
    return root
end

--- 在打开或分配编号时串行化独立命令。
---@param root string
---@param name string
---@return (fun())?
---@return string?
function M.lock(root, name)
    local deadline = time.monotonic() + 10000
    repeat
        local lock = sys.filelock(root .. '/' .. name .. '.lock')
        if lock then
            if name == 'open' and platform.os ~= 'windows' and not require 'luals.native'.closeOnExec?(lock) then
                lock:close()
                return nil, 'Cannot isolate the session lock. Rebuild the LuaLS executable.'
            end
            return function () lock:close() end
        end
        thread.sleep(10)
    until time.monotonic() >= deadline
    return nil, 'Timed out acquiring the LuaLS ' .. name .. ' lock.'
end

--- 分配跨后台重启仍然唯一的编号。
---@param root string
---@param kind string
---@return integer?
---@return string?
function M.nextId(root, kind)
    local lock <close>, reason = M.lock(root, kind)
    if not lock then return nil, reason end
    local path = root .. '/' .. kind .. '.seq'
    local last = 0
    if fs.exists(path) then
        local input <close> = io.open(path, 'rb')
        last = input and tonumber(input:read('a'))
        if math.type(last) ~= 'integer' or last < 0 or last == math.maxinteger then
            return nil, 'Invalid sequence: ' .. path
        end
    end
    ---@cast last integer
    local id = last + 1
    local file = io.open(path .. '.next', 'wb')
    if not file then return nil, 'Cannot allocate a LuaLS session number.' end
    local written = file:write(tostring(id))
    if not file:close() or not written or not pcall(fs.rename, path .. '.next', path) then
        return nil, 'Cannot update sequence: ' .. path
    end
    return id
end

--- 取得指定会话的套接字路径。
---@param root string
---@param id integer
---@return string
function M.address(root, id)
    return root .. '/' .. id .. '.sock'
end

--- 列出本机后台会话的候选编号。
---@param root string
---@return integer[]
function M.list(root)
    local ids = {}
    for path in fs.pairs(root) do
        local id = tonumber(path:filename():string():match('^(%d+)%.sock$') or '')
        if math.type(id) == 'integer' and id > 0 then
            ids[#ids+1] = id
        end
    end
    table.sort(ids)
    return ids
end

return M
