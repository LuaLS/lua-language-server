---@class VM.Graph
---@field uniqueCalls? table<integer, VM.UniqueCall>
---@field directCalls? table<integer, integer[]>
---@field entryCalls? table<integer, integer>
---@field capturedTableWrites? table<integer, true>

---@alias VM.UniqueCall { callee: integer, position: integer }
---@class VM.Signature
---@field passthrough? table<integer, integer>
---@field inferredParams? table<integer, boolean>

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@return integer?
local function entryCallee(ast, graph, fn)
    local statement = ast.first[ast.next[ast.first[fn]]]
    if ast.kind[statement] == 'return' then
        statement = ast.first[statement]
    end
    if ast.kind[statement] ~= 'call' then return nil end
    local callee = ast.first[statement]
    if ast.kind[callee] ~= 'read' then return nil end
    local declaration = graph.definitions[callee]
    local target = graph.declaredInitializers[declaration]
    if not target or not graph.signatures[target] or graph.reassignedLocals[declaration]
    or graph.capturedWrites[declaration] or graph.castReads[callee] then
        return nil
    end
    return callee
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@param callee integer
---@param index integer
---@return VM.Value?
local function forwardedInput(vm, uri, ast, graph, fn, callee, index)
    local arg = ast.next[callee]
    local position, found = 1, nil
    while arg do
        local slot = graph.parameters[graph.definitions[arg]]
        if ast.kind[arg] == 'read' and slot and slot.functionNode == fn and slot.index == index then
            if found or graph.castReads[arg] then return nil end
            found = position
        end
        position = position + 1
        arg = ast.next[arg]
    end
    if not found then return nil end
    local target = graph.declaredInitializers[graph.definitions[callee]]
    local signature, complete = ls.vm.evaluateFunction(vm, uri, ast, graph, target)
    if not complete or not ls.vm.isSignature(signature) then return nil end
    ---@cast signature VM.Signature
    local entry = signature.parameters[found]
    if not entry or entry.optional or entry.variadic or entry.generic or entry.expression
    or not entry.sourceType or ast.kind[entry.sourceType] ~= 'cat-name' then
        return nil
    end
    if entry.type == 'any' or entry.type == 'unknown' or entry.type == 'never' then return nil end
    return entry.value or ls.vm.typeValue(entry.type)
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, VM.UniqueCall>
local function indexUses(ast, graph)
    local uses, sites, direct = {}, {}, {}
    for read, declaration in pairs(graph.definitions) do
        local fn = graph.declaredInitializers[declaration]
        if ast.kind[fn] == 'function' and ast.kind[read] == 'read' then
            if graph.reassignedLocals[declaration] or graph.capturedWrites[declaration] then
                uses[fn] = 0
            else
                uses[fn] = (uses[fn] or 0) + 1
            end
        end
    end
    for call, kind in ipairs(ast.kind) do
        if ls.vm.isCall(kind) then
            local callee = ast.first[call]
            local current, index = callee, 0
            while current do
                local declaration = graph.definitions[current]
                local fn = graph.declaredInitializers[declaration]
                if fn and uses[fn] and ast.kind[current] == 'read' and graph.readOwners[current] ~= fn then
                    if uses[fn] == 1 then
                        sites[fn] = { callee = callee, position = index }
                    elseif uses[fn] > 1 and index == 0 and kind == 'call'
                    and not graph.castReads[current] and not graph.signatures[fn] and not graph.bodySignatures[fn] then
                        local calls = direct[fn] or {}
                        calls[#calls+1] = callee
                        direct[fn] = calls
                    end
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
    for fn, calls in pairs(direct) do
        if #calls ~= uses[fn] then direct[fn] = nil end
    end
    for fn in pairs(graph.functionParents) do
        if not uses[fn] and not graph.signatures[fn] and not graph.bodySignatures[fn] then
            local callee = entryCallee(ast, graph, fn)
            if callee then
                graph.entryCalls = graph.entryCalls or {}
                graph.entryCalls[fn] = callee
            end
        end
    end
    graph.directCalls = direct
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

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return string?
local function inputType(vm, uri, ast, graph, node)
    local kind = ast.kind[node]
    if kind == 'integer' or kind == 'float' or kind == 'string' or kind == 'boolean' then
        return kind
    end
    if kind ~= 'read' then return nil end
    local declaration = graph.definitions[node]
    if not declaration or graph.reassignedLocals[declaration] or graph.capturedWrites[declaration]
    or graph.castReads[node] then
        return nil
    end
    local slot = graph.parameters[declaration]
    local source = slot?.typeNode or graph.declaredTypes[declaration]
    if ast.kind[source] ~= 'cat-name' then return nil end
    local name = ast.data[source]
    if not name or name == 'any' or name == 'unknown' or name == 'never' or name == 'nil' then
        return nil
    end
    if slot then
        local annotation = graph.signatures[slot.functionNode]
        if not annotation or ls.vm.hasOverloads(ast, annotation) then return nil end
        local signature, ready = ls.vm.evaluateDeclaredSignature(vm, uri, ast, slot.functionNode, annotation)
        local entry = signature?.parameters[slot.index]
        if not ready or not entry or entry.generic or entry.optional or entry.expression then return nil end
    end
    if not ls.vm.isBasicType(name) and #vm:getTypeDeclarations(uri, name) == 0 then return nil end
    return name
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param calls integer[]
---@param index integer
---@return VM.Value?
local function commonArgument(vm, uri, ast, graph, calls, index)
    local agreed
    for _, callee in ipairs(calls) do
        local node = callee
        for _ = 1, index do
            node = ast.next[node]
            if not node then return nil end
        end
        local name = inputType(vm, uri, ast, graph, node)
        if not name or agreed and agreed ~= name then return nil end
        agreed = name
    end
    if not agreed then return nil end
    local value, complete = ls.vm.evaluateNamedType(vm, uri, agreed)
    if complete then return value end
    return nil
end

--- 从唯一使用位置或所有一致的直接调用中查询未标注形参的入口值。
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
        local calls = graph.directCalls?[fn]
        if calls then
            return commonArgument(vm, uri, ast, graph, calls, index)
        end
        local entry = graph.entryCalls?[fn]
        if entry then
            return forwardedInput(vm, uri, ast, graph, fn, entry, index)
        end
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
        if complete and callee then
            local offset = ast.kind[site.callee] == 'method' and 1 or 0
            local position = ls.vm.forwardedPosition(callee, site.position + offset, index)
            if position then
                local node = site.callee
                for _ = 1, position - offset do node = ast.next[node] end
                if node then
                    local value, resolved = vm:evaluate(uri, node)
                    if resolved then return value end
                end
            end
            if not ls.vm.isSignature(callee) then return nil end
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
            if value ~= nil and not (signature.inferredParams?[index] and graph.directCalls?[fn]) then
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
    if signature.projectedField then
        if copy then
            local field = ls.vm.projectArgumentField(vm, copy.parameters[1].value, signature.projectedField)
            copy.generics.T = nil
            copy.returns[1] = { type = ls.vm.valueType(field), value = field }
        else
            copy = ls.util.tableMerge({}, signature)
            copy.parameters = { {
                name = signature.parameters[1].name,
                type = '{ ' .. signature.projectedField .. ': T }',
            } }
        end
    end
    return copy or signature
end
