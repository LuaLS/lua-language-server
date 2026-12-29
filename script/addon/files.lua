local fs = require 'bee.filesystem'
local platform = require 'bee.platform'
local process = require 'bee.subprocess'
local time = require 'bee.time'
local M = {}

--- 返回当前用户跨项目共用的声明包目录。
---@return string?
function M.home()
    local base = os.getenv('LUALS_ADDON_DIR')
    if base and base ~= '' then return M.absolute(base) end
    if platform.os == 'windows' then
        local dir = os.getenv('LOCALAPPDATA')
        if dir and dir ~= '' then return dir .. '/LuaLS/addons' end
    else
        local dir = os.getenv('XDG_DATA_HOME')
        if dir and dir ~= '' then return dir .. '/luals/addons' end
    end
    local home = os.getenv('HOME')
    if home and home ~= '' then return home .. '/.local/share/luals/addons' end
    return nil
end

--- 规范化相对调用目录或指定目录的路径。
---@param path string
---@param base? string
---@return string
function M.absolute(path, base)
    local p = fs.path(path)
    if base and p:is_relative() then p = fs.path(base) / p end
    local name = fs.absolute(p):lexically_normal():string():gsub('\\', '/')
    return (name:gsub('([^:])/+$', '%1'))
end

--- 将物理路径换算为配置文件中的路径，跨盘符时保留绝对路径。
---@param path string
---@param dir string
---@return string
function M.relative(path, dir)
    local ok, rel = pcall(fs.relative, fs.path(path), fs.path(dir))
    if not ok then return path end
    local s = rel:string():gsub('\\', '/')
    if s == '' or rel:is_absolute() then return path end
    if s == '.' or s == '..' or s:sub(1, 3) == '../' then return s end
    return './' .. s
end

local function reserved(s)
    local stem = s:lower():match('^[^.]+')
    return stem == 'con' or stem == 'aux' or stem == 'nul' or stem == 'prn'
        or stem and (stem:match('^com%d$') or stem:match('^lpt%d$'))
end

--- 检查包名是否可作为独立目录名。
---@param name string
---@return boolean
function M.name(name)
    return type(name) == 'string' and #name <= 128
       and name:find('^[%w_][%w._%-]*$') ~= nil and name:sub(-1) ~= '.' and not reserved(name)
end

--- 检查包内文件路径，禁止越界、别名和跨平台不安全的路径。
---@param path string
---@return boolean
function M.member(path)
    if type(path) ~= 'string' or path == '' or #path > 4096
    or path:find('[\\%c:*?"<>|]') or path:find('//', 1, true)
    or path:sub(1, 1) == '/' or path:sub(-1) == '/' or not utf8.len(path) then
        return false
    end
    for part in path:gmatch('[^/]+') do
        if part:find('[. ]$') or reserved(part) then return false end
    end
    return true
end

--- 读取有长度限制的二进制文件。
---@param path string
---@param limit? integer
---@return string?
---@return string?
function M.read(path, limit)
    local f <close>, err = io.open(path, 'rb')
    if not f then return nil, err end
    local size = f:seek('end')
    if not size or size > (limit or 16 * 1024 * 1024) or not f:seek('set') then
        return nil, 'Cannot read file or size limit exceeded: ' .. path
    end
    local data = f:read('a')
    if not data or #data ~= size then return nil, 'Incomplete read: ' .. path end
    return data
end

--- 解析 JSONC，保留布尔值、空数组与空对象。
---@param data string
---@param path string
---@return table?
---@return string?
function M.decode(data, path)
    local ok, obj = pcall(ls.json.decode_jsonc, (data:gsub('^\239\187\191', '')))
    if not ok or type(obj) ~= 'table' or not ls.json.isObject(obj) then
        return nil, 'Invalid JSON object: ' .. path
    end
    return obj
end

--- 读取配置对象并返回原文供保留格式的编辑使用。
---@param path string
---@return table?
---@return string?
---@return string?
function M.json(path)
    local raw, err = M.read(path)
    if not raw then return nil, err end
    local obj, why = M.decode(raw, path)
    return obj, why, raw
end

--- 创建目录，失败时返回可读原因。
---@param dir string
---@return boolean
---@return string?
function M.mkdir(dir)
    local ok = pcall(fs.create_directories, dir)
    if not ok or not fs.is_directory(dir) then return false, 'Cannot create directory: ' .. dir end
    return true
end

local sequence = 0

--- 为当前进程生成独立的临时文件名。
---@return string
function M.token()
    sequence = sequence + 1
    return '{}-{}-{}' % { process.get_id(), time.monotonic(), sequence }
end

--- 写入新文件，关闭时一并检查落盘结果。
---@param path string
---@param data string
---@return boolean
---@return string?
function M.write(path, data)
    if fs.symlink_status(path):exists() then return false, 'File exists: ' .. path end
    local f, err = io.open(path, 'wb')
    if not f then return false, err end
    local written = f:write(data)
    if not f:close() or not written then return false, 'Cannot write file: ' .. path end
    return true
end

--- 在同一目录中完整写出后替换文件。
---@param path string
---@param data string
---@return boolean
---@return string?
function M.replace(path, data)
    local tmp = path .. '.next-' .. M.token()
    local ok, err = M.write(tmp, data)
    if not ok then return false, err end
    if not pcall(fs.rename, tmp, path) then
        pcall(fs.remove, tmp)
        return false, 'Cannot replace file: ' .. path
    end
    return true
end

--- 检查安装目的地是否不存在或为空目录。
---@param dir string
---@return boolean
---@return string?
function M.available(dir)
    local status = fs.symlink_status(dir)
    if status:type() == 'not_found' then return true end
    if status:is_directory() then
        local empty = true
        for _ in fs.pairs(dir) do
            empty = false
            break
        end
        if empty then return true end
    end
    return false, 'Installation destination is occupied: ' .. dir
end

--- 移动新建目录，在 Windows 上为短暂的文件占用保留有限的重试机会。
---@param tmp string
---@param dest string
---@return boolean
---@return string?
function M.place(tmp, dest)
    for attempt = 1, 6 do
        if fs.symlink_status(dest):exists() then return false, 'Destination exists: ' .. dest end
        local ok, err = pcall(fs.rename, tmp, dest)
        if ok then return true end
        if platform.os ~= 'windows' or attempt == 6 then return false, tostring(err) end
        require 'bee.thread'.sleep(10 << (attempt - 1))
    end
    return false, 'Cannot move to ' .. dest
end

--- 在完整构建并校验目录后将其移到目的地。
---@param dest string
---@param populate fun(dir: string): boolean, string?
---@return boolean
---@return string?
function M.stage(dest, populate)
    local available, reason = M.available(dest)
    if not available then return false, reason end
    local tmp = dest .. '.stage-' .. M.token()
    local ready, err = M.mkdir(fs.path(dest):parent_path():string())
    if not ready then return false, err end
    if not fs.create_directory(tmp) then return false, 'Cannot create: ' .. tmp end
    local cleanup <close> = function () pcall(fs.remove_all, tmp) end
    local success, why = populate(tmp)
    if not success then return false, why end
    local free, problem = M.available(dest)
    if not free then return false, problem end
    local existing = fs.is_directory(dest)
    if existing and not fs.remove(dest) then return false, 'Cannot prepare: ' .. dest end
    local moved, errorText = M.place(tmp, dest)
    if not moved then
        if existing then pcall(fs.create_directory, dest) end
        return false, errorText
    end
    return true
end

local function copyDirectory(source, dest)
    for path in fs.pairs(source) do
        local name = path:filename():string()
        local lower = name:lower()
        if lower == '.git' or lower == '.svn' or lower == '.hg' then goto continue end
        if not M.member(name) then return false, 'Invalid package path: ' .. name end
        local status = fs.symlink_status(path)
        local target = dest .. '/' .. name
        if status:is_directory() then
            if not fs.create_directory(target) then return false, 'Cannot create ' .. target end
            local copied, why = copyDirectory(path, target)
            if not copied then return false, why end
        elseif status:is_regular_file() then
            fs.copy_file(path, target)
        else
            return false, 'Unsupported package file: ' .. name
        end
        ::continue::
    end
    return true
end

--- 将一个已展开的本地声明包复制到新目录，不跟随符号链接。
---@param src string
---@param dest string
---@return boolean
---@return string?
function M.copy(src, dest)
    local origin = fs.canonical(fs.path(src)):string()
    local relative = M.relative(dest, origin)
    if relative == '.' or relative:sub(1, 2) == './' then
        return false, 'Cannot install into the source directory: ' .. dest
    end
    return M.stage(dest, function (tmp)
        return copyDirectory(src, tmp)
    end)
end

return M
