local guide = require 'parser.guide'

---@class VM.Graph
---@field tableStores? table<integer, integer?> # 局部表首次存入外部容器的写入终点

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param write VM.FieldWrite
---@return integer?
local function storedBinding(ast, graph, write)
    local value = write.initializer
    if type(value) ~= 'number' or write.effect then return nil end
    while ast.kind[value] == 'paren' do value = ast.first[value] end
    if ast.kind[value] ~= 'read' then return nil end
    local binding = graph.definitions[value]
    if not binding or graph.localOwners[binding] ~= write.scope
    or ast.kind[graph.declaredInitializers[binding]] ~= 'table' then return nil end
    local root = write.target
    while ast.kind[root] == 'field' or ast.kind[root] == 'index' or ast.kind[root] == 'paren' do
        root = ast.first[root]
    end
    if ast.kind[root] ~= 'read' then return nil end
    local owner = graph.definitions[root]
    if not owner or graph.localOwners[owner] ~= write.scope or graph.parameters[owner] then
        return binding
    end
    return nil
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, integer?>
local function indexStores(ast, graph)
    local stores = {}
    for _, write in ipairs(graph.fieldWrites) do
        local binding = storedBinding(ast, graph, write)
        if binding then
            stores[binding] = math.min(stores[binding] or math.maxinteger, write.finish)
        end
    end
    graph.tableStores = stores
    return stores
end

---@param graph VM.Graph
---@param binding integer
---@return boolean
local function untypedLocal(graph, binding)
    return not graph.declaredTypes[binding] and not graph.classTypes[binding]
       and not graph.reassignedLocals[binding] and not graph.capturedWrites[binding]
       and not graph.castTargets[binding]
end

--- 查找读点之前已交给外部容器的局部表，唯一调用的形参沿用实参读点。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param receiver integer
---@param node integer
---@return integer? binding
local function storedTable(ast, graph, receiver, node)
    local binding = graph.definitions[receiver]
    if not binding or not untypedLocal(graph, binding) or not graph.fieldWrites[1] then return nil end
    local slot = graph.parameters[binding]
    if slot then
        local site = graph.uniqueCalls?[slot.functionNode]
        if slot.typeNode or not site or site.position ~= 0 then return nil end
        receiver = site.callee
        for _ = 1, slot.index do
            receiver = ast.next[receiver]
            if not receiver then return nil end
        end
        while ast.kind[receiver] == 'paren' do receiver = ast.first[receiver] end
        if ast.kind[receiver] ~= 'read' then return nil end
        binding = graph.definitions[receiver]
        if not binding or not untypedLocal(graph, binding) then return nil end
    end
    if ast.kind[graph.declaredInitializers[binding]] ~= 'table' then return nil end
    local stores = graph.tableStores or indexStores(ast, graph)
    local finish = stores[binding]
    if not finish or finish > guide.getRange(ast, receiver) then return nil end
    if not slot and graph.readOwners[receiver] == graph.localOwners[binding] then
        local writes = graph.fieldReadWrites[node]
        if not writes then return nil end
        for _, entry in ipairs(writes) do
            if storedBinding(ast, graph, entry.write) == binding then return binding end
        end
        return nil
    end
    return binding
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param receiver integer
---@param node integer
---@return integer?
local function returnedTable(ast, graph, receiver, node)
    local scope = graph.fieldReadScopes[node]
    if not scope or scope == ast.root then return nil end
    local binding = graph.definitions[receiver]
    if not binding or graph.localOwners[binding] ~= ast.root
    or graph.declaredTypes[binding] or graph.classTypes[binding]
    or graph.reassignedLocals[binding] or graph.capturedWrites[binding] then
        return nil
    end
    local flow = graph.returnFlows[ast.root]
    if not flow then return nil end
    for _, statement in ipairs(flow.returns) do
        local result = ast.first[statement]
        while ast.kind[result] == 'paren' do result = ast.first[result] end
        if ast.kind[result] == 'read' and graph.definitions[result] == binding then
            return binding
        end
    end
    return nil
end

--- 判断外部代码是否可能给当前局部表补充尚未定义的字段。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param base table
---@param key string
---@return boolean
local function readsExportedTable(vm, uri, ast, node, base, key)
    local receiver = ast.first[node]
    if not receiver or ast.kind[receiver] ~= 'read' then return false end
    local graph = assert(vm:getNodeGraph(uri, node))
    local binding = storedTable(ast, graph, receiver, node)
    if not binding and vm.tableSources[base]?.uri == uri then
        binding = returnedTable(ast, graph, receiver, node)
    end
    if not binding then return false end
    local writes = vm.fileDeclarations[uri]?['field-write:' .. key]
    if not writes then return true end
    for _, target in ipairs(writes) do
        if graph.definitions[ast.first[target]] == binding then return false end
    end
    return true
end

return readsExportedTable
