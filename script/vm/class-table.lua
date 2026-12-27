---@class VM
---@field classTables? table<VM.Graph, table<integer, VM.Type|false>>

---@class VM.Graph
---@field instanceEntries? table<integer, table<string, VM.FieldWrite[]>>
---@field localTableWrites? table<integer, VM.FieldWrite[]>
---@field sharedTableFields? table<integer, integer|false>

local initializer = require 'vm.class-initializer'
local classCall = require 'vm.generic-class-call'

local M = {}

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, VM.FieldWrite[]>
local function indexLocalWrites(ast, graph)
    local groups = {}
    for _, write in ipairs(graph.fieldWrites) do
        if write.effect then goto continue end
        local root = ast.first[write.target]
        while ast.kind[root] == 'field' or ast.kind[root] == 'index' do
            root = ast.first[root]
        end
        local binding = root and graph.definitions[root]
        if not binding or graph.localOwners[binding] ~= write.scope or graph.classTypes[binding]
        or ast.kind[graph.declaredInitializers[binding]] ~= 'table' then goto continue end
        local group = groups[binding] or {}
        groups[binding] = group
        group[#group+1] = write
        ::continue::
    end
    graph.localTableWrites = groups
    return groups
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding? integer
---@param members? VM.FieldWrite[]
---@return VM.FieldWrite[]?
local function collectWrites(ast, graph, binding, members)
    if not binding then return members end
    local locals = graph.localTableWrites or indexLocalWrites(ast, graph)
    local own = locals[binding]
    if not members or not members[1] then return own end
    if not own then return members end
    local writes = {}
    local index = 1
    for _, entry in ipairs(members) do
        while own[index] and own[index].finish < entry.finish do
            writes[#writes+1] = own[index]
            index = index + 1
        end
        writes[#writes+1] = entry
    end
    for i = index, #own do writes[#writes+1] = own[i] end
    return writes
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param base table
---@param writes VM.FieldWrite[]
---@param binding? integer
---@return VM.Type
local function build(vm, uri, ast, graph, base, writes, binding)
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
        local root, path = ls.vm.fieldPathRoot(ast, write.target)
        if not root or not path then goto continue end
        local name = path[#path]
        if type(name) == 'boolean' then goto continue end
        local record = top
        local first = graph.definitions[root] == binding and 1 or 2
        for i = first, #path - 1 do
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

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param target integer
---@param value? VM.Value
---@param read? integer
---@param write? VM.FieldWrite
---@return VM.Value?
local function externalValue(vm, uri, ast, graph, target, value, read, write)
    local scope = write?.scope or ast.root
    if type(value) ~= 'table' or getmetatable(value)
    or read and graph.fieldReadScopes[read] == scope then return value end
    local source = vm.tableSources[value]
    if source?.uri ~= uri or ast.kind[source.node] ~= 'table' then return value end
    local node, members
    if write then
        node = write.initializer
        local receiver = ast.first[target]
        if scope == ast.root and ast.kind[receiver] == 'read' and graph.classTypes[graph.definitions[receiver]] then
            members = initializer.localTableMembers(ast, graph)[target]
        end
    else
        members = initializer.localTableMembers(ast, graph)[target]
        if not members then return value end
        node = select(2, ls.vm.tableFieldDeclaration(ast, target))
    end
    local classBinding = graph.tableClassBindings[source.node]
    if classBinding then
        if write and initializer.attachedClassBinding(ast, graph, write) == classBinding
        or not write and type(node) == 'number' and graph.definitions[node] == classBinding
        and initializer.localTableClass(ast, graph, classBinding) then
            local class, ready = classCall.tableType(vm, uri, graph.classTypes[classBinding])
            if ready then return class end
        end
        return value
    end
    local binding
    if node ~= source.node then
        if ast.kind[node] ~= 'read' then return value end
        binding = graph.definitions[node]
        if not binding or graph.localOwners[binding] ~= scope
        or graph.declaredTypes[binding] or graph.classTypes[binding] or graph.castTargets[binding]
        or graph.reassignedLocals[binding] or graph.capturedWrites[binding] then return value end
        if source.node ~= graph.declaredInitializers[binding] then return value end
    end
    if write then source.exposedField = target end
    if not binding and not members?[1] then return value end
    vm.classTables = vm.classTables or ls.util.weakKTable()
    local cache = vm.classTables[graph] or {}
    vm.classTables[graph] = cache
    local cached = cache[target]
    if cached ~= nil then return cached or value end
    local writes = collectWrites(ast, graph, binding, members)
    if not writes then
        cache[target] = false
        return value
    end
    cache[target] = ls.vm.createType('any')
    local result = build(vm, uri, ast, graph, value, writes, binding)
    cache[target] = result
    return result
end

--- 取得赋给类字段的表在构造作用域以外的成员。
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
    return externalValue(vm, uri, ast, graph, write.target, value, read, write)
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, integer|false>
local function sharedFields(ast, graph)
    local fields = {}
    for field in pairs(initializer.localTableMembers(ast, graph)) do
        local write = graph.fieldWritesByNode[field]
        local node = write and write.initializer or select(2, ls.vm.tableFieldDeclaration(ast, field))
        if type(node) ~= 'number' then goto continue end
        if ast.kind[node] == 'read' then
            node = graph.declaredInitializers[graph.definitions[node]]
        end
        if node and ast.kind[node] == 'table' then
            if fields[node] == nil then
                fields[node] = field
            else
                fields[node] = false
            end
        end
        ::continue::
    end
    graph.sharedTableFields = fields
    return fields
end

--- 以原表的创建位置查询跨文件共享的类或构造字段，保留原对象的写入身份。
---@async
---@param vm VM
---@param uri Uri
---@param value table
---@return VM.Type?
function M.shared(vm, uri, value)
    local source = vm.tableSources[value]
    if not source or source.uri == uri or source.returns or source.instance or source.partialFields then return nil end
    if source.sharedType ~= nil then return source.sharedType or nil end
    local graph = assert(vm:getBindings(source.uri))
    if not next(graph.tableClassBindings) then return nil end
    local ast = assert(vm.files[source.uri])
    local binding = graph.tableClassBindings[source.node]
    if binding then
        local class = initializer.localTableClass(ast, graph, binding)
        if not class then return nil end
        local named, ready = classCall.tableType(vm, source.uri, class)
        if not ready then return nil end
        source.sharedType = ls.vm.asType(named) or false
    else
        local fields = graph.sharedTableFields or sharedFields(ast, graph)
        local target = fields[source.node]
        if not target then return nil end
        local record = externalValue(vm, source.uri, ast, graph, target, value, nil, graph.fieldWritesByNode[target])
        local projected = ls.vm.asType(record)
        if not projected or projected.inferredFields ~= 'open' then return nil end
        local fieldsByName = {}
        for _, field in ipairs(projected.fields or {}) do fieldsByName[field.name] = field end
        source.sharedFields = fieldsByName
        source.sharedType = projected
    end
    return source.sharedType or nil
end

--- 按类查询顺序读取初始化字段，不求值同表的其他字段。
---@async
---@param vm VM
---@param targets (VM.ClassFieldTarget|false)[]
---@param key VM.FlowKey
---@param queryStatus? boolean
---@param onDefinitions? fun(locations: VM.Declarations)
---@param annotatedOnly? boolean
---@param readUri? Uri
---@param readNode? integer
---@return VM.Value?
---@return boolean
---@return VM.FieldStatus
function M.lookup(vm, targets, key, queryStatus, onDefinitions, annotatedOnly, readUri, readNode)
    local owner, field
    local locations = onDefinitions and {}
    for _, target in ipairs(targets) do
        if target and (not owner or target.parent == owner.parent) then
            local declaration = target.declaration
            local ast = assert(vm.files[declaration.uri])
            if annotatedOnly and not next(ast.tableFieldAnnotations) then goto continue end
            local node = initializer.fields(vm, declaration)?[key]
            if node and (not annotatedOnly or ls.vm.tableFieldDeclaration(ast, node)) then
                if not owner then
                    owner, field = target, node
                end
                if not locations then
                    break
                end
                local uri = declaration.uri
                local nodes = locations[uri] or {}
                nodes[#nodes+1] = ast.kind[node] == 'table-index' and ast.first[node] or node
                locations[uri] = nodes
            end
        end
        ::continue::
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
    local uri = owner.declaration.uri
    local value, complete = ls.vm.evaluateTableField(vm, uri, field, owner.bindings)
    if complete and not annotatedOnly and type(value) == 'table' and not getmetatable(value) then
        local read = uri == readUri and readNode or nil
        value = externalValue(vm, uri, assert(vm.files[uri]), assert(vm:getBindings(uri)), field, value, read)
    end
    return value, complete, 'found'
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

--- 识别同文件内有明确类声明且无额外类型约束的全局字段表。
---@param vm VM
---@param uri Uri
---@param value table
---@return VM.TableSource?
---@return integer? class
function M.globalSource(vm, uri, value)
    local source = vm.tableSources[value]
    if not source or source.uri ~= uri then return nil end
    local graph = assert(vm:getBindings(uri))
    local target = graph.tableClassBindings[source.node]
    local write = target and graph.fieldWritesByNode[target]
    if not write or write.conditional or write.declaredType or not graph.globalFieldWritesByNode[target] then return nil end
    local class = graph.classTypes[target]
    if class then return source, class end
    return nil
end

--- 给导出的类增加未由显式声明覆盖的成员，保留文件内各读点的原记录。
---@async
---@param vm VM
---@param class VM.Type
---@param record? VM.Type
function M.attachExportRecord(vm, class, record)
    if record and (record.fields or record.indexers or record.tuple) then
        local extra = {}
        for _, field in ipairs(record.fields or {}) do
            if vm:getDeclaredClassFieldStatus(class, field.name) ~= 'found' then
                extra[#extra+1] = field
            end
        end
        local indexes
        for _, field in ipairs(record.indexers or {}) do
            if field.key == nil or vm:getDeclaredClassFieldStatus(class, field.key) ~= 'found' then
                indexes = indexes or {}
                indexes[#indexes+1] = field
            end
        end
        if #extra > 0 or record.tuple or indexes then
            local export = ls.util.tableMerge(ls.vm.createType('table'), record)
            export.fields = extra
            export.indexers = indexes
            class.exportRecord = export
        end
    end
end

--- 将共享表内绑定了类的子表转换为模块的对外类型。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param value? VM.Value
---@param point integer
---@return VM.Value?
function M.exportMembers(context, uri, ast, value, point)
    local record = ls.vm.asType(value)
    if not record or record.inferredFields ~= true then return value end
    local vm = context.vm
    if not next(assert(vm:getBindings(uri)).tableClassBindings) then return value end
    local seen = {} ---@type table<VM.Type, VM.Type?>
    ---@async
    ---@param current VM.Type
    ---@return VM.Type
    local function visit(current)
        local cached = seen[current]
        if cached then return cached end
        seen[current] = current
        local result = current
        for _, key in ipairs { 'fields', 'indexers' } do
            local items = current[key]
            if not items then goto continue end
            local copy
            for index, item in ipairs(items) do
                local child = item.value
                if type(child) ~= 'table' then goto nextField end
                local _, class = M.globalSource(vm, uri, child)
                local member = ls.vm.asType(child)
                if member and member.inferredFields == true then
                    member = visit(member)
                    if class and type(ast.data[class]) == 'string' then
                        local named = ls.vm.createType(ast.data[class], vm:getBoundClasses(uri, uri, class))
                        named.owner = vm
                        named.generation = vm.valueGeneration
                        M.attachExportRecord(vm, named, member)
                        member = named
                    end
                elseif class and not member then
                    local exported, ready = ls.vm.evaluateTableValue(context, uri, ast, child, nil, nil, point)
                    member = ready and ls.vm.asType(exported) or nil
                end
                if member and not rawequal(member, child) then
                    copy = copy or ls.util.tableMerge({}, items)
                    copy[index] = ls.util.tableMerge({}, item)
                    copy[index].value = member
                end
                ::nextField::
            end
            if copy then
                if rawequal(result, current) then result = ls.util.tableMerge(ls.vm.createType(current.type), current) end
                result[key] = copy
            end
            ::continue::
        end
        seen[current] = result
        return result
    end
    return visit(record)
end

return M
