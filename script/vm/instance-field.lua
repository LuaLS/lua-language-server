local INSTANCE_UPDATE_LIMIT = 16

local guide = require 'parser.guide'
local fieldKey = require 'vm.field-key'
local appendFlow = require 'vm.flow-append'
local classTable = require 'vm.class-table'
local bucket = require 'vm.instance-bucket'
local matchesDynamicField = fieldKey.matchesDynamicField
local dynamicRawKey = fieldKey.dynamicRawKey
local canMatch = fieldKey.canMatch
local evaluateFieldKey = fieldKey.evaluate

--- 按声明或实际写入求出字段类型。
---@async
---@param vm VM
---@param uri Uri
---@param write VM.FieldWrite
---@return VM.Value? value
---@return boolean complete
local function evaluateFieldWriteType(vm, uri, write)
    if write.declaredType then
        if vm.graphs[uri]?.metaOverloads?[write.initializer] then
            return vm:evaluateFieldWrite(uri, write.target)
        end
        return ls.vm.evaluateDeclaredFieldType(vm, uri, write.declaredType, write.initializer)
    end
    local any = ls.vm.typeValue('any')
    return ls.vm.createIndexTable(any, any), true
end

---@param graph VM.Graph
---@param scope integer
---@param ancestor integer
---@return boolean
local function insideScope(graph, scope, ancestor)
    local parent = graph.fieldScopeParents[scope]
    while parent do
        if parent == ancestor then return true end
        parent = graph.fieldScopeParents[parent]
    end
    return false
end

--- 检查其他作用域是否也可能写入同一字段。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param base table
---@param key string
---@return boolean
---@return boolean? later
local function hasOtherFieldWriter(context, uri, ast, node, base, key)
    local targets = context.vm.fileDeclarations[uri]?['field-write:' .. key]
    if not targets then return false end
    local graph = assert(context.vm:getNodeGraph(uri, node))
    local scope = graph.fieldReadScopes[node]
    if not scope or scope == ast.root then return false end
    local other = false
    for _, target in ipairs(targets) do
        local write = graph.fieldWritesByNode[target]
        local receiver = ast.first[target]
        if  write and write.scope ~= scope and ast.kind[receiver] == 'read'
        and type(write.initializer) == 'number' and ast.kind[write.initializer] ~= 'nil'
        and not insideScope(graph, write.scope, scope) then
            local outer = insideScope(graph, scope, write.scope)
            if not outer or ls.vm.isGuardedFieldRead(graph, node) and guide.getRange(ast, target) > guide.getRange(ast, node) then
                local owner, known = ls.vm.evaluateNode(context, uri, receiver)
                if known and rawequal(owner, base) then
                    if outer then return true, true end
                    other = true
                end
            end
        end
    end
    return other
end

--- 判断循环内的清空操作是否来自上一次迭代。
---@param ast LuaParser.Ast
---@param node integer
---@param write VM.FieldWrite
---@return boolean
local function isPreviousIterationClear(ast, node, write)
    if not write.loop or type(write.initializer) ~= 'number' or ast.kind[write.initializer] ~= 'nil' then
        return false
    end
    local offset = guide.getRange(ast, node)
    return write.finish > offset and guide.getRange(ast, write.loop) <= offset
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@param scope integer
---@param key integer
---@param outer VM.FieldWrite
---@return boolean
local function reachesCapturedKey(ast, graph, binding, scope, key, outer)
    local param = graph.parameters[key]
    if  not param or param.functionNode ~= scope or graph.castTargets[key]
    or graph.reassignedLocals[key] or graph.capturedWrites[key] then
        return false
    end
    local argument, site = ls.vm.uniqueCallArgument(ast, graph, scope, param.index)
    if  not argument or not site or ast.kind[argument] ~= 'read'
    or graph.readOwners[site] ~= outer.scope or outer.finish > guide.getRange(ast, site) then
        return false
    end
    local source = graph.definitions[argument]
    if  not source or graph.definitions[ast.next[ast.first[outer.target]]] ~= source
    or graph.reassignedLocals[source] or graph.capturedWrites[source] or graph.castTargets[source] then
        return false
    end
    local found = false
    for _, candidate in ipairs(graph.fieldReadWrites[site] or {}) do
        local write = candidate.write
        if write == outer then
            found = true
        else
            local receiver = write.receiver or ast.first[write.target]
            local other = graph.definitions[receiver]
            local init = other and graph.declaredInitializers[other]
            if type(init) == 'number' and graph.definitions[init] == binding then
                return false
            end
        end
    end
    return found
end

--- 查询闭包捕获表在读点可见的写入。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param key? VM.Value
---@return boolean
---@return VM.Value?
local function capturedTableRead(context, uri, ast, node, key)
    local receiver = ast.first[node]
    if not receiver or ast.kind[receiver] ~= 'read' or key == nil then return false end
    local graph = assert(context.vm:getNodeGraph(uri, node))
    local binding = graph.definitions[receiver]
    local scope = graph.fieldReadScopes[node]
    if  not binding or not scope or scope == ast.root or graph.localOwners[binding] == scope
    or graph.declaredTypes[binding] or graph.classTypes[binding]
    or graph.implicitMethodReads[receiver] or graph.reassignedLocals[binding] or graph.capturedWrites[binding] then
        return false
    end
    local keyBinding = graph.definitions[ast.next[receiver]]
    if keyBinding and not graph.reassignedLocals[keyBinding] and not graph.capturedWrites[keyBinding] then
        for _, entry in ipairs(graph.fieldReadWrites[node] or {}) do
            local write = entry.write
            local owner = ast.first[write.target]
            if  graph.definitions[owner] == binding and graph.definitions[ast.next[owner]] == keyBinding
            and type(write.initializer) == 'number' and ast.kind[write.initializer] == 'nil'
            and not isPreviousIterationClear(ast, node, write) then
                return false
            end
        end
    end
    local outer, ambiguous, laterTable
    for _, write in ipairs(graph.fieldWrites or {}) do
        local owner = ast.first[write.target]
        if  write.scope ~= scope and ast.kind[owner] == 'read' and graph.definitions[owner] == binding
        and not graph.implicitMethodReads[owner] then
            if write.scope == graph.localOwners[binding] then
                ambiguous = outer ~= nil
                outer = write
                if dynamicRawKey(key) and write.finish > guide.getRange(ast, node) then
                    local fixed = ls.vm.getFixedFieldKey(ast, owner)
                    if fixed ~= nil and canMatch(key, fixed) ~= false then
                        laterTable = laterTable ~= false and type(write.initializer) == 'number'
                                 and ast.kind[write.initializer] == 'table'
                    end
                end
            elseif type(write.initializer) == 'number' and ast.kind[write.initializer] ~= 'nil'
            and not insideScope(graph, scope, write.scope) and not insideScope(graph, write.scope, scope) then
                local index, resolved = evaluateFieldKey(context, uri, ast, owner)
                if not resolved or matchesDynamicField(key, index) ~= false then
                    return true
                end
            end
        end
    end
    if laterTable then
        local values = ls.vm.createUnion()
        values:add(ls.vm.typeValue('table'))
        values:add(nil)
        return true, values:result()
    end
    if  not outer or ambiguous or not keyBinding or not appendFlow.capturedEmptyTable(ast, graph, receiver)
    or outer.effect or outer.castActions or outer.declaredType or outer.finish <= guide.getRange(ast, node) then
        return false
    end
    local initializer = outer.initializer
    if  type(initializer) ~= 'number' or ast.kind[initializer] == 'nil'
    or not reachesCapturedKey(ast, graph, binding, scope, keyBinding, outer) then
        return false
    end
    local value, complete = ls.vm.evaluateNode(context, uri, initializer, outer.returnIndex)
    if not complete or value == nil then return false end
    local values = ls.vm.createUnion()
    values:add(value)
    values:add(ls.vm.speculate(nil))
    return true, values:result()
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param base table
---@return boolean
local function mayPersistBetweenCalls(vm, uri, ast, graph, node, base)
    local scope = graph.fieldReadScopes[node]
    if not scope or scope == ast.root then return false end
    local source = vm.tableSources[base]
    if not source then return false end
    if source.uri == uri then
        local start, finish = guide.getRange(ast, scope)
        local origin = guide.getRange(ast, source.node)
        if origin >= start and origin < finish then return false end
    end
    local receiver = ast.first[node]
    local root = ast.first[receiver]
    local name = ls.vm.getFixedFieldKey(ast, root)
    for _, entry in ipairs(graph.fieldReadWrites[receiver] or {}) do
        local write = entry.write
        if not entry.conditional and write.scope == scope and ast.kind[write.initializer] == 'table' then
            local target = ast.first[write.target]
            if graph.implicitMethodReads[target] and graph.definitions[target] == graph.definitions[root]
            and ls.vm.getFixedFieldKey(ast, target) == name then
                return false
            end
        end
    end
    return true
end

--- 收集同一实例字段的可能写入并标记不确定来源。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param base table
---@param key? VM.Value
---@param matching? VM.ReachableFieldWrite[]
---@return boolean unknown
local function collectInstanceWrites(context, uri, ast, node, base, key, matching)
    local receiver = ast.first[node]
    if ast.kind[receiver] ~= 'field' then return false end
    local graph = assert(context.vm:getNodeGraph(uri, node))
    local root = ast.first[receiver]
    local name = ast.data[ast.next[root]]
    local binding = graph.implicitMethodReads[root] and graph.definitions[root]
    local scope = graph.fieldReadScopes[node]
    local offset = binding and ls.vm.getFixedFieldKey(ast, root) ~= nil and guide.getRange(ast, node)
    if matching and (not offset or graph.reassignedLocals[binding]) then return false end
    if offset and not mayPersistBetweenCalls(context.vm, uri, ast, graph, node, base) then return false end
    for _, write in ipairs(graph.fieldWrites or {}) do
        local owner = ast.first[write.target]
        local initializer = write.initializer
        if  (write.scope ~= scope or not matching and offset and write.finish > offset)
        and ast.kind[owner] == 'field' and ast.data[ast.next[ast.first[owner]]] == name
        and type(initializer) == 'number' and ast.kind[initializer] ~= 'nil'
        and (not matching or ls.vm.getFixedFieldKey(ast, owner) == nil) then
            local target = ast.first[owner]
            local sameBinding = binding and not graph.reassignedLocals[binding]
                            and graph.implicitMethodReads[target] and graph.definitions[target] == binding
            local other, known
            if matching or write.scope == scope then
                sameBinding = sameBinding and ls.vm.getFixedFieldKey(ast, target) == name
            end
            if write.scope ~= scope and not sameBinding then
                other, known = ls.vm.evaluateNode(context, uri, owner)
            end
            if sameBinding or known and rawequal(base, other) then
                local index, resolved = evaluateFieldKey(context, uri, ast, owner)
                if not resolved then return true end
                local matched = canMatch(key, index)
                if matched == nil then return true end
                if matched then
                    if not matching or index == nil then return true end
                    matching[#matching+1] = {
                        key = index,
                        write = write,
                        initializer = initializer,
                        returnIndex = write.returnIndex,
                        finish = write.finish,
                        conditional = true,
                    }
                end
            end
        end
    end
    return false
end

---@async
---@param context VM.Evaluation
---@param origin Uri
---@param read? integer
---@param write VM.FieldWrite
---@param speculative boolean
---@return VM.Value?
---@return boolean
local function directEntry(context, origin, read, write, speculative)
    local vm = context.vm
    if write.declaredType then return evaluateFieldWriteType(vm, origin, write) end
    local ast = assert(vm.files[origin])
    local recursion = context.recursionCount
    local value, complete = vm:evaluateFieldWrite(origin, write.target)
    if not complete and speculative and recursion == context.recursionCount then
        return classTable.partialEntry(context, origin, ast, write, read)
    end
    if complete then
        value, complete = classTable.external(vm, origin, ast, assert(vm:getBindings(origin)), write, value, read)
    end
    return value, complete
end

---@param union VM.Union
---@param value? VM.Value
---@return boolean
local function addIndexMember(union, value)
    if ls.vm.isNilMember(value) then return true end
    local members = ls.vm.asUnion(value)
    if members then
        for _, member in members:each() do
            if not addIndexMember(union, member) then return false end
        end
        return true
    end
    local kind = ls.vm.asType(value)?.type
    if kind == 'any' or kind == 'never' or kind == 'unknown' then return false end
    union:add(ls.vm.speculativeBase(value))
    return true
end

---@async
---@param context VM.Evaluation
---@param origin Uri
---@param read? integer
---@param write VM.FieldWrite
---@param speculative boolean
---@return VM.Value?
---@return boolean
local function instanceEntry(context, origin, read, write, speculative)
    local graph = context.vm.graphs[origin]
    local additions = speculative and graph?.instanceBuckets and bucket.additions(assert(context.vm.files[origin]), graph, write)
    if additions and #additions <= INSTANCE_UPDATE_LIMIT then
        local elements = ls.vm.createUnion()
        local recursion = context.recursionCount
        for _, addition in ipairs(additions) do
            local value, ready = directEntry(context, origin, read, addition, true)
            if not ready or not addIndexMember(elements, value) then
                return directEntry(context, origin, read, write, speculative)
            end
        end
        if elements.n > 0 and recursion == context.recursionCount then
            return ls.vm.createArray(elements:result()), true
        end
    end
    return directEntry(context, origin, read, write, speculative)
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param writes? VM.FieldWrite[]
---@return boolean
local function appended(ast, graph, writes)
    if not writes then return true end
    for _, write in ipairs(writes) do
        local receiver = ast.first[write.target]
        if not receiver or not appendFlow.isAppendIndex(ast, receiver, graph) then return false end
    end
    return true
end

--- 按实例表的写入生成悬浮或泛型输入用的推测容器。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@param base table
---@param mode? 'iteration'|'argument'
---@return VM.Type?
function ls.vm.instanceIndex(context, uri, node, base, mode)
    if context.diagnostic then return nil end
    local group, scope, origin = classTable.indexSources(context, uri, node, base, mode)
    if not group or not origin then return nil end
    local updates, filled, calls = group.updates, group.filled, group.calls
    if (updates and #updates or 0) + (filled and #filled or 0) > INSTANCE_UPDATE_LIMIT then return nil end
    local ast = assert(context.vm.files[origin])
    local graph = assert(context.vm:getBindings(origin))
    local read = origin == uri and node or nil
    local recursion = context.recursionCount
    if not group.fixed and appended(ast, graph, filled) and appended(ast, graph, updates) then
        local elements = ls.vm.createUnion()
        ---@async
        ---@param writes? VM.FieldWrite[]
        ---@return boolean
        local function collect(writes)
            if not writes then return true end
            for _, write in ipairs(writes) do
                if write.scope ~= scope then
                    local element, ready = instanceEntry(context, origin, read, write, true)
                    if not ready or not addIndexMember(elements, element) then return false end
                end
            end
            return true
        end
        if not collect(filled) or not collect(updates) then return nil end
        if calls then
            if #calls > INSTANCE_UPDATE_LIMIT then return nil end
            for _, step in ipairs(calls) do
                if step.scope == scope then goto continue end
                local element, ready = ls.vm.arrayCallElement(context, origin, ast, step)
                if ready == false or ready and not addIndexMember(elements, element) then return nil end
                ::continue::
            end
        end
        if elements.n == 0 or recursion ~= context.recursionCount then return nil end
        return ls.vm.asType(ls.vm.speculate(ls.vm.createArray(elements:result())))
    end
    if filled or not updates then return nil end
    local keys, values = ls.vm.createUnion(), ls.vm.createUnion()
    for _, update in ipairs(updates) do
        if mode and update.scope == scope then goto continue end
        local key, resolved = evaluateFieldKey(context, origin, ast, ast.first[update.target])
        local value, ready = instanceEntry(context, origin, read, update, true)
        if not resolved or not ready or recursion ~= context.recursionCount then return nil end
        if not ls.vm.isNilMember(value) and (not addIndexMember(keys, key) or not addIndexMember(values, value)) then
            return nil
        end
        ::continue::
    end
    if keys.n == 0 or values.n == 0 then return nil end
    local key, value = keys:result(), values:result()
    if mode then return ls.vm.createIndexTable(ls.vm.speculate(key), ls.vm.speculate(value)) end
    return ls.vm.asType(ls.vm.speculate(ls.vm.createIndexTable(key, value)))
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@param base table
---@return VM.Value?
local function arrayElement(context, uri, node, base)
    local array = ls.vm.instanceIndex(context, uri, node, base, 'argument')?.array
    if not array then return nil end
    local result = ls.vm.createUnion()
    result:add(ls.vm.speculate(array[1]))
    result:add(ls.vm.speculate(nil))
    return result:result()
end

--- 以未确定的偏移量读取已知追加列表，保留元素可能缺失的分支。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param base? VM.Value
---@param queryStatus? boolean
---@return VM.Value?
---@return boolean
---@return VM.FieldStatus
local function offsetElement(context, uri, ast, node, base, queryStatus)
    if context.diagnostic or queryStatus or type(base) ~= 'table' or not context.vm.tableSources[base] then
        return nil, false, 'unknown'
    end
    local index = ast.next[ast.first[node]]
    if ast.kind[index] ~= 'binary' or ast.data[index] ~= '+' and ast.data[index] ~= '-' then
        return nil, false, 'unknown'
    end
    local operand = ast.first[index]
    if ast.kind[ast.next[operand]] ~= 'integer' then return nil, false, 'unknown' end
    if ast.kind[operand] == 'read' then
        if not context.vm:getBindings(uri)?.definitions[operand] then return nil, false, 'unknown' end
    elseif ast.kind[operand] ~= 'field' then
        return nil, false, 'unknown'
    end
    local value, ready = ls.vm.evaluateNode(context, uri, operand)
    if not ready or ls.vm.asType(value)?.type ~= 'any' then return nil, false, 'unknown' end
    local element = arrayElement(context, uri, node, base)
    return element, element ~= nil, 'unknown'
end

---@async
---@param context VM.Evaluation
---@param origin Uri
---@param read? integer
---@param key? VM.Value
---@param writes VM.FieldWrite[]
---@param speculativeScope? integer
---@return VM.Value?
local function readInstanceEntries(context, origin, read, key, writes, speculativeScope)
    local vm = context.vm
    local ast = assert(vm.files[origin])
    local graph = assert(vm:getBindings(origin))
    local scope = read and graph.fieldReadScopes[read]
    local values = ls.vm.createUnion()
    for _, write in ipairs(writes) do
        if write.scope == scope or write.scope == speculativeScope then goto continue end
        local initializer = write.initializer
        if type(initializer) ~= 'number' or ast.kind[initializer] == 'nil' then goto continue end
        local receiver = ast.first[write.target]
        if speculativeScope and receiver and type(key) == 'number' and not fieldKey.arrayIndex(key)
        and appendFlow.isAppendIndex(ast, receiver, graph) then goto continue end
        local index, resolved = evaluateFieldKey(context, origin, ast, receiver)
        if resolved and canMatch(key, index) == false then goto continue end
        local value, complete = instanceEntry(context, origin, read, write, speculativeScope ~= nil)
        if not complete then return ls.vm.typeValue('any') end
        if speculativeScope then
            local kind = ls.vm.asType(value)?.type
            if kind == 'any' or kind == 'unknown' or kind == 'never' or ls.vm.isNilMember(value) then goto continue end
            value = ls.vm.speculate(value)
        end
        values:add(value)
        ::continue::
    end
    if values.n == 0 then return nil end
    values:add(ls.vm.speculate(nil))
    return values:result()
end

--- 从公开的实例表写入中查询可能的元素类型。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@param base table
---@param key? VM.Value
---@param queryStatus? boolean
---@return VM.Value?
local function exposedElement(context, uri, node, base, key, queryStatus)
    local vm = context.vm
    local origin, published = classTable.origin(vm, uri, node, base)
    if not origin or not published then return nil end
    local any = ls.vm.typeValue('any')
    if queryStatus then return any end
    local ast = assert(vm.files[origin])
    local graph = assert(vm:getNodeGraph(origin, published.scope))
    local filled, updates, group = classTable.entries(ast, graph, published)
    local read = origin == uri and node or nil
    if filled then
        local value = readInstanceEntries(context, origin, read, key, filled)
        if value ~= nil then return value end
    end
    if not read then vm:observeFile(uri, origin) end
    if context.diagnostic then return any end
    if group?.calls and fieldKey.arrayIndex(key) then
        local element = arrayElement(context, uri, node, base)
        if element ~= nil then return element end
    end
    if updates and #updates <= INSTANCE_UPDATE_LIMIT and (dynamicRawKey(key) or not read and key ~= nil) then
        return readInstanceEntries(context, origin, read, key, updates, published.scope) or any
    end
    return any
end

return {
    evaluateFieldWriteType   = evaluateFieldWriteType,
    hasOtherFieldWriter      = hasOtherFieldWriter,
    isPreviousIterationClear = isPreviousIterationClear,
    capturedTableRead        = capturedTableRead,
    collectInstanceWrites    = collectInstanceWrites,
    exposedElement           = exposedElement,
    offsetElement            = offsetElement,
}
