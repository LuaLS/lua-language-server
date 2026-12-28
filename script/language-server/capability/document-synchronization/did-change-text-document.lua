local clientOptions = require 'language-server.initialization-options'
local workspaceEdit = require 'language-server.workspace-edit'

ls.capability.registerCapability.textDocumentSync = {
    change = ls.spec.TextDocumentSyncKind.Incremental,
}

ls.capability.register('textDocument/didChange', function (server, params, task) ---@async
    ---@cast params LSP.DidChangeTextDocumentParams

    local uri = params.textDocument.uri
    local changes = params.contentChanges
    local version = params.textDocument.version

    if ls.file.isOpenedByClient(uri) then
        ls.file.applyClientChanges(uri, changes, version, server.positionEncoding)
        local change = changes[1]
        local range = change?.range
        if #changes ~= 1 or not range or not clientOptions(server.client?.params)?.fixIndents
        or not change?.text:match('^\r?\n[ \t]+\r?\n$') then
            return
        end
        local document, scope = ls.scope.findDocument(uri)
        if not document or not scope or document.file.clientVersion ~= version
        or not scope.config:get(uri, 'Lua.language.fixIndent') then
            return
        end
        local converter = document:makeLSPConverter(server.positionEncoding)
        local at = converter:at(range.start)
        local last = at + #change.text
        local before = document.text:sub(1, at):match('[ \t]+$')
        local after = document.text:sub(last + 1):match('^[ \t]+')
        local edits = {}
        if before then
            edits[#edits+1] = { range = converter:range(at - #before, at), newText = '' }
        end
        if after then
            edits[#edits+1] = { range = converter:range(last, last + #after), newText = '' }
        end
        if #edits > 0 then
            workspaceEdit.apply(server, 'Fix Indent', { [uri] = edits })
        end
    end
end)
