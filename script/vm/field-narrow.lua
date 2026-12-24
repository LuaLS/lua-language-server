local M = {}

---@async
---@param value? VM.Value
---@param declared? VM.Value
---@return VM.Value?
local function subtype(value, declared)
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then return nil end
    local union = ls.vm.asUnion(expanded)
    if union then
        if union.n > 8 then return nil end
        for _, member in union:each() do
            local class = ls.vm.asType(member)
            if not class?.classes or class.prototype then return nil end
        end
    else
        local class = ls.vm.asType(expanded)
        if not class?.classes or class.prototype then return nil end
    end
    if ls.vm.isSubtype(expanded, declared) then return expanded end
end

---@param vm VM
---@param name string
---@return VM.Declarations?
local function stableGlobal(vm, name)
    local members = vm:getDeclarations('global:' .. name)
    if not members then return nil end
    local defined
    local scanned = 0
    for source, nodes in pairs(members) do
        scanned = scanned + #nodes
        if scanned > 128 then return nil end
        local graph = vm:getBindings(source)
        if not graph then return nil end
        for _, node in ipairs(nodes) do
            if graph.globalWrites?[node] then
                if defined then return nil end
                defined = true
            end
        end
    end
    if defined then return members end
end

---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param node integer
---@param key string
---@param declared? VM.Value
---@return VM.Value?
local function candidates(vm, uri, graph, node, key, declared)
    local ast = assert(vm.files[uri])
    local receiver = ast.first[node]
    if not receiver or ast.kind[receiver] ~= 'read' then return nil end
    local binding = graph.definitions[receiver]
    local name, members
    if binding then
        if graph.reassignedLocals[binding] or graph.capturedWrites[binding]
        or ast.kind[binding] ~= 'name' then return nil end
    else
        name = ls.vm.sharedGlobalName(graph, ast, receiver)
        if not name then return nil end
        members = stableGlobal(vm, name)
        if not members then return nil end
    end
    local index = 'field-write:' .. key
    local merged = ls.vm.createUnion()
    local scanned, count = 0, 0
    for source in pairs(members or { [uri] = true }) do
        local nodes = vm.fileDeclarations[source]?[index]
        if not nodes then goto continue end
        scanned = scanned + #nodes
        if scanned > 64 then return nil end
        local current = vm:getBindings(source)
        local snapshot = vm.files[source]
        if not current or not snapshot then return nil end
        for _, target in ipairs(nodes) do
            local owner = snapshot.first[target]
            if binding then
                if snapshot.kind[owner] ~= 'read' or current.definitions[owner] ~= binding then goto skip end
            else
                local global = current.globalFieldWritesByNode?[target]
                if not global or global.name ~= name or #global.path ~= 1 then goto skip end
            end
            local write = current.fieldWritesByNode[target]
            count = count + 1
            if count > 16 or not write or write.effect or write.castActions or write.opaqueTable
            or source == uri and write.scope == graph.fieldReadScopes[node] then return nil end
            local value, complete
            if write.declaredType then
                value, complete = ls.vm.evaluateType(vm, source, write.declaredType)
            else
                value, complete = vm:evaluateFieldWrite(source, target)
            end
            local actual = complete and subtype(value, declared)
            if not actual then return nil end
            merged:add(actual)
            if merged.n > 8 then return nil end
            ::skip::
        end
        ::continue::
    end
    if merged.n > 0 then return merged:result() end
end

--- 在声明的读写契约内，按实例的可见赋值细化普通存储字段。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param key string
---@param declared? VM.Value
---@param marked boolean
---@return VM.Value?
function M.read(vm, uri, node, key, declared, marked)
    local graph = vm.graphs[uri]
    local source = graph?.flowReads[node]?.fieldSource
    if not source and not marked then return declared end
    local base, hasValue, nullable, known = ls.vm.splitNil(declared)
    if not known or not hasValue then return declared end
    local choices = ls.vm.asUnion(base)
    if choices then
        if choices.n > 8 then return declared end
        for _, choice in choices:each() do
            if not ls.vm.asType(choice)?.classes then return declared end
        end
    elseif not ls.vm.asType(base)?.classes then
        return declared
    end
    if source then
        local value, complete = vm:evaluate(uri, source)
        if complete then return subtype(value, declared) or declared end
    elseif graph then
        local merged = candidates(vm, uri, graph, node, key, declared)
        if merged and nullable then
            local values = ls.vm.createUnion()
            values:add(merged)
            values:add(nil)
            return values:result()
        end
        return merged or declared
    end
    return declared
end

return M
