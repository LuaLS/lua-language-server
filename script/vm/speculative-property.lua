local guide = require 'parser.guide'

local M = {}

--- 识别受显式类型检查保护的用法。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param read integer
---@return boolean
function M.guardedUse(ast, graph, read)
    graph:resolvePendingFlow(ast, read)
    if graph.typeReads[read] then return true end
    local comparisons = graph.flowReads[read]?.callComparisons
    if not comparisons then return false end
    for _, fact in ipairs(comparisons) do
        local argument = ast.next[ast.first[fact.call]]
        while ast.kind[argument] == 'paren' do argument = ast.first[argument] end
        if graph.definitions[argument] == graph.definitions[read] then return true end
    end
    return false
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@return integer?
local function memberOrigin(ast, graph, binding)
    for _ = 1, 32 do
        local initial = graph.declaredInitializers[binding]
        while ast.kind[initial] == 'paren' do initial = ast.first[initial] end
        if ast.kind[initial] ~= 'read' then return binding end
        local source = graph.definitions[initial]
        if not source then return binding end
        binding = source
    end
    return nil
end

--- 排除直接写入和局部别名写入可能覆盖的字段。
---@generic T, U
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param bindings table<integer, table<string, U>>
---@param methods table<integer, table<string, T>>
function M.discardWrites(ast, graph, bindings, methods)
    local origins = {}
    for binding in pairs(bindings) do
        if not methods[binding] then goto continue end
        local origin = memberOrigin(ast, graph, binding)
        if not origin then
            methods[binding] = nil
        else
            local bindings = origins[origin] or {}
            bindings[#bindings+1] = binding
            origins[origin] = bindings
        end
        ::continue::
    end
    if not next(origins) then return end
    for _, write in ipairs(graph.fieldWrites) do
        local receiver = ast.first[write.target]
        local root = receiver
        while ast.kind[root] == 'paren' do root = ast.first[root] end
        local binding = graph.definitions[root]
        local affected = binding and origins[memberOrigin(ast, graph, binding)]
        if affected then
            local key = ls.vm.getFixedFieldKey(ast, receiver)
            for _, target in ipairs(affected) do
                if key == nil then
                    methods[target] = nil
                elseif type(key) == 'string' and methods[target] then
                    methods[target][key] = nil
                end
            end
        end
    end
end

---@class VM.Graph
---@field propertyKeys? table<integer, table<string, boolean>>

--- 按稳定的局部接收者汇集字段，只有默认值保护的键仅参与相容性检查。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@return table<string, boolean>?
function M.readKeys(ast, graph, binding)
    if graph.propertyKeys then return graph.propertyKeys[binding] end
    local methods = graph.localMethods
    local defaults = {}
    for node in guide.eachKind(ast, 'binary') do
        if ast.data[node] == 'or' then
            local left = ast.first[node]
            while ast.kind[left] == 'paren' do left = ast.first[left] end
            if ast.kind[left] == 'field' or ast.kind[left] == 'safe-field' then
                defaults[left] = true
            end
        end
    end
    ---@type table<integer, table<string, boolean>>
    local list = {}
    for field in guide.eachKind(ast, 'field', 'safe-field') do
        local root = ast.first[field]
        if not root then goto continue end
        local declaration = graph.definitions[root]
        if (methods?[declaration] or graph.propertyBindings?[declaration]) and not graph.fieldWritesByNode[field]
        and not M.guardedUse(ast, graph, root) then
            local key = ls.vm.getFixedFieldKey(ast, root)
            if type(key) == 'string' then
                local fields = list[declaration] or {}
                list[declaration] = fields
                fields[key] = fields[key] or methods?[declaration] ~= nil or not defaults[field]
            end
        end
        ::continue::
    end
    if graph.fieldWrites[1] then M.discardWrites(ast, graph, list, list) end
    graph.propertyKeys = list
    return list[binding]
end

---@alias VM.PropertyOwner { uri: Uri, node: integer }
---@class VM
---@field propertyOwners? table<string, VM.PropertyOwner|false>

---@param vm VM
---@return table<string, VM.PropertyOwner|false>
local function indexProperties(vm)
    ---@type table<string, VM.PropertyOwner|false>
    local index = {}
    for uri, nodes in pairs(vm.declarations['property-keys'] or {}) do
        local ast = assert(vm.files[uri])
        local owner
        for i = 1, #nodes, 2 do
            local node = nodes[i]
            if owner?.node ~= node then owner = { uri = uri, node = node } end
            local name = ast.data[nodes[i+1]]
            local previous = index[name]
            if previous == nil then
                index[name] = owner
            elseif previous ~= owner then
                index[name] = false
            end
        end
    end
    vm.propertyOwners = index
    return index
end

--- 用唯一的公开字段声明定位所属类，忽略多处声明的名称。
---@param vm VM
---@param fields table<string, boolean>
---@param minimum integer
---@return VM.PropertyOwner?
function M.uniqueOwner(vm, fields, minimum)
    local owners = vm.propertyOwners or indexProperties(vm)
    local selected, count = nil, 0
    for name, independent in pairs(fields) do
        local owner = owners[name]
        if owner then
            if selected and selected ~= owner then return nil end
            selected = owner
            if independent then count = count + 1 end
        end
    end
    if count >= minimum then return selected end
    return nil
end

---@class VM.Graph
---@field receiverKeys? table<integer, table<string, true>>

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@return integer?
---@return integer?
---@return string?
---@return boolean? method
local function sourceKey(ast, graph, binding)
    local value = graph.declaredInitializers[binding]
    while ast.kind[value] == 'paren' do value = ast.first[value] end
    if ast.kind[value] == 'call' then
        if (graph.declaredReturnSlots[binding]?.index or 1) ~= 1 then return nil end
        value = ast.first[value]
        if ast.kind[value] ~= 'method' then return nil end
    elseif ast.kind[value] ~= 'field' then
        return nil
    end
    local root = ast.first[value]
    if not root or ast.kind[root] ~= 'read' then return nil end
    local declaration = graph.definitions[root]
    if not declaration or graph.reassignedLocals[declaration] or graph.capturedWrites[declaration]
    or graph.castTargets[declaration] or M.guardedUse(ast, graph, root) then return nil end
    local key = ls.vm.getFixedFieldKey(ast, root)
    if type(key) ~= 'string' then return nil end
    return root, declaration, key, ast.kind[value] == 'method'
end

--- 找到未决初始化所读的接收者，排除同一来源上的字段改写。
---@param vm VM
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@return integer?
function M.sourceReceiver(vm, ast, graph, binding)
    local root, owner, key, method = sourceKey(ast, graph, binding)
    if not root or not owner or not key then return nil end
    if method and (vm.declarations['field-write:' .. key] or vm.declarations['restricted:' .. key]
    or (vm.propertyOwners or indexProperties(vm))[key] ~= nil) then return nil end
    if not graph.fieldWrites[1] then return root end
    local keys = graph.receiverKeys
    if not keys then
        keys = {}
        for localId in pairs(graph.declaredInitializers) do
            if not graph.localMethods?[localId] and not graph.memberBindings?[localId] then goto continue end
            local _, source, name = sourceKey(ast, graph, localId)
            if source and name then
                local names = keys[source] or {}
                names[name] = true
                keys[source] = names
            end
            ::continue::
        end
        M.discardWrites(ast, graph, keys, keys)
        graph.receiverKeys = keys
    end
    if keys[owner]?[key] then return root end
    return nil
end

return M
