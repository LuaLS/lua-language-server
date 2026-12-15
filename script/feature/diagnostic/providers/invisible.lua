local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@param accept fun(diag: Feature.Diagnostic)
local function provide(param, accept)
    local ast, vm = param.ast, param.scope.vm
    local checkpoint = newCheckpoint()
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'field' or kind == 'method' or kind == 'index'
        or kind == 'safe-field' or kind == 'safe-method' or kind == 'safe-index' then
            local receiver = ast.first[node]
            local key = ast.next[receiver]
            local name = ast.data[key]
            if receiver and (ast.kind[key] == 'field-name' or ast.kind[key] == 'string')
            and type(name) == 'string' and not vm:canAccessMember(param.uri, receiver, name, vm:getGraph(param.uri)?.fieldWritesByNode[node] ~= nil) then
                local start, finish = guide.getRange(ast, key)
                accept {
                    code = 'invisible', start = start, finish = finish, level = 0,
                    message = 'Member `{}` is not visible here.' % { name },
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(provide, 'invisible')
