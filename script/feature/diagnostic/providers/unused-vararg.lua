local guide = require 'parser.guide'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unusedVarargProvider(param, callback)
    local ast = param.ast
    local graph = param.scope.vm:getGraph(param.uri)
    local used = {}
    if graph then
        for node, kind in ipairs(ast.kind) do
            if kind == 'varargs' then
                local functionNode = graph.varargs[node]
                if functionNode then
                    used[functionNode] = true
                end
            end
        end
    end
    for node, kind in ipairs(ast.kind) do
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
