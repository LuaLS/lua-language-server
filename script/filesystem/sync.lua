local fs = require 'bee.filesystem'
local windows = require 'bee.platform'.os == 'windows'

---@class FileSystem
local FileSystem = Class 'FileSystem'

---@type 'sync' | 'async'
FileSystem.mode = 'sync'

---@param uri Uri
---@return Uri[]?
function FileSystem.getChilds(uri)
    local childs = {}
    for path in ls.fsu.listDirectory(ls.uri.decode(uri)) do
        childs[#childs+1] = ls.uri.encode(path:string())
    end
    return childs
end

---@param uri Uri
---@return 'file'|'directory'|'symlink'|nil
function FileSystem.getTypeWithSymlink(uri)
    local ftype = fs.status(fs.path(ls.uri.decode(uri))):type()
    if ftype == 'regular' then
        return 'file'
    end
    if ftype == 'directory' then
        return 'directory'
    end
    if ftype == 'symlink' then
        return 'symlink'
    end
    return nil
end

---@param uri Uri
---@return 'file'|'directory'|nil
function FileSystem.getType(uri)
    local ftype = fs.status(fs.path(ls.uri.decode(uri))):type()
    if ftype == 'regular' then
        return 'file'
    end
    if ftype == 'directory' then
        return 'directory'
    end
    return nil
end

--- 按输入顺序批量读取文件字节数，无法获取时返回负值。
---@param uris Uri[]
---@return integer[]
function FileSystem.fileSizes(uris)
    local sizes = {}
    for i, uri in ipairs(uris) do
        local ok, bytes = pcall(fs.file_size, fs.path(ls.uri.decode(uri)))
        sizes[i] = ok and bytes or -1
    end
    return sizes
end

---@param uri Uri
---@return string?
function FileSystem.read(uri)
    return ls.util.loadFile(ls.uri.decode(uri))
end

---@param uri Uri
---@param content string
---@return boolean
function FileSystem.write(uri, content)
    local path = ls.uri.decode(uri)
    fs.create_directories(fs.path(path):parent_path())
    return ls.util.saveFile(path, content)
end

---@param uri Uri
---@return Uri
function FileSystem.parent(uri)
    local parent = uri
        : gsub('[^/]+$', '')
        : gsub('/$', '')
    return parent
end

---@param uri Uri
---@return boolean
function FileSystem.remove(uri)
    return fs.remove(fs.path(ls.uri.decode(uri)))
end

---@return table<string, any>
function FileSystem.newMap()
    if ls.env.IGNORE_CASE then
        return ls.tools.caselessTable.create()
    else
        return {}
    end
end

---@param uri Uri
---@param base Uri
---@return Uri?
function FileSystem.relative(uri, base)
    if uri:sub(1, #base) == base then
        return uri:sub(#base + 1)
    end
    return nil
end

---@alias FileSystem.Resource { allowed: boolean, bytes?: string }

local function resourcePath(uri)
    if type(uri) ~= 'string' or not ls.uri.isFile(uri) then
        return nil
    end
    local path = ls.uri.decode(uri)
    if path:find('\0', 1, true) or not fs.path(path):is_absolute() then
        return nil
    end
    if windows then
        path = path:gsub('\\', '/')
        if path:match('^%a:/') then
            if path:find(':', 3, true) then
                return nil
            end
        elseif not path:match('^//[^/?%.][^/]*/[^/]+') or path:find(':', 1, true) then
            return nil
        end
    end
    return path
end

local function canonical(path)
    local ok, resolved = pcall(fs.canonical, path)
    if ok then
        return resolved
    end
    return nil
end

local function readResource(path, root, checkOnly)
    local prefix = root:gsub('/+$', '') .. '/'
    local head = path:sub(1, #prefix)
    if head ~= prefix and not (windows and head:lower() == prefix:lower()) then
        return nil
    end
    local relative = path:sub(#prefix + 1)
    if relative == '' or relative:sub(-1) == '/' then
        return nil
    end
    for name in relative:gmatch('[^/]+') do
        if name == '..' or windows and name ~= '.' and name:find('[%. ]$') then
            return nil
        end
    end
    local current = canonical(fs.path(root))
    if not current or not fs.is_directory(current) then
        return nil
    end
    local base = current:string():gsub('/+$', '') .. '/'
    for name, pos in relative:gmatch('([^/]+)()') do
        local child = current / name
        if fs.symlink_status(child):type() == 'not_found' then
            return { allowed = true }
        end
        local resolved = canonical(child)
        if not resolved then
            return nil
        end
        local actual = resolved:string()
        if actual:sub(1, #base) ~= base and actual ~= base:sub(1, -2) then
            return nil
        end
        if pos > #relative then
            if not fs.is_regular_file(resolved) then
                return nil
            end
            if checkOnly then return { allowed = true } end
            return { allowed = true, bytes = ls.fsu.loadFile(resolved, true) }
        end
        if not fs.is_directory(resolved) then
            return nil
        end
        current = resolved
    end
    return nil
end

--- 已管理的文本也要核对实际目标，无需再次读取内容。
---@param uri Uri
---@param rootUri Uri
---@return boolean
function FileSystem.checkResource(uri, rootUri)
    local path = resourcePath(uri)
    local root = resourcePath(rootUri)
    if not path or not root then return false end
    return readResource(path, root, true) ~= nil
end

--- 逐级核对资源实际位置，仅从指定根目录内的普通文件读取原始字节。
---@param uri Uri
---@param rootUri Uri
---@return FileSystem.Resource
function FileSystem.readResource(uri, rootUri)
    local path = resourcePath(uri)
    local root = resourcePath(rootUri)
    if path and root then
        local result = readResource(path, root)
        if result then
            return result
        end
    end
    return { allowed = false }
end

ls.fs = FileSystem
