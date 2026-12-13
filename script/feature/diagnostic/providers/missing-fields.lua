local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function missingFieldsProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    local graph = vm:getGraph(uri)
    local flow = graph?.returnFlows[ast.root]
    if not graph or not flow or not next(graph.tableClassBindings) or param.scope:findRoot(uri)?.kind == 'builtin' then
        return
    end
    local statement = ast.first[ast.root]
    while statement do
        if ast.kind[statement] == 'cat-meta' then
            return
        end
        statement = ast.next[statement]
    end
    local checkpoint = newCheckpoint(1)
    for _, node in ipairs(flow.returns) do
        local result = ast.first[node]
        if result then
            checkpoint()
            local missing = vm:getMissingExportFields(uri, result)
            if missing then
                local start, finish = guide.getRange(ast, result)
                callback {
                    code    = 'missing-fields',
                    level   = 0,
                    start   = start,
                    finish  = finish,
                    message = 'Missing required fields at module export: ' .. table.concat(missing, ', '),
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(missingFieldsProvider)
