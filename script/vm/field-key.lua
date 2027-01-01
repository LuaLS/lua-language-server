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

---@alias VM.FieldProjection { uri: Uri, root: integer, path: VM.FlowKey[], request?: integer, receivers?: table<integer, true> }

--- 识别用同一全局子表补默认值的读取路径及其接收者。
---@param source Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param entry VM.GlobalFieldWrite
---@param node integer
---@return VM.FieldProjection?
local function defaultRead(source, ast, graph, entry, node)
    if #entry.path < 2 or ast.kind[node] ~= 'binary' or ast.data[node] ~= 'or' then return nil end
    local initial = defaultInitializer(ast, graph, entry.target, node)
    if initial == node or ast.kind[initial] ~= 'table' then return nil end
    local left = ast.first[node]
    if not left then return nil end
    local root, path = ls.vm.fieldPathRoot(ast, left)
    if not root or not path or ls.vm.sharedGlobalName(graph, ast, root) ~= entry.name
    or graph.environmentBindings[root] or graph.environmentCastNames[entry.name] or next(graph.implicitEnvironmentWrites)
    or not ls.vm.fieldPathsEqual(path, entry.path) then return nil end
    local receivers = {}
    local receiver = ast.first[left]
    while receiver and receiver ~= root do
        receivers[receiver] = true
        receiver = ast.first[receiver]
    end
    return { uri = source, root = root, path = path, receivers = receivers }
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
    local seen = {}
    for _, field in ipairs(abstract.fields or {}) do
        seen[field.name] = true
    end
    ---@async
    ---@param key? VM.Value
    local function collect(key)
        if type(key) ~= 'string' or seen[key] then return end
        seen[key] = true
        local value, sources, optional
        if abstract.indexer then
            value = abstract.indexer[2]
            sources = abstract.indexerSources
            optional = abstract.indexerOptional
        else
            local member, complete, found, _, field = ls.vm.findIndexField(abstract, key)
            if not complete or not found then return end
            value = member
            sources = ls.vm.fieldSources(field)
            optional = field?.optional
        end
        fields = fields or {}
        fields[#fields+1] = { name = key, value = value, sources = sources, optional = optional }
    end
    ---@async
    ---@param key? VM.Value
    local function expand(key)
        local expanded, complete = ls.vm.expandAliases(key)
        if not complete then return end
        local union = ls.vm.asUnion(expanded)
        if union then
            for _, member in union:each() do collect(member) end
        else
            collect(expanded)
        end
    end
    if abstract.indexer then
        expand(abstract.indexer[1])
    else
        for _, field in ipairs(abstract.indexers or {}) do
            expand(field.key)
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

--- 固定两级全局字段只请求目标分支，延迟到写入计划确认后才限制接收者缓存。
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@return GCNode?
local function requestMember(context, uri, ast, node)
    if context.fieldProjection or context.fieldQuery or ast.kind[node] ~= 'field' then return nil end
    local receiver = ast.first[node]
    if ast.kind[receiver] ~= 'field' or context.cache.values[uri]?[receiver] ~= nil then return nil end
    local root = ast.first[receiver]
    if not root then return nil end
    local parent = sharedReceiverKey(context.vm, uri, ast, root)
    if not parent then return nil end
    local key = ls.vm.getFixedFieldKey(ast, receiver)
    if type(key) ~= 'string' then return nil end
    local graph = assert(context.vm:getBindings(uri))
    if graph.environmentBindings[root] or next(graph.implicitEnvironmentWrites) then return nil end
    context.fieldProjection = { uri = uri, root = root, path = { parent, key }, request = receiver }
    return ls.gc.node(function ()
        context.fieldProjection = nil
    end)
end

---@class VM.SharedChildren
---@field parent? VM.SharedMember
---@field children table<VM.FlowKey, VM.SharedMember>
---@field writers table<Uri, true>

--- 只取可独立求值的目标子字段和父表，遇到同文件写入或更深的子路径时保留整组。
---@param plan VM.SharedFieldPlan
---@param group? VM.SharedMember[]
---@param uri Uri
---@param path VM.FlowKey[]
---@return VM.SharedMember[]?
local function memberBranch(plan, group, uri, path)
    if plan.preferred or not group or #group < 32 then return nil end
    local branches = plan.branches or {}
    local name, key = path[1], path[2]
    local branch = branches[name]
    if branch == nil then
        plan.branches = branches
        branch = { children = {}, writers = {} }
        for _, member in ipairs(group) do
            local keys = member.entry.path
            if #keys == 1 then
                branch.parent = member
            elseif #keys == 2 and member.literal == nil then
                branch.writers[member.source] = true
                branch.children[keys[2]] = member
            else
                branches[name] = false
                return nil
            end
        end
        branches[name] = branch
    end
    if not branch or branch.writers[uri] then return nil end
    local member = branch.children[key]
    if not member then return nil end
    if branch.parent then return { branch.parent, member } end
    return { member }
end

---@alias VM.FieldStatus 'found'|'missing'|'unknown'

--- 仅给依赖推测键命中的有效字段值传递推测标记。
---@param key? VM.Value
---@param value? VM.Value
---@param status? VM.FieldStatus
---@return VM.Value?
local function project(key, value, status)
    if status ~= 'found' or value == nil or not ls.vm.isSpeculative(key) then return value end
    local kind = ls.vm.asType(value)?.type
    if kind == 'any' or kind == 'unknown' then return value end
    return ls.vm.speculate(value)
end

--- 依次查询联合键，合并结果或检查各成员的命中状态。
---@async evaluate
---@param union VM.Union
---@param queryStatus? boolean
---@param evaluate fun(key?: VM.Value): VM.Value?, boolean, VM.FieldStatus
---@return VM.Value? value
---@return boolean complete
---@return VM.FieldStatus status
local function evaluateFieldKeyUnion(union, queryStatus, evaluate)
    local values = ls.vm.createUnion()
    local status
    for _, member in union:each() do
        local value, complete, memberStatus = evaluate(member)
        if queryStatus then
            if memberStatus == 'unknown' or status and status ~= memberStatus then
                return nil, false, 'unknown'
            end
            status = memberStatus
        elseif not complete then
            return nil, false, 'unknown'
        else
            values:add(project(member, value, memberStatus))
        end
    end
    if queryStatus then
        return nil, false, status or 'unknown'
    end
    return values:result(), true, 'unknown'
end

--- 取得字段名或展开下标表达式的键类型。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver? integer
---@return VM.Value? key
---@return boolean complete
local function evaluateFieldKey(context, uri, ast, receiver)
    local keyNode = ast.next[receiver]
    if ast.kind[keyNode] == 'field-name' then
        return ast.data[keyNode], true
    end
    local key, complete = ls.vm.evaluateNode(context, uri, keyNode)
    if not complete then
        return nil, false
    end
    return ls.vm.expandAliases(key)
end

--- 判断原表下标是否需要按动态键处理。
---@param key? VM.Value
---@return boolean
local function dynamicRawKey(key)
    return type(key) == 'table' and (isDynamicFieldKey(key) or ls.vm.asType(key)?.classes ~= nil or ls.vm.isFunctionSignature(key))
end

--- 判断两个下标能否指向同一个字段，证据不足时保留未知。
---@async
---@param left? VM.Value
---@param right? VM.Value
---@return boolean?
local function canMatch(left, right)
    if rawequal(left, right) then
        return true
    end
    if dynamicRawKey(left) or dynamicRawKey(right)
    or ls.vm.asUnion(left) or ls.vm.asUnion(right) then
        if left == nil then
            return false
        end
        return matchesDynamicField(left, right)
    end
    return false
end

--- 判断字段能否按确定的键查询。
---@param key? VM.Value
---@return boolean
local function fixed(key)
    local kind = type(key)
    return kind == 'string' or kind == 'number' or kind == 'boolean'
end

return {
    evaluate            = evaluateFieldKey,
    project             = project,
    evaluateUnion       = evaluateFieldKeyUnion,
    dynamicRawKey       = dynamicRawKey,
    canMatch            = canMatch,
    fixed               = fixed,
    memberBranch        = memberBranch,
    requestMember       = requestMember,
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
    defaultRead         = defaultRead,
    matchesDynamicField = matchesDynamicField,
    isDynamicFieldKey   = isDynamicFieldKey,
}
