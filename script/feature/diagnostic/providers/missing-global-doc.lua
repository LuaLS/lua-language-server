local signatureDoc = require 'feature.diagnostic.signature-doc'
local code = 'cats-missing-global'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function missingGlobalDocProvider(param, callback)
    local ast = param.ast
    local graph = param.scope.vm:getGraph(param.uri)
    if not graph then return end
    local checkpoint = ls.await.step(500)
    for _, node in ipairs(param.nodes.declarations) do
        checkpoint()
        local kind = ast.kind[node]
        if kind == 'function-declaration' or kind == 'global-function' then
            local target = ast.first[node]
            local value = target and ast.next[target]
            if value and ast.kind[value] == 'function'
            and ast.kind[target] == 'read' and not graph.definitions[target] then
                signatureDoc.check(param, callback, graph, value, code, { target = node, isPublic = true })
            end
        end
    end
end

ls.feature.provider.diagnostic(missingGlobalDocProvider, code)
