---@async
local function selectedValue(context, uri, ast, step)
    local callee = ast.first[step.node]
    local fn, ready = ls.vm.evaluateNode(context, uri, callee)
    if not ready then return nil end
    local signatures
    if ls.vm.isSignature(fn) then
        signatures = { fn }
    elseif ls.vm.isOverloadSet(fn) then
        local hasEffect
        for _, signature in ipairs(fn.signatures) do
            if signature.effects then hasEffect = true break end
        end
        if not hasEffect then return nil end
        local call = ls.vm.evaluateCallArguments(context, uri, ast, callee, step.slot)
        if not call then return nil end
        signatures = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, fn.signatures, call)
    end
    local slot
    for _, signature in ipairs(signatures or {}) do
        local found
        for _, effect in ipairs(signature.effects or {}) do
            if effect.receiver == step.slot then
                if not effect.element or not effect.value then return false end
                if slot and slot ~= effect.value then return false end
                slot = effect.value
                found = true
            end
        end
        if not found then return nil end
    end
    if not slot then return nil end
    local node = callee
    for _ = 1, slot do
        node = ast.next[node]
        if not node then return false end
    end
    return node
end

local function widen(value, sources, literal, seen)
    if value == nil then return nil end
    if type(value) ~= 'table' then return ls.vm.typeValue(ls.vm.valueType(value)) end
    local record = ls.vm.asType(value)
    local fields = record?.fields
    if record and sources[record] and fields and not record.classes then
        seen = seen or {}
        if seen[value] then return seen[value] end
        local entries = {}
        local result = ls.vm.createRecord(entries)
        seen[value] = result
        result.inferredFields = literal and 'append' or true
        sources[result] = sources[record]
        for i, field in ipairs(fields) do
            entries[i] = {
                name = field.name, value = widen(field.value, sources, literal, seen),
                sources = ls.vm.fieldSources(field), optional = field.optional,
            }
        end
        local tuple = record.tuple
        if tuple then
            local slots = { n = tuple.n }
            for i = 1, tuple.n do slots[i] = widen(tuple[i], sources, literal, seen) end
            result.tuple = slots
        end
        return result
    end
    local union = ls.vm.asUnion(value)
    if not union then return value end
    local members = ls.vm.createUnion()
    for _, member in union:each() do
        members:add(widen(member, sources, literal, seen))
    end
    return members:result()
end

---@async
local function elementAt(context, uri, ast, node, direct, captured)
    local value, complete = ls.vm.evaluateNode(context, uri, node)
    if not complete and ast.kind[node] == 'table' then
        value = ls.vm.appendedTable(context, uri, ast, node)
        if not value then return nil, false end
    elseif not complete then
        return nil, false
    elseif direct and ls.vm.asUnion(value) then
        local nonNil, hasValue, hasNil, ready = ls.vm.splitNil(value)
        if ready and hasNil then
            if not hasValue then return nil, true end
            value = nonNil
        end
    end
    if type(value) == 'table' and getmetatable(value) == nil and not ls.vm.isFunctionSignature(value) then
        local readPoint
        if ast.kind[node] ~= 'table' then readPoint = node end
        local source = captured and readPoint and context.vm.tableSources[value]
        value, complete = ls.vm.evaluateTableValue(context, uri, ast, value, nil, nil, readPoint)
        if not complete and source and source.uri == uri and ast.kind[source.node] == 'table' then
            local literal = ls.vm.appendedTable(context, uri, ast, source.node)
            if not literal then return nil, false end
            value, complete = ls.vm.evaluateTableValue(context, uri, ast, literal)
        end
        if not complete then return nil, false end
    end
    return widen(value, context.vm.tableSources, ast.kind[node] == 'table'), true
end

--- 在读点合并可达的追加元素，声明预览单独查看整个构造过程。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param graph VM.Graph
---@param node integer
---@return VM.Type?
function ls.vm.arrayAtRead(context, uri, graph, node)
    local binding = graph.definitions[node] or node
    local plan = graph.arrayPlans?[binding]
    if not plan then return nil end
    local mask = node == binding and -1 or plan.masks[node] or 0
    local owner = graph.readOwners[node]
    if owner and owner ~= graph.localOwners[binding] then
        local all = (1 << #plan.steps) - 1
        local own = plan.ownerMasks?[owner] or 0
        mask = mask | (all & ~own)
    end
    if mask == 0 then return nil end
    local ast = assert(context.vm.files[uri])
    if plan.checks then
        for _, write in ipairs(plan.checks) do
            if ls.vm.confirmSignatureWrite(context.vm, uri, ast, write) then return nil end
        end
    end
    local elements = ls.vm.createUnion()
    local items = { n = 0 }
    for index, step in ipairs(plan.steps) do
        if mask & (1 << (index-1)) == 0 then goto continue end
        local value = step.node
        if step.slot then
            value = selectedValue(context, uri, ast, step)
            if value == false then return nil end
            if not value then goto continue end
        end
        local element, ready = elementAt(context, uri, ast, value, not step.slot, plan.ownerMasks ~= nil)
        if not ready then return nil end
        if element ~= nil or step.slot then
            items.n = items.n + 1
            items[items.n] = element
            elements:add(element)
        end
        ::continue::
    end
    if elements.n == 0 then return nil end
    local array = ls.vm.createArray(elements:result())
    array.appended = items
    return array
end
