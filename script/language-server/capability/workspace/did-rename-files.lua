local workspaceEdit = require 'language-server.workspace-edit'

---@type LSP.FileOperationRegistrationOptions
local watched = { filters = { { scheme = 'file', pattern = { glob = '**/*' } } } }
ls.capability.registerCapability.workspace = {
    fileOperations = { didCreate = watched, didRename = watched, didDelete = watched },
}

---@type table<string, 'create' | 'delete'>
local events = {
    ['workspace/didCreateFiles'] = 'create',
    ['workspace/didDeleteFiles'] = 'delete',
}
for method, event in pairs(events) do
    ls.capability.register(method, function (server, params) ---@async
        for _, scope in ipairs(server.scopes) do
            ls.scope.waitReady(scope.uri)
            for _, file in ipairs(params.files) do
                scope:refreshClientPath(file.uri, event)
            end
        end
    end)
end

ls.capability.register('workspace/didRenameFiles', function (server, params, task) ---@async
    for _, scope in ipairs(server.scopes) do
        ls.scope.waitReady(scope.uri)
        for _, file in ipairs(params.files) do
            scope:refreshClientPath(file.oldUri, 'delete')
            scope:refreshClientPath(file.newUri, 'create')
        end
    end
    if not server.client.capabilities.workspace?.applyEdit then
        return
    end
    local changes, versions = {}, {}
    for _, scope in ipairs(server.scopes) do
        ls.scope.waitReady(scope.uri)
        local moves = ls.feature.edits.moves(scope, params.files)
        if not next(moves) then
            goto continue
        end
        for _, uri in ipairs(ls.util.getTableKeys(scope.documents, true)) do
            if scope:testUri(uri) == 'workspace' and ls.scope.find(uri) == scope then
                local ast, document = ls.feature.helper.awaitSnapshot(uri)
                if ast and document then
                    local edits = ls.feature.edits.modules(scope, uri, ast, document.text, moves)
                    if #edits > 0 then
                        versions[document] = document.version
                        local converter = document:makeLSPConverter(server.positionEncoding)
                        local items = {}
                        for _, edit in ipairs(edits) do
                            items[#items+1] = { range = converter:range(edit.range), newText = edit.text }
                        end
                        changes[moves[uri] or uri] = items
                    end
                end
                task:delay()
            end
        end
        ::continue::
    end
    if not next(changes) then
        return
    end
    local title = '更新模块路径'
    local answer = server.client:awaitRequest('window/showMessageRequest', {
        type = 3, message = '是否更新移动文件的模块引用？', actions = { { title = title } },
    })
    if answer?.title ~= title then
        return
    end
    for document, version in pairs(versions) do
        if not IsValid(document) or document.version ~= version then
            return
        end
    end
    workspaceEdit.apply(server, title, changes)
end)
