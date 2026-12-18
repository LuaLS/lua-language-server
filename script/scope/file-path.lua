---@class Scope
local Scope = Class 'Scope'

---@alias Scope.FileMatch { uri: Uri, path: string, searcher: string, name: string }

---@param scope Scope
---@param name string
---@return string[]
local function searchRoots(scope, name)
    if name:sub(1, 1) == '/' or name:find('^%a:/') then
        return { '' }
    end
    local roots = {}
    local seen = ls.fs.newMap()
    local function add(uri)
        if uri and not seen[uri] then
            seen[uri] = true
            roots[#roots+1] = ls.uri.decode(uri)
        end
    end
    for _, path in ipairs(scope.config:get(scope.uri, 'Lua.workspace.dofileRoots') or {}) do
        add(scope:resolveLibraryUri(path))
    end
    add(scope.uri)
    return roots
end

---@param base string
---@param name string
---@return Uri
local function candidate(base, name)
    return ls.uri.encode(base == '' and ls.path.normalize(name) or ls.path.join(base, name))
end

---@param scope Scope
---@param uri Uri
---@param base string
---@param name string
---@return Scope.FileMatch
local function match(scope, uri, base, name)
    local relative = scope:getRelativePath(uri)
    local path = ls.uri.decode(uri):gsub('\\', '/')
    return {
        uri = uri,
        name = name,
        path = relative and path:sub(#ls.uri.decode(scope.uri) + 2) or path,
        searcher = base == '' and name or base:gsub('\\', '/'),
    }
end

--- 按项目文件搜索目录和项目根目录查找已收录的文件。
---@param path string
---@param firstOnly? boolean
---@return Scope.FileMatch[]
function Scope:findFilesByPath(path, firstOnly)
    local matches = {}
    if type(path) ~= 'string' or path == '' or not self.uri or self.standalone then
        return matches
    end
    local name = path:gsub('\\', '/')
    for _, base in ipairs(searchRoots(self, name)) do
        local pathUri = candidate(base, name)
        local uri = ls.file.get(pathUri)?.uri or pathUri
        local root = self:findRoot(uri)
        if root and root.kind ~= 'builtin' and root.uriSet[uri] then
            matches[#matches+1] = match(self, uri, base, name)
            if firstOnly then break end
        end
    end
    return matches
end

--- 补全文件路径，同名候选保留搜索顺序中的首个目标。
---@param prefix string
---@return Scope.FileMatch[]
function Scope:completeFilePath(prefix)
    local results = {}
    if type(prefix) ~= 'string' or not self.uri or self.standalone then return results end
    local partial = prefix:gsub('\\', '/')
    local dir = partial:match('^.*/') or ''
    local lower = partial:lower()
    local seen = ls.fs.newMap()
    for _, base in ipairs(searchRoots(self, partial)) do
        local folder = candidate(base, dir)
        local skip = #ls.uri.decode(folder) + 2
        for _, root in ipairs(self.roots) do
            if root.kind == 'builtin' then goto continue end
            if root.uri ~= folder and not ls.uri.relativePath(root.uri, folder)
            and not ls.uri.relativePath(folder, root.uri) then goto continue end
            for uri in pairs(root.uriSet) do
                if ls.uri.relativePath(uri, folder) then
                    local name = dir .. ls.uri.decode(uri):sub(skip):gsub('\\', '/')
                    if not seen[name] and name:sub(1, #lower):lower() == lower then
                        seen[name] = true
                        results[#results+1] = match(self, uri, base, name)
                    end
                end
            end
            ::continue::
        end
    end
    table.sort(results, function (a, b) return a.name < b.name end)
    return results
end
