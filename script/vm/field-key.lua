---@async
---@param key VM.Value
---@param fieldKey? VM.Value
---@return boolean?
local function matchesDynamicField(key, fieldKey)
    local forward = ls.vm.canCast(key, fieldKey)
    local backward = ls.vm.canCast(fieldKey, key)
    if forward or backward then
        return true
    end
    if forward == nil or backward == nil then
        return nil
    end
    return false
end

---@param key? VM.Value
---@return boolean
local function isDynamicFieldKey(key)
    local keyType = ls.vm.asType(key)?.type
    return keyType == 'integer' or keyType == 'number' or keyType == 'float'
        or keyType == 'string' or keyType == 'boolean' or keyType == 'any' or keyType == 'unknown'
        or keyType == 'table' or keyType == 'function' or keyType == 'thread' or keyType == 'userdata'
        or keyType == 'lightuserdata' or keyType == 'cdata' or keyType == 'truly'
end

--- 比较两个字段表达式的根绑定、词法环境和逐级固定键。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param left integer
---@param right integer
---@return boolean
local function samePath(ast, graph, left, right)
    local root, path = ls.vm.fieldPathRoot(ast, left)
    local owner, written = ls.vm.fieldPathRoot(ast, right)
    return root ~= nil and owner ~= nil and path ~= nil and written ~= nil
       and ast.data[root] == ast.data[owner]
       and graph.definitions[root] == graph.definitions[owner]
       and graph.environments[root] == graph.environments[owner]
       and graph.environmentBindings[root] == graph.environmentBindings[owner]
       and ls.vm.fieldPathsEqual(path, written)
end

--- 取同路径初始化的默认值节点，其他表达式保留原节点。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param target integer
---@param node integer
---@return integer
local function defaultInitializer(ast, graph, target, node)
    if ast.kind[node] == 'binary' and ast.data[node] == 'or' then
        local left = ast.first[node]
        if left and samePath(ast, graph, left, target) then
            return ast.next[left] or node
        end
    end
    return node
end

return {
    samePath            = samePath,
    defaultInitializer  = defaultInitializer,
    matchesDynamicField = matchesDynamicField,
    isDynamicFieldKey   = isDynamicFieldKey,
}
