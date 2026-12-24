---@alias VM.IndexedTableEntry { key: number|string|boolean, value: VM.Value }

local keyTypeOrder = { number = 1, string = 2, boolean = 3 }
---@class VM.SignatureInference
local Inference = Class 'VM.SignatureInference'

--- 从直接传入的表构造式按索引声明反推泛型。
---@async
---@param scope VM.SignatureInferenceScope
---@param indexFields VM.IndexFieldNode[]
---@param actual? VM.Value
---@param side? VM.CallbackSlot
---@return boolean complete
function Inference:inferIndexedTableLiteral(scope, indexFields, actual, side)
    local vm = self.vm
    local uri = scope.uri
    local ast = assert(vm.files[uri])
    local expanded, complete = ls.vm.expandAliases(actual)
    if not complete then
        return false
    end
    if type(expanded) ~= 'table'
    or ls.vm.asType(expanded)
    or ls.vm.asUnion(expanded) then
        return true
    end
    ---@type VM.IndexedTableEntry[]
    local entries = {}
    for key, value in pairs(expanded) do
        local keyType = type(key)
        if keyType ~= 'number' and keyType ~= 'string' and keyType ~= 'boolean' then
            return false
        end
        entries[#entries+1] = { key = key, value = value }
    end
    ---@param left VM.IndexedTableEntry
    ---@param right VM.IndexedTableEntry
    ---@return boolean
    local function comesBefore(left, right)
        local leftType, rightType = type(left.key), type(right.key)
        if leftType ~= rightType then
            return keyTypeOrder[leftType] < keyTypeOrder[rightType]
        end
        if leftType == 'boolean' then
            return left.key == false and right.key == true
        end
        return left.key < right.key
    end
    table.sort(entries, comesBefore)

    local knownKeys, knownValues, genericFields = {}, {}, {}
    ---@async
    ---@param left? VM.Value
    ---@param right? VM.Value
    ---@return boolean?
    local function matches(left, right)
        local forward = ls.vm.canCast(left, right)
        local backward = ls.vm.canCast(right, left)
        if forward or backward then
            return true
        end
        if forward == nil or backward == nil then
            return nil
        end
        return false
    end
    ---@async
    ---@param value? VM.Value
    ---@param candidates VM.Value[]
    ---@return boolean?
    local function matchesAny(value, candidates)
        local uncertain = false
        for _, candidate in ipairs(candidates) do
            local matched = matches(value, candidate)
            if matched == nil then
                uncertain = true
            elseif matched then
                return true
            end
        end
        if uncertain then
            return nil
        end
        return false
    end
    for _, field in ipairs(indexFields) do
        local keyGeneric = self:usesGeneric(scope, field.key)
        local valueGeneric = self:usesGeneric(scope, field.value)
        if keyGeneric and valueGeneric then
            genericFields[#genericFields+1] = field
        else
            local key, value
            if not keyGeneric then
                key, complete = ls.vm.evaluateType(vm, uri, field.key, nil, scope.bindings)
                if not complete then
                    return false
                end
                knownKeys[#knownKeys+1] = key
            end
            if not valueGeneric then
                value, complete = ls.vm.evaluateType(vm, uri, field.value, nil, scope.bindings)
                if not complete then
                    return false
                end
                knownValues[#knownValues+1] = value
            end
            for _, entry in ipairs(entries) do
                local matched
                if keyGeneric then
                    matched = matches(entry.value, value)
                elseif valueGeneric then
                    matched = matches(entry.key, key)
                else
                    matched = true
                end
                if matched == nil then
                    return false
                end
                if matched then
                    if keyGeneric then
                        if not self:inferCompoundArgument(scope, field.key, entry.key, nil, side) then
                            return false
                        end
                        knownKeys[#knownKeys+1] = entry.key
                    elseif valueGeneric then
                        if not self:inferCompoundArgument(scope, field.value, entry.value, nil, side) then
                            return false
                        end
                        knownValues[#knownValues+1] = entry.value
                    end
                end
            end
        end
    end
    if #genericFields > 0 then
        local keys, values = ls.vm.createUnion(), ls.vm.createUnion()
        for _, entry in ipairs(entries) do
            local known = matchesAny(entry.key, knownKeys)
            if known == nil then
                return false
            end
            if not known then
                keys:add(entry.key)
            end
            known = matchesAny(entry.value, knownValues)
            if known == nil then
                return false
            end
            if not known then
                values:add(entry.value)
            end
        end
        local keyCandidates = keys.n > 0 and keys:result() or nil
        local valueCandidates = values.n > 0 and values:result() or nil
        for _, field in ipairs(genericFields) do
            if keyCandidates and not self:inferCompoundArgument(scope, field.key, keyCandidates, nil, side) then
                return false
            end
            if valueCandidates and not self:inferCompoundArgument(scope, field.value, valueCandidates, nil, side) then
                return false
            end
        end
    end
    return true
end

--- 识别直接返回泛型实参首项的类型表达式。
---@param expression integer
---@return string?
function Inference:arrayHeadName(expression)
    local ast = self.vm.files[self.scope.uri]
    if not ast or ast.kind[expression] ~= 'cat-index' then return nil end
    local base = ast.first[expression]
    local key = ast.next[base]
    if ast.kind[base] ~= 'cat-name' or ast.kind[key] ~= 'cat-integer' or ast.data[key] ~= 1 then
        return nil
    end
    local name = ast.data[base]
    if self.signature.generics[name] then return name end
    return nil
end

---@async
---@param inference VM.SignatureInference
---@param uri Uri
---@param callee integer
---@param name string
---@return boolean? proven
---@return boolean? mutable
local function arrayArgument(inference, uri, callee, name)
    local vm, signature = inference.vm, inference.signature
    local reads = vm.graphs[uri]?.flowReads
    local sources = reads?[callee]?.nonEmptyArguments
    local offset = ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0
    local proven, mutable
    for slot, parameter in ipairs(signature.parameters) do
        if parameter.generic and parameter.type == name and not parameter.variadic then
            local node = sources?[slot + offset]
            local changes = node and reads?[node]?.arrayMutations
            proven = proven ~= false and node ~= nil and not (changes and ls.vm.argumentMutated(vm, uri, changes))
            mutable = mutable or parameter.mutable
        end
    end
    return proven, mutable
end

---@param results VM.Union
---@param member? VM.Value
---@param mutable? boolean
---@return boolean
local function addHead(results, member, mutable)
    local shape = ls.vm.asType(member)
    if shape?.array then
        results:add(shape.array[1])
        return true
    end
    if mutable and shape?.tuple and shape.tuple.n > 0 then
        for index = 1, shape.tuple.n do
            results:add(shape.tuple[index])
        end
        return true
    end
    return false
end

--- 用调用前的长度事实求首项，保持泛型本身与其他返回槽不变。
---@async
---@param expression integer
---@param bindings table<string, VM.ValuePack?>
---@param uri Uri
---@param callee integer
---@return VM.Value?
---@return boolean handled
function Inference:arrayHeadReturn(expression, bindings, uri, callee)
    local name = self:arrayHeadName(expression)
    if not name then return nil, false end
    local proven, mutable = arrayArgument(self, uri, callee, name)
    if proven == nil then return nil, false end
    local value, complete = ls.vm.expandAliases(bindings[name]?[1])
    if not complete then return nil, false end
    local shape = ls.vm.asType(value)
    if shape?.fields and not next(shape.fields) and not shape.array and not shape.tuple and not shape.indexer then
        value = self.constraints[name]?[1]
    end
    local results = ls.vm.createUnion()
    local union = ls.vm.asUnion(value)
    if union then
        for _, member in union:each() do
            if not addHead(results, member, mutable) then return nil, false end
        end
    elseif not addHead(results, value, mutable) then
        return nil, false
    end
    if not proven then results:add(ls.vm.speculate(nil)) end
    return results:result(), true
end
