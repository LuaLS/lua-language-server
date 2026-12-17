--- 求值表构造式。
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param fieldKey? string 只求该名称对应的成员
---@return table? value
---@return boolean complete
function ls.vm.evaluateTable(context, uri, ast, nodeId, fieldKey)
    local result = {}
    local fields = {}
    context.vm.tableSources[result] = { uri = uri, node = nodeId, fields = fields }
    local index = 0
    local field = ast.first[nodeId]
    while field do
        local kind = ast.kind[field]
        local child = ast.first[field]
        local key
        if kind == 'table-item' then
            if fieldKey then
                goto continue
            end
            index = index + 1
            key = index
            if not ast.next[field] and ast.kind[child] == 'varargs' then
                local element, complete = ls.vm.evaluateVarargs(context, uri, ast, assert(child))
                if not complete or element == nil then
                    return nil, false
                end
                return ls.vm.createArray(element), true
            end
            if not ast.next[field] and ls.vm.isCall(ast.kind[child]) then
                local results, complete = ls.vm.evaluateNode(context, uri, child, 0)
                if not complete or type(results) ~= 'table' then
                    return nil, false
                end
                for position = 1, results.n do
                    local key = index + position - 1
                    result[key] = results[position]
                    fields[key] = field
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
        if not fieldKey or key == fieldKey then
            local value, complete = ls.vm.evaluateNode(context, uri, child)
            if not complete then
                return nil, false
            end
            result[key] = value
            fields[key] = kind == 'table-index' and ast.first[field] or field
        elseif type(key) == 'table' then
            return nil, false
        end
        ::continue::
        field = ast.next[field]
    end
    return result, true
end

--- 将已知表构造的键或值收集为普通字面量联合。
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@param useKeys boolean
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateEnumUnion(context, uri, nodeId, useKeys)
    local value, complete = ls.vm.evaluateNode(context, uri, nodeId)
    if not complete or type(value) ~= 'table' or getmetatable(value) ~= nil then
        return nil, false
    end
    local source = context.vm.tableSources[value]
    if not source then
        return nil, false
    end
    local keys = {}
    for key in pairs(value) do
        local kind = type(key)
        if kind ~= 'string' and kind ~= 'number' and kind ~= 'boolean' then
            return nil, false
        end
        keys[#keys+1] = key
    end
    table.sort(keys, function (left, right)
        local leftField, rightField = source.fields[left], source.fields[right]
        if leftField ~= rightField then
            return leftField < rightField
        end
        return left < right
    end)
    local members = ls.vm.createUnion()
    for _, key in ipairs(keys) do
        local member = key
        if not useKeys then
            member = value[key]
        end
        local kind = type(member)
        if kind ~= 'string' and kind ~= 'number' and kind ~= 'boolean' then
            return nil, false
        end
        members:add(member)
    end
    return members:result(), true
end

--- 从表构造式的求值结果提取数组元素候选。
---@param value table
---@return VM.Union elements
function ls.vm.getTableArrayElements(value)
    local keys = {}
    for key in pairs(value) do
        if type(key) == 'number' and key >= 1 and math.tointeger(key) then
            keys[#keys+1] = key
        end
    end
    table.sort(keys)

    local elements = ls.vm.createUnion()
    for _, key in ipairs(keys) do
        elements:add(rawget(value, key))
    end
    if #keys > 0 and keys[#keys] > #keys then
        elements:add(nil)
    end
    return elements
end

--- 按字段注解或初始化表达式求单个表成员，不依赖同表其他成员。
---@param vm VM
---@param uri Uri
---@param field integer
---@param bindings? table<string, VM.ValuePack?>
---@return VM.Value?
---@return boolean
function ls.vm.evaluateTableField(vm, uri, field, bindings)
    local ast = assert(vm.files[uri])
    for _, annotation in ipairs(ast.tableFieldAnnotations[field] or {}) do
        if ast.kind[annotation] == 'cat-type' and ast.first[annotation] then
            return ls.vm.evaluateType(vm, uri, ast.first[annotation], nil, bindings)
        end
    end
    local child = ast.first[field]
    if ast.kind[field] == 'table-index' then
        child = ast.next[child]
    end
    return vm:evaluate(uri, child)
end
