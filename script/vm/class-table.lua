---@class VM
---@field classTables? table<VM.FieldWrite, VM.Type|false>

---@class VM.Graph
---@field instanceEntries? table<integer, table<string, VM.FieldWrite[]>>

local M = {}

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@param published VM.FieldWrite
---@return VM.FieldWrite[]?
local function collectWrites(ast, graph, binding, published)
    local writes
    local later = false
    for _, write in ipairs(graph.fieldWrites) do
        if write.scope == published.scope and not write.effect then
            local root = ast.first[write.target]
            while ast.kind[root] == 'field' or ast.kind[root] == 'index' do
                root = ast.first[root]
            end
            if root and graph.definitions[root] == binding then
                writes = writes or {}
                writes[#writes+1] = write
                if write.finish > published.finish then later = true end
            end
        end
    end
    if later then return writes end
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param base table
---@param writes VM.FieldWrite[]
---@return VM.Type
local function build(vm, uri, ast, graph, base, writes)
    ---@type table<table, VM.Type>
    local records = {}
    ---@type table<VM.Type, table<string|number, VM.RecordField>>
    local members = {}

    local function put(record, name, value, node, conditional)
        local fields = members[record]
        local field = fields[name]
        if not field then
            field = { name = name }
            fields[name] = field
            if conditional then field.optional = true end
        elseif conditional then
            local values = ls.vm.createUnion()
            values:add(field.value)
            values:add(value)
            value = values:result()
        else
            field.optional = nil
        end
        field.value = value
        field.sources = node and { [uri] = { node } } or nil
    end

    local function project(value)
        if records[value] then return records[value] end
        local source = vm.tableSources[value]
        if source?.uri ~= uri or graph.tableClassBindings[source.node] then return nil end
        local record = ls.vm.createRecord({})
        record.inferredFields = 'open'
        records[value] = record
        members[record] = {}
        for name, member in pairs(value) do
            if type(name) == 'string' or type(name) == 'number' then
                put(record, name, member, source.fields[name])
            end
        end
        return record
    end

    local top = assert(project(base))
    for _, write in ipairs(writes) do
        local _, path = ls.vm.fieldPathRoot(ast, write.target)
        if not path then goto continue end
        local name = path[#path]
        if type(name) == 'boolean' then goto continue end
        local record = top
        for i = 1, #path - 1 do
            local field = members[record][path[i]]
            if not field then goto continue end
            local child = field.value
            record = members[child] and child or project(child)
            if not record then goto continue end
            field.value = record
        end
        local value, known
        if write.declaredType then
            value, known = ls.vm.evaluateType(vm, uri, write.declaredType)
        else
            value, known = vm:evaluateFieldWrite(uri, write.target)
        end
        if not known then value = ls.vm.typeValue('any') end
        put(record, name, records[value] or value, ast.next[ast.first[write.target]], write.conditional or write.loop)
        ::continue::
    end
    for record, fields in pairs(members) do
        local list = assert(record.fields)
        for _, field in pairs(fields) do list[#list+1] = field end
        table.sort(list, function (a, b)
            local left, right = a.name, b.name
            if type(left) == 'number' then return type(right) ~= 'number' or left < right end
            if type(right) ~= 'string' then return false end
            return ls.util.stringLess(left, right)
        end)
    end
    return top
end

--- 标记暴露给外部的实例表，汇总局部表挂到类字段后继续写入的成员。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param write VM.FieldWrite
---@param value? VM.Value
---@param read? integer
---@return VM.Value?
function M.external(vm, uri, ast, graph, write, value, read)
    if type(value) ~= 'table' or getmetatable(value)
    or read and graph.fieldReadScopes[read] == write.scope then return value end
    local source = vm.tableSources[value]
    if source?.uri ~= uri or ast.kind[source.node] ~= 'table' or graph.tableClassBindings[source.node] then
        return value
    end
    if write.initializer == source.node then
        source.exposedField = write.target
        return value
    end
    if ast.kind[write.initializer] ~= 'read' then return value end
    local binding = graph.definitions[write.initializer]
    if not binding or graph.localOwners[binding] ~= write.scope
    or graph.declaredTypes[binding] or graph.classTypes[binding] or graph.castTargets[binding]
    or graph.reassignedLocals[binding] or graph.capturedWrites[binding] then return value end
    if source.node ~= graph.declaredInitializers[binding] then return value end
    source.exposedField = write.target
    local cache = vm.classTables
    if not cache then
        cache = ls.util.weakKTable()
        vm.classTables = cache
    end
    local cached = cache[write]
    if cached ~= nil then return cached or value end
    local writes = collectWrites(ast, graph, binding, write)
    if not writes then
        cache[write] = false
        return value
    end
    cache[write] = ls.vm.typeValue('any')
    local result = build(vm, uri, ast, graph, value, writes)
    cache[write] = result
    return result
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, table<string, VM.FieldWrite[]>>
local function indexEntries(ast, graph)
    local entries = {}
    local initialized = {}
    for _, write in ipairs(graph.fieldWrites) do
        local owner = ast.first[write.target]
        if graph.implicitMethodReads[owner] then
            local name = ls.vm.getFixedFieldKey(ast, owner)
            if type(name) ~= 'string' then goto continue end
            local scope = initialized[write.scope]
            if ast.kind[write.initializer] == 'table' and not write.conditional and not write.declaredType then
                scope = scope or {}
                initialized[write.scope] = scope
                scope[name] = true
            elseif scope then
                scope[name] = nil
            end
            goto continue
        end
        if ast.kind[owner] ~= 'field' or write.effect or write.castActions then goto continue end
        local root = ast.first[owner]
        local binding = graph.implicitMethodReads[root] and graph.definitions[root]
        if not binding or graph.reassignedLocals[binding] then goto continue end
        local name = ls.vm.getFixedFieldKey(ast, root)
        if type(name) ~= 'string' or not initialized[write.scope]?[name] then goto continue end
        local fields = entries[binding] or {}
        entries[binding] = fields
        local group = fields[name] or {}
        fields[name] = group
        group[#group+1] = write
        ::continue::
    end
    graph.instanceEntries = entries
    return entries
end

--- 查询当前读点是否处于实例表的构造作用域之外。
---@param vm VM
---@param uri Uri
---@param node integer
---@param base table
---@return Uri? origin
---@return VM.FieldWrite? write
function M.origin(vm, uri, node, base)
    local source = vm.tableSources[base]
    if not source or not source.exposedField then return nil end
    local graph = assert(vm:getBindings(source.uri))
    local write = graph.fieldWritesByNode[source.exposedField]
    if not write or source.uri == uri and graph.fieldReadScopes[node] == write.scope then return nil end
    return source.uri, write
end

--- 按实例表的接收者绑定和字段名查询元素写入。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param write VM.FieldWrite
---@return VM.FieldWrite[]?
function M.entries(ast, graph, write)
    local root = ast.first[write.target]
    local binding = graph.implicitMethodReads[root] and graph.definitions[root]
    if not binding then return nil end
    local name = ls.vm.getFixedFieldKey(ast, root)
    if type(name) ~= 'string' then return nil end
    local entries = graph.instanceEntries or indexEntries(ast, graph)
    return entries[binding]?[name]
end

return M
