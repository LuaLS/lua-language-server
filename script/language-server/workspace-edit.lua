---@class LanguageServer.WorkspaceEdit
local M = {}

--- 为支持版本检查的客户端构造文档编辑。
---@param server LanguageServer
---@param changes table<Uri, LSP.TextEdit[]>
---@return LSP.WorkspaceEdit
function M.make(server, changes)
    if not server.client.capabilities.workspace?.workspaceEdit?.documentChanges then
        return { changes = changes }
    end
    local documents = {}
    for _, uri in ipairs(ls.util.getTableKeys(changes, true)) do
        local file = ls.file.get(uri)
        documents[#documents+1] = {
            textDocument = { uri = uri, version = file?:isOpenedByClient() and file?.clientVersion or ls.json.null },
            edits = changes[uri],
        }
    end
    return { documentChanges = documents }
end

--- 交由客户端确认编辑，并把拒绝原因传回调用者。
---@async
---@param server LanguageServer
---@param label string
---@param changes table<Uri, LSP.TextEdit[]>
---@return table
function M.apply(server, label, changes)
    if not server.client.capabilities.workspace?.applyEdit or not next(changes) then
        return { applied = false }
    end
    return server.client:awaitRequest('workspace/applyEdit', {
        label = label, edit = M.make(server, changes),
    }) or { applied = false }
end

return M
