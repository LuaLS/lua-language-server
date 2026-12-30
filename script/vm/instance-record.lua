local ALIAS_LIMIT = 8

---@alias VM.InstanceRecordWrites table<integer, VM.FieldWrite[]|false>

---@class VM.Graph
---@field instanceRecordWrites? VM.InstanceRecordWrites

---@param ast LuaParser.Ast
---@param node? integer|boolean
---@return integer?
local function unwrap(ast, node)
    if type(node) ~= 'number' then return nil end
    local current = node
    while current and ast.kind[current] == 'paren' do current = ast.first[current] end
    return current
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param groups VM.InstanceRecordWrites
---@param blocked integer[]
local function excludeAliases(ast, graph, groups, blocked)
    if not blocked[1] then return end
    local origins = {}
    for target, expression in pairs(graph.declaredInitializers) do
        local owner = graph.localOwners[target] and target or graph.localWriteTargets[target] and graph.definitions[target]
        if not owner then goto continue end
        local node = unwrap(ast, expression)
        local binding = node and ast.kind[node] == 'read' and graph.definitions[node]
        if binding then
            local list = origins[owner] or {}
            origins[owner] = list
            list[#list+1] = binding
        end
        ::continue::
    end
    local index = 1
    while index <= #blocked do
        local owner = blocked[index]
        for _, binding in ipairs(origins[owner] or {}) do
            if groups[binding] ~= false then
                groups[binding] = false
                blocked[#blocked+1] = binding
            end
        end
        index = index + 1
    end
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param write VM.FieldWrite
---@return integer? binding
---@return boolean? certain
local function recordOwner(ast, graph, write)
    local receiver = write.receiver or ast.first[write.target]
    local root = receiver
    while ast.kind[root] == 'field' or ast.kind[root] == 'index' do root = ast.first[root] end
    local node = unwrap(ast, root)
    if not node or ast.kind[node] ~= 'read' or graph.implicitMethodReads[node] then return nil end
    local binding = graph.definitions[node]
    if not binding or graph.localOwners[binding] ~= write.scope then return binding, false end
    if write.effect or write.castActions or root ~= node or ls.vm.getFixedFieldKey(ast, root) == nil then
        return binding, false
    end
    for _ = 1, ALIAS_LIMIT do
        if graph.localOwners[binding] ~= write.scope or graph.declaredTypes[binding] or graph.castTargets[binding]
        or graph.capturedWrites[binding] or graph.assumedReads?[node] then return binding, false end
        local sources = graph.valueReads[node]
        if sources and sources[2] or graph.reassignedLocals[binding] and not sources then return binding, false end
        local source = sources and sources[1] or binding
        local value = unwrap(ast, graph.declaredInitializers[source])
        if not value then return nil end
        if ast.kind[value] == 'table' then return binding, true end
        if ast.kind[value] ~= 'read' then return nil end
        node = value
        binding = graph.definitions[node]
        if not binding then return nil end
    end
    return binding, false
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return VM.InstanceRecordWrites
local function indexRecords(ast, graph)
    local groups = {}
    local blocked = {}
    for _, write in ipairs(graph.fieldWrites) do
        local binding, certain = recordOwner(ast, graph, write)
        if not binding or groups[binding] == false then goto continue end
        if certain then
            local writes = groups[binding] or {}
            groups[binding] = writes
            writes[#writes+1] = write
        else
            groups[binding] = false
            blocked[#blocked+1] = binding
        end
        ::continue::
    end
    excludeAliases(ast, graph, groups, blocked)
    graph.instanceRecordWrites = groups
    return groups
end

--- 按局部表原始声明查找可以随登记值一起保留的字段写入。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param write VM.FieldWrite
---@param node integer
---@return VM.FieldWrite[]|false|nil
local function recordWrites(ast, graph, write, node)
    if ast.kind[node] == 'table' then return nil end
    if ast.kind[node] ~= 'read' or graph.assumedReads?[node] then return false end
    local binding = graph.definitions[node]
    if not binding or graph.localOwners[binding] ~= write.scope or graph.declaredTypes[binding]
    or graph.reassignedLocals[binding] or graph.castTargets[binding] or graph.capturedWrites[binding]
    or graph.classTypes[binding] or ast.kind[graph.declaredInitializers[binding]] ~= 'table' then return false end
    local groups = graph.instanceRecordWrites or indexRecords(ast, graph)
    return groups[binding]
end

return recordWrites
