local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unusedVarargProvider(param, callback)
    local ast = param.ast
    local graph = param.scope.vm:getGraph(param.uri)
    local used = {}
    local checkpoint = newCheckpoint(500)
    if graph then
        for node, kind in ipairs(ast.kind) do
            checkpoint()
            if kind == 'varargs' then
                local functionNode = graph.varargs[node]
                if functionNode then
                    used[functionNode] = true
                end
            elseif kind == 'read' and not graph.localWriteTargets[node] then
                local declaration = graph.definitions[node]
                local functionNode = graph.namedVarargParameters[declaration]
                if functionNode then
                    used[functionNode] = true
                end
            end
        end
    end
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'vararg-param' then
            local functionNode = graph and graph.varargParameters[node]
            if functionNode and not used[functionNode] then
                local start, finish = guide.getRange(ast, node)
                callback {
                    code    = 'unused-vararg',
                    level   = 0,
                    start   = start,
                    finish  = finish,
                    message = 'Unused vararg.',
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(unusedVarargProvider)
