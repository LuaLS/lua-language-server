local fs = require 'bee.filesystem'
local sys = require 'bee.sys'
local registry = require 'service.registry'
local files = require 'addon.files'
local catalog = require 'addon.catalog'
local manifest = require 'addon.package'
local M = {}

local function root(name)
    local home = files.home()
    if not home or not files.name(name) then return nil end
    return home .. '/packages/' .. name
end

local function folder(record)
    return 'r' .. record.revision .. '-' .. record.sha256
end

--- 枚举共享缓存中的候选包名，修订和内容仍由 acquire 校验。
---@return string[]
function M.names()
    local home = files.home()
    local names = {}
    if not home or not fs.is_directory(home .. '/packages') then return names end
    for path in fs.pairs(home .. '/packages') do
        local name = path:filename():string()
        if files.name(name) and fs.symlink_status(path):is_directory() then names[#names+1] = name end
    end
    return names
end

local function installed(base, name)
    local records = {}
    for path in fs.pairs(base) do
        local dir = path:filename():string()
        if not dir:match('^r%d+%-%x+$') or not fs.symlink_status(path):is_directory() then goto continue end
        local item = files.json(path:string() .. '/installed.json')
        if not item or item.name ~= name or not catalog.valid(item) or dir ~= folder(item) then goto continue end
        if not fs.symlink_status(path / 'content'):is_directory()
        or not fs.symlink_status(path / 'leases'):is_directory()
        or not fs.is_regular_file(path / 'content/config.json') then goto continue end
        records[#records+1] = item
        ::continue::
    end
    return records
end

local function idle(dir)
    for path in fs.pairs(dir .. '/leases') do
        if not path:filename():string():match('^[%d%.%-]+%.lock$')
        or not fs.symlink_status(path):is_regular_file() then return false end
        local handle = sys.filelock(path)
        if not handle then return false end
        handle:close()
    end
    return true
end

--- 在包锁内确认覆盖和占用状态，只淘汰本机已安装的完整旧修订。
---@param name string
function M.prune(name)
    local base = root(name)
    if not base or not fs.symlink_status(base):is_directory() then return end
    local lock <close> = registry.lock(base, 'install')
    if not lock then return end
    local records = installed(base, name)
    for _, old in ipairs(records) do
        for _, item in ipairs(records) do
            if not catalog.covers(item, old) then goto continue end
            if not manifest.open(name, base .. '/' .. folder(item) .. '/content') then goto continue end
            local dir = base .. '/' .. folder(old)
            if idle(dir) then
                local trash = base .. '/retired-' .. files.token()
                if pcall(fs.rename, dir, trash) then fs.remove_all(trash) end
            end
            break
            ::continue::
        end
    end
end

--- 在选定兼容修订后立即持有独立的占用锁，避免与其他进程的清理交错。
---@param name string
---@param release (fun())[]
---@return Addon.Package?
---@return Addon.Revision?
---@return string?
function M.acquire(name, release)
    local base = root(name)
    if not base or not fs.symlink_status(base):is_directory() then return nil end
    local lock <close>, err = registry.lock(base, 'install')
    if not lock then return nil, nil, err end
    local record = catalog.select(installed(base, name))
    if not record then return nil end
    local dir = base .. '/' .. folder(record)
    local pkg, why = manifest.open(name, dir .. '/content')
    if not pkg then return nil, nil, why end
    pkg.revision = record.revision
    local marker = dir .. '/leases/' .. files.token() .. '.lock'
    local handle, problem = sys.filelock(marker)
    if not handle then return nil, nil, problem end
    release[#release+1] = function ()
        handle:close()
        pcall(fs.remove, marker)
    end
    return pkg, record
end

--- 校验附件并安装到独立修订目录，旧副本保持可用。
---@param name string
---@param record Addon.Revision
---@param bytes string
---@return boolean
---@return string?
function M.publish(name, record, bytes)
    local base = root(name)
    if not base then return false, 'Cannot locate the local addon directory.' end
    if #bytes ~= record.size or require 'addon.sha256'.digest(bytes) ~= record.sha256 then
        return false, 'Archive size or SHA-256 mismatch for ' .. name
    end
    local ready, err = files.mkdir(base)
    if not ready then return false, err end
    if not fs.symlink_status(base):is_directory() then return false, 'Invalid cache: ' .. base end
    local tmp = base .. '/incoming-' .. files.token()
    if not fs.create_directory(tmp) then return false, 'Cannot prepare ' .. tmp end
    local cleanup <close> = function () pcall(fs.remove_all, tmp) end
    local content = tmp .. '/content'
    local ok, why = require 'addon.archive'.extract(bytes, content)
    if not ok then return false, why end
    local pkg, reason = manifest.open(name, content)
    if not pkg then return false, reason end
    if not ls.util.equal(pkg.dependencies, record.dependencies) then return false, 'Dependency mismatch: ' .. name end
    local metadata = { name = name }
    for key, value in pairs(record) do metadata[key] = value end
    local saved, problem = files.write(tmp .. '/installed.json', ls.json.encode(metadata))
    if not saved then return false, problem end
    if not fs.create_directory(tmp .. '/leases') then return false, 'Cannot create leases for ' .. name end
    local lock <close>, issue = registry.lock(base, 'install')
    if not lock then return false, issue end
    local current = catalog.select(installed(base, name))
    if current and current.revision >= record.revision then return true end
    local dest = base .. '/' .. folder(record)
    if fs.symlink_status(dest):exists() then return false, 'Incomplete local installation: ' .. dest end
    local moved, errorText = files.place(tmp, dest)
    if not moved then return false, 'Cannot install ' .. name .. ': ' .. tostring(errorText) end
    return true
end

return M
