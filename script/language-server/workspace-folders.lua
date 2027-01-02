local fs = require 'bee.filesystem'

---@param uri Uri
---@return boolean
local function canLoad(uri)
    if type(uri) ~= 'string' or not ls.uri.isFile(uri) then return false end
    local serve = ls.args.SERVE_PATH
    if serve and uri == ls.uri.encode(serve) then return true end
    local path = fs.path(ls.uri.decode(uri)):lexically_normal():string():gsub('\\', '/')
    return path ~= '.' and not path:match('^/*$') and not path:match('^%a:/*$')
end

--- 只登记可加载的客户端工作区，先收集各根的名称再解析跨目录引用。
---@param names table<Uri, string>
---@param folders? LSP.WorkspaceFolder[]
---@param root? Uri
---@return LSP.WorkspaceFolder[]
return function (names, folders, root)
    local result = {}
    if folders and #folders > 0 then
        for _, folder in ipairs(folders) do
            if canLoad(folder.uri) then
                names[folder.uri] = folder.name
                result[#result+1] = folder
            else
                log.warn('Ignoring unsupported workspace folder:', folder.uri)
            end
        end
    elseif type(root) == 'string' and root ~= '' then
        if canLoad(root) then
            result[1] = { uri = root, name = root }
        else
            log.warn('Ignoring unsupported workspace folder:', root)
        end
    end
    return result
end
