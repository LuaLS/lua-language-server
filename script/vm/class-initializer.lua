local M = {}

--- 只对无条件直接初始化为表的全局写入返回类声明，保留别名指向的对象身份。
---@param ast LuaParser.Ast?
---@param graph VM.Graph
---@param target integer
---@return integer?
function M.globalTableClass(ast, graph, target)
    local class = graph.classTypes[target]
    if not class then
        return nil
    end
    local write = graph.globalWrites?[target]
    if write and not write.conditional and ast?.kind[write.initializer] == 'table' then
        return class
    end
    return nil
end

--- 精确类只允许显式契约和类表上的冒号方法贡献成员。
---@param ast LuaParser.Ast
---@param node integer
---@return boolean
function M.isExact(ast, node)
    local attributes = ast.first[node]
    local attribute = ast.kind[attributes] == 'cat-attributes' and ast.first[attributes]
    while attribute do
        if ast.data[attribute] == 'exact' then
            return true
        end
        attribute = ast.next[attribute]
    end
    return false
end

--- 取得类绑定直接初始化的表。
---@param graph VM.Graph
---@param binding integer
---@return integer?
function M.getInitializer(graph, binding)
    local node = graph.declaredInitializers[binding]
              or graph.globalWrites?[binding]?.initializer
              or graph.fieldWritesByNode[binding]?.initializer
    if type(node) == 'number' then
        return node
    end
end

---@param ast LuaParser.Ast
---@param node integer
---@return table<string, integer>?
local function collectFields(ast, node)
    local fields
    local field = ast.first[node]
    while field do
        local key
        if ast.kind[field] == 'table-name' then
            key = ast.data[field]
        elseif ast.kind[field] == 'table-index' and ast.kind[ast.first[field]] == 'string' then
            key = ast.data[ast.first[field]]
        end
        if key then
            fields = fields or {}
            fields[key] = field
        end
        field = ast.next[field]
    end
    return fields
end

--- 按类声明索引直接绑定的表初始化项，保留字段节点供按需求值。
---@param vm VM
---@param declaration VM.TypeDeclaration
---@return table<string, integer>?
function M.fields(vm, declaration)
    local graph = assert(vm:getBindings(declaration.uri))
    local index = graph.classInitializerFields
    if not index then
        index = {}
        local ast = assert(vm.files[declaration.uri])
        for binding, class in pairs(graph.classTypes) do
            local node = M.getInitializer(graph, binding)
            if node and ast.kind[node] == 'table' and not M.isExact(ast, class) then
                index[class] = collectFields(ast, node)
            end
        end
        graph.classInitializerFields = index
    end
    return index[declaration.node]
end

--- 按类查询顺序读取初始化字段，不求值同表的其他字段。
---@param vm VM
---@param targets (VM.ClassFieldTarget|false)[]
---@param key string
---@param queryStatus? boolean
---@param onDefinitions? fun(locations: VM.Declarations)
---@return VM.Value?
---@return boolean
---@return VM.FieldStatus
function M.lookup(vm, targets, key, queryStatus, onDefinitions)
    local owner, field
    local locations = onDefinitions and {}
    for _, target in ipairs(targets) do
        if target and (not owner or target.parent == owner.parent) then
            local declaration = target.declaration
            local node = M.fields(vm, declaration)?[key]
            if node then
                if not owner then
                    owner, field = target, node
                end
                if not locations then
                    break
                end
                local uri = declaration.uri
                local ast = assert(vm.files[uri])
                local nodes = locations[uri] or {}
                nodes[#nodes+1] = ast.kind[node] == 'table-index' and ast.first[node] or node
                locations[uri] = nodes
            end
        end
    end
    if not owner or not field then
        return nil, false, 'missing'
    end
    if onDefinitions and locations then
        onDefinitions(locations)
    end
    if queryStatus then
        return nil, false, 'found'
    end
    local value, complete = ls.vm.evaluateTableField(vm, owner.declaration.uri, field, owner.bindings)
    return value, complete, 'found'
end

return M
