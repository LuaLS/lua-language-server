---@param config Config
---@param name string
---@return Uri?
local function namedFolder(config, name)
    local references = config.libraryFolderReferences or {}
    config.libraryFolderReferences = references
    references[name] = true
    local found
    for uri, folder in pairs(config.workspaceFolderNames or {}) do
        if folder == name then
            if found then return nil end
            found = uri
        end
    end
    return found
end

--- 在库路径与配置目录拼接前展开变量，保留 Addon 挂载入口的路径校验。
---@param config Config
---@param path string
---@return string?
return function (config, path)
    if path:sub(1, 9) == '${addons}' then return path end
    local home = path == '~' or path:find('^~[/\\]')
    if not home and not path:find('$', 1, true) then return path end
    local original = path
    if path:find('^%$[%w_]') then
        path = path:gsub('%$([%w_]+)', '${env:%1}')
    end
    local missing
    path = path:gsub('%${([^}]*)}([/\\]?)', function (key, separator)
        local value
        if key == 'workspaceFolder' then
            value = ls.uri.decode(config.clientRoot)
        elseif key:find('^workspaceFolder:') then
            local uri = namedFolder(config, key:sub(#'workspaceFolder:' + 1))
            if uri then value = ls.uri.decode(uri) end
        elseif key:sub(1, 4) == 'env:' then
            value = os.getenv(key:sub(5))
        else
            return nil
        end
        if not value or value == '' then
            missing = true
            return nil
        end
        if separator ~= '' then return value:gsub('[/\\]+$', '') .. '/' end
        return value
    end)
    if home then
        local base = ls.util.expandPath('~')
        if base == '~' or base == '' then missing = true end
        if path == '~' then
            path = base
        else
            path = base:gsub('[/\\]+$', '') .. path:sub(2)
        end
    end
    if missing then
        log.warn('[Config] Cannot resolve workspace.library path: {}' % { original })
        return nil
    end
    if path == original then return path end
    path = path:gsub('\\', '/')
    if path:find('^%a:/$') then return ls.uri.encode(path) end
    if path:find('^%a:/') or path:sub(1, 1) == '/' then
        return config:resolvePath(ls.uri.encode(path), '')
    end
    return path
end
