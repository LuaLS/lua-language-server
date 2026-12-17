---@class VM.Graph
---@field uniqueCalls? table<integer, VM.UniqueCall>
---@field capturedTableWrites? table<integer, true>

---@alias VM.UniqueCall { callee: integer, position: integer }
---@class VM.Signature
---@field passthrough? table<integer, integer>
---@field inferredParams? table<integer, boolean>

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, VM.UniqueCall>
local function indexUses(ast, graph)
    local uses, sites = {}, {}
    for read, declaration in pairs(graph.definitions) do
        local fn = graph.declaredInitializers[declaration]
        if ast.kind[fn] == 'function' and ast.kind[read] == 'read'
        and not graph.reassignedLocals[declaration] and not graph.capturedWrites[declaration] then
            uses[fn] = uses[fn] and 0 or read
        end
    end
    for call, kind in ipairs(ast.kind) do
        if ls.vm.isCall(kind) then
            local callee = ast.first[call]
            local current, index = callee, 0
            while current do
                local declaration = graph.definitions[current]
                local fn = graph.declaredInitializers[declaration]
                if fn and uses[fn] == current and graph.readOwners[current] ~= fn then
                    sites[fn] = { callee = callee, position = index }
                end
                current = ast.next[current]
                index = index + 1
            end
        end
    end
    local mutable = {}
    for _, write in ipairs(graph.fieldWrites or {}) do
        local receiver = ast.first[write.target]
        local declaration = receiver and graph.definitions[receiver]
        local key = receiver and ast.kind[ast.next[receiver]]
        if declaration and ast.kind[write.target] == 'field'
        and key ~= 'field-name' and key ~= 'string' and key ~= 'integer'
        and graph.localOwners[declaration] ~= graph.readOwners[receiver] then
            mutable[declaration] = true
        end
    end
    graph.capturedTableWrites = mutable
    graph.uniqueCalls = sites
    return sites
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@param signature VM.Signature
---@param index integer
---@return integer?
local function originalParameter(ast, graph, fn, signature, index)
    local flow = graph.returnFlows[fn]
    if not flow or flow.fallsThrough then
        return nil
    end
    local result
    for _, statement in ipairs(flow.returns) do
        local node = ast.first[statement]
        for _ = 2, index do
            node = ast.next[node]
        end
        local slot
        local visited = {}
        while not slot do
            while ast.kind[node] == 'paren' do
                node = ast.first[node]
            end
            local param = graph.definitions[node]
            if ast.kind[node] ~= 'read' or not param or visited[param] or graph.castReads[node]
            or graph.reassignedLocals[param] or graph.capturedWrites[param] then
                return nil
            end
            slot = graph.parameters[param]
            if not slot then
                if graph.localOwners[param] ~= fn or graph.declaredTypes[param] or graph.classTypes[param]
                or graph.declaredReturnSlots[param] then
                    return nil
                end
                visited[param] = true
                node = graph.declaredInitializers[param]
            end
        end
        if slot.functionNode ~= fn or result and result ~= slot.index then
            return nil
        end
        local entry = signature.parameters[slot.index]
        if not entry or entry.sourceType or entry.expression or entry.type ~= 'any' and not signature.inferredParams?[slot.index] then
            return nil
        end
        result = slot.index
    end
    return result
end

--- 为所有可达路径都原样返回的形参建立签名关系。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@param signature VM.Signature
function ls.vm.inferPassthrough(ast, graph, fn, signature)
    if graph.methodOwners[fn] then
        return
    end
    for index = 1, #signature.returns do
        local position = originalParameter(ast, graph, fn, signature, index)
        if position then
            local entry = signature.parameters[position]
            if not signature.inferredParams?[position] then
                local name, suffix = 'T', 1
                while signature.generics[name] do
                    suffix = suffix + 1
                    name = 'T' .. suffix
                end
                signature.generics[name] = true
                entry.type, entry.value, entry.generic = name, nil, true
                signature.inferredParams = signature.inferredParams or {}
                signature.inferredParams[position] = true
            end
            signature.passthrough = signature.passthrough or {}
            signature.passthrough[index] = position
            signature.returns[index] = { type = entry.type, generic = true }
        end
    end
end

--- 从唯一直接调用或已知回调签名中查询未标注形参的入口值。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@param index integer
---@return VM.Value?
function ls.vm.contextParameter(vm, uri, ast, graph, fn, index)
    local sites = graph.uniqueCalls or indexUses(ast, graph)
    local site = sites[fn]
    if not site then
        return nil
    end
    if site.position == 0 then
        local node = site.callee
        for _ = 1, index do
            node = ast.next[node]
        end
        if node then
            local value, complete = vm:evaluate(uri, node)
            if complete then
                local declaration = graph.definitions[node]
                if declaration and graph.capturedTableWrites?[declaration]
                and type(value) == 'table' and not getmetatable(value) then
                    return ls.vm.createIndexTable(ls.vm.typeValue('any'), ls.vm.typeValue('any'))
                end
                return value
            end
        end
    else
        local callee, complete = vm:evaluate(uri, site.callee)
        if complete and callee and ls.vm.isSignature(callee) then
            local offset = ast.kind[site.callee] == 'method' and 1 or 0
            local callback = callee.parameters[site.position + offset]?.value
            if callback and ls.vm.isSignature(callback) then
                local entry = callback?.parameters[index]
                if entry and not entry.generic then
                    return entry.value or ls.vm.typeValue(entry.type)
                end
            end
        end
    end
    return nil
end

--- 为展示复制具有唯一上下文的签名，调用继续使用原始签名。
---@param vm VM
---@param signature VM.Signature
---@return VM.Signature
function ls.vm.contextSignature(vm, signature)
    local uri, fn = signature.uri, signature.node
    local ast = uri and vm.files[uri]
    if not uri or not ast or ast.kind[fn] ~= 'function' then
        return signature
    end
    local graph = vm:getGraph(uri)
    if not graph then
        return signature
    end
    local copy
    for index, entry in ipairs(signature.parameters) do
        if signature.inferredParams?[index] or entry.type == 'any' and not entry.sourceType then
            local value = ls.vm.contextParameter(vm, uri, ast, graph, fn, index)
            if value ~= nil then
                if not copy then
                    copy = ls.util.tableMerge({}, signature)
                    copy.parameters = ls.util.tableMerge({}, signature.parameters)
                    copy.returns = ls.util.tableMerge({}, signature.returns)
                    copy.generics = ls.util.tableMerge({}, signature.generics)
                end
                if type(value) == 'table' and not getmetatable(value) then
                    local fields = {}
                    for name, member in pairs(value) do
                        if type(name) == 'string' then
                            fields[#fields+1] = { name = name, value = member }
                        end
                    end
                    table.sort(fields, function (a, b) return a.name < b.name end)
                    value = ls.vm.createRecord(fields)
                end
                local typed = { type = ls.vm.valueType(value), value = value, bound = type(value) == 'table' }
                copy.parameters[index] = ls.util.tableMerge({ name = entry.name }, typed)
                if signature.inferredParams?[index] then
                    copy.generics[entry.type] = nil
                    for slot, position in pairs(signature.passthrough or {}) do
                        if position == index then
                            copy.returns[slot] = typed
                        end
                    end
                end
            end
        end
    end
    return copy or signature
end
