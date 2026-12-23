--- 求值表构造式。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param fieldKey? string 只求该名称对应的成员
---@param preview? boolean
---@return table? value
---@return boolean complete
local function evaluateTable(context, uri, ast, nodeId, fieldKey, preview)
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
                if preview then return result, false end
                local element, complete = ls.vm.evaluateVarargs(context, uri, ast, assert(child))
                if not complete or element == nil then
                    return nil, false
                end
                return ls.vm.createArray(element), true
            end
            if not ast.next[field] and ls.vm.isCall(ast.kind[child]) then
                local results, complete = ls.vm.evaluateNode(context, uri, child, 0)
                if not complete or type(results) ~= 'table' then
                    if preview then return result, false end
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
                if preview then goto continue end
                return nil, false
            end
            child = ast.next[child]
        end
        if not fieldKey or key == fieldKey then
            local value, complete = ls.vm.evaluateNode(context, uri, child)
            if not complete then
                if not preview then return nil, false end
                if ast.kind[child] == 'table' then
                    local nested = evaluateTable(context, uri, ast, child, nil, true)
                    value = nested and next(nested) ~= nil and nested or ls.vm.typeValue('table')
                else
                    value = ls.vm.typeValue('any')
                end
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

--- 求值表构造式。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param fieldKey? string
---@return table? value
---@return boolean complete
function ls.vm.evaluateTable(context, uri, ast, nodeId, fieldKey)
    return evaluateTable(context, uri, ast, nodeId, fieldKey)
end

--- 保留追加的表构造式中已知的字段，未知字段值按 any 处理。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@return table?
function ls.vm.appendedTable(context, uri, ast, node)
    return (evaluateTable(context, uri, ast, node, nil, true))
end

--- 仅为悬浮还原未完成求值的局部表构造式。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@return table?
function ls.vm.previewTableInitializer(context, uri, node)
    local ast = assert(context.vm.files[uri])
    local graph = assert(context.vm:getGraph(uri))
    local declaration = ast.kind[node] == 'name' and node or graph.definitions[node]
    if not declaration or graph.declaredTypes[declaration] or graph.castTargets[declaration]
    or node ~= declaration and graph.reassignedLocals[declaration] then return nil end
    local initializer = graph.declaredInitializers[declaration]
    if type(initializer) ~= 'number' or ast.kind[initializer] ~= 'table' then return nil end
    return (evaluateTable(context, uri, ast, initializer, nil, true))
end

---@param types table<string, true>
---@param names? string[]
---@param typed? VM.Value
---@return VM.Value?
local function iterationUnion(types, names, typed)
    if types.any then return ls.vm.typeValue('any') end
    local members = ls.vm.createUnion()
    if names and not types.string then
        table.sort(names, ls.util.stringLess)
        for _, name in ipairs(names) do members:add(name) end
    end
    if types.number then
        types.integer = nil
        types.float = nil
    end
    for name in ls.util.sortPairs(types, ls.util.stringLess) do
        members:add(ls.vm.typeValue(name))
    end
    if typed then members:add(typed) end
    if members.n > 0 then return members:result() end
end

---@param ast LuaParser.Ast
---@param node integer
---@param base table
---@return VM.Value?
local function literalListElements(ast, node, base)
    local field = ast.first[node]
    local index = 0
    local members
    while field do
        if ast.kind[field] ~= 'table-item' then return nil end
        local child = ast.first[field]
        while ast.kind[child] == 'paren' do child = ast.first[child] end
        local kind = ast.kind[child]
        if kind == 'unary' and ast.data[child] == '-' then
            kind = ast.kind[ast.first[child]]
            if kind ~= 'integer' and kind ~= 'float' then return nil end
        elseif kind ~= 'string' and kind ~= 'integer' and kind ~= 'float' and kind ~= 'boolean' then
            return nil
        end
        index = index + 1
        local value = base[index]
        if value == nil or type(value) == 'table' then return nil end
        members = members or ls.vm.createUnion()
        members:add(value)
        if members.n > 32 then return nil end
        field = ast.next[field]
    end
    return members?:result()
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param initializer integer
---@return integer?
local function listRead(ast, graph, node, initializer)
    local call = ls.vm.isCall(ast.kind[node])
    local arg = node
    if call then arg = ast.next[ast.first[node]] end
    while arg do
        local read = arg
        while ast.kind[read] == 'paren' do read = ast.first[read] end
        if read == initializer then return read end
        local binding = ast.kind[read] == 'read' and graph.definitions[read]
        if binding and graph.declaredInitializers[binding] == initializer
        and graph.localOwners[binding] == graph.readOwners[read]
        and not graph.reassignedLocals[binding] and not graph.capturedWrites[binding] then
            return read
        end
        if not call then break end
        arg = ast.next[arg]
    end
end

--- 按迭代器的状态形参汇总普通表的键和元素类型。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node? integer
---@param base? VM.Value
---@param iterator VM.Signature|VM.OverloadSet
---@return VM.Type?
function ls.vm.iterationTable(context, uri, ast, node, base, iterator)
    if not node or type(base) ~= 'table' or not ls.vm.isSignature(iterator) then return nil end
    local source = context.vm.tableSources[base]
    if not source or not next(iterator.generics) then return nil end
    local signatureAst = context.vm.files[iterator.uri]
    local parameter = iterator.parameters?[1]?.expression
    if not parameter or not signatureAst then return nil end
    local array = signatureAst.kind[parameter] == 'cat-array'
    if not array and not ls.vm.indexTableNodes(signatureAst, parameter, context.vm, iterator.uri) then return nil end
    local list = source.uri == uri and ast.kind[ast.first[source.node]] == 'table-item'
    local read
    if list then
        read = listRead(ast, assert(context.vm:getGraph(uri)), node, source.node)
    end
    local changes, complete = ls.vm.iterationWrites(context, uri, ast, read or node, base)
    if not complete and not read then return nil end
    local cache = array and 'iterationArray' or 'iterationIndex'
    local stable = complete and not changes and source.uri == uri
               and (not list or read and not ls.vm.mayChangeList(context, uri, ast, read))
    if stable and source[cache] then return source[cache] end
    if stable and read then
        local elements = literalListElements(ast, source.node, base)
        if elements ~= nil then
            local state = array and ls.vm.createArray(elements)
                       or ls.vm.createIndexTable(ls.vm.typeValue('integer'), elements)
            source[cache] = state
            return state
        end
    end
    ---@type table<string, true>, table<string, true>, string[]
    local keys, values, names = {}, {}, {}
    local typed
    local function collect(key, value)
        if array then
            if math.type(key) ~= 'integer' or key < 1 then return end
        elseif type(key) == 'string' then
            if #names < 32 then
                names[#names+1] = key
            else
                keys.string = true
            end
        elseif type(key) == 'number' then
            keys[math.type(key)] = true
        elseif type(key) == 'boolean' then
            keys.boolean = true
        else
            keys.any = true
        end
        local kind = type(value)
        if kind ~= 'table' then
            values[kind == 'number' and math.type(value) or kind] = true
            return
        end
        if values.any then return end
        local union = ls.vm.asUnion(value)
        if not union and not ls.vm.asType(value) then
            values[ls.vm.valueType(value)] = true
        elseif union and union.n > 32 or typed and not ls.vm.sameTypeMember(typed, value) then
            values.any = true
        else
            typed = value
        end
    end
    for key, value in pairs(base) do
        if not changes?[key] then collect(key, value) end
    end
    if changes then
        for key, change in pairs(changes) do
            if change[1] ~= nil then collect(key, change[1]) end
        end
    end
    local value = iterationUnion(values, nil, typed)
    if not value then return nil end
    local state = array and ls.vm.createArray(value) or ls.vm.createIndexTable(iterationUnion(keys, names), value)
    if stable then source[cache] = state end
    return state
end

--- 将已知表构造的键或值收集为普通字面量联合。
---@async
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
    local seen = {}
    for _, key in ipairs(keys) do
        local member = key
        if not useKeys then
            member = value[key]
        end
        local kind = type(member)
        if kind ~= 'string' and kind ~= 'number' and kind ~= 'boolean' then
            return nil, false
        end
        if not seen[member] then
            if member == member then seen[member] = true end
            members.n = members.n + 1
            members[members.n] = member
        end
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
---@async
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
