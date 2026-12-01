--- 求值表构造式。
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@return table? value
---@return boolean complete
function ls.vm.evaluateTable(context, uri, ast, nodeId)
    local result = {}
    local index = 0
    local field = ast.first[nodeId]
    while field do
        local kind = ast.kind[field]
        local child = ast.first[field]
        local key
        if kind == 'table-item' then
            index = index + 1
            key = index
            if not ast.next[field] and ast.kind[child] == 'call' then
                local results, complete = ls.vm.evaluateNode(context, uri, child, 0)
                if not complete or type(results) ~= 'table' then
                    return nil, false
                end
                for position = 1, results.n do
                    result[index + position - 1] = results[position]
                end
                return result, true
            end
        elseif kind == 'table-name' then
            key = ast.data[field]
        else
            local complete
            key, complete = ls.vm.evaluateNode(context, uri, child)
            if complete then
                key, complete = ls.vm.expandAliases(key)
            end
            if not complete or key == nil or key ~= key then
                return nil, false
            end
            child = ast.next[child]
        end
        local value, complete = ls.vm.evaluateNode(context, uri, child)
        if not complete then
            return nil, false
        end
        result[key] = value
        field = ast.next[field]
    end
    return result, true
end
