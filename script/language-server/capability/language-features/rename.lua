local workspaceEdit = require 'language-server.workspace-edit'
ls.capability.registerCapability.renameProvider = { prepareProvider = true }

local function rename(server, params, task)
    local uri = params.textDocument.uri
    ls.scope.waitReady(uri)
    local ast, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not ast or not document or not scope or scope:testUri(uri) ~= 'workspace' then
        return
    end
    local converter = document:makeLSPConverter(server.positionEncoding)
    local target = ls.feature.rename.target(scope, ast, document.text, converter:at(params.position))
    if not target then
        return
    end
    if task.context.method == 'textDocument/prepareRename' then
        task:resolve { range = converter:range(target.first, target.last), placeholder = target.name }
        return
    end
    if type(params.newName) ~= 'string' or params.newName == target.name then
        return
    end
    local generation = scope.vm.generation
    local locations = ls.feature.rename.locations(scope, uri, target, params.newName, task)
    if document.ast ~= ast or scope.vm.generation ~= generation then
        task:reject { code = ls.spec.ErrorCodes.ContentModified, message = 'Document changed during rename.' }
        return
    end
    if not locations or #locations == 0 then
        task:reject { code = ls.spec.ErrorCodes.InvalidParams, message = 'Invalid name, conflicting binding or unsupported target.' }
        return
    end
    local changes = {}
    for _, location in ipairs(locations) do
        local doc = scope.documents[location.uri]
        if not doc then
            return
        end
        local edits = changes[location.uri] or {}
        edits[#edits+1] = { range = doc:makeLSPConverter(server.positionEncoding):range(location.range), newText = params.newName }
        changes[location.uri] = edits
    end
    task:resolve(workspaceEdit.make(server, changes))
end

ls.capability.register('textDocument/prepareRename', rename)
ls.capability.register('textDocument/rename', rename)
