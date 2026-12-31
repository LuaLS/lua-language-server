local guide = require 'parser.guide'
local fieldKey = require 'vm.field-key'
local M = {}

---@class VM.Graph
---@field defaultRecords? table<integer, integer>
---@field fallbackReaders? table<integer, integer|false>

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node? integer
---@return integer?
local function stableBinding(ast, graph, node)
    if not node or ast.kind[node] ~= 'read' then return nil end
    local binding = graph.definitions[node]
    if not binding or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
    or graph.castTargets[binding] then return nil end
    return binding
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node? integer
---@param receiver integer
---@param key integer
---@return boolean
local function sameLookup(ast, graph, node, receiver, key)
    if not node or ast.kind[node] ~= 'field' then return false end
    local base = ast.first[node]
    return base ~= nil and stableBinding(ast, graph, ast.next[base]) == key
       and fieldKey.samePath(ast, graph, base, receiver)
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param statement integer
---@return integer?
---@return VM.FieldWrite?
local function adjacentRead(ast, graph, statement)
    local branch = ast.first[statement]
    if not branch or ast.next[branch] then return nil end
    local test = ast.first[branch]
    if ast.kind[test] ~= 'unary' or ast.data[test] ~= 'not' then return nil end
    local assign = ast.first[ast.next[test]]
    if ast.kind[assign] ~= 'assign' or ast.next[assign] or ast.data[assign] ~= 1 then return nil end
    local target = ast.first[assign]
    local literal = ast.next[target]
    if not target or ast.kind[target] ~= 'field' or ast.kind[literal] ~= 'table' or ast.next[literal] then return nil end
    local write = graph.fieldWritesByNode[target]
    if not write or write.loop or write.declaredType or write.castActions or graph.classTypes[target]
    or graph.fieldScopeHasJumps[write.scope] then return nil end
    local receiver = ast.first[target]
    if not receiver then return nil end
    local root = ls.vm.fieldPathRoot(ast, receiver)
    if not root or not stableBinding(ast, graph, root) then return nil end
    local key = stableBinding(ast, graph, ast.next[receiver])
    if not key or not sameLookup(ast, graph, ast.first[test], receiver, key) then return nil end
    local nextStatement = ast.next[statement]
    local read = ast.first[nextStatement]
    if ast.kind[nextStatement] == 'local' and ast.kind[read] == 'name' then
        read = ast.next[read]
    elseif ast.kind[nextStatement] ~= 'return' then
        return nil
    end
    while read and ast.kind[read] == 'field' do
        if sameLookup(ast, graph, read, receiver, key) then return read, write end
        read = ast.first[read]
    end
    return nil
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return integer?
local function origin(ast, graph, node)
    for _ = 1, 32 do
        while ast.kind[node] == 'field' or ast.kind[node] == 'paren' do
            local root = ast.first[node]
            if not root then return nil end
            node = root
        end
        local binding = graph.definitions[node]
        if not binding then return nil end
        local initial = graph.declaredInitializers[binding]
        if not initial or ast.kind[initial] ~= 'read' and ast.kind[initial] ~= 'field'
        and ast.kind[initial] ~= 'paren' then return binding end
        node = initial
    end
    return nil
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param receiver integer
---@param write VM.FieldWrite
---@param writes VM.FieldWrite[]
---@return boolean
local function conflicting(ast, graph, receiver, write, writes)
    for _, other in ipairs(writes) do
        if other ~= write and (other.scope ~= write.scope or other.finish <= write.finish) then
            local init = other.initializer
            if other.scope ~= write.scope or type(init) ~= 'number' or ast.kind[init] ~= 'table'
            or ast.first[init] or not fieldKey.samePath(ast, graph, other.target, receiver) then return true end
        end
    end
    return false
end

---@async
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, integer>
local function collect(ast, graph)
    local records = {}
    ---@type table<integer, VM.FieldWrite[]>?
    local byOwner
    local step = ls.await.step(500)
    for node in guide.eachKind(ast, 'if') do
        step()
        local read, write = adjacentRead(ast, graph, node)
        if not read or not write or type(write.initializer) ~= 'number' then goto continue end
        local receiver = assert(ast.first[read])
        local owner = origin(ast, graph, receiver)
        if not owner then goto continue end
        if not byOwner then
            byOwner = {}
            for _, entry in ipairs(graph.fieldWrites) do
                step()
                local base = ast.first[entry.target]
                local binding = base and origin(ast, graph, base)
                if binding then
                    local writes = byOwner[binding] or {}
                    writes[#writes+1] = entry
                    byOwner[binding] = writes
                end
            end
        end
        if byOwner[owner] and not conflicting(ast, graph, receiver, write, byOwner[owner]) then
            records[read] = write.initializer
        end
        ::continue::
    end
    graph.defaultRecords = records
    return records
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver integer
---@return boolean
local function broadReceiver(context, uri, ast, receiver)
    local value, ready = ls.vm.evaluateNode(context, uri, receiver)
    if not ready and ast.kind[receiver] == 'field' then
        local root = ast.first[receiver]
        if not root or ast.kind[root] ~= 'read' or not ls.vm.getFixedFieldKey(ast, root) then return false end
        value, ready = ls.vm.evaluateNode(context, uri, root)
    end
    if not ready or ls.vm.isSpeculative(value) then return false end
    local base = ls.vm.asType(value)
    return base ~= nil and (base.type == 'table' or base.type == 'any')
       and not base.fields and not base.classes and not base.aliases and not base.array
       and not base.indexer and not base.indexers and not base.tuple and not base.exportRecord
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param literal integer
---@return VM.Value?
local function preview(context, uri, ast, graph, literal)
    local node = ast.first[literal]
    ---@type VM.RecordField[]
    local fields = {}
    local seen = {}
    while node do
        if ast.tableFieldAnnotations[node] then return nil end
        local name, child = node, ast.first[node]
        if ast.kind[node] == 'table-index' and child and ast.kind[child] == 'string' then
            name, child = child, ast.next[child]
        elseif ast.kind[node] ~= 'table-name' then
            return nil
        end
        local key = ast.data[name]
        if not child or type(key) ~= 'string' or seen[key] then return nil end
        seen[key] = true
        local value, ready = fieldKey.literalOf(ast, child)
        if not ready then
            if ast.kind[child] == 'table' and not ast.first[child] then
                value = ls.vm.typeValue('table')
            elseif ast.kind[child] == 'read' and graph.definitions[child] then
                value, ready = ls.vm.evaluateNode(context, uri, child)
                if not ready then return nil end
            else
                return nil
            end
        end
        if value ~= nil then
            if type(value) ~= 'table' then value = ls.vm.typeValue(ls.vm.valueType(value)) end
            fields[#fields+1] = { name = key, value = value, sourceUri = uri, sourceNode = name }
        end
        node = ast.next[node]
    end
    if not fields[1] then return nil end
    return ls.vm.speculate(ls.vm.createRecord(fields))
end

--- 按紧邻的同键缺省初始化推测动态下标读取的记录。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param read integer
---@return VM.Value?
function M.infer(context, uri, ast, graph, read)
    local receiver = ast.first[read]
    if not receiver or not graph.fieldWrites[1] then return nil end
    local index = ast.next[receiver]
    if not index or ast.kind[index] ~= 'read' then return nil end
    local records = graph.defaultRecords or collect(ast, graph)
    local literal = records[read]
    if not literal or not broadReceiver(context, uri, ast, receiver) then return nil end
    local key, complete = ls.vm.evaluateNode(context, uri, index)
    if not complete or key == nil or ls.vm.asType(key)?.type == 'never' then return nil end
    return preview(context, uri, ast, graph, literal)
end

---@param ast LuaParser.Ast
---@param node? integer
---@return integer?
local function unwrapped(ast, node)
    while node and ast.kind[node] == 'paren' do node = ast.first[node] end
    return node
end

---@param ast LuaParser.Ast
---@param node? integer
---@return integer?
local function fallbackLiteral(ast, node)
    local source = unwrapped(ast, node)
    if not source or ast.kind[source] ~= 'binary' or ast.data[source] ~= 'or' then return nil end
    local empty = unwrapped(ast, ast.next[ast.first[source]])
    if empty and ast.kind[empty] == 'table' and not ast.first[empty] then return empty end
    return nil
end

---@async
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, integer|false>
local function collectReaders(ast, graph)
    local readers = {}
    local step = ls.await.step(500)
    for read in guide.eachKind(ast, 'read') do
        step()
        local binding = graph.definitions[read]
        local initializer = graph.declaredInitializers[binding]
        if initializer and fallbackLiteral(ast, initializer) then
            readers[binding] = readers[binding] == nil and read or false
        end
    end
    graph.fallbackReaders = readers
    return readers
end

--- 从原地或仅使用一次的空表兜底中提取另一支的数组或字典提示。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@param union VM.Union
---@param iterator? boolean
---@return VM.Type?
function M.container(context, uri, node, union, iterator)
    if context.diagnostic or union.n ~= 2 then return nil end
    local vm = context.vm
    local ast = assert(vm.files[uri])
    if iterator and ast.kind[node] == 'call' then
        local callee = ast.first[node]
        local input = ast.next[callee]
        if not input or ast.next[input] then return nil end
        local fn, ready = ls.vm.evaluateNode(context, uri, callee)
        if not ready or not ls.vm.isSignature(fn) or not fn.parameters?[1]?.readonly then return nil end
        node = input
    end
    local source = unwrapped(ast, node)
    if not source then return nil end
    local empty
    if ast.kind[source] == 'read' then
        local graph = assert(vm:getBindings(uri))
        local binding = stableBinding(ast, graph, source)
        if not binding or graph.localOwners[binding] ~= graph.readOwners[source]
        or graph.declaredTypes[binding] or graph.assumedReads?[source] then return nil end
        local initializer = graph.declaredInitializers[binding]
        if not initializer then return nil end
        empty = fallbackLiteral(ast, initializer)
        if not empty then return nil end
        local readers = graph.fallbackReaders or collectReaders(ast, graph)
        if readers[binding] ~= source then return nil end
    else
        empty = fallbackLiteral(ast, source)
        if not empty then return nil end
    end
    for i = 1, 2 do
        local origin = vm.tableSources[union[i]]
        if origin and origin.uri == uri and origin.node == empty then
            local other = ls.vm.asType(union[3-i])
            if other and (other.array or other.indexer) then return ls.vm.asType(ls.vm.speculate(other)) end
        end
    end
    return nil
end

return M
