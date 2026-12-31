local records = require 'vm.instance-record'

---@async
local function selectedValue(context, uri, ast, step)
    local callee = ast.first[step.node]
    if not callee then return nil end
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
    local selected, owner
    for _, signature in ipairs(signatures or {}) do
        local found
        for _, effect in ipairs(signature.effects or {}) do
            if effect.receiver == step.slot then
                if not effect.element then return false end
                if selected then
                    if selected.value ~= effect.value then return false end
                    if not effect.value and (selected.expression ~= effect.expression or owner ~= signature) then
                        return false
                    end
                end
                selected, owner = effect, signature
                found = true
            end
        end
        if not found then return nil end
    end
    if not selected or not owner then return nil end
    if not selected.value then
        local value, complete = ls.vm.evaluateWriteType(context, uri, ast, callee, owner, selected, selected.expression)
        if not complete then return false end
        return true, value
    end
    local node = callee
    for _ = 1, selected.value do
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
local function elementValue(context, uri, ast, node, value, captured)
    local complete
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

---@async
local function partialElement(context, uri, ast, node, recursion)
    if context.diagnostic or ast.kind[node] ~= 'read' or context.recursionCount ~= recursion then return nil, false end
    local partial, ready = ls.vm.partialTable(context, uri, ast, node)
    local source = ready and context.vm.tableSources[partial] or nil
    if not source or source.uri ~= uri or not records.stableLiteral(context, uri, ast, node, source.node) then
        return nil, false
    end
    local element, known = elementValue(context, uri, ast, source.node, partial)
    if not known or not element or recursion ~= context.recursionCount then return nil, false end
    return ls.vm.speculate(element), true
end

---@async
local function elementAt(context, uri, ast, node, direct, captured)
    local recursion = context.recursionCount
    local value, complete = ls.vm.evaluateNode(context, uri, node)
    if not complete and ast.kind[node] == 'table' then
        value = ls.vm.appendedTable(context, uri, ast, node)
        if not value then return nil, false end
    elseif not complete then
        return partialElement(context, uri, ast, node, recursion)
    elseif direct and ls.vm.asUnion(value) then
        local nonNil, hasValue, hasNil, ready = ls.vm.splitNil(value)
        if ready and hasNil then
            if not hasValue then return nil, true end
            value = nonNil
        end
    end
    return elementValue(context, uri, ast, node, value, captured)
end

--- 按实际命中的数组写入签名读取元素，没有适用契约时跳过本次调用。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param step VM.ArrayStep
---@param captured? boolean
---@return VM.Value?
---@return boolean? ready
function ls.vm.arrayCallElement(context, uri, ast, step, captured)
    local node, value = selectedValue(context, uri, ast, step)
    if node == false then return nil, false end
    if not node then return nil, nil end
    if node == true then return value, true end
    return elementAt(context, uri, ast, node, false, captured)
end

---@async
local function initialElements(context, uri, ast, source, base)
    if source.arrayScalars then return source.arrayScalars end
    local count = 0
    for _ in pairs(source.fields) do count = count + 1 end
    local values, scalars = {}, {}
    local cacheable = true
    for i = 1, count do
        local field, item = source.fields[i], base[i]
        if not field or item == nil then return nil end
        if type(item) == 'table' then
            cacheable = false
            local node = ast.kind[field] == 'table-item' and ast.first[field] or ast.next[field]
            local value, ready = elementValue(context, uri, ast, node, item)
            if not ready then return nil end
            values[#values+1] = value
        else
            local name = ls.vm.valueType(item)
            if not scalars[name] then
                scalars[name] = true
                values[#values+1] = ls.vm.typeValue(name)
            end
        end
    end
    if cacheable then source.arrayScalars = values end
    return values
end

---@async
local function addInitialElements(context, uri, ast, initializer, provided, elements, items)
    local base = provided
    if type(initializer) ~= 'number' then return false end
    if not base then
        if not ast.first[initializer] then return true end
        local value, ready = ls.vm.evaluateNode(context, uri, initializer)
        if not ready or type(value) ~= 'table' or getmetatable(value) ~= nil then return false end
        base = value
    end
    if not next(base) then return true end
    local source = context.vm.tableSources[base]
    if not source or source.uri ~= uri or source.node ~= initializer then return false end
    local values = initialElements(context, uri, ast, source, base)
    if not values then return false end
    for i, value in ipairs(values) do
        items[i] = value
        elements:add(value)
    end
    items.n = #values
    return true
end

--- 在读点合并可达的追加元素，声明预览单独查看整个构造过程。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param graph VM.Graph
---@param node integer
---@param base? table
---@param indexed? true
---@return VM.Type?
local function arrayAtRead(context, uri, graph, node, base, indexed)
    local binding = graph.definitions[node] or node
    local plan = graph.arrayPlans?[binding]
    if not plan or plan.indexed ~= indexed or indexed and context.diagnostic then return nil end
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
    if indexed and ls.vm.mayInvalidateElements(context, uri, ast, node, 1) then return nil end
    local elements = ls.vm.createUnion()
    local items = { n = 0 }
    for index, step in ipairs(plan.steps) do
        if mask & (1 << (index-1)) == 0 then goto continue end
        if step.index then
            local key, ready = ls.vm.evaluateNode(context, uri, step.index)
            if not ready or ls.vm.isSpeculative(key) then return nil end
            if type(key) == 'number' then
                if math.type(key) ~= 'integer' or key < 1 then return nil end
            elseif ls.vm.asType(key)?.type ~= 'integer' then
                return nil
            end
        end
        local element, ready
        if step.slot then
            element, ready = ls.vm.arrayCallElement(context, uri, ast, step, plan.ownerMasks ~= nil)
            if ready == nil then goto continue end
        else
            element, ready = elementAt(context, uri, ast, step.node, true, plan.ownerMasks ~= nil)
        end
        if not ready then return nil end
        if step.slot and ls.vm.asType(ls.vm.expandAliases(element))?.type == 'never' then goto continue end
        if element ~= nil or step.slot then
            if items.n == 0
            and not addInitialElements(context, uri, ast, graph.declaredInitializers[binding], base, elements, items) then
                return nil
            end
            items.n = items.n + 1
            items[items.n] = element
            elements:add(element)
        end
        ::continue::
    end
    if elements.n == 0 then return nil end
    if indexed then
        for _, value in elements:each() do
            local name = ls.vm.asType(value)?.type
            if name == 'any' or name == 'unknown' or name == 'never' then return nil end
        end
        return ls.vm.createArray(ls.vm.speculate(elements:result()))
    end
    local array = ls.vm.createArray(elements:result())
    array.appended = items
    return array
end

--- 合并当前读点可达的普通数组追加。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param graph VM.Graph
---@param node integer
---@param base? table
---@return VM.Type?
function ls.vm.arrayAtRead(context, uri, graph, node, base)
    return arrayAtRead(context, uri, graph, node, base)
end

--- 从稳定的局部空表按整数循环变量写入的元素推测数组输入。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@param base table
---@return VM.Type?
function ls.vm.loopArray(context, uri, node, base)
    local graph = context.vm.graphs[uri]
    if not graph?.arrayPlans then return nil end
    local binding = graph.definitions[node] or node
    local plan = graph.arrayPlans[binding]
    if not plan?.indexed then return nil end
    local source = context.vm.tableSources[base]
    if not source or source.uri ~= uri or graph.declaredInitializers[binding] ~= source.node
    or node ~= binding and graph.readOwners[node] ~= graph.localOwners[binding] then return nil end
    local active = context.loopArrays or {}
    if active[plan] ~= nil then
        active[plan] = false
        return nil
    end
    context.loopArrays = active
    active[plan] = true
    local array = arrayAtRead(context, uri, graph, node, base, true)
    local complete = active[plan]
    active[plan] = nil
    if complete then return array end
    return nil
end
