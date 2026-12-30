local guide = require 'parser.guide'
local M = {}

---@alias VM.ModuleHint { name: string, members: table<string, true> }

---@class VM.Graph
---@field moduleHints? table<integer, VM.ModuleHint>
---@field globalModuleUses? table<string, table<string, true>|false>

---@param graph VM.Graph
---@param binding integer
---@return boolean
local function stableLocal(graph, binding)
    return not graph.reassignedLocals[binding] and not graph.capturedWrites[binding]
       and not graph.declaredTypes[binding] and not graph.classTypes[binding]
       and not graph.castTargets[binding]
end

---@param ast LuaParser.Ast
---@param call integer
---@return string?
local function modulePath(ast, call)
    local loader = ast.first[call]
    if ast.kind[loader] ~= 'read' and ast.kind[loader] ~= 'field' then return nil end
    local arg = ast.next[loader]
    if ast.kind[arg] ~= 'string' or ast.next[arg] then return nil end
    local name = ast.data[arg]
    if type(name) ~= 'string' or not name:find('[./]') or name:find('^[./]')
    or name:find('[./]$') or name:find('[./][./]') then return nil end
    return name
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param callee integer
---@return integer?
local function memberCallee(ast, graph, callee)
    if ast.kind[callee] ~= 'read' then return callee end
    local alias = graph.definitions[callee]
    local field = alias and graph.declaredInitializers[alias]
    if field and ast.kind[field] == 'field' and stableLocal(graph, alias) then return field end
    return nil
end

--- 收集路径字面量调用结果上的具名函数调用，允许经过一层只读局部别名。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param callee integer
function M.indexCall(ast, graph, callee)
    local field = memberCallee(ast, graph, callee)
    if not field or ast.kind[field] ~= 'field' then return end
    local receiver = ast.first[field]
    local binding = graph.definitions[receiver]
    if not binding then return end
    local call = graph.declaredInitializers[binding]
    if not call or ast.kind[call] ~= 'call' or not stableLocal(graph, binding)
    or ast.data[binding] == '_ENV' or (graph.declaredReturnSlots[binding]?.index or 1) ~= 1 then return end
    local key = ast.next[receiver]
    if ast.kind[key] ~= 'field-name' and ast.kind[key] ~= 'string' then return end
    local name = modulePath(ast, call)
    if not name then return end
    graph.moduleHints = graph.moduleHints or {}
    local hint = graph.moduleHints[binding] or { name = name, members = {} }
    hint.members[ast.data[key]] = true
    graph.moduleHints[binding] = hint
end

---@async
---@param vm VM
---@param record VM.Type
---@param name string
---@return boolean
local function classMember(vm, record, name)
    local field, complete = ls.vm.getPublicRecordField(record, name)
    if not complete or not field or field.optional or field.ambiguous or field.writeOnly
    or not ls.vm.isFunctionSignature(field.value) or ls.vm.isSpeculative(field.value) then return false end
    local found = false
    for source, nodes in pairs(ls.vm.fieldSources(field) or {}) do
        local ast = vm.files[source]
        if not ast then return false end
        for _, node in ipairs(nodes) do
            if ast.data[node] ~= name or found then return false end
            found = true
        end
    end
    return found
end

---@async
---@param vm VM
---@param field VM.RecordField
---@return boolean
local function publicExport(vm, field)
    local writes = vm:getDeclarations('field-write:' .. field.name)
    for source, nodes in pairs(ls.vm.fieldSources(field) or {}) do
        local ast = vm.files[source]
        if not ast then return false end
        for _, target in ipairs(writes?[source] or {}) do
            local name = ast.next[ast.first[target]]
            for _, node in ipairs(nodes) do
                if name == node then
                    local permission = vm.memberPermissions[source]?[target]
                                    or vm:getBindings(source)?.fieldWritesByNode[target]?.methodVisibility
                    if permission and permission ~= 'public' then return false end
                end
            end
        end
    end
    return true
end

---@async
---@param vm VM
---@param record VM.Type
---@param hint VM.ModuleHint
---@return boolean
local function matches(vm, record, hint)
    if record.classes then
        for member in pairs(hint.members) do
            if not classMember(vm, record, member) then return false end
        end
        return true
    end
    local fields = record.exportRecord?.fields or record.fields
    if not fields then return false end
    local found = {}
    for _, field in ipairs(fields) do
        if hint.members[field.name] then
            if field.ambiguous or field.optional or found[field.name] or not ls.vm.isFunctionSignature(field.value)
            or ls.vm.isSpeculative(field.value) or not publicExport(vm, field) then return false end
            found[field.name] = true
        end
    end
    for member in pairs(hint.members) do
        if not found[member] then return false end
    end
    return true
end

--- 用唯一可见模块的具名导出核对加载调用的用法，只返回推测值。
---@async
---@param vm VM
---@param uri Uri
---@param hint VM.ModuleHint
---@param callee? VM.Value
---@return VM.Value?
function M.infer(vm, uri, hint, callee)
    local scope = vm.metaScope
    if not scope then return nil end
    if not ls.vm.isSignature(callee) or ls.vm.isSpeculative(callee)
    or callee.parameters[1]?.type ~= 'string' or #callee.parameters ~= 1
    or ls.vm.hasImplicitReceiver(vm, callee) then return nil end
    local sources = scope:searchFiles(hint.name, uri)
    if #sources ~= 1 then return nil end
    local target = sources[1]
    vm:observeFile(uri, target)
    local value, complete = vm:getModuleReturn(target)
    local record = ls.vm.asType(value)
    if not complete or not record or ls.vm.isSpeculative(record) or not matches(vm, record, hint) then return nil end
    return ls.vm.speculate(record)
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param entry VM.GlobalFieldWrite
---@param aliases integer
---@return integer?
local function pathDepth(ast, graph, node, entry, aliases)
    local root, keys = ls.vm.fieldPathRoot(ast, node)
    if not root or not keys or #keys > #entry.path then return nil end
    local depth = 0
    if ls.vm.sharedGlobalName(graph, ast, root) ~= entry.name then
        local binding = graph.definitions[root]
        local initial = binding and graph.declaredInitializers[binding]
        if aliases == 0 or not initial or not stableLocal(graph, binding) then return nil end
        local parent = pathDepth(ast, graph, initial, entry, aliases - 1)
        if not parent then return nil end
        depth = parent
    end
    for i, key in ipairs(keys) do
        if key ~= entry.path[depth + i] then return nil end
    end
    return depth + #keys
end

---@async
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param entry VM.GlobalFieldWrite
---@param origin boolean
---@return boolean
local function overwritten(ast, graph, entry, origin)
    local checkpoint = ls.await.step(500)
    for _, write in ipairs(graph.fieldWrites) do
        checkpoint()
        if origin and write.target == entry.target then goto continue end
        local receiver = ast.first[write.target]
        local depth = receiver and pathDepth(ast, graph, receiver, entry, 8)
        if depth then
            local key = ls.vm.getFixedFieldKey(ast, receiver)
            if depth == #entry.path or key == nil then return true end
            if key == entry.path[depth + 1]
            and (not origin or depth + 1 == #entry.path or write.finish >= entry.finish) then return true end
        end
        ::continue::
    end
    return false
end

---@async
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param entry VM.GlobalFieldWrite
---@return table<string, true>?
local function calledMembers(ast, graph, entry)
    if overwritten(ast, graph, entry, false) then return nil end
    local members
    local checkpoint = ls.await.step(500)
    for call in guide.eachKind(ast, 'call', 'safe-call') do
        checkpoint()
        local target = ast.first[call]
        local callee = target and memberCallee(ast, graph, target)
        local kind = ast.kind[callee]
        if callee and (kind == 'field' or kind == 'index' or kind == 'method' or kind == 'safe-method') then
            local receiver = ast.first[callee]
            if receiver and pathDepth(ast, graph, receiver, entry, 1) == #entry.path then
                local key = ls.vm.getFixedFieldKey(ast, receiver)
                if type(key) ~= 'string' then return nil end
                members = members or {}
                members[key] = true
            end
        end
    end
    return members
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param record VM.Type
---@param key string
---@return Uri?
---@return integer?
local function globalAssignment(vm, uri, ast, node, record, key)
    if ast.kind[node] ~= 'field' or not record.fields or record.classes or record.aliases
    or record.refinement or ls.vm.isSpeculative(record) then return nil end
    for _, field in ipairs(record.fields) do
        if field.name == key then
            if field.optional or field.ambiguous or not field.sourceUri or not field.sourceNode
            or field.sources then return nil end
            local source, target, child = vm:getGlobalFieldSource(uri, node)
            if source and target and not child and source == field.sourceUri then
                local origin = assert(vm.files[source])
                if origin.next[origin.first[target]] == field.sourceNode then return source, target end
            end
            return nil
        end
    end
    return nil
end

--- 用同一使用文件内的具名调用核对全局静态路径指向的唯一模块。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param base? VM.Value
---@param key string
---@return VM.Value?
function M.global(vm, uri, ast, node, base, key)
    local record = ls.vm.asType(base)
    if not record or not vm.metaScope then return nil end
    local source, target = globalAssignment(vm, uri, ast, node, record, key)
    if not source or not target then return nil end
    local original = assert(vm.files[source])
    local bindings = assert(vm:getBindings(source))
    local write = bindings.fieldWritesByNode[target]
    local entry = bindings.globalFieldWritesByNode[target]
    if not write or not entry or write.scope ~= original.root or write.conditional or write.declaredType
    or write.castActions or bindings.classTypes[target] or (entry.returnIndex or 1) ~= 1 then return nil end
    local call = entry.initializer
    if type(call) ~= 'number' or original.kind[call] ~= 'call' then return nil end
    local name = modulePath(original, call)
    if not name then return nil end
    local graph = assert(vm:getBindings(uri))
    if pathDepth(ast, graph, node, entry, 0) ~= #entry.path then return nil end
    local parts = { entry.name }
    for _, part in ipairs(entry.path) do
        if type(part) ~= 'string' or part:find('\0', 1, true) then return nil end
        parts[#parts+1] = part
    end
    local cache = graph.globalModuleUses or {}
    graph.globalModuleUses = cache
    local path = table.concat(parts, '\0')
    local members = cache[path]
    if members == nil then
        members = calledMembers(ast, graph, entry) or false
        cache[path] = members
    end
    if not members or overwritten(original, bindings, entry, true) then return nil end
    vm:observeFile(uri, source)
    local result, complete = vm:evaluate(source, call)
    if not complete or ls.vm.asType(result)?.type ~= 'any' then return nil end
    local callee, ready = vm:evaluate(source, assert(original.first[call]))
    if not ready or not ls.vm.isSignature(callee) or next(callee.generics) then return nil end
    return M.infer(vm, source, { name = name, members = members }, callee)
end

return M
