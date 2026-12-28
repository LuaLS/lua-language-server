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

--- 判断下标是否匹配数组元素，写入时只接受确定的整数键。
---@async
---@param key? VM.Value
---@param writing? boolean
---@return boolean?
local function arrayIndex(key, writing)
    if type(key) == 'number' then return key >= 1 and math.tointeger(key) ~= nil end
    if key == nil or type(key) == 'string' or type(key) == 'boolean' then return false end
    if writing then
        local kind = ls.vm.asType(key)?.type
        if kind == 'any' or kind == 'unknown' or kind == 'never' then return false end
        return ls.vm.isSubtype(key, ls.vm.typeValue('integer'))
    end
    if isDynamicFieldKey(key) then
        return matchesDynamicField(key, ls.vm.typeValue('integer'))
    end
    return nil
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

--- 读取固定下标或比较式的字面量，区分空值与无法静态求出的表达式。
---@param ast LuaParser.Ast
---@param node? integer
---@return VM.FlowKey? value
---@return boolean isLiteral
local function literalOf(ast, node)
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    local kind = ast.kind[node]
    if kind == 'nil' then
        return nil, true
    end
    if kind == 'string' or kind == 'integer' or kind == 'float' or kind == 'boolean' then
        return ast.data[node], true
    end
    if kind == 'unary' and ast.data[node] == '-' then
        local child = ast.first[node]
        while ast.kind[child] == 'paren' do child = ast.first[child] end
        if ast.kind[child] == 'integer' or ast.kind[child] == 'float' then
            return -ast.data[child], true
        end
    end
    return nil, false
end

--- 将固定键映射到写入索引，数字和布尔下标不参与具名成员补全。
---@param key VM.FlowKey
---@return string
local function writeIndex(key)
    if type(key) == 'string' then return 'field-write:' .. key end
    if type(key) == 'number' then key = math.tointeger(key) or key end
    return 'index-write:' .. tostring(key)
end

--- 拆分具名字段与固定元组，导出时将不连续的下标按实际键排序。
---@param keys table<VM.FlowKey, true>
---@param source? VM.TableSource
---@param exporting boolean
---@param classBound boolean
---@return VM.FlowKey[]? fields
---@return integer size
local function tableKeys(keys, source, exporting, classBound)
    local fields = {}
    local count, last = 0, 0
    local indexed = classBound
    for key in pairs(keys) do
        if type(key) == 'string' then
            fields[#fields+1] = key
        elseif math.type(key) == 'integer' and key >= 1 then
            count = count + 1
            last = math.max(last, key)
        elseif exporting and (type(key) == 'number' or type(key) == 'boolean') then
            indexed = true
        else
            return nil, 0
        end
    end
    table.sort(fields, ls.util.stringLess)
    if not indexed and last > count then
        for key in pairs(source?.fields or {}) do
            if math.type(key) == 'integer' and key >= 1 and key <= last and not keys[key] then
                count = count + 1
            end
        end
        indexed = last > count
    end
    if not indexed then return fields, last end
    if not exporting then return nil, 0 end
    local indexes = {}
    for key in pairs(keys) do
        if type(key) == 'number' then indexes[#indexes+1] = key end
    end
    table.sort(indexes)
    for _, key in ipairs(indexes) do fields[#fields+1] = key end
    if keys[false] then fields[#fields+1] = false end
    if keys[true] then fields[#fields+1] = true end
    return fields, 0
end

--- 取字段写入或构造器键的名称节点。
---@param ast LuaParser.Ast
---@param node integer
---@return integer?
local function writeName(ast, node)
    local kind = ast.kind[node]
    if kind == 'table-name' then return node end
    if kind == 'table-index' then return ast.first[node] end
    return ast.next[ast.first[node]]
end

--- 只取构造器中由函数字面量直接初始化的固定字符串键。
---@param ast LuaParser.Ast
---@param node integer
---@return string?
local function functionKey(ast, node)
    local name = writeName(ast, node)
    if not name then return nil end
    if name ~= node and ast.kind[name] ~= 'string' then return nil end
    local value = name == node and ast.first[node] or ast.next[name]
    if ast.kind[value] == 'function' then return ast.data[name] end
end

--- 从索引表中取出能唯一确定的字符串常量键，保留具名字段的优先级。
---@async
---@param abstract VM.Type
---@return VM.RecordField[]?
local function stringIndexes(abstract)
    local fields
    ---@async
    ---@param key? VM.Value
    local function collect(key)
        if type(key) ~= 'string' then return end
        for _, field in ipairs(abstract.fields or {}) do
            if field.name == key then return end
        end
        local value, complete, found, exact, field = ls.vm.findIndexField(abstract, key)
        if complete and found and exact then
            fields = fields or {}
            fields[#fields+1] = { name = key, value = value, sources = ls.vm.fieldSources(field), optional = field?.optional }
        end
    end
    if abstract.indexer then
        collect(abstract.indexer[1])
    else
        for _, field in ipairs(abstract.indexers or {}) do
            collect(field.key)
        end
    end
    return fields
end

--- 按固定字符串键查询共享全局接收者，避免展开无关字段。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver? integer
---@return string?
local function sharedReceiverKey(vm, uri, ast, receiver)
    if not receiver or ast.kind[receiver] ~= 'read' then return nil end
    local key = ast.next[receiver]
    if ast.kind[key] ~= 'field-name' and ast.kind[key] ~= 'string' then return nil end
    local graph = assert(vm:getBindings(uri))
    local name = ls.vm.sharedGlobalName(graph, ast, receiver)
    if name and not graph.environmentCastNames[name] then
        return ast.data[key]
    end
end

return {
    sharedReceiverKey   = sharedReceiverKey,
    arrayIndex          = arrayIndex,
    stringIndexes       = stringIndexes,
    writeName           = writeName,
    functionKey         = functionKey,
    tableKeys           = tableKeys,
    literalOf           = literalOf,
    writeIndex          = writeIndex,
    samePath            = samePath,
    defaultInitializer  = defaultInitializer,
    matchesDynamicField = matchesDynamicField,
    isDynamicFieldKey   = isDynamicFieldKey,
}
