---@class VM
---@field classTables? table<VM.FieldWrite, VM.Type|false>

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

--- 汇总局部表挂到类字段后继续写入的成员，保留构造方法内各读点的原值。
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
    if type(value) ~= 'table' or getmetatable(value) or ast.kind[write.initializer] ~= 'read'
    or read and graph.fieldReadScopes[read] == write.scope then return value end
    local binding = graph.definitions[write.initializer]
    if not binding or graph.localOwners[binding] ~= write.scope
    or graph.declaredTypes[binding] or graph.classTypes[binding] or graph.castTargets[binding]
    or graph.reassignedLocals[binding] or graph.capturedWrites[binding] then return value end
    local source = vm.tableSources[value]
    if source?.uri ~= uri or source.node ~= graph.declaredInitializers[binding]
    or ast.kind[source.node] ~= 'table' or graph.tableClassBindings[source.node] then return value end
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

return M
