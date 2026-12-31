local fs = require 'bee.filesystem'
local process = require 'bee.subprocess'
local platform = require 'bee.platform'
local files = require 'addon.files'
local M = {}

---@class Addon.Revision
---@field revision integer
---@field minimum string
---@field release string
---@field size integer
---@field sha256 string
---@field dependencies string[]

---@class Addon.Index
---@field format integer
---@field packages table<string, Addon.Revision[]>
---@field descriptions? table<string, string>

local releases = 'https://github.com/LuaLS/LLS-Addons/releases/'
local maxIndex = 16 * 1024 * 1024

local function version(text)
    if type(text) ~= 'string' then return nil end
    local a, b, c = text:match('^(%d+)%.(%d+)%.(%d+)$')
    if not a or #a > 6 or #b > 6 or #c > 6 then return nil end
    return (tonumber(a) * 1000000 + tonumber(b)) * 1000000 + tonumber(c)
end

--- 校验单条修订记录，下载位置只允许由官方批次和包名生成。
---@param item Addon.Revision
---@return boolean
function M.valid(item)
    if type(item) ~= 'table' or math.type(item.revision) ~= 'integer' or item.revision < 1
    or not version(item.minimum) or not files.name(item.release)
    or type(item.sha256) ~= 'string' or #item.sha256 ~= 64 or not item.sha256:match('^%x+$')
    or math.type(item.size) ~= 'integer' or item.size < 1 or item.size > 32 * 1024 * 1024
    or type(item.dependencies) ~= 'table' or ls.json.isObject(item.dependencies) then
        return false
    end
    for _, name in ipairs(item.dependencies) do
        if not files.name(name) then return false end
    end
    return true
end

local function validate(data)
    if type(data) ~= 'table' or data.format ~= 1 or type(data.packages) ~= 'table'
    or not next(data.packages) or data.descriptions and type(data.descriptions) ~= 'table' then
        return false
    end
    local seen = {}
    for name, history in pairs(data.packages) do
        if not files.name(name) or seen[name:lower()] or type(history) ~= 'table'
        or #history == 0 or ls.json.isObject(history) then return false end
        seen[name:lower()] = true
        local revision = 0
        for _, item in ipairs(history) do
            if not M.valid(item) or item.revision <= revision then return false end
            revision = item.revision
            for _, id in ipairs(item.dependencies) do
                if not data.packages[id] or id == name then return false end
            end
        end
    end
    for name, text in pairs(data.descriptions or {}) do
        if not data.packages[name] or type(text) ~= 'string' or text:find('%c') then return false end
    end
    return true
end

--- 判断较新的修订能否覆盖旧修订支持的全部服务器版本。
---@param newer Addon.Revision
---@param older Addon.Revision
---@return boolean
function M.covers(newer, older)
    local first, prior = version(newer.minimum), version(older.minimum)
    return newer.revision > older.revision and first ~= nil and prior ~= nil and first <= prior
end

--- 在同一包的修订中按服务器版本选择最新兼容修订。
---@param history? Addon.Revision[]
---@param server? string
---@return Addon.Revision?
function M.select(history, server)
    local current = version((server or ls.env.version):match('^%d+%.%d+%.%d+'))
    if not current or not history then return nil end
    local found
    for _, item in ipairs(history) do
        local minimum = version(item.minimum)
        if minimum and minimum <= current and (not found or item.revision > found.revision) then
            found = item
        end
    end
    return found
end

--- 只读本地索引，全量版的归档始终对应安装目录中的索引。
---@param bundled? boolean
---@return Addon.Index?
---@return string?
function M.read(bundled)
    local home = files.home()
    local path = ls.env.ROOT_PATH .. '/script/addon/index.json'
    if not bundled and home and fs.exists(home .. '/index.json') then path = home .. '/index.json' end
    local data, err = files.json(path)
    if not data then return nil, err end
    if not validate(data) then return nil, 'Invalid addon index: ' .. path end
    return data
end

---@param options bee.subprocess.spawn_args
---@param limit integer
---@return integer
---@return string?
---@return string?
local function download(limit, options)
    local child, err = process.spawn(options)
    if not child then return -1, nil, tostring(err) end
    local stdout, stderr = child.stdout, child.stderr
    if not stdout or not stderr then
        child:kill()
        child:wait()
        return -1, nil, 'Cannot read download output.'
    end
    local content = stdout:read(limit + 1)
    stdout:close()
    local message = stderr:read('a')
    stderr:close()
    local code, waitError = child:wait()
    if not code then return -1, nil, waitError end
    return code, content, message
end

--- 按固定的 HTTPS 地址获取有大小上限的索引或单包。
---@param url string
---@param limit integer
---@return ...[string] | ...[nil, string, boolean?]
function M.fetch(url, limit)
    local curl = 'curl'
    if platform.os == 'windows' then
        curl = (os.getenv('SystemRoot') or 'C:/Windows') .. '/System32/curl.exe'
    end
    local code, content, message = download(limit, {
        curl, '-q', '-fsSL', '--proto', '=https', '--proto-redir', '=https',
        '--connect-timeout', '8', '--max-time', '60', '--max-filesize', tostring(limit),
        '--max-redirs', '5', '--', url,
        stdout = true, stderr = true, console = 'disable', hideWindow = true,
    })
    if platform.os == 'windows' and code == 35 then
        local windows = require 'addon.windows-download'
        if windows.retry(code, message) then
            code, content, message = download(limit, windows.request(url, limit))
        end
    end
    if code == 63 or content and #content > limit then
        return nil, 'Download size limit exceeded: ' .. url, true
    end
    if code ~= 0 or not content then
        return nil, 'Cannot download ' .. url .. ' (' .. (message or 'download failed'):gsub('%s+$', '') .. ')'
    end
    return content
end

--- 刷新经过结构校验的本地目录，下载失败时保留旧索引。
---@return Addon.Index?
---@return string?
---@return boolean? unavailable
function M.refresh()
    local home = files.home()
    if not home then return nil, 'Cannot locate the local addon directory.' end
    local raw, err, invalid = M.fetch(releases .. 'latest/download/index.json', maxIndex)
    if not raw then return nil, err, not invalid end
    local index = files.decode(raw, 'official index')
    if not index or not validate(index) then return nil, 'Invalid official addon index.' end
    local ready, why = files.mkdir(home)
    if not ready then return nil, why end
    local saved, reason = files.replace(home .. '/index.json', raw)
    if not saved then return nil, reason end
    return index
end

--- 按本机索引指定的发布批次获取单包附件。
---@param name string
---@param item Addon.Revision
---@return ...[string] | ...[nil, string, boolean?]
function M.download(name, item)
    return M.fetch(releases .. 'download/' .. item.release .. '/' .. name .. '.zip', item.size)
end

---@class Addon.SearchInfo
---@field sha256 string
---@field description? string
---@field en? string
---@field tags? string[]
---@field apis string
---@field features table<string, Addon.Feature>

--- 读取随发行物提供的可选检索信息，仅在声明包摘要一致时使用。
---@return table<string, Addon.SearchInfo>
function M.searchIndex()
    return files.json(ls.env.ROOT_PATH .. '/script/addon/search.json') or {}
end

--- 在本地索引中按包名、描述、标签和 API 检索声明包。
---@param text? string
---@param output fun(message: string)
---@return boolean
---@return string?
function M.search(text, output)
    local data, err = M.read()
    if not data then return false, err end
    local query = (text or ''):lower()
    local details = M.searchIndex()
    local found = false
    for _, name in ipairs(ls.util.getTableKeys(data.packages, true)) do
        local description = data.descriptions?[name] or ''
        local item = M.select(data.packages[name])
        local info = details[name]
        local keywords = name .. ' ' .. description
        if info and info.sha256 == item?.sha256 then
            description = info.en or description
            local tags = table.concat(info.tags or {}, ' #')
            keywords = table.concat({ keywords, description, info.description or '', '#' .. tags, info.apis }, ' ')
        end
        if keywords:lower():find(query, 1, true) then
            local state = item and 'r' .. item.revision or 'incompatible with LuaLS ' .. ls.env.version
            local line = '{} [{}] {}' % { name, state, description }
            output((line:gsub(' +$', '')))
            found = true
        end
    end
    if not found then output('No matches in the local index. Try luals addon refresh.') end
    return true
end

return M
