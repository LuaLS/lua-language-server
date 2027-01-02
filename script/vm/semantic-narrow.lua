local indexGuard = require 'vm.index-guard'
local returnFields = require 'vm.return-fields'

---@async
---@param value? VM.Value
---@param constraint? VM.Value
---@return VM.Value? member
---@return boolean matches
local function intersectAssertionMember(value, constraint)
    local left, right = ls.vm.valueType(value), ls.vm.valueType(constraint)
    if left == 'never' or right == 'never' then
        return nil, false
    end
    if left == 'any' or left == 'unknown' then
        return constraint, true
    end
    if right == 'any' or right == 'unknown' then
        return value, true
    end
    if right == 'truly' then
        if value == nil or value == false then
            return nil, false
        end
        if left == 'boolean' and ls.vm.asType(value) then
            return true, true
        end
        return value, true
    end
    if left == 'truly' then
        return intersectAssertionMember(constraint, value)
    end
    if ls.vm.asType(constraint)?.classes then
        local accepts = ls.vm.isSubtype(value, constraint)
        if accepts then return value, true end
        local narrower = ls.vm.isSubtype(constraint, value)
        if narrower then return constraint, true end
        return value, accepts == nil or narrower == nil
    end
    if left == right then
        if right == 'boolean' and type(constraint) == 'boolean' then
            if type(value) == 'boolean' then
                return value, value == constraint
            end
            return constraint, true
        end
        return value, true
    end
    if value == nil or constraint == nil then
        return nil, false
    end
    if right == 'number' and (left == 'integer' or left == 'float') then
        return value, true
    end
    if right == 'cdata' and left == 'imaginary' then
        return value, true
    end
    if left == 'number' and (right == 'integer' or right == 'float') then
        return constraint, true
    end
    if ls.vm.asType(value)?.classes and ls.vm.isBasicType(right) then
        return value, ls.vm.isSubtype(value, constraint) ~= false
    end
    if not ls.vm.isBasicType(left) or not ls.vm.isBasicType(right) then
        return value, true
    end
    return nil, false
end

---@async
---@param value? VM.Value
---@param constraint? VM.Value
---@return VM.Union
local function intersectAssertion(value, constraint)
    local left = ls.vm.asUnion(value) or { value, n = 1 }
    local right = ls.vm.asUnion(constraint) or { constraint, n = 1 }
    local members = ls.vm.createUnion()
    for i = 1, left.n do
        for j = 1, right.n do
            local member, matches = intersectAssertionMember(left[i], right[j])
            if matches then
                members:add(member)
            end
        end
    end
    return members
end

---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param node integer
---@return boolean
local function hasDeclaredInput(vm, uri, graph, node)
    local ast = assert(vm.files[uri])
    for _ = 1, 12 do
        while ast.kind[node] == 'paren' do node = ast.first[node] end
        local kind = ast.kind[node]
        if kind == 'field' or kind == 'index' then
            local _, _, direction = ls.vm.getFieldExpectedValue(vm, uri, node)
            return direction ~= nil
        end
        local binding = graph.definitions[node]
        if not binding then return false end
        if graph.declaredTypes[binding] or graph.classTypes[binding] then return true end
        local slot = graph.parameters[binding]
        if slot then
            if slot.typeNode or slot.grouped then return true end
            local annotation = graph.signatures[slot.functionNode]
            if annotation and ls.vm.hasOverloads(ast, annotation) then return true end
        end
        if kind ~= 'read' or graph.capturedWrites[binding] or graph.castReads[node] then return false end
        local sources = graph.valueReads[node]
        if sources == false or sources and #sources ~= 1 then return false end
        local init = graph.declaredInitializers[sources?[1] or binding]
        if type(init) ~= 'number' then return false end
        node = init
    end
    return false
end

---@async
---@param vm VM
---@param callee? VM.Value
---@param index integer
---@return boolean
local function hasTruthAssertion(vm, callee, index)
    local callable = ls.vm.resolveCallable(vm, callee)
    if ls.vm.isSignature(callable) then
        return callable.narrowArguments?[index]?.truthy == true
    end
    if not ls.vm.isOverloadSet(callable) then
        return false
    end
    for _, signature in ipairs(callable.signatures) do
        if not signature.narrowArguments?[index]?.truthy then
            return false
        end
    end
    return #callable.signatures > 0
end

---@async
---@param signature VM.Signature
---@return boolean
local function returnsTruthy(signature)
    local first = signature.returns[1]
    if not first or first.optional or first.generic or first.variadic or first.spread
    or first.expression or signature.returnsInferred or signature.returnAlternatives or signature.returnCases then return false end
    local result = first.value
    if result == nil and ls.vm.isBasicType(first.type) then result = ls.vm.typeValue(first.type) end
    local value, known = ls.vm.expandAliases(result)
    if not known or value == nil or ls.vm.isSpeculative(value) or ls.vm.asType(value)?.type == 'never' then return false end
    local _, falsy = ls.vm.filterTruth(value, false)
    return falsy == false
end

---@async
---@param vm VM
---@param uri Uri
---@param call integer
---@return boolean
local function alwaysTruthy(vm, uri, call)
    local callee, known = vm:evaluate(uri, assert(vm.files[uri].first[call]))
    if not known or ls.vm.isSpeculative(callee) then return false end
    if ls.vm.isSignature(callee) then return returnsTruthy(callee) end
    if not ls.vm.isOverloadSet(callee) then return false end
    for _, signature in ipairs(callee.signatures) do
        if not returnsTruthy(signature) then return false end
    end
    return #callee.signatures > 0
end

--- 用调用结果的比较条件收窄对应实参。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param nodeId integer
---@param value? VM.Value
---@param comparisons? VM.FlowCallComparison[]
---@return VM.Value?
local function narrowCallComparisons(vm, uri, graph, nodeId, value, comparisons)
    comparisons = comparisons or graph.flowReads[nodeId]?.callComparisons
    if not comparisons or graph.capturedWrites[graph.definitions[nodeId]] then
        return value
    end
    local ast = assert(vm.files[uri])
    for _, fact in ipairs(comparisons) do
        if fact.truthyCall and not alwaysTruthy(vm, uri, fact.truthyCall) then goto continue end
        if fact.assertion then
            local assertion, ready = vm:evaluate(uri, assert(ast.first[fact.assertion]))
            if not ready or not fact.argument or not hasTruthAssertion(vm, assertion, fact.argument) then goto continue end
        end
        local callee, complete = vm:evaluate(uri, assert(ast.first[fact.call]))
        local _, selector = indexGuard.arguments(ast, fact.call)
        if complete and (type(fact.value) == 'boolean' and ls.vm.isSignature(callee)
                      or not selector and ls.vm.isOverloadSet(callee))
        and (not fact.guard or ls.vm.isTerminalCall(vm, uri, fact.guard)) then
            local input = value
            if graph.implicitMethodReads[nodeId] and type(value) == 'table' and vm.tableSources[value] then
                local declaration = graph.definitions[nodeId]
                local class = graph.classTypes[declaration]
                if class and not graph.reassignedLocals[declaration] then
                    local instance, resolved = ls.vm.evaluateType(vm, uri, class)
                    if resolved then input = instance end
                end
            end
            local tentative = ls.vm.isSpeculative(callee)
            if tentative then
                if not ls.vm.isSpeculative(input) then goto continue end
                input = ls.vm.speculativeBase(input)
            elseif ls.vm.isSpeculative(input) and not ls.vm.isNilMember(input) then
                input = ls.vm.typeValue('any')
            end
            local argument = input
            if fact.shortCircuit then
                local possible = ls.vm.createUnion()
                if fact.shortCircuit == 'field' then possible:add(value) end
                possible:add(nil)
                possible:add(false)
                argument = possible:result()
            end
            local constraint, matched, filtered
            if ls.vm.isSignature(callee) then
                local label = selector and ast.data[selector]
                constraint, matched = indexGuard.constraint(vm, uri, callee, argument, label, fact.value == fact.equal)
                if not matched and not selector and fact.value == true and fact.equal then
                    constraint, matched = indexGuard.wrappedConstraint(vm, uri, graph, fact.call, callee, argument)
                end
            else
                constraint, matched, filtered = ls.vm.comparedCallParameter(
                    callee, argument, fact.value, fact.equal, fact.booleanTest, ast.jit
                )
            end
            if matched and fact.shortCircuit then
                local _, skipped = ls.vm.filterTruth(constraint, false)
                if skipped ~= false then matched = false end
            end
            if matched and fact.shortCircuit == 'receiver' then
                local present, hasValue = ls.vm.filterTruth(value, true)
                if hasValue then value = present end
            elseif filtered and not fact.shortCircuit and not fact.nonNilOnly then
                value = tentative and ls.vm.speculate(constraint) or constraint
            elseif matched then
                local expanded, resolved = ls.vm.expandAliases(input)
                if resolved then
                    local narrowed = intersectAssertion(expanded, constraint)
                    if fact.nonNilOnly and narrowed.n > 0 then
                        local _, nullable = ls.vm.filterNil(narrowed:result(), true)
                        if nullable == false then
                            local present, matches = ls.vm.filterNil(value, false)
                            if matches then value = present end
                        end
                    elseif narrowed.n > 0 then
                        local result = narrowed:result()
                        if not rawequal(result, input) then
                            value = tentative and ls.vm.speculate(result) or result
                        end
                    elseif not tentative and not fact.nonNilOnly and hasDeclaredInput(vm, uri, graph, nodeId) then
                        return ls.vm.typeValue('never')
                    end
                end
            end
        end
        ::continue::
    end
    return value
end

--- 在完整输入上验证调用守卫，只排除与守卫结果不相交的组合。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param packs VM.ValuePack[]
---@param facts? table<integer, VM.PackCondition>
---@return VM.ValuePack[]
local function filterPackGuards(vm, uri, graph, packs, facts)
    local ast = vm.files[uri]
    if not facts or not ast then return packs end
    local remaining = packs
    for index, condition in pairs(facts) do
        local calls = condition.callComparisons
        if not calls then goto continue end
        local argument = indexGuard.arguments(ast, calls[1].call)
        if not argument then goto continue end
        local input = ls.vm.selectPackValue({ n = 0, alternatives = packs }, index)
        if ls.vm.isSpeculative(input) then goto continue end
        local narrowed = narrowCallComparisons(vm, uri, graph, argument, input, calls)
        if rawequal(narrowed, input) then goto continue end
        local matches = {}
        for _, pack in ipairs(remaining) do
            local value = ls.vm.selectPackValue(pack, index)
            local expanded, resolved = ls.vm.expandAliases(value)
            if not resolved or ls.vm.isSpeculative(value) or intersectAssertion(expanded, narrowed).n > 0 then
                matches[#matches+1] = pack
            end
        end
        remaining = matches
        ::continue::
    end
    return remaining
end

--- 按保存标签的比较条件预览实参的类型变化。
---@async
---@param vm VM
---@param uri Uri
---@param fact VM.FlowCallComparison
---@return integer? binding
---@return VM.Value? before
---@return VM.Value? after
function ls.vm.previewTagComparison(vm, uri, fact)
    local ast = vm.files[uri]
    local graph = vm:getGraph(uri)
    if not ast or not graph or not fact.tag then return nil end
    local argument = ast.next[ast.first[fact.call]]
    while ast.kind[argument] == 'paren' do argument = ast.first[argument] end
    local binding = graph.definitions[argument]
    if not binding then return nil end
    local value, complete = vm:evaluate(uri, argument)
    if not complete then return nil end
    local narrowed = narrowCallComparisons(vm, uri, graph, argument, value, { fact })
    if rawequal(value, narrowed) then return nil end
    return binding, value, narrowed
end

---@param value? VM.Value
---@param name string
---@return VM.Value? result
local function removeCastMember(value, name)
    local union = ls.vm.asUnion(value)
    local members = ls.vm.createUnion()
    local removed = false
    local function matches(member)
        if name == 'nil' then
            return member == nil
        end
        return ls.vm.asType(member)?.type == name
    end
    if union then
        for _, member in union:each() do
            if matches(member) then
                removed = true
            else
                members:add(member)
            end
        end
    elseif matches(value) then
        removed = true
    else
        return value
    end
    if not removed then
        return value
    end
    return members.n == 0 and ls.vm.typeValue('never') or members:result()
end

--- 对当前值执行语句式类型转换序列。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param value? VM.Value
---@param sequence VM.FlowCastSequence
---@return VM.Value? result
---@return boolean complete
function ls.vm.applyCastSequence(vm, uri, ast, value, sequence)
    for _, action in ipairs(sequence) do
        local optional = ast.kind[action.node] == 'cat-cast-optional'
        local castType
        if not optional then
            local complete
            castType, complete = ls.vm.evaluateType(vm, uri, action.node)
            if not complete then
                return nil, false
            end
        end
        if action.mode == 'add' then
            local members = ls.vm.createUnion()
            members:add(value)
            members:add(optional and nil or castType)
            value = members:result()
        elseif action.mode == 'remove' then
            if optional or ast.kind[action.node] == 'cat-name' then
                local name = castType == nil and 'nil' or ls.vm.asType(castType)?.type
                if name then
                    value = removeCastMember(value, name)
                end
            end
        else
            value = castType
        end
    end
    return value, true
end

---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param nodeId integer
---@param value? VM.Value
---@return VM.Value? result
---@return boolean complete
local function applyCastReads(vm, uri, graph, nodeId, value)
    local alternatives = graph.castReads[nodeId]
    if not alternatives then
        return value, true
    end
    local ast = assert(vm.files[uri])
    local members = ls.vm.createUnion()
    for _, sequence in ipairs(alternatives) do
        local result, complete = ls.vm.applyCastSequence(vm, uri, ast, value, sequence)
        if not complete then
            return nil, false
        end
        members:add(result)
    end
    return members:result(), true
end

---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param nodeId integer
---@param value? VM.Value
---@param changes? VM.TableArgument[]
---@return VM.Value?
local function narrowCallAssertions(vm, uri, graph, nodeId, value, changes)
    local calls = graph.flowReads[nodeId]?.callAssertions
    if not calls then
        return value
    end
    local ast = assert(vm.files[uri])
    for _, assertion in ipairs(calls) do
        if changes and ls.vm.argumentMutated(vm, uri, changes, assertion.call) then goto continue end
        if assertion.wrapper then
            local callee, complete = vm:evaluate(uri, assert(ast.first[assertion.call]))
            local constraint = complete and ls.vm.isSignature(callee) and callee?.assertedType
            if constraint then
                local expanded, ready = ls.vm.expandAliases(value)
                if ready then
                    local narrowed = intersectAssertion(expanded, constraint)
                    if narrowed.n > 0 then
                        value = narrowed:result()
                    end
                end
            end
        else
            local narrowed, matches
            if assertion.nonNilOnly then
                narrowed, matches = ls.vm.filterNil(value, false)
            else
                narrowed, matches = ls.vm.filterTruth(value, true)
            end
            if matches ~= nil and not (matches and rawequal(narrowed, value)) then
                local callee, complete = vm:evaluate(uri, assert(ast.first[assertion.call]))
                if complete and hasTruthAssertion(vm, callee, assertion.index) then
                    if not matches then return ls.vm.typeValue('never') end
                    value = narrowed
                end
            end
        end
        ::continue::
    end
    return value
end

---@async
---@param vm VM
---@param uri Uri
---@param source integer
---@return boolean
local function nonNilSource(vm, uri, source)
    if vm.files[uri]?.kind[source] == 'table' then return true end
    local value, known = vm:evaluate(uri, source)
    return known and value ~= nil and select(2, ls.vm.filterNil(value, true)) == false
end

---@async
---@param vm VM
---@param uri Uri
---@param defaults integer[]
---@param effects? VM.FieldWrite[]
---@return boolean
local function nonNilDefaults(vm, uri, defaults, effects)
    if effects then
        local ast = assert(vm.files[uri])
        for _, write in ipairs(effects) do
            if ls.vm.confirmSignatureWrite(vm, uri, ast, write) then return false end
        end
    end
    for _, source in ipairs(defaults) do
        if not nonNilSource(vm, uri, source) then return false end
    end
    return true
end

---@async
---@param vm VM
---@param uri Uri
---@param read VM.FlowRead
---@return boolean
---@return true? guardedTruthy
local function nonNilWrite(vm, uri, read)
    if read.fieldSource and nonNilSource(vm, uri, read.fieldSource) then return true end
    if read.nonNilDefaults and nonNilDefaults(vm, uri, read.nonNilDefaults, read.nonNilEffects) then
        return true, read.guardedTruthy
    end
    local proof = read.reader
    return proof ~= nil and ls.vm.confirmFieldReads(vm, uri, proof)
       and nonNilDefaults(vm, uri, proof.nonNilDefaults, proof.nonNilEffects)
end

---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param nodeId integer
---@param read VM.FlowRead
---@param value? VM.Value
---@return VM.Value?
---@return boolean? matches
local function narrowNonNilRead(vm, uri, graph, nodeId, read, value)
    local callback = read.callback
    if callback and ls.vm.isDeferredCallback(vm, uri, callback) then callback = nil end
    local isField = not graph.definitions[nodeId]
    if not callback or callback.write then
        local stored, truthy = nonNilWrite(vm, uri, read)
        if not stored and (not callback?.write or not nonNilWrite(vm, uri, callback.write)) then
            return value, false
        end
        if isField then
            local _, _, direction = ls.vm.getFieldExpectedValue(vm, uri, nodeId)
            if direction == 'set' or direction == 'readonly' then return value, false end
        end
        if stored then
            if truthy then return ls.vm.filterTruth(value, true) end
            return ls.vm.filterNil(value, false)
        end
    end
    if isField then return ls.vm.speculateNilMember(value) end
    return ls.vm.filterNil(value, false)
end

--- 把读点有效的条件、断言和转换应用到求值结果。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param nodeId integer
---@param value? VM.Value
---@return VM.Value? value
---@return boolean complete
local function narrowRead(vm, uri, graph, nodeId, value)
    value = ls.vm.narrowOverloadReturn(vm, uri, graph, nodeId, value)
    local types = graph.typeReads[nodeId]
    local narrowed = value
    local read = graph.flowReads[nodeId]
    if read?.mutations and ls.vm.argumentMutated(vm, uri, read.mutations) then
        return narrowCallAssertions(vm, uri, graph, nodeId, value, read.mutations), true
    end
    if not graph.definitions[nodeId] then
        local members = ls.vm.asUnion(value)
        if members then
            narrowed = returnFields.narrow(vm, uri, graph, nodeId, members)
        end
    end
    if read and (read.callback or read.fieldSource or read.nonNilDefaults or read.reader)
    and (ls.vm.asUnion(value) or ls.vm.asType(value)?.aliases or read.guardedTruthy) then
        local present, matches = narrowNonNilRead(vm, uri, graph, nodeId, read, value)
        if matches then narrowed = present end
    end
    if types and not graph.capturedWrites[graph.definitions[nodeId]] then
        for _, typeNode in ipairs(types) do
            local constraint, complete = ls.vm.evaluateType(vm, uri, typeNode)
            if complete then
                constraint, complete = ls.vm.expandAliases(constraint)
                if not complete then
                    return nil, false
                end
            end
            if complete then
                local expanded, resolved = ls.vm.expandAliases(narrowed)
                if not resolved then
                    return nil, false
                end
                local members = intersectAssertion(expanded, constraint)
                if members.n == 0 then
                    narrowed = value
                    break
                end
                local previous = ls.vm.asUnion(expanded) or { expanded, n = 1 }
                local unchanged = members.n == previous.n
                for index, member in members:each() do
                    unchanged = unchanged and ls.vm.sameTypeMember(member, previous[index])
                end
                if not unchanged then
                    narrowed = members:result()
                end
            end
        end
    end
    local alternatives = graph.castReads[nodeId]
    local replaced = alternatives and #alternatives == 1 and alternatives[1][1]?.mode == 'replace'
    if replaced then
        local complete
        narrowed, complete = applyCastReads(vm, uri, graph, nodeId, narrowed)
        if not complete then
            return nil, false
        end
    end
    local result, matches = ls.vm.narrowRead(graph, nodeId, narrowed)
    if matches == nil then
        return nil, false
    end
    if not matches then
        return ls.vm.typeValue('never'), true
    end
    local asserted = narrowCallAssertions(vm, uri, graph, nodeId, result)
    asserted = ls.vm.narrowTerminalGuards(vm, uri, graph, nodeId, asserted)
    local cast = asserted
    if alternatives and not replaced then
        local complete
        cast, complete = applyCastReads(vm, uri, graph, nodeId, asserted)
        if not complete then
            return nil, false
        end
    end
    local compared, comparable = ls.vm.narrowComparisons(graph, nodeId, cast)
    if comparable == nil then
        return nil, false
    end
    local callNarrowed = narrowCallComparisons(vm, uri, graph, nodeId, compared)
    if (not alternatives or replaced) and not rawequal(callNarrowed, compared) then
        local filtered, consistent = ls.vm.narrowRead(graph, nodeId, callNarrowed)
        if consistent == nil then
            return nil, false
        end
        if not consistent then
            return ls.vm.typeValue('never'), true
        end
        callNarrowed = filtered
    end
    if read?.receiverMutations and ls.vm.asUnion(ls.vm.expandAliases(callNarrowed))
    and ls.vm.argumentMutated(vm, uri, read.receiverMutations) then
        return callNarrowed, true
    end
    local fieldNarrowed, fieldComplete = ls.vm.narrowFieldComparisons(vm, graph, nodeId, callNarrowed)
    if not fieldComplete then
        return nil, false
    end
    return fieldNarrowed, true
end

return {
    narrowCallComparisons = narrowCallComparisons,
    filterPackGuards = filterPackGuards,
    narrowRead = narrowRead,
}
