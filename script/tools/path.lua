---@class LuaLS.Path
local M = {}

---@param path string
---@return string root
---@return string body
local function splitRoot(path)
    path = path:gsub('\\', '/')
    local host, share, body = path:match('^//([^/]+)/+([^/]+)(.*)$')
    if host and share and body then
        return '//' .. host .. '/' .. share .. '/', body
    end
    local root = path:match('^[A-Za-z]:/?') or path:match('^/') or ''
    return root, path:sub(#root + 1)
end

---判断路径是否从根目录开始，盘符后的相对路径仍为相对路径。
---@param path string
---@return boolean
function M.isAbsolute(path)
    local root = splitRoot(path)
    return root:sub(-1) == '/'
end

---@param path string
---@return string dir
---@return string name
local function splitName(path)
    local root, body = splitRoot(path)
    body = body:gsub('/+', '/'):gsub('^/', ''):gsub('/$', '')
    local dir, name = body:match('^(.*)/([^/]*)$')
    if dir and name then
        return root .. dir, name
    end
    if root:sub(-1) ~= '/' then
        return root .. '.', body
    end
    return root, body
end

---取路径所在目录，单独的文件名返回当前目录。
---@param path string
---@return string
function M.dirname(path)
    local dir = splitName(path)
    return dir
end

---取最后一个路径分量，根目录返回空字符串。
---@param path string
---@return string
function M.basename(path)
    local _, name = splitName(path)
    return name
end

---取带点的最后一段扩展名，忽略隐藏文件名的首点。
---@param path string
---@return string
function M.extname(path)
    local name = M.basename(path)
    if name == '..' then
        return ''
    end
    return name:match('^.+(%.[^.]*)$') or ''
end

---@param parts string[]
---@param absolute boolean
---@param path string
local function append(parts, absolute, path)
    for part in path:gmatch('[^/\\]+') do
        if part == '..' then
            if #parts > 0 and parts[#parts] ~= '..' then
                parts[#parts] = nil
            elseif not absolute then
                parts[#parts+1] = part
            end
        elseif part ~= '.' then
            ---@cast part string
            parts[#parts+1] = part
        end
    end
end

---从基准路径依次拼接相对路径，按目录层级整理结果。
---@param base string
---@param ... string
---@return string
function M.join(base, ...)
    local root, body = splitRoot(base)
    local absolute = root:sub(-1) == '/'
    local parts = {}
    append(parts, absolute, body)
    for i = 1, select('#', ...) do
        local part = select(i, ...)
        append(parts, absolute, part)
    end
    if not absolute and #parts == 0 then
        return root .. '.'
    end
    return root .. table.concat(parts, '/')
end

---统一分隔符为正斜杠，折叠重复分隔符、当前目录和可抵消的上级目录。
---@param path string
---@return string
function M.normalize(path)
    return M.join(path)
end

return M
