local guide = require 'parser.guide'
local fieldKeys = require 'vm.field-key'

---@class VM.NamespaceField
---@field source Uri
---@field first integer
---@field shared? boolean
---@field base? boolean
---@field written? Uri
---@field conflict? boolean
---@field rebound? boolean
---@field partial? boolean
---@field terminal? boolean
---@field plainAt? integer
---@field plainPaths? boolean
---@field children? table<VM.FlowKey, VM.NamespaceField>

---@param parent VM.NamespaceField
---@param key VM.FlowKey
---@param source Uri
---@param finish integer
---@return VM.NamespaceField
local function add(parent, key, source, finish)
    local children = parent.children or {}
    parent.children = children
    local node = children[key]
    if not node then
        node = { source = source, first = finish }
        children[key] = node
    elseif node.source ~= source then
        node.shared = true
    elseif finish < node.first then
        node.first = finish
    end
    return node
end

---@param vm VM
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param source Uri
---@param target integer
---@return boolean
local function emptyClass(vm, ast, graph, source, target)
    local class = graph.classTypes[target]
    if not class then return true end
    if ast.first[class] or ast.kind[ast.next[class]] ~= 'assign' then return false end
    local declarations = vm:getDeclarations('class:' .. ast.data[class])
    return declarations ~= nil and next(declarations) == source and not next(declarations, source)
       and #declarations[source] == 1 and declarations[source][1] == class
end

---@param ast LuaParser.Ast
---@param node integer|boolean
---@return boolean
local function dataValue(ast, node)
    if type(node) ~= 'number' then return false end
    if ast.kind[node] ~= 'table' then
        return fieldKeys.literalOf(ast, node) ~= nil
    end
    local field = ast.first[node]
    while field do
        if ast.kind[field] ~= 'table-item' and ast.kind[field] ~= 'table-name'
        or ast.tableFieldAnnotations[field] or fieldKeys.literalOf(ast, ast.first[field]) == nil then
            return false
        end
        field = ast.next[field]
    end
    return true
end

---@async
---@param vm VM
---@param name string
---@return VM.NamespaceField|false
local function build(vm, name)
    local writes = vm:getDeclarations('global:' .. name)
    if not writes or vm:getDeclarations('write-key:' .. name) and vm:getDeclarations('writes:declaration') then
        return false
    end
    ---@type VM.NamespaceField?
    local root
    local members = vm:getDeclarations('global-member:' .. name)
    local plain = not vm:getDeclarations('dynamic-member:' .. name)
    local data = false
    for source, nodes in pairs(vm:getDeclarations('field-write:' .. name) or {}) do
        if not writes[source] and not members?[source] then return false end
        for _, target in ipairs(nodes) do
            if vm:getSharedEnvironmentDirectWrite(source, target) then return false end
        end
    end
    for _, sources in ipairs({ writes, members }) do
        for source, nodes in pairs(sources) do
            local ast = assert(vm.files[source])
            local graph = assert(vm:getBindings(source))
            if next(graph.implicitEnvironmentWrites) or graph.environmentCastNames[name] then return false end
            for _, target in ipairs(nodes) do
                local write = graph.fieldWritesByNode[target]
                if not write or write.conditional or write.scope ~= ast.root or write.loop then return false end
                local kind = ast.kind[write.initializer]
                local entry = graph.globalFieldWritesByNode[target]
                local terminal = kind == 'function' or kind == 'nil' and write.declaredType ~= nil
                if not terminal and (kind ~= 'table' or ast.first[write.initializer]) then
                    if not entry or not dataValue(ast, write.initializer) then return false end
                    terminal = true
                    data = true
                end
                if not root then root = { source = source, first = write.finish } end
                if root.source ~= source then plain = false end
                if sources == writes then
                    if source ~= root.source then root.shared = true end
                    root.first = math.min(root.first, write.finish)
                end
                if entry then
                    if entry.name ~= name then return false end
                    if write.declaredType or graph.declaredTypes[target] or graph.classTypes[target] then plain = false end
                    local node = root
                    for _, key in ipairs(entry.path) do
                        if graph.environmentCastNames[key] then return false end
                        if node.terminal then root.partial = true end
                        if type(key) ~= 'string' then data = true end
                        node = add(node, key, source, entry.finish)
                    end
                    if node.written and node.written ~= source then
                        node.conflict = true
                    elseif node.written or node.source == source and node.first < entry.finish then
                        node.rebound = true
                    end
                    if terminal then
                        if node.children then root.partial = true end
                        node.terminal = true
                    end
                    if not terminal and not node.written and kind == 'table' and not write.declaredType
                    and not graph.declaredTypes[target] and not graph.classTypes[target] then
                        node.plainAt = entry.finish
                    else
                        node.plainAt = nil
                    end
                    node.written = source
                else
                    if root.base or kind ~= 'table' or not graph.globalWrites[target]
                    or graph.declaredTypes[target] or not emptyClass(vm, ast, graph, source, target) then
                        return false
                    end
                    root.base = true
                    for _, field in ipairs(graph.globalFieldWrites) do
                        if field.name == name and field.finish <= write.finish then return false end
                        if field.name ~= name and field.aliases?[name] then plain = false end
                    end
                end
            end
        end
    end
    if data and not plain then return false end
    if root then root.plainPaths = plain end
    return root or false
end

---@param node? VM.NamespaceField
---@param uri Uri
---@param offset integer
---@return boolean
local function visible(node, uri, offset)
    return node ~= nil and (node.shared == true or node.source ~= uri or node.first <= offset)
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param write VM.FieldWrite
---@param name string
---@return boolean
local function tableAssignment(ast, graph, write, name)
    return not write.conditional and not write.loop and write.scope == ast.root
       and not graph.declaredTypes[write.target] and not write.declaredType and not write.castActions
       and ast.kind[write.initializer] == 'table'
       and not graph.environmentCastNames[name] and not next(graph.implicitEnvironmentWrites)
end

---@async
---@param vm VM
---@param uri Uri
---@param name string
---@return integer|false
local function tableStart(vm, uri, name)
    local writes = vm:getDeclarations('global:' .. name)
    if not writes or not writes[uri] or vm.checkingWrites?[name] or ls.vm.signatureGlobals(vm, name, uri) then
        return false
    end
    for source, targets in pairs(vm:getDeclarations('field-write:' .. name) or {}) do
        for _, target in ipairs(targets) do
            local write = vm:getSharedEnvironmentDirectWrite(source, target)
            if write and not tableAssignment(assert(vm.files[source]), assert(vm:getBindings(source)), write, name) then
                return false
            end
        end
    end
    local start
    for source, nodes in pairs(writes) do
        local ast = assert(vm.files[source])
        local graph = assert(vm:getBindings(source))
        local assigned
        for _, target in ipairs(nodes) do
            if graph.globalWrites[target] then
                local write = graph.fieldWritesByNode[target]
                if assigned or not write or not tableAssignment(ast, graph, write, name) then return false end
                assigned = true
                if source == uri then start = write.finish end
            elseif graph.globalFieldWritesByNode[target]?.name ~= name then
                return false
            end
        end
    end
    return start or false
end

---@async
---@param vm VM
---@param name string
---@return VM.NamespaceField|false
local function namespace(vm, name)
    local index = vm.namespaceFields
    local node = index[name]
    if node == nil then
        node = build(vm, name)
        index[name] = node
    end
    return node
end

--- 补充外部元数据静态路径中的子表名，不为隐含的中间表构造类型。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver integer
---@param names table<string, true>
function ls.vm.completeMetaNamespaces(vm, uri, ast, receiver, names)
    if vm.resolveEnvironment then return end
    local root, path = ls.vm.fieldPathRoot(ast, receiver)
    if not root or not path then return end
    local graph = assert(vm:getBindings(uri))
    local name = ls.vm.sharedGlobalName(graph, ast, root)
    if not name or graph.environmentCastNames[name] or graph.globalGuardNames[name]
    or next(graph.implicitEnvironmentWrites) or vm:getDeclarations('dynamic-member:' .. name) then return end
    local globals = vm:getDeclarations('global:' .. name)
    if not globals then return end
    local members = vm:getDeclarations('global-member:' .. name)
    for _, sources in ipairs({ globals, members }) do
        for owner in pairs(sources) do
            if owner == uri or not vm.fileDeclarations[owner]?['meta:file']
            or vm.resolveTypeRoot?(owner)?.kind == 'builtin' then return end
        end
    end
    local node = namespace(vm, name)
    if not node or not node.base then return end
    for _, key in ipairs(path) do
        local child = node.children?[key]
        if not child or child.conflict or child.rebound or child.terminal then return end
        node = child
    end
    for key, child in pairs(node.children or {}) do
        if type(key) == 'string' and not child.conflict and not child.rebound and not child.terminal then
            names[key] = true
        end
    end
end

--- 按顶层固定路径查询共享全局表成员和无类型约束的空表写入。
---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@param tableStarts? table<string, integer|false> 只检查直接接收者是否可索引时使用，限当前文件
---@return VM.FieldStatus?
local function lookup(vm, uri, nodeId, tableStarts)
    if vm.resolveEnvironment then return nil end
    local ast = assert(vm.files[uri])
    local root, path = ls.vm.fieldPathRoot(ast, nodeId)
    if not root or not path or path[1] == nil then return nil end
    local graph = assert(vm:getBindings(uri))
    local name = ls.vm.sharedGlobalName(graph, ast, root)
    if not name or graph.readOwners[root] ~= ast.root or graph.environmentCastNames[name]
    or graph.globalGuardNames[name] or next(graph.implicitEnvironmentWrites) then return nil end
    if tableStarts and path[2] == nil and ast.first[nodeId] == root then
        local start = tableStarts[name]
        if start == nil then
            start = tableStart(vm, uri, name)
            tableStarts[name] = start
        end
        if start and guide.getRange(ast, root) >= start then return 'unknown' end
    end
    local node = namespace(vm, name)
    local offset = guide.getRange(ast, root)
    if not node or node.partial or not visible(node, uri, offset) then return nil end
    local writing = graph.globalFieldWritesByNode[nodeId]
    local plain = node.plainPaths and node.source == uri
    for i, key in ipairs(path) do
        if type(key) ~= 'string' and not plain or graph.environmentCastNames[key] then return nil end
        if node.written then
            if node.written ~= uri or not node.plainAt or node.plainAt > offset then return nil end
            if writing and i == #path then return 'unknown' end
            if not plain or node.plainAt ~= node.first then return nil end
        end
        local child = node.children?[key]
        if i == #path then
            if child?.conflict then return nil end
            if visible(child, uri, offset) then return 'found' end
            if not writing and (i == 1 or not vm.fileDeclarations[uri]?['meta:file']) then return nil end
            return 'missing'
        end
        if not child or not visible(child, uri, offset) then
            if writing or vm.fileDeclarations[uri]?['meta:file'] then return 'unknown' end
            return nil
        end
        node = child
    end
end

return lookup
