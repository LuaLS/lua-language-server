local fs = require 'bee.filesystem'
local M = {}

local function projects(root)
    local config = ls.config.create(root)
    config:loadRC(root / '.luarc.json')
    local folders = config:get(root, 'Lua.workspace.folders')
    if #folders == 0 then
        return { root }
    end
    return folders
end

local function loadConfig(scope, root, folders)
    scope.clientRoot = root
    scope.config:setRoots(root, {})
    for _, folder in ipairs(folders) do
        if ls.uri.relativePath(folder, scope.uri) then
            scope.excludedProjects[#scope.excludedProjects+1] = folder
        end
    end
    if ls.args.CONFIGPATH ~= '' then
        local configPath = fs.absolute(fs.path(ls.args.CONFIGPATH)):string()
        scope.config:loadOverride(ls.uri.encode(configPath))
    end
    local dir = scope.uri
    while dir do
        scope.config:loadRC(dir / '.luarc.json')
        if dir == root then
            break
        end
        dir = ls.fs.parent(dir)
    end
end

---@async
local function scan(root, visit, finish)
    local folders = projects(root)
    for _, folder in ipairs(folders) do
        if folder ~= root and not ls.uri.relativePath(folder, root) or ls.fs.getType(folder) ~= 'directory' then
            return false, 'Invalid workspace folder: ' .. folder
        end
        local scope <close> = ls.scope.create('cli', folder)
        scope.snapshotThreads = ls.args.NUM_THREADS
        scope.checkAllFiles = true
        loadConfig(scope, root, folders)
        local status = scope:load({ watch = false }, function () end)
        scope.uris = status.uris
        table.sort(scope.uris)
        for _, uri in ipairs(scope.uris) do
            local kind = scope:findRoot(uri)?.kind
            if kind == 'workspace' or kind == 'shared' then
                local document = scope:getDocument(uri)
                if not document or not document.ast then
                    return false, 'Failed to load ' .. uri
                end
                if visit(scope, uri, document) == false then
                    return false, 'Document changed during diagnosis: ' .. uri
                end
            end
        end
        if finish and not finish(scope) then
            return false, 'Failed to finish checking ' .. folder
        end
    end
    return true
end

--- 加载各项目的生产快照，依次访问项目与共享源码，不启动文件监听。
---@param path string
---@param visit async fun(scope: Scope, uri: Uri, document: Document): boolean?
---@param finish? async fun(scope: Scope): boolean
---@return boolean
---@return string?
function M.each(path, visit, finish)
    if type(path) ~= 'string' or path == '' or not fs.is_directory(fs.path(path)) then
        return false, 'Expected a workspace directory: ' .. tostring(path)
    end
    if type(ls.args.CONFIGPATH) ~= 'string'
    or ls.args.CONFIGPATH ~= '' and not fs.is_regular_file(fs.path(ls.args.CONFIGPATH)) then
        return false, 'Expected a configuration file: ' .. tostring(ls.args.CONFIGPATH)
    end
    local threads = ls.args.NUM_THREADS
    if threads ~= nil and (math.type(threads) ~= 'integer' or threads < 1) then
        return false, 'Expected a positive integer for --num-threads'
    end
    if type(ls.args.MEM_LIMIT) ~= 'number' or ls.args.MEM_LIMIT <= 0 then
        return false, 'Expected a positive number for --mem-limit'
    end
    if type(ls.args.LOGPATH) ~= 'string' or type(ls.args.METAPATH) ~= 'string'
    or type(ls.args.LOCALE) ~= 'string' or type(ls.args.LOGLEVEL) ~= 'string' then
        return false, 'Missing log, meta or locale option value'
    end
    require 'master'
    require 'tools.mem-guard'.enable(ls.args.MEM_LIMIT)
    require 'filesystem'
    require 'scope'
    require 'config'
    require 'feature'
    local root = ls.uri.encode(fs.canonical(fs.path(path)):string())
    local done, success, reason = false, false, nil
    local function fail(message)
        done, reason = true, tostring(message)
        ls.eventLoop.stop()
    end
    ls.await.setErrorHandler(fail)
    ls.await.call(function () ---@async
        success, reason = scan(root, visit, finish)
        done = true
        ls.eventLoop.stop()
    end)
    if not done then
        ls.eventLoop.start(nil, fail)
    end
    return success, reason
end

return M
