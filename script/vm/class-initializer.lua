local guide = require 'parser.guide'

local M = {}

--- 查找读点绑定的稳定局部类及其初始化方式。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return integer? class
---@return string? initializerKind
function M.stableLocalClass(ast, graph, node)
    if ast.kind[node] ~= 'read' then return nil end
    local binding = graph.definitions[node]
    local class = binding and graph.classTypes[binding]
    if not class or graph.localTypes?[ast.data[class]] then return nil end
    if  graph.localOwners[binding] ~= ast.root or graph.reassignedLocals[binding]
    or  graph.capturedWrites[binding] or graph.castTargets[binding] or graph.declaredTypes[binding] then
        return nil
    end
    return class, ast.kind[graph.declaredInitializers[binding]]
end

--- 取得顶层无条件导出的原表类及其局部绑定。
---@param ast LuaParser.Ast?
---@param graph VM.Graph
---@param target integer
---@return integer? class
---@return integer? binding
function M.globalTableClass(ast, graph, target)
    local write = graph.globalWrites?[target]
    if not ast or not write or write.conditional then return nil end
    local node = write.initializer
    if type(node) ~= 'number' then return nil end
    if ast.kind[node] == 'table' then return graph.classTypes[target] end
    if ast.kind[node] ~= 'read' or graph.classTypes[target] or graph.declaredTypes[target] then
        return nil
    end
    local class, kind = M.stableLocalClass(ast, graph, node)
    if kind == 'table' then return class, graph.definitions[node] end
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
---@async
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

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param receiver integer
---@param key string
---@return integer?
---@return boolean? conditional
---@return boolean? cleared
local function reachableWrite(ast, graph, node, receiver, key)
    local binding = graph.definitions[receiver]
    if binding and (graph.reassignedLocals[binding] or graph.capturedWrites[binding]) then return nil end
    local latest, uncertain
    local cleared, replaced = 0, 0
    for _, entry in ipairs(graph.fieldReadWrites[node] or {}) do
        local write = entry.write
        local target = write.target
        local object = ast.first[target]
        local field = object and ast.next[object]
        if  write.scope == graph.fieldReadScopes[node]
        and ast.kind[object] == 'read' and ast.data[object] == ast.data[receiver]
        and graph.definitions[object] == binding
        and (binding or graph.environments[object] == true)
        and (ast.kind[field] == 'field-name' or ast.kind[field] == 'string')
        and ast.data[field] == key then
            if not latest or write.finish > latest.finish then
                latest, uncertain = write, entry.conditional
            end
            if ast.kind[write.initializer] == 'nil' then
                cleared = math.max(cleared, write.finish)
            elseif not entry.conditional then
                replaced = math.max(replaced, write.finish)
            end
        end
    end
    if latest then return latest.target, uncertain, cleared > replaced end
end

---@param graph VM.Graph
---@param nodes? integer[]
---@param offset integer
---@param finish? integer
---@return boolean
local function rebound(graph, nodes, offset, finish)
    local initialized = false
    for _, candidate in ipairs(nodes or {}) do
        local root = graph.globalWrites?[candidate]
        if root and root.finish <= offset then
            if finish and root.finish > finish or not finish and initialized then return true end
            initialized = true
        end
    end
    return false
end

---@param vm VM
---@param uri Uri
---@param node integer
---@param key string
---@return Uri?
---@return integer?
local function instanceWrite(vm, uri, node, key)
    local ast = assert(vm.files[uri])
    local receiver = ast.first[node]
    if not receiver or ast.kind[receiver] ~= 'read' then return nil end
    local current = assert(vm:getGraph(uri))
    local name = ls.vm.sharedGlobalName(current, ast, receiver)
    if not name and not current.definitions[receiver] then return nil end
    local target, conditional = reachableWrite(ast, current, node, receiver, key)
    if conditional then return nil end
    if not name then return uri, target end

    local members = vm:getDeclarations('global:' .. name)
    if not members then return nil end
    local offset = guide.getRange(ast, node)
    local finish = target and current.fieldWritesByNode[target]?.finish
    if rebound(current, members[uri], offset, finish) then return nil end
    if target then return uri, target end

    local scope = current.fieldReadScopes[node]
    local owner
    for source, nodes in pairs(vm:getDeclarations('field-write:' .. key) or {}) do
        if members[source] then
            local graph = assert(vm:getBindings(source))
            for _, candidate in ipairs(nodes) do
                local write = graph.globalFieldWritesByNode?[candidate]
                if  write and write.name == name and #write.path == 1 and write.path[1] == key
                and (source ~= uri or graph.fieldWritesByNode[candidate]?.scope ~= scope
                    and (write.finish <= offset or scope ~= ast.root and guide.getRange(ast, candidate) > offset)) then
                    if target then return nil end
                    if rebound(graph, members[source], source == uri and offset or math.maxinteger, write.finish) then
                        return nil
                    end
                    owner, target = source, candidate
                end
            end
        end
    end
    return owner, target
end

--- 将隐式实例写入的空值标为推测，当前方法内可达的写入保留原值。
---@async
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param write VM.FieldWrite
---@param value? VM.Value
---@param read? integer
---@return VM.Value? value
---@return boolean assumed
function M.inferredWrite(ast, graph, write, value, read)
    if not graph.implicitMethodReads[ast.first[write.target]]
    or not (ls.vm.asUnion(value) or ls.vm.asType(value)?.aliases) then
        return value, false
    end
    if read and graph.fieldReadScopes[read] == write.scope and graph.implicitMethodReads[ast.first[read]] then
        local source = graph.flowReads[read]?.fieldSource
        if source then
            if source == write.initializer then return value, false end
        else
            for _, entry in ipairs(graph.fieldReadWrites[read] or {}) do
                if entry.write == write then return value, false end
            end
        end
    end
    local expanded, complete = ls.vm.expandAliases(value)
    local union = complete and ls.vm.asUnion(expanded)
    if union and union.n > 1 then
        for index, member in union:each() do
            if member == nil then
                local members = ls.vm.createUnion()
                members:add(union)
                members[index] = ls.vm.speculate(nil)
                members.speculative = true
                return members, true
            end
        end
    end
    return value, false
end

--- 确认原型的顶层读点，返回当前声明、已生效的写入及读取位置。
---@param vm VM
---@param targets (VM.ClassFieldTarget|false)[]
---@param uri Uri
---@param node integer
---@param key string
---@return VM.ClassFieldTarget?
---@return integer?
---@return integer?
function M.prototypeRead(vm, targets, uri, node, key)
    local graph = vm.graphs[uri]
    local ast = vm.files[uri]
    if  not graph or not ast or graph.fieldReadScopes[node] ~= ast.root
    or  graph.fieldWritesByNode[node] or not vm.fileDeclarations[uri]?['field-write:' .. key] then
        return nil
    end
    local receiver = ast.first[node]
    if not receiver or ast.kind[receiver] ~= 'read' then return nil end
    local binding = graph.definitions[receiver]
    if not binding or graph.reassignedLocals[binding] or graph.capturedWrites[binding] then return nil end
    for _, target in ipairs(targets) do
        local class = target and target.declaration
        if  target and not target.parent and class and class.factory and class.uri == uri
        and (class.binding == binding or graph.classTypes[binding] == class.node) then
            local write, conditional = reachableWrite(ast, graph, node, receiver, key)
            if conditional then write = nil end
            local offset = guide.getRange(ast, node)
            return target, write, offset
        end
    end
end

--- 从已匹配的类字段写入中找出唯一且无条件的原型初值。
---@param vm VM
---@param declaration VM.TypeDeclaration
---@param writes VM.Declarations
---@return VM.FieldWrite?
function M.prototypeWrite(vm, declaration, writes)
    if not declaration.factory then return nil end
    local found
    for source, nodes in pairs(writes) do
        local graph = assert(vm:getBindings(source))
        local ast = assert(vm.files[source])
        for _, node in ipairs(nodes) do
            local receiver = ast.first[node]
            if not graph.implicitMethodReads[receiver] then
                local write = graph.fieldWritesByNode[node]
                local binding = graph.definitions[receiver]
                if  found or source ~= declaration.uri or not binding
                or  graph.reassignedLocals[binding] or graph.capturedWrites[binding]
                or  not write or write.scope ~= ast.root or write.conditional or write.loop
                or  ast.kind[write.initializer] == 'nil' then
                    return nil
                end
                found = write
            end
        end
    end
    return found
end

--- 只有能排除空值的原型写入才能保证实例读取非空。
---@async
---@param value? VM.Value
---@return boolean
function M.hasDefault(value)
    if value == nil then return false end
    local kind = ls.vm.asType(value)?.type
    return kind ~= 'unknown' and kind ~= 'never' and select(2, ls.vm.filterNil(value, true)) == false
end

---@async
---@param value? VM.Value
---@param default VM.Value
---@return VM.Value?
local function withDefault(value, default)
    if value == nil then return default end
    local present, matches = ls.vm.filterNil(value, false)
    if matches == false then return default end
    if not matches or rawequal(present, value) then return value end
    local members = ls.vm.createUnion()
    members:add(present)
    members:add(default)
    return members:result()
end

--- 按当前实例的可达写入读取字段，清空后恢复确定存在的原型初值。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param key string
---@param value? VM.Value
---@param default? VM.Value
---@return VM.Value?
function M.applyClear(vm, uri, node, key, value, default)
    local graph = vm.graphs[uri]
    if not graph then return value end
    local ast = assert(vm.files[uri])
    local source = graph.flowReads[node]?.fieldSource
    if default ~= nil and M.hasDefault(default) then
        if source then
            local current, complete = vm:evaluate(uri, source)
            if complete then return withDefault(current, default) end
        end
        local receiver = ast.first[node]
        if receiver and ast.kind[receiver] == 'read' and graph.fieldReadWrites[node] then
            local target, conditional = reachableWrite(ast, graph, node, receiver, key)
            if target and not conditional then
                local current, complete = vm:evaluateFieldWrite(uri, target)
                if complete then return withDefault(current, default) end
            end
        end
        return withDefault(value, default)
    end
    if source then
        if ast.kind[source] == 'nil' then return nil end
        return value
    end
    local receiver = ast.first[node]
    if not receiver or ast.kind[receiver] ~= 'read' or not graph.fieldReadWrites[node] then return value end
    local _, conditional, cleared = reachableWrite(ast, graph, node, receiver, key)
    if not cleared then return value end
    if not conditional then return nil end
    local members = ls.vm.createUnion()
    members:add(value)
    members:add(nil)
    return members:result()
end

--- 仅由隐式接收者写入空值的字段，优先读取具体实例的赋值。
---@async
---@param vm VM
---@param writes VM.Declarations
---@param key string
---@param uri? Uri
---@param node? integer
---@return VM.Value?
function M.readPlaceholder(vm, writes, key, uri, node)
    for source, nodes in pairs(writes) do
        local ast = assert(vm.files[source])
        local graph = assert(vm:getBindings(source))
        for _, target in ipairs(nodes) do
            local write = graph.fieldWritesByNode[target]
            if not write or ast.kind[write.initializer] ~= 'nil' or not graph.implicitMethodReads[ast.first[target]] then
                return nil
            end
            if uri == source and node and graph.implicitMethodReads[ast.first[node]]
            and graph.fieldReadScopes[node] == write.scope and write.finish <= guide.getRange(ast, node) then
                return nil
            end
        end
    end
    if uri and node then
        local source, target = instanceWrite(vm, uri, node, key)
        if source and target then
            local declared = vm:getBindings(source)?.fieldWritesByNode[target]?.declaredType
            local value, complete
            if declared then
                value, complete = ls.vm.evaluateType(vm, source, declared)
            else
                value, complete = vm:evaluateFieldWrite(source, target)
            end
            if complete then return value end
        end
    end
    return ls.vm.typeValue('any')
end

return M
