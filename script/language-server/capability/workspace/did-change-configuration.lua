local class = require 'class'
local registerFolders = require 'language-server.workspace-folders'

ls.capability.registerCapability.workspace = {
    workspaceFolders = { supported = true, changeNotifications = true },
}

ls.capability.register('$/addons/changed', function (server, params)
    if type(params) ~= 'table' or type(params.revisions) ~= 'table' then return end
    for _, scope in ipairs(server.scopes) do
        for name, previous in pairs(scope.addonRevisions or {}) do
            local revision = params.revisions[name]
            if math.type(revision) == 'integer' and revision > 0 and revision ~= previous then
                scope:reload({})
                break
            end
        end
    end
end)

ls.capability.register('workspace/didChangeWorkspaceFolders', function (server, params)
    local names = server.workspaceFolderNames
    local changed = {}
    for _, folder in ipairs(params.event.removed) do
        local name = names[folder.uri] or folder.name
        if name then changed[name] = true end
        names[folder.uri] = nil
        for i = #server.scopes, 1, -1 do
            local scope = server.scopes[i]
            if scope.clientRoot == folder.uri and not scope.standalone then
                table.remove(server.scopes, i)
                scope:remove()
            end
        end
    end
    local added = registerFolders(names, params.event.added)
    for _, folder in ipairs(added) do
        if folder.name then changed[folder.name] = true end
    end
    for _, scope in ipairs(server.scopes) do
        local references = scope.config.libraryFolderReferences
        if references then
            for name in pairs(references) do
                if changed[name] then
                    scope.config:setRoots(scope.clientRoot, scope.includeUris)
                    scope:reload({})
                    break
                end
            end
        end
    end
    for _, folder in ipairs(added) do
        server:addFolder(folder.uri, folder.name)
    end
    server:reconcileFolders()
end)

---@async
ls.capability.register('workspace/didChangeConfiguration', function (server, params)
    if type(params.settings) == 'table' then
        server.settings = params.settings.Lua or params.settings
    end
    for _, scope in ipairs(server.scopes) do
        local previous = scope.configRevision > 0 and ls.util.deepCopy(scope.config.clientMap)
        if server:loadClientConfig(scope) and class.isValid(scope)
        and not ls.util.equal(previous, scope.config.clientMap) then
            scope:reload({})
        end
    end
end)
