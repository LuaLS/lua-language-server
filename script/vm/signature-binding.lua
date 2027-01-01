---@type VM.AnnotationHelpers
local annotation = require 'vm.annotation'
local classCall = require 'vm.generic-class-call'
local valueCache = require 'vm.value-cache'
local defaultHint = require 'vm.speculative-default'
local signatureInfo = require 'vm.signature'
local unwrapSignatureType = signatureInfo.unwrapSignatureType
local typeNameGeneric = signatureInfo.typeNameGeneric
local isGenericTypeNode = signatureInfo.isGenericTypeNode
local containsGeneric = signatureInfo.containsGeneric

---@class VM.SignatureInference
local Inference = Class 'VM.SignatureInference'

---@param source? VM.Value
---@param value? VM.Value
---@return VM.Value?
local function projectedValue(source, value)
    if ls.vm.isSpeculative(source) then return ls.vm.speculate(value) end
    return value
end

---@async
---@param vm VM
---@param value? VM.Value
---@return VM.Value?
local function arrayHint(vm, value)
    local members = ls.vm.asUnion(value)
    if not members?.speculative or members.n ~= 2 or valueCache.diagnostic(vm) then return value end
    if not ls.vm.isSpeculative(members[1]) or not ls.vm.isSpeculative(members[2]) then return value end
    local other, present, nullable, ready = ls.vm.splitNil(members)
    if ready and present and nullable and ls.vm.asType(other)?.array then return other end
    return value
end

---@async
---@param scope VM.SignatureInferenceScope
---@param nodeId integer
---@param actual? VM.Value
---@param tableLiteral true?
---@param side? VM.CallbackSlot
---@param typeName? boolean
---@return boolean complete
function Inference:inferCompoundArgument(scope, nodeId, actual, tableLiteral, side, typeName)
    local vm = self.vm
    local uri = scope.uri
    local generics = scope.generics
    local ast = assert(vm.files[uri])
    nodeId = assert(unwrapSignatureType(ast, nodeId))
    local kind = ast.kind[nodeId]
    if kind == 'cat-maybe' then
        return self:inferCompoundArgument(scope, assert(ast.first[nodeId]), actual, tableLiteral, side, typeName)
    end
    if typeName then
        if kind == 'cat-optional' then
            return self:inferCompoundArgument(scope, assert(ast.first[nodeId]), actual, tableLiteral, side, typeName)
        end
        if kind == 'cat-name' then
            local name, prefix, suffix = typeNameGeneric(ast, nodeId, generics)
            local members = ls.vm.asUnion(actual) or { actual, n = 1 }
            for index = 1, members.n do
                local member = members[index]
                if name and type(member) == 'string' then
                    local typeName = prefix .. member .. suffix
                    local candidate, complete = ls.vm.evaluateNamedType(vm, uri, typeName)
                    if complete and scope == self.scope and self.signature.genericDefaults?[name]
                    and not ls.vm.isBasicType(typeName) then
                        local declared = ls.vm.asType(candidate)
                        if not declared?.classes and not declared?.aliases then
                            goto continue
                        end
                    end
                    if complete and not self:addCandidate(scope, name, candidate, side) then
                        return false
                    end
                end
                ::continue::
            end
            return true
        end
    end
    if kind == 'cat-name' then
        local name = ast.data[nodeId]
        if generics[name] then
            return self:addCandidate(scope, name, actual, side)
        end
    end
    if kind == 'cat-generic' and ast.data[ast.first[nodeId]] ~= 'table' then
        local nameNode = ast.first[nodeId]
        if not nameNode or ast.kind[nameNode] ~= 'cat-name' then
            return false
        end
        local declaration, parameters, defaults = annotation.genericClassDeclaration(vm, uri, ast.data[nameNode])
        if not declaration then
            return self:inferGenericAliasArgument(scope, nodeId, actual, tableLiteral, side)
        end
        if not parameters then
            return false
        end
        local argumentNodes = {}
        local argument = ast.next[nameNode]
        while argument do
            argumentNodes[#argumentNodes+1] = argument
            argument = ast.next[argument]
        end
        local target = self:genericArgumentScope(scope, declaration.uri, parameters, defaults, argumentNodes)
        if not target then return false end
        local expanded, complete = ls.vm.expandAliases(actual)
        if not complete then return false end
        local arguments = ls.vm.classArgumentTypes(vm, declaration, expanded)
        if arguments then
            if arguments.n ~= #parameters then return false end
            for index, parameter in ipairs(parameters) do
                if not self:addCandidate(target, parameter, projectedValue(expanded, arguments[index]), side) then return false end
            end
            return true
        end
        local indexer = ls.vm.asType(expanded)?.indexer
        if not indexer then return true end
        local keyName, valueName = annotation.genericClassIndexField(vm, declaration)
        if not keyName or not valueName or not target.generics[keyName] or not target.generics[valueName] then
            return true
        end
        return self:addCandidate(target, keyName, projectedValue(expanded, indexer[1]), side)
           and self:addCandidate(target, valueName, projectedValue(expanded, indexer[2]), side)
    end
    if kind == 'cat-function' then
        return self:inferCallbackArgument(scope, assert(ast.first[nodeId]), actual, side)
    end
    if (kind == 'cat-array' or kind == 'cat-table' or kind == 'cat-generic')
    and type(actual) == 'table' and vm.tableSources[actual] then
        local complete = self:inferNestedIndex(scope, nodeId, actual, tableLiteral, side)
        if complete ~= nil then return complete end
    end
    if type(actual) == 'table' and vm.tableSources[actual] and not next(actual) and self.callUri then
        local point = self.tableValueNodes?[actual]
        if point and (kind == 'cat-array' or ls.vm.indexTableNodes(ast, nodeId, vm, uri)) then
            local hint = vm:withEvaluation(ls.vm.loopArray, self.callUri, point, actual)
                      or vm:withEvaluation(ls.vm.instanceIndex, self.callUri, point, actual, 'argument')
            if hint and (kind ~= 'cat-array' or hint.array) then actual = hint end
        end
    end
    if kind == 'cat-array' or kind == 'cat-table' or kind == 'cat-generic' then
        local union = ls.vm.asUnion(actual)
        local point = union and self.tableValueNodes?[union]
        if point and union and self.callUri and not valueCache.diagnostic(vm)
        and (kind == 'cat-array' or ls.vm.indexTableNodes(ast, nodeId, vm, uri)) then
            local hint = vm:withEvaluation(defaultHint.container, self.callUri, point, union)
            if hint and (kind ~= 'cat-array' or hint.array) then actual = hint end
        end
    end
    local indexFields = ls.vm.indexTableFieldNodes(ast, nodeId)
    if indexFields then
        local fields = tableLiteral and actual or self:localIndexFields(actual)
        if fields then return self:inferIndexedTableLiteral(scope, indexFields, fields, side) end
    end
    local keyNode, valueNode = ls.vm.indexTableNodes(ast, nodeId, vm, uri)
    if keyNode and valueNode then
        if kind == 'cat-generic' then
            local fields = tableLiteral and actual or self:localIndexFields(actual)
            if fields then
                return self:inferIndexedTableLiteral(scope, { { key = keyNode, value = valueNode } }, fields, side)
            end
        end
        local expanded, complete = ls.vm.expandAliases(actual)
        if not complete then
            return false
        end
        local abstract = ls.vm.asType(expanded)
        local key, value
        local indexer, array, tuple = abstract?.indexer, abstract?.array, abstract?.tuple
        if not indexer and abstract?.classes then
            indexer = self:classArgumentIndex(abstract)
        end
        if indexer then
            key, value = indexer[1], indexer[2]
        elseif array then
            key, value = ls.vm.typeValue('integer'), array[1]
        elseif tuple and tuple.n > 0 then
            local keys, values = ls.vm.createUnion(), ls.vm.createUnion()
            for index = 1, tuple.n do
                keys:add(index)
                values:add(tuple[index])
            end
            key, value = keys:result(), values:result()
        else
            return true
        end
        return self:inferCompoundArgument(scope, keyNode, projectedValue(expanded, key), nil, side)
           and self:inferCompoundArgument(scope, valueNode, projectedValue(expanded, value), nil, side)
    end
    if kind == 'cat-generic' then
        return false
    end
    local recordFields = ls.vm.recordFieldNodes(ast, nodeId)
    if recordFields then
        local expanded, complete = ls.vm.expandAliases(actual)
        if not complete then
            return false
        end
        if type(expanded) ~= 'table' then return true end
        local actualFields = ls.vm.asType(expanded)?.fields
        local fields
        if not actualFields then
            fields = tableLiteral and expanded or self:localIndexFields(expanded, nil, nil, recordFields)
            if not fields then return true end
        end
        for _, field in ipairs(recordFields) do
            local value, found
            if actualFields then
                for _, actualField in ipairs(actualFields) do
                    if actualField.name == field.name then
                        value, found = actualField.value, true
                        break
                    end
                end
            elseif fields then
                value = rawget(fields, field.name)
                found = value ~= nil
            end
            if found and not self:inferRecordMember(scope, field, expanded, projectedValue(expanded, value), tableLiteral, side) then
                return false
            end
        end
        return true
    end
    if kind == 'cat-tuple' or kind == 'cat-array' then
        local resolved, complete = ls.vm.expandAliases(actual)
        if not complete then
            return false
        end
        local expanded = kind == 'cat-array' and arrayHint(vm, resolved) or resolved
        local abstract = ls.vm.asType(expanded)
        if kind == 'cat-tuple' then
            local array = abstract?.array
            local tuple = abstract?.tuple
            local child, index = ast.first[nodeId], 1
            while child do
                local slot, found
                if array then
                    slot, found = array[1], true
                elseif tuple then
                    slot, found = tuple[index], index <= tuple.n
                elseif abstract and (abstract.indexer or abstract.indexers) then
                    local complete
                    slot, complete, found = ls.vm.findIndexField(abstract, index)
                    if not complete then
                        return false
                    end
                end
                if found and not self:inferCompoundArgument(scope, child, projectedValue(expanded, slot), nil, side) then
                    return false
                end
                child, index = ast.next[child], index + 1
            end
            return true
        end
        if abstract then
            local element, ready, found = ls.vm.arrayArgumentElement(abstract)
            if not ready then return false end
            if found then
                return self:inferCompoundArgument(scope, assert(ast.first[nodeId]), projectedValue(expanded, element), nil, side, typeName)
            end
        end
        if type(expanded) == 'table' and getmetatable(expanded) == nil then
            local child = assert(unwrapSignatureType(ast, ast.first[nodeId]))
            local depth = 1
            while ast.kind[child] == 'cat-array' do
                depth = depth + 1
                child = assert(unwrapSignatureType(ast, ast.first[child]))
            end
            local projected = 0
            if self.signature.classCall and scope == self.scope and ast.kind[child] == 'cat-name' then
                projected = classCall.arrayDepth(self.signature, ast.data[child])
                depth = depth + projected
            end
            local fieldsAtRead
            if not tableLiteral then
                fieldsAtRead = function (row) ---@async
                    return self:localIndexFields(row, expanded, depth)
                end
            end
            local elements = ls.vm.getTableArrayElements(expanded, vm, depth, fieldsAtRead)
            if elements.n > 0 then
                local element = elements:result()
                for _ = 1, projected do element = ls.vm.createArray(element) end
                return self:inferCompoundArgument(scope, child, element, nil, side, typeName)
            end
        end
        return true
    end
    local branch, constraint
    if kind == 'cat-optional' then
        branch = ast.first[nodeId]
    elseif kind == 'cat-union' or kind == 'cat-intersection' then
        local left = ast.first[nodeId]
        local right = ast.next[left]
        if not left or not right then
            return false
        end
        local leftGeneric = self:usesGeneric(scope, left)
        local rightGeneric = self:usesGeneric(scope, right)
        if leftGeneric and rightGeneric then
            if kind == 'cat-union' then
                return self:inferUnionBranches(scope, nodeId, actual, tableLiteral, side, typeName)
            end
            local generic, record = signatureInfo.genericRecord(ast, nodeId, scope.generics)
            if not generic or not record then return true end
            return self:inferCompoundArgument(scope, generic, actual, tableLiteral, side, typeName)
               and self:inferCompoundArgument(scope, record, actual, tableLiteral, side, typeName)
        end
        if not leftGeneric and not rightGeneric then
            return true
        end
        branch = leftGeneric and left or right
        local fixed = leftGeneric and right or left
        local complete
        constraint, complete = ls.vm.evaluateType(vm, uri, fixed, nil, scope.bindings)
        if not complete then
            return false
        end
    else
        return true
    end
    if kind == 'cat-intersection' then
        local compatible = ls.vm.isSubtype(self:branchInput(actual, constraint, tableLiteral), constraint)
        if not compatible then
            return compatible == false
        end
    else
        local expanded, expandedComplete = ls.vm.expandAliases(actual)
        if not expandedComplete then
            return false
        end
        local union = ls.vm.asUnion(expanded)
        local overlap = false
        if kind == 'cat-union' and type(constraint) == 'table' and not typeName then
            local generic = assert(unwrapSignatureType(ast, branch))
            overlap = ast.kind[generic] ~= 'cat-name' or self.constraints[ast.data[generic]] ~= nil
        end
        if union then
            local remaining = ls.vm.createUnion()
            local shared
            for _, member in union:each() do
                local covered = ls.vm.isSubtype(self:branchInput(member, constraint, tableLiteral), constraint)
                if covered == nil then return false end
                if not covered then
                    remaining:add(member)
                elseif overlap then
                    shared = shared or ls.vm.createUnion()
                    shared:add(member)
                end
            end
            if shared and not self:inferUnionBranches(scope, nodeId, shared:result(), tableLiteral, side) then
                return false
            end
            if remaining.n == 0 then return true end
            actual = remaining:result()
        elseif not (tableLiteral and constraint == nil) then
            local covered = ls.vm.isSubtype(self:branchInput(expanded, constraint, tableLiteral), constraint)
            if covered == nil then return false end
            if covered then
                return not overlap or self:inferUnionBranches(scope, nodeId, expanded, tableLiteral, side)
            end
        end
    end
    return self:inferCompoundArgument(scope, assert(branch), actual, tableLiteral, side, typeName)
end

---@async
---@param vm VM
---@param actual? VM.Value
---@param constraint? VM.Value
---@return VM.Value? candidate
---@return boolean? compatible
local function constrainedCandidate(vm, actual, constraint)
    local expanded, complete = ls.vm.expandAliases(constraint)
    if not complete then
        return nil, nil
    end
    if ls.vm.asType(expanded)?.type == 'truly' then
        local value, resolved = ls.vm.expandAliases(actual)
        if not resolved then
            return nil, nil
        end
        local members = ls.vm.asUnion(value) or { value, n = 1 }
        for index = 1, members.n do
            if ls.vm.canCast(members[index], expanded) == nil then
                return nil, nil
            end
        end
        return ls.vm.filterTruth(actual, true)
    end
    local source = actual
    if ls.vm.asType(expanded)?.classes then
        source = classCall.argumentClass(vm, actual) or actual
    end
    local compatible = ls.vm.canCast(source, constraint)
    if compatible ~= false then
        return actual, compatible
    end
    local members = ls.vm.asUnion(actual)
    if not members then
        return actual, compatible
    end
    local retained = ls.vm.createUnion()
    local removed = false
    for index = 1, members.n do
        local member = members[index]
        if ls.vm.canCast(member, constraint) == false then
            removed = true
        else
            retained:add(member)
        end
    end
    if not removed or retained.n == 0 then
        return actual, compatible
    end
    actual = retained:result()
    return actual, ls.vm.canCast(actual, constraint)
end

---@async
---@param name string
---@param candidates VM.ValuePack
---@return boolean complete
function Inference:bindPack(name, candidates)
    local constraint = self.constraints[name]
    local node = self.signature.generics[name]
    if constraint and type(node) == 'number' and not self.signature.genericPacks?[name] then
        local ast = assert(self.vm.files[assert(ls.vm.genericConstraintSource(self.signature, name))])
        if ast.kind[node] == 'cat-array' then
            local array = ls.vm.asType(constraint[1])?.array
            if not array then
                return false
            end
            constraint = { array[1], n = 1 }
        end
    end
    local alternatives = {}
    for _, candidate in ipairs(candidates.alternatives or { candidates }) do
        local pack = {
            n = candidate.n,
            variadic = candidate.variadic,
            parameters = candidate.parameters,
            parameterUri = candidate.parameterUri,
        }
        for index = 1, candidate.n do
            local actual = candidate[index]
            if constraint then
                local compatible
                actual, compatible = constrainedCandidate(self.vm, actual, constraint[1])
                if compatible == nil then
                    return false
                end
                if not compatible then
                    actual = constraint[1]
                    pack.parameters = nil
                end
            end
            pack[index] = actual
        end
        alternatives[#alternatives+1] = pack
    end
    local pack = #alternatives == 1 and alternatives[1] or ls.vm.mergeReturnPacks(alternatives)
    local previous = self.packs[name]
    if previous then
        pack = ls.vm.mergeReturnPacks { previous, pack }
    end
    self.packs[name] = pack
    local tuples = ls.vm.createUnion()
    for _, alternative in ipairs(pack.alternatives or { pack }) do
        tuples:add(ls.vm.createTuple(alternative))
    end
    self.bindings[name] = { tuples:result(), n = 1, genericPack = pack }
    return true
end

---@param left? VM.Value
---@param right? VM.Value
---@return boolean
---@return VM.Value?
local function confirmedCandidate(left, right)
    if ls.vm.isSpeculative(left) then
        return ls.vm.sameTypeMember(ls.vm.speculativeBase(left), right), right
    end
    if ls.vm.isSpeculative(right) then
        return ls.vm.sameTypeMember(left, ls.vm.speculativeBase(right)), left
    end
    local a, b = ls.vm.asUnion(left), ls.vm.asUnion(right)
    if not a or not b or a.n ~= b.n or not (a.speculative or b.speculative) then return false end
    local merged = ls.vm.createUnion()
    merged:add(a)
    merged:add(b)
    return merged.n == a.n, merged:result()
end

---@async
---@param scope VM.SignatureInferenceScope
---@param name string
---@param actual? VM.Value
---@param side? VM.CallbackSlot
---@return boolean complete
function Inference:addCandidate(scope, name, actual, side)
    local current = scope
    while current do
        local forwarding = current.forwardings?[name]
        if forwarding then
            return self:inferCompoundArgument(forwarding.scope, forwarding.node, actual, nil, side)
        end
        current = current.parent
    end
    if self.receiverBindings?[name] then return true end
    local constraint = self.constraints[name]
    if self.checkingExpression and side == 'parameters' and constraint then
        local checks = assert(self.callbackChecks)
        local names = checks[self.checkingExpression] or {}
        checks[self.checkingExpression] = names
        names[name] = constraint
    end
    if constraint then
        local compatible
        actual, compatible = constrainedCandidate(self.vm, actual, constraint[1])
        if compatible ~= true then
            return compatible == false
        end
    end
    if side == 'parameters' then
        local previous = self.callbackInputs[name]
        if previous and not self:sameArgumentType(previous[1], actual) then
            local complete
            actual, complete = ls.vm.intersectTypes(previous[1], actual)
            if not complete then
                return false
            end
        end
        self.callbackInputs[name] = { actual, n = 1 }
        return true
    end
    if side == 'returns' then
        local members = self.callbackOutputs[name] or ls.vm.createUnion()
        members:add(actual)
        self.callbackOutputs[name] = members
        return true
    end
    local previous = self.bindings[name]
    if previous and not self:sameArgumentType(previous[1], actual) then
        local confirmed, merged = confirmedCandidate(previous[1], actual)
        if not confirmed then merged = self:mergeScalars(previous[1], actual) end
        if confirmed or merged ~= nil then
            actual = merged
        elseif constraint then
            actual = constraint[1]
        else
            actual = ls.vm.typeValue('any')
        end
    end
    self.bindings[name] = { actual, n = 1 }
    return true
end

--- 绑定声明约束和接收者，返回普通形参在实参序列中的偏移。
---@async
---@param arguments VM.ValuePack
---@param incompleteArgument? integer
---@return integer? offset
function Inference:bindReceiver(arguments, incompleteArgument)
    local vm = self.vm
    local signature = self.signature
    for name, node in pairs(signature.generics) do
        if node ~= true then
            local value, complete = ls.vm.evaluateGenericConstraint(vm, signature, name, node, signature.outerBindings)
            if not complete then
                return nil
            end
            self.constraints[name] = { value, n = 1 }
        end
    end
    local offset = ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0
    local receiver = signature.receiver
    if arguments.n == 0 or incompleteArgument == 1 or not (receiver or signature.returnsSelf) then
        return offset
    end
    local actual = ls.vm.operatorOperand(vm, ls.vm.selectPackValue(arguments, 1))
    if signature.returnsSelf then
        local class = ls.vm.asType(actual)
        self.bindings.self = { class and ls.vm.instanceView(class) or actual, n = 1 }
    end
    if receiver?.expression then
        if not self:inferClassReceiver(receiver.expression, actual) then return nil end
    elseif offset == 1 and receiver?.generic then
        if not self:addCandidate(self.scope, receiver.type, actual) then return nil end
    end
    return offset
end

---@param ast LuaParser.Ast
---@param node? integer
---@param generics table<string, true|integer>
---@return boolean
local function hasBareGeneric(ast, node, generics)
    node = unwrapSignatureType(ast, node)
    if ast.kind[node] ~= 'cat-intersection' then
        return isGenericTypeNode(ast, node, generics)
    end
    local left = ast.first[node]
    return hasBareGeneric(ast, left, generics) or hasBareGeneric(ast, ast.next[left], generics)
end

--- 提取交集形参唯一的裸泛型与另一侧类型。
---@async
---@param vm VM
---@param signature VM.Signature
---@param entry VM.SignatureEntry
---@return string? name
---@return integer? check
local function splitInput(vm, signature, entry)
    if not entry.expression or entry.variadic then return nil end
    local ast = vm.files[signature.uri]
    if not ast or ast.kind[entry.expression] ~= 'cat-intersection' then return nil end
    local first = ast.first[entry.expression]
    local left = unwrapSignatureType(ast, first)
    local right = unwrapSignatureType(ast, ast.next[first])
    if not left or not right then return nil end
    if not isGenericTypeNode(ast, left, signature.generics) then
        if not isGenericTypeNode(ast, right, signature.generics) then return nil end
        left, right = right, left
    end
    local name = ast.data[left]
    if signature.genericPacks?[name] or hasBareGeneric(ast, right, signature.generics) then return nil end
    return name, right
end

---@async
---@param vm VM
---@param signature VM.Signature
---@param entry VM.SignatureEntry
---@return string?
---@return integer?
local function dependentInput(vm, signature, entry)
    local name, right = splitInput(vm, signature, entry)
    if name and right and ls.vm.signatureUsesGeneric(assert(vm.files[signature.uri]), right, name) then
        return name, right
    end
end

--- 完整交集无法归约时，若裸泛型已绑定当前原表，只需检查另一侧。
---@async
---@param entry VM.SignatureEntry
---@param index integer
---@param arguments VM.ValuePack
---@param types? table<string, VM.ValuePack?>
---@return integer?
function Inference:boundRecordCheck(entry, index, arguments, types)
    local vm, signature = self.vm, self.signature
    local name, other = splitInput(vm, signature, entry)
    if not name or not other or not ls.vm.asType(types?[name]?[1])?.fields then return nil end
    local actual = arguments[index + (ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0)]
    if type(actual) ~= 'table' or getmetatable(actual) or self.bindings[name]?[1] ~= actual then return nil end
    if ls.vm.signatureUsesGeneric(assert(vm.files[signature.uri]), other, name) then return nil end
    return other
end

--- 收集本次推断可用的实参证据，并暂存依赖其他绑定的回调。
---@async
---@param self VM.SignatureInference
---@param arguments VM.ValuePack
---@param tableLiterals table<integer, true?>
---@param incompleteArgument? integer
---@param classParameters? table<integer, VM.Type>
---@return integer? offset
---@return VM.PendingCallback[]? pending
local function collectInputs(self, arguments, tableLiterals, incompleteArgument, classParameters)
    local vm, signature = self.vm, self.signature
    local offset = self:bindReceiver(arguments, incompleteArgument)
    if not offset then return nil end
    local receiver = signature.receiver
    local forwarded = signature.forwardedParameters
    if forwarded and not self:bindForwarded(forwarded) then return nil end
    local pending
    local open = self.openGenerics
    for slot, parameter in ipairs(signature.parameters) do
        if forwarded and slot >= forwarded.first then break end
        local index = slot + offset
        if index == incompleteArgument or classParameters?[slot]
        or classParameters and (parameter.variadic or arguments.variadic and index == arguments.n)
        or (incompleteArgument or classParameters) and index > arguments.n then
            goto continue
        end
        local name = parameter.generic and parameter.type or nil
        if open and index > arguments.n and not parameter.variadic and not parameter.optional
        and not signature.inferredParams?[slot] then
            if name then
                open[name] = signature.generics[name]
            elseif parameter.expression then
                local ast = assert(vm.files[self.scope.uri])
                for generic, constraint in pairs(signature.generics) do
                    if not signature.genericPacks?[generic] and ls.vm.signatureUsesGeneric(ast, parameter.expression, generic) then
                        open[generic] = constraint
                    end
                end
            end
            goto continue
        end
        if name and signature.classCall?.generics[name] and index > arguments.n
        and not arguments.variadic and not parameter.variadic then
            goto continue
        end
        local actual = ls.vm.selectPackValue(arguments, index)
        if actual == nil and parameter.optional and not parameter.variadic then
            if signature.inferredParams?[slot] then
                self.bindings[parameter.type] = { n = 1 }
            end
            goto continue
        end
        if parameter == receiver and self.receiverBindings then goto continue end
        if parameter.typeNameExpression then
            if not self:inferCompoundArgument(self.scope, parameter.typeNameExpression, actual, tableLiterals[index], nil, true) then
                return nil
            end
        elseif parameter.expression and not parameter.variadic then
            local generic, check = dependentInput(vm, signature, parameter)
            if generic and check then
                local inputs = self.dependentInputs or {}
                self.dependentInputs = inputs
                local group = inputs[generic] or {}
                inputs[generic] = group
                group[#group+1] = { expression = parameter.expression, check = check, index = index }
                goto continue
            end
            local callback = ls.vm.pendingCallback(actual)
            if callback and not self.ambiguousCallbacks?[index] then
                pending = pending or {}
                pending[#pending+1] = { node = parameter.expression, value = callback, original = actual }
            elseif not self:inferParameterExpression(parameter.expression, actual, tableLiterals[index]) then
                return nil
            end
        elseif name then
            local constraint = self.constraints[name]
            if parameter == receiver then
                actual = ls.vm.operatorOperand(vm, actual)
            end
            if parameter.variadic then
                local pack = {
                    n = math.max(arguments.variadic and 1 or 0, arguments.n - index + 1),
                    variadic = arguments.variadic,
                }
                for position = index, arguments.n do
                    local actual = arguments[position]
                    if constraint and not parameter.genericPack then
                        local compatible
                        actual, compatible = constrainedCandidate(self.vm, actual, constraint[1])
                        if compatible == nil then
                            return nil
                        end
                        if not compatible then
                            actual = constraint[1]
                        end
                    end
                    pack[position - index + 1] = actual
                end
                if arguments.variadic and index > arguments.n then
                    pack[1] = arguments[arguments.n]
                end
                if parameter.genericPack then
                    if not self:bindPack(name, pack) then
                        return nil
                    end
                else
                    self.packs[name] = pack
                end
            elseif not self:addCandidate(self.scope, name, actual) then
                return nil
            end
        end
        ::continue::
    end
    return offset, pending
end

---@async
---@param arguments VM.ValuePack
---@param tableLiterals table<integer, true?>
---@param incompleteArgument? integer 补全位置，不参与类型推断
---@param requiredInputs? integer
---@return table<string, VM.ValuePack?>? bindings
---@return table<string, VM.ValuePack?>? packs
function Inference:inferTypeArguments(arguments, tableLiterals, incompleteArgument, requiredInputs)
    local vm, signature = self.vm, self.signature
    local offset, pending = collectInputs(self, arguments, tableLiterals, incompleteArgument)
    if not offset then return nil end
    if pending and not self:inferPendingCallbacks(pending) then return nil end
    if self.dependentInputs and not self:bindDependentInputs(arguments) then return nil end
    local open = self.openGenerics
    for name in pairs(signature.generics) do
        if self.bindings[name] and self.callbackInputs[name] and self.callbackOutputs[name] then
            for slot, parameter in ipairs(signature.parameters) do
                local actual = arguments[slot + offset]
                if parameter.expression and ls.vm.isSignature(actual) then
                    self:widenCallbackInput(parameter.expression, name, actual)
                end
            end
        elseif not self.bindings[name] then
            if requiredInputs and containsGeneric(assert(vm.files[self.scope.uri]), requiredInputs, { [name] = true }) then
                return nil
            end
            local input, output = self.callbackInputs[name], self.callbackOutputs[name]
            if input and not output then
                self.bindings[name] = input
            elseif output and (not input or ls.vm.isSubtype(output:result(), input[1])) then
                self.bindings[name] = { output:result(), n = 1 }
            elseif not signature.genericDefaults?[name] and not signature.classCall?.aliases?[name]
            and not signature.classCall?.projections?[name] then
                if open?[name] then
                    self.bindings[name] = { ls.vm.createType(name), n = 1 }
                    goto continue
                end
                local constraint = not signature.classCall?.generics[name] and self.constraints[name]
                self.bindings[name] = constraint or { ls.vm.typeValue('any'), n = 1 }
            end
        end
        if open then open[name] = nil end
        ::continue::
    end
    local defaults = signature.genericDefaults
    if defaults and not annotation.applyFunctionDefaults(vm, assert(signature.uri), defaults, self.bindings, signature.outerBindings) then
        return nil
    end
    if signature.classCall and not classCall.finish(self, arguments, tableLiterals, offset, incompleteArgument) then
        return nil
    end
    return self.bindings, self.packs
end

return {
    dependentInput = dependentInput,
    collectInputs = collectInputs,
}
