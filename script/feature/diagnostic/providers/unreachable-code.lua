local guide = require 'parser.guide'
local blocks = require 'feature.diagnostic.block-scope'
local reachability = require 'feature.diagnostic.reachability'

---@async
---@param param Feature.Diagnostic.Param
---@param accept fun(diag: Feature.Diagnostic)
local function provide(param, accept)
    local ast = param.ast
    local graph = param.scope.vm:getGraph(param.uri)
    if not graph then
        return
    end
    local unreachable = reachability.statements(param, graph)
    if not next(unreachable) then return end
    local scope = blocks.get(param)
    local checkpoint = ls.await.step(500)
    local ranges = {}
    for _, block in ipairs(scope.list) do
        checkpoint()
        local node = ast.first[block.node]
        while node do
            checkpoint()
            if unreachable[node] and not ast.annotationGroups[node] then
                local first, last = node, node
                while ast.next[node] and unreachable[ast.next[node]] do
                    node = ast.next[node]
                    if not ast.annotationGroups[node] then
                        last = node
                    end
                end
                local start = guide.getRange(ast, first)
                local _, finish = guide.getRange(ast, last)
                ranges[#ranges+1] = { start, finish }
            end
            node = ast.next[node]
        end
    end
    table.sort(ranges, function (a, b)
        return a[1] < b[1] or a[1] == b[1] and a[2] > b[2]
    end)
    local covered = -1
    for _, range in ipairs(ranges) do
        if range[2] > covered then
            accept {
                code = 'unreachable-code', level = 0,
                start = range[1], finish = range[2],
                message = ~'This code is unreachable.',
                tags = { ls.spec.DiagnosticTag.Unnecessary },
            }
            covered = range[2]
        end
    end
end

ls.feature.provider.diagnostic(provide, 'unreachable-code')
