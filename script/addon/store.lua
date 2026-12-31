local fs = require 'bee.filesystem'
local cache = require 'addon.cache'
local catalog = require 'addon.catalog'
local files = require 'addon.files'
local M = {}

---@class Addon.Store
---@field offline boolean
---@field report fun(message: string)
---@field release (fun())[]
---@field cleanup table<string, boolean>
---@field online? Addon.Index
---@field unavailable? boolean
---@field failure? string
---@field index? Addon.Index
---@field shipped? Addon.Index
local Store = {}
Store.__index = Store

--- 为一次命令或一代项目根目录保留所有使用中的共享修订。
---@param offline? boolean
---@param report fun(message: string)
---@return Addon.Store
function M.create(offline, report)
    return setmetatable({
        offline = offline or false,
        report = report,
        release = {},
        cleanup = {},
    }, Store)
end

--- 释放本次使用的所有修订，成功安装或更新后复查可淘汰的旧版本。
function Store:close()
    for _, release in ipairs(self.release) do release() end
    self.release = {}
    for name in pairs(self.cleanup) do
        local ok, err = pcall(cache.prune, name)
        if not ok then self.report('Kept previous revisions of ' .. name .. ': ' .. tostring(err)) end
    end
    self.cleanup = {}
end

Store.__close = Store.close

local function incompatible(name)
    return 'No compatible revision of ' .. name .. ' for LuaLS ' .. ls.env.version
end

local function missing(name)
    if fs.is_directory(ls.env.ROOT_PATH .. '/addons') then
        return 'The full LuaLS ' .. ls.env.version .. ' installation does not include a compatible ' .. name .. '.'
    end
    return 'Not available offline. Retry with the full LuaLS release for your platform from '
        .. 'https://github.com/LuaLS/vscode-lua/releases'
end

---@param self Addon.Store
---@param name string
---@return Addon.Revision?
---@return string?
---@return string?
local function bundled(self, name)
    local path = ls.env.ROOT_PATH .. '/addons/' .. name .. '.zip'
    if not fs.is_regular_file(path) then return nil end
    if not self.shipped then
        local data, err = catalog.read(true)
        if not data then return nil, err end
        self.shipped = data
    end
    local item = catalog.select(self.shipped.packages[name])
    if not item then return nil, incompatible(name) end
    return item, nil, path
end

---@param self Addon.Store
---@param name string
---@param update boolean
---@param current? Addon.Revision
---@return Addon.Revision?
---@return string?
---@return string?
local function obtain(self, name, update, current)
    if update and not self.offline then
        if not self.online and not self.failure then
            self.online, self.failure, self.unavailable = catalog.refresh()
            if self.unavailable and self.failure then self.report(self.failure .. '. Checking bundled declarations.') end
        end
        if self.online then
            local history = self.online.packages[name]
            if not history then return nil, 'Not found in the official addon index: ' .. name end
            local item = catalog.select(history)
            if not item then return nil, incompatible(name) end
            if current and item.revision <= current.revision then return current end
            local data, err, invalid = catalog.download(name, item)
            if data then return item, nil, data end
            if invalid then return nil, err end
            self.report(err .. '. Checking bundled declarations.')
        elseif not self.unavailable then
            return nil, self.failure
        end
    end
    local shipped, reason, path = bundled(self, name)
    if reason then return nil, reason end
    if current and (not shipped or current.revision >= shipped.revision) then return current end
    if shipped and path then
        local data, err = files.read(path, shipped.size)
        if not data then return nil, err end
        return shipped, nil, data
    end
    if self.offline or update then return nil, missing(name) end
    if not self.index then
        local index, err = catalog.read()
        if not index then return nil, err end
        self.index = index
    end
    local history = self.index.packages[name]
    if not history then return nil, 'Unknown package. Try luals addon refresh or --from <directory>.' end
    local item = catalog.select(history)
    if not item then return nil, incompatible(name) end
    local data, err = catalog.download(name, item)
    if not data then return nil, err end
    return item, nil, data
end

--- 按读取、补装或更新策略取得兼容的本机副本，项目打开时只读已解压的包。
---@param name string
---@param mode 'local'|'install'|'update'
---@return Addon.Package?
---@return string?
function Store:get(name, mode)
    if not files.name(name) then return nil, 'Invalid package name.' end
    local pkg, current, err = cache.acquire(name, self.release)
    if err then return nil, err end
    if mode == 'local' then
        if not pkg then return nil, 'Not installed. Run luals addon install.' end
        return pkg
    end
    if not current or mode == 'update' then
        local item, reason, bytes = obtain(self, name, mode == 'update', current)
        if not item then return nil, reason end
        if bytes then
            local ok, why = cache.publish(name, item, bytes)
            if not ok then return nil, why end
            pkg, current, err = cache.acquire(name, self.release)
            if not pkg then return nil, err or 'Could not reopen the installed package.' end
        end
    end
    self.cleanup[name] = true
    return pkg
end

return M
