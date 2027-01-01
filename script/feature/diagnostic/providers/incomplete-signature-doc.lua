local signatureDoc = require 'feature.diagnostic.signature-doc'
local code = 'cats-incomplete-signature'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function incompleteSignatureDocProvider(param, callback)
    local graph = param.scope.vm:getGraph(param.uri)
    if not graph then return end
    local checkpoint = ls.await.step(500)
    for _, node in ipairs(param.nodes['function'] or {}) do
        checkpoint()
        signatureDoc.check(param, callback, graph, node, code)
    end
end

ls.feature.provider.diagnostic(incompleteSignatureDocProvider, code)
