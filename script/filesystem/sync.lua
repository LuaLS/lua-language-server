local fs = require 'bee.filesystem'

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

ls.fs = FileSystem
