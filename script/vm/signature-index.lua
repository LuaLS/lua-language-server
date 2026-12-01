--- 从直接传入的表构造式按索引声明反推泛型。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param indexFields VM.IndexFieldNode[]
---@param generics table<string, true|integer>
---@param actual? VM.Value
---@param addCandidate VM.AddCandidate
---@param side? VM.CallbackSlot
---@param infer fun(vm: VM, uri: Uri, nodeId: integer, generics: table<string, true|integer>, actual: VM.Value?, tableLiteral: true?, addCandidate: VM.AddCandidate, side: VM.CallbackSlot?): boolean
---@param usesGeneric fun(ast: LuaParser.AstSnapshot, nodeId: integer, generics: table<string, true|integer>): boolean
---@return boolean complete
function ls.vm.inferIndexedTableLiteral(vm, uri, ast, indexFields, generics, actual, addCandidate, side, infer, usesGeneric)
    local expanded, complete = ls.vm.expandAliases(actual)
    if not complete then
        return false
    end
    if type(expanded) ~= 'table' or ls.vm.asType(expanded) or ls.vm.asUnion(expanded) then
        return true
    end
    local entries = {}
    for key, value in pairs(expanded) do
        local keyType = type(key)
        if keyType ~= 'number' and keyType ~= 'string' and keyType ~= 'boolean' then
            return false
        end
        entries[#entries+1] = { key = key, value = value }
    end
    local keyTypeOrder = { number = 1, string = 2, boolean = 3 }
    table.sort(entries, function (left, right)
        local leftType, rightType = type(left.key), type(right.key)
        if leftType ~= rightType then
            return keyTypeOrder[leftType] < keyTypeOrder[rightType]
        end
        if leftType == 'boolean' then
            return left.key == false and right.key == true
        end
        return left.key < right.key
    end)

    local knownKeys, knownValues, genericFields = {}, {}, {}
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
        local keyGeneric = usesGeneric(ast, field.key, generics)
        local valueGeneric = usesGeneric(ast, field.value, generics)
        if keyGeneric and valueGeneric then
            genericFields[#genericFields+1] = field
        else
            local key, value
            if not keyGeneric then
                key, complete = ls.vm.evaluateType(vm, uri, field.key)
                if not complete then
                    return false
                end
                knownKeys[#knownKeys+1] = key
            end
            if not valueGeneric then
                value, complete = ls.vm.evaluateType(vm, uri, field.value)
                if not complete then
                    return false
                end
                knownValues[#knownValues+1] = value
            end
            for _, entry in ipairs(entries) do
                ---@type boolean|nil
                local matched = true
                if keyGeneric then
                    matched = matches(entry.value, value)
                elseif valueGeneric then
                    matched = matches(entry.key, key)
                end
                if matched == nil then
                    return false
                end
                if matched then
                    if keyGeneric then
                        if not infer(vm, uri, field.key, generics, entry.key, nil, addCandidate, side) then
                            return false
                        end
                        knownKeys[#knownKeys+1] = entry.key
                    elseif valueGeneric then
                        if not infer(vm, uri, field.value, generics, entry.value, nil, addCandidate, side) then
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
            if keyCandidates and not infer(vm, uri, field.key, generics, keyCandidates, nil, addCandidate, side) then
                return false
            end
            if valueCandidates and not infer(vm, uri, field.value, generics, valueCandidates, nil, addCandidate, side) then
                return false
            end
        end
    end
    return true
end
