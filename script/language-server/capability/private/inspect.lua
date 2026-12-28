local clientOptions = require 'language-server.initialization-options'

ls.capability.register('$/psi/view', function (_, params, task) ---@async
    local ast, document = ls.feature.helper.awaitSnapshot(params.uri)
    if ast and document then
        task:resolve { data = ls.feature.structure.tree(ast, document.text) }
    end
end)

ls.capability.register('$/psi/select', function (server, params, task)
    local document = ls.scope.findDocument(params.uri)
    if document then
        task:resolve { data = document:makeLSPConverter(server.positionEncoding):at(params.position) }
    end
end)

ls.capability.register('$/status/click', function (server)
    if not clientOptions(server.client.params)?.statusBar then
        return
    end
    local title = '重新诊断工作区'
    local result = server.client:awaitRequest('window/showMessageRequest', {
        type = 3, message = title, actions = { { title = title } },
    })
    if result?.title == title then
        for _, scope in ipairs(server.scopes) do
            scope.diagnostic?:refreshNow()
        end
    end
end)
