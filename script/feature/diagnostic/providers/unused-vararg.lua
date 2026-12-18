local guide = require 'parser.guide'
local meta = require 'feature.diagnostic.meta'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unusedVarargProvider(param, callback)
    local ast = param.ast
    local parameters = param.nodes['vararg-param']
    if not parameters or meta.isFile(param.scope, param.uri) then return end
    local graph = param.scope.vm:getGraph(param.uri)
    local used = {}
    local checkpoint = ls.await.step(500)
    if graph then
        for _, node in ipairs(param.nodes['varargs'] or {}) do
            checkpoint()
            local functionNode = graph.varargs[node]
            if functionNode then
                used[functionNode] = true
            end
        end
        for _, node in ipairs(param.nodes['read'] or {}) do
            checkpoint()
            if not graph.localWriteTargets[node] then
                local declaration = graph.definitions[node]
                local functionNode = graph.namedVarargParameters[declaration]
                if functionNode then
                    used[functionNode] = true
                end
            end
        end
    end
    for _, node in ipairs(parameters) do
        checkpoint()
        local functionNode = graph and graph.varargParameters[node]
        if functionNode and not used[functionNode] then
            local start, finish = guide.getRange(ast, node)
            callback {
                code    = 'unused-vararg',
                level   = 0,
                start   = start,
                finish  = finish,
                tags    = { ls.spec.DiagnosticTag.Unnecessary },
                message = ~'Unused vararg.',
            }
        end
    end
end

ls.feature.provider.diagnostic(unusedVarargProvider)
