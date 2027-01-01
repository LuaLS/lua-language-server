local classField = require 'vm.class-field'
local initializer = require 'vm.class-initializer'
local fieldKey = require 'vm.field-key'
local globalAlias = require 'vm.global-alias'
local metaMember = require 'vm.meta-member'
local fieldEntry = require 'vm.member-names'.field
local firstLocalName = require 'vm.declarations'.firstLocalName
local snapshots = require 'parser.shared-snapshot'

local M = {}

---@alias VM.MethodReference { methods: VM.Declarations, ambiguous?: boolean }
---@alias VM.FieldUses table<string, integer | integer[]>
---@alias VM.FieldUseIndex { fields: VM.FieldUses, owners: table<integer, integer>, direct?: table<integer, true|string> }

---@type table<LuaParser.Ast, VM.FieldUseIndex>
local usesBySnapshot = setmetatable({}, { __mode = 'k' })

---@param fields VM.FieldUses
---@param key string
---@param node integer
local function add(fields, key, node)
    local entry = fields[key]
    if not entry then
        fields[key] = node
    elseif type(entry) == 'number' then
        fields[key] = { entry, node }
    else
        entry[#entry+1] = node
    end
end

---@param ast LuaParser.Ast
---@return table<integer, true|string>?
local function directMethods(ast)
    local classes, locals, methods
    local group, typed
    local statement = ast.first[ast.root]
    while statement do
        local kind = ast.kind[statement]
        local target = ast.first[statement]
        if ast.annotationGroups[statement] then
            if kind == 'cat-type' then typed = true end
            if group ~= ast.annotationGroups[statement] or ast.trailingAnnotations[statement] then group = nil end
            if kind == 'class' and not ast.trailingAnnotations[statement] then group = ast.annotationGroups[statement] end
        elseif kind == 'local' then
            local binding = firstLocalName(ast, statement)
            if ast.kind[binding] ~= 'name' or ast.kind[ast.next[binding]] == 'name' then break end
            local name = ast.data[binding]
            if not name or name == '_ENV' then break end
            locals = locals or {}
            locals[name] = true
            classes = classes or {}
            classes[name] = group and not ast.detachedStatements?[statement] and true or nil
            group, typed = nil, nil
        elseif kind == 'assign' and ast.data[statement] == 1 then
            if ast.kind[target] == 'read' then
                local name = ast.data[target]
                if name == '_ENV' or type(name) ~= 'string' then break end
                if group and not locals?[name] and not ast.detachedStatements?[statement] then
                    classes = classes or {}
                    classes[name] = true
                elseif not typed and not locals?[name] and ast.kind[ast.next[target]] == 'table'
                and not ast.trailingAnnotations[ast.next[statement]] then
                    classes = classes or {}
                    classes[name] = name
                elseif classes then
                    classes[name] = nil
                end
            end
            group, typed = nil, nil
        elseif kind == 'function-declaration' or kind == 'global-function' then
            if ast.kind[target] == 'read' then break end
            local receiver = ast.first[target]
            local class = ast.kind[receiver] == 'read' and classes?[ast.data[receiver]]
            if class then
                methods = methods or {}
                methods[target] = class
            end
            group, typed = nil, nil
        else
            break
        end
        statement = ast.next[statement]
    end
    return methods
end

---@param snapshot LuaParser.Ast
---@return VM.FieldUseIndex
local function fieldUses(snapshot)
    local previous = usesBySnapshot[snapshot]
    if previous then return previous end
    local ast = snapshots.inspect(snapshot)
    ---@type VM.FieldUseIndex
    local index = { fields = {}, owners = {}, direct = directMethods(ast) }
    for node, kind in ipairs(ast.kind) do
        if kind == 'field' or kind == 'safe-field' or kind == 'method' or kind == 'safe-method' or kind == 'index' then
            local receiver = ast.first[node]
            local key = receiver and ls.vm.getFixedFieldKey(ast, receiver)
            if type(key) == 'string' then add(index.fields, key, node) end
        elseif kind == 'class' then
            local group = ast.annotationGroups[node]
            local current = ast.next[node]
            while group and current and ast.annotationGroups[current] == group and ast.kind[current] ~= 'class' do
                if ast.kind[current] == 'cat-field' then
                    local entry = fieldEntry(ast, current)
                    local name = entry and ast.first[entry]
                    if name and ast.kind[name] == 'cat-entry-name' and type(ast.data[name]) == 'string' then
                        add(index.fields, ast.data[name], name)
                        index.owners[name] = node
                    end
                end
                current = ast.next[current]
            end
        end
    end
    usesBySnapshot[snapshot] = index
    return index
end

--- 查找声明指定字段名的类。
---@param ast LuaParser.Ast
---@param node integer
---@return integer?
function M.classFieldOwner(ast, node)
    return fieldUses(ast).owners[node]
end

--- 遍历当前快照中固定同名的字段读写，未命中文件不常驻展开后的快照。
---@async
---@param vm VM
---@param key string
---@param visit async fun(uri: Uri, ast: LuaParser.Ast, node: integer, owner?: integer)
---@param checkpoint? async fun(): boolean
---@param writes? VM.Declarations 已经确认过的同名写入
---@param annotations? boolean 同时遍历类字段声明
---@return boolean complete
function M.eachField(vm, key, visit, checkpoint, writes, annotations)
    for uri, snapshot in pairs(vm.files) do
        local index = fieldUses(snapshot)
        local nodes = index.fields[key]
        if nodes and vm:getCurrentSnapshot(uri) then
            local excluded = writes?[uri]
            if type(nodes) == 'number' then
                local owner = index.owners[nodes]
                if (not owner or annotations) and (not excluded or excluded[1] ~= nodes) then
                    visit(uri, snapshot, nodes, owner)
                end
            else
                local skip
                if excluded then
                    skip = {}
                    for _, target in ipairs(excluded) do skip[target] = true end
                end
                for _, node in ipairs(nodes) do
                    local owner = index.owners[node]
                    if (not owner or annotations) and not skip?[node] then
                        visit(uri, snapshot, node, owner)
                    end
                    if checkpoint and not checkpoint() then return false end
                end
            end
        end
        if checkpoint and not checkpoint() then return false end
    end
    return true
end

---@param sources VM.Declarations
---@param uri Uri
---@param name integer
---@return boolean
local function contains(sources, uri, name)
    local nodes = sources[uri]
    if nodes then
        for _, node in ipairs(nodes) do
            if node == name then return true end
        end
    end
    return false
end

--- 按完整的文件与名称节点集合比较实现，区分一部分重叠和完全无关。
---@param left VM.Declarations
---@param right VM.Declarations
---@return boolean same
---@return boolean overlap
function M.compare(left, right)
    if left == right then return true, true end
    local found, missing = false, false
    for uri, nodes in pairs(left) do
        for _, name in ipairs(nodes) do
            if contains(right, uri, name) then
                found = true
            else
                missing = true
            end
        end
    end
    if missing then return false, found end
    for uri, nodes in pairs(right) do
        if not left[uri] or #left[uri] ~= #nodes then return false, found end
    end
    return found, found
end

---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param receiver integer
---@param value? VM.Value
---@return VM.TypeDeclaration[]?
local function receiverClasses(vm, uri, node, receiver, value)
    local graph = assert(vm:getBindings(uri))
    local write = graph.fieldWritesByNode[node]
    if write?.methodVisibility or graph.implicitMethodReads[receiver] then
        local source, class = vm:getClassTypeDeclaration(uri, receiver)
        if source and class then return vm:getBoundClasses(uri, source, class) end
    end
    local source = vm.tableSources[value]
    if not source then return nil end
    local owner = assert(vm:getBindings(source.uri))
    local binding = owner.tableClassBindings[source.node]
    local class = binding and owner.classTypes[binding]
    if not class or owner.castTargets[binding] then return nil end
    return vm:getBoundClasses(uri, source.uri, class)
end

---@async
---@param vm VM
---@param value? VM.Value
---@param key string
---@return VM.Declarations?
local function moduleMethod(vm, value, key)
    local source = vm.tableSources[value]
    if not source or source.partialFields or source.returns or source.fields[key] then return nil end
    local uri = source.uri
    local writes = vm.fileDeclarations[uri]?['field-write:' .. key]
    if not writes then return nil end
    local ast = vm:getCurrentSnapshot(uri)
    if not ast then return nil end
    local graph = vm:getNodeGraph(uri, ast.root)
    local flow = graph?.returnFlows[ast.root]
    if not graph or not flow or flow.fallsThrough or #flow.returns ~= 1 then return nil end
    local result = ast.first[flow.returns[1]]
    local binding = graph.definitions[result]
    if not binding or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
    or graph.castTargets[binding] or graph.classTypes[binding] or graph.declaredTypes[binding]
    or graph.declaredInitializers[binding] ~= source.node then return nil end
    local method
    for _, target in ipairs(writes) do
        local receiver = ast.first[target]
        if graph.definitions[receiver] == binding then
            local write = graph.fieldWritesByNode[target]
            if method or not write or write.scope ~= ast.root or write.conditional or write.loop
            or type(write.initializer) ~= 'number' or ast.kind[write.initializer] ~= 'function' then
                return nil
            end
            method = fieldKey.writeName(ast, target)
        end
    end
    if not method then return nil end
    local exported, complete = vm:getModuleReturn(uri)
    local record = complete and ls.vm.asType(exported)
    if not record then return nil end
    local definitions = ls.vm.recordFieldSources(record, key)
    if definitions and M.compare(definitions, { [uri] = { method } }) then return definitions end
    return nil
end

---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param receiver integer
---@param key string
---@param value? VM.Value
---@return VM.Declarations?
---@return boolean? ambiguous
local function memberMethods(vm, uri, node, receiver, key, value)
    if ls.vm.isSpeculative(value) then return nil end
    local abstract = ls.vm.asType(value)
    if abstract?.exportClassFields?[key] then return nil end
    if abstract?.indexedMethods?[key] then return ls.vm.recordFieldSources(abstract, key) end
    local classes = abstract?.classes or receiverClasses(vm, uri, node, receiver, value)
    if not classes then
        return moduleMethod(vm, value, key)
    end
    local methods, conflict = classField.methodSources(vm, classes, key, abstract?.arguments, abstract?.prototype, uri, node, false, true)
    if not methods or conflict then return methods, conflict end
    if not abstract and not vm:getBindings(uri)?.fieldWritesByNode[node] then
        local actual = vm:getFieldDefinitions(uri, node, true)
        for source, names in pairs(actual or {}) do
            local ast = assert(vm.files[source])
            for _, name in ipairs(names) do
                if ast.kind[name] ~= 'cat-entry-name' and not contains(methods, source, name) then
                    return nil
                end
            end
        end
    end
    return methods
end

--- 从类字段注解查找对应的方法实现，包含继承的重载。
---@async
---@param vm VM
---@param uri Uri
---@param owner integer
---@param node integer
---@param key string
---@return VM.MethodReference?
function M.fromDeclaration(vm, uri, owner, node, key)
    local classes = vm:getBoundClasses(uri, uri, owner)
    local methods, ambiguous = classField.methodSources(vm, classes, key, nil, nil, uri, node, false, true)
    if methods then return { methods = methods, ambiguous = ambiguous } end
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@param key string
---@return VM.MethodReference?
local function resolve(context, uri, node, key)
    local vm = context.vm
    local ast = assert(vm.files[uri])
    local name = fieldKey.writeName(ast, node)
    if not name then return nil end
    if ast.kind[node] == 'table-name' or ast.kind[node] == 'table-index' then
        local selected = metaMember.initializer(vm, uri, node)
        if selected then return { methods = selected.sources, ambiguous = not selected.functions } end
        local owner = initializer.fieldOwner(vm, uri, key, node)
        if not owner then return nil end
        local result = M.fromDeclaration(vm, uri, owner, node, key)
        if result and not contains(result.methods, uri, name) then result.ambiguous = true end
        return result
    end
    local receiver = ast.first[node]
    if not receiver then return nil end
    local graph = assert(vm:getBindings(uri))
    local write = graph.fieldWritesByNode[node]
    local selected = globalAlias.metaMethod(vm, uri, ast, node)
    if selected then
        return { methods = selected.sources, ambiguous = not selected.functions or write and not contains(selected.sources, uri, name) }
    end
    local extra, preferred = globalAlias.sharedMethods(vm, uri, ast, receiver, key)
    if extra and preferred then
        local owner = assert(vm:getBindings(preferred.source))
        local class = owner.classTypes[preferred.target]
        if not class then return nil end
        local classes = vm:getBoundClasses(uri, preferred.source, class)
        local primary, conflict = classField.methodSources(vm, classes, key, nil, nil, uri, node, false, true)
        if primary then
            local combined = ls.vm.mergeFieldSources(primary, extra)
            if combined and (conflict or not M.compare(primary, combined)) then
                return { methods = combined, ambiguous = true }
            end
        end
    end
    local value, complete = ls.vm.evaluateNode(context, uri, receiver)
    if not complete and not write?.methodVisibility then return nil end
    if ls.vm.isSpeculative(value) then return nil end
    local expanded, ready = ls.vm.expandAliases(value)
    if not ready and not write?.methodVisibility then return nil end
    local union = ls.vm.asUnion(expanded)
    local methods, ambiguous
    if union then
        for _, member in union:each() do
            if member ~= nil then
                local current, conflict = memberMethods(vm, uri, node, receiver, key, member)
                if conflict or not current or methods and not M.compare(methods, current) then ambiguous = true end
                methods = ls.vm.mergeFieldSources(methods, current)
            end
        end
    else
        methods, ambiguous = memberMethods(vm, uri, node, receiver, key, expanded)
    end
    if not methods then return nil end
    if write and not contains(methods, uri, name) then ambiguous = true end
    return { methods = methods, ambiguous = ambiguous }
end

--- 按读点解析实际方法集合，联合分支缺少实现或来源不一致时保留歧义。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param key string
---@return VM.MethodReference?
function M.resolve(vm, uri, node, key)
    return vm:withEvaluation(resolve, uri, node, key)
end

---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return boolean
local function independentWrite(vm, uri, node)
    local ast = assert(vm.files[uri])
    local receiver = ast.first[node]
    if ast.kind[receiver] ~= 'read' then return false end
    local graph = assert(vm:getBindings(uri))
    if graph.implicitMethodReads[receiver] then return false end
    local binding = graph.definitions[receiver]
    if binding then
        return graph.classTypes[binding] ~= nil and not graph.reassignedLocals[binding]
           and not graph.capturedWrites[binding] and not graph.castTargets[binding]
    end
    if graph.environments[receiver] ~= true then return false end
    local name = ast.data[receiver]
    if not name then return false end
    for _, target in ipairs(vm.fileDeclarations[uri]?['global:' .. name] or {}) do
        if graph.classTypes[target] and graph.globalWrites?[target] then return true end
    end
    return false
end

--- 改名前反查实现，并排除仅有赋值而没有读取的实例覆盖。
---@async
---@param vm VM
---@param key string
---@param methods VM.Declarations
---@param writes VM.Declarations
---@param checkpoint? async fun(): boolean
---@return boolean
function M.verify(vm, key, methods, writes, checkpoint)
    local initializers = vm:getDeclarations('method-initializer:' .. key)
    for uri, names in pairs(methods) do
        local ast = assert(vm.files[uri])
        local count = 0
        for _, nodes in ipairs { writes[uri] or {}, initializers?[uri] or {} } do
            for _, node in ipairs(nodes) do
                local name = fieldKey.writeName(ast, node)
                if name and contains(methods, uri, name) then
                    local actual = M.resolve(vm, uri, node, key)
                    if not actual or actual.ambiguous or not M.compare(methods, actual.methods) then return false end
                    count = count + 1
                end
            end
        end
        if count ~= #names then return false end
    end
    for uri, nodes in pairs(writes) do
        local ast = vm:getCurrentSnapshot(uri)
        if not ast then return false end
        local direct = fieldUses(ast).direct
        for _, node in ipairs(nodes) do
            local owner = direct?[node]
            if type(owner) == 'string' then
                local globals = vm:getDeclarations('global:' .. owner)
                owner = globals and next(globals) == uri and next(globals, uri) == nil
            end
            local name = not owner and fieldKey.writeName(ast, node)
            if name and not contains(methods, uri, name) and not independentWrite(vm, uri, node) then
                local other = M.resolve(vm, uri, node, key)
                if other then
                    local _, overlap = M.compare(methods, other.methods)
                    if overlap then return false end
                end
            end
            if checkpoint and not checkpoint() then return false end
        end
    end
    return true
end

return M
