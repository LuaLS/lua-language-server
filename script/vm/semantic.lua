local valueCache = require 'vm.value-cache'
local guide = require 'parser.guide'
local indexGuard = require 'vm.index-guard'
local integerCounter = require 'vm.integer-counter'
local recordDefault = require 'vm.speculative-default'
local returnFields = require 'vm.return-fields'
local classInitializer = require 'vm.class-initializer'
local classCall = require 'vm.generic-class-call'
local classExport = require 'vm.class-export'

---@alias VM.Value number|boolean|string|table
---@alias VM.ValuePack {
---    n: integer,
---    variadic?: true,
---    speculative?: true,
---    signature?: VM.Signature,
---    genericPack?: VM.ValuePack,
---    parameters?: VM.SignatureEntry[],
---    parameterUri?: Uri,
---    [integer]: VM.Value?,
---    alternatives?: VM.ValuePack[],
---}

---@class VM
local M = Class 'VM'

---@param ast LuaParser.Ast
---@param parent integer
---@return integer?
local function firstReturn(ast, parent)
    local statement = ast.first[parent]
    while statement do
        if ast.kind[statement] == 'return' then
            return statement
        end
        if ast.kind[statement] == 'do' then
            local nested = firstReturn(ast, statement)
            if nested then
                return nested
            end
        end
        statement = ast.next[statement]
    end
end

--- 求取文件主块的第一个返回值。
---@async
---@param uri Uri
---@return VM.Value? value
---@return boolean complete
function M:getMainReturn(uri)
    local ast = self.files[uri]
    if not ast then
        return nil, false
    end
    local statement = firstReturn(ast, ast.root)
    local result = statement and ast.first[statement]
    if not result then
        return nil, false
    end
    return self:evaluate(uri, result)
end

--- 记录当前求值链遇到的递归占位，供外层求值判断是否能补全结果。
---@param context? VM.Evaluation
function ls.vm.markRecursion(context)
    if context then context.recursionCount = (context.recursionCount or 0) + 1 end
end

local moduleReturnGuard = {
    __close = function (guard)
        guard.active[guard.uri] = nil
    end,
}

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param asModule boolean
---@return VM.Value?
---@return boolean
local function returnValue(context, uri, ast, node, asModule)
    if asModule and ast.kind[node] == 'read' then
        local vm = context.vm
        local graph = assert(vm:getBindings(uri))
        local name = ls.vm.sharedGlobalName(graph, ast, node)
        local target = name and vm:getSoleGlobalWrite(uri, name)
        if target and graph.classTypes[target] and not graph.declaredTypes[target]
        and graph.globalWrites[target].finish <= guide.getRange(ast, node) then
            local class = classInitializer.globalTableClass(ast, graph, target)
            if class then
                local value, ready = classCall.tableType(vm, uri, class)
                local named = ready and ls.vm.asType(value)
                if named then
                    named = classExport.global(context, uri, node, name, target, named)
                    return classExport.apply(vm, uri, node, target, named), true
                end
                return value, ready
            end
        end
    end
    local value, complete = ls.vm.evaluateNode(context, uri, node)
    if complete then value, complete = ls.vm.expandAliases(value) end
    if not complete and asModule then
        value, complete = ls.vm.partialTable(context, uri, ast, node, true)
    end
    if not complete then return nil, false end
    if asModule then
        return ls.vm.evaluateModuleValue(context, uri, ast, value, node)
    end
    return ls.vm.evaluateTableValue(context, uri, ast, value, nil, nil, node)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param statement integer
---@param single boolean
---@return VM.ValuePack?
local function fileReturnPack(context, uri, ast, statement, single)
    local values = { n = 0 }
    local node = ast.first[statement]
    while node do
        local tail = not ast.next[node]
        local kind = ast.kind[node]
        if tail and kind == 'varargs' then
            return ls.vm.appendCallTail(values, { ls.vm.typeValue('any'), n = 1, variadic = true })
        end
        if tail and ls.vm.isCall(kind) then
            local pack, complete = ls.vm.evaluateNode(context, uri, node, 0)
            if not complete or not pack then return nil end
            ---@cast pack VM.ValuePack
            return ls.vm.appendCallTail(values, pack)
        end
        local value, complete = returnValue(context, uri, ast, node, single and values.n == 0)
        if not complete then return nil end
        values.n = values.n + 1
        values[values.n] = value
        node = ast.next[node]
    end
    return ls.vm.projectPackReads(context.vm, uri, ast, ast.first[statement], 0, values)
end

--- 按主块可达的返回路径求取文件的完整返回序列。
---@async
---@param uri Uri
---@return VM.Value?
function M:getFileReturns(uri)
    self.observedModules[uri] = self.observedModules[uri] or true
    local ast = self:getCurrentSnapshot(uri)
    if not ast or ast.binary or ast.errors[1] then return nil end
    return self:withEvaluation(function (context) ---@async
        local active = context.activeModules
        if active[uri] then
            ls.vm.markRecursion(context)
            return nil
        end
        active[uri] = true
        local guard <close> = setmetatable({ active = active, uri = uri }, moduleReturnGuard)
        local flow = self:getGraph(uri)?.returnFlows[ast.root]
        if not flow then return nil end
        local result = ls.vm.createUnion()
        local single = not flow.fallsThrough and #flow.returns == 1
        for _, statement in ipairs(flow.returns) do
            local pack = fileReturnPack(context, uri, ast, statement, single)
            if not pack then return nil end
            for _, branch in ipairs(pack.alternatives or { pack }) do
                result:add(ls.vm.createTuple(branch))
            end
        end
        if flow.fallsThrough then result:add(ls.vm.createTuple { n = 0 }) end
        return result:result()
    end)
end

--- 求取当前模块快照的首返回值，保留具名字段来源。
---@async
---@param uri Uri
---@return VM.Value? value
---@return boolean complete
function M:getModuleReturn(uri)
    -- 即使暂时取不到返回值，调用方也可能缓存了回退结果。
    self.observedModules[uri] = self.observedModules[uri] or true
    local observed = valueCache.current(self).observedModules[uri]
    local ast = self:getCurrentSnapshot(uri)
    if not ast or ast.binary then
        return nil, false
    end
    if observed and observed ~= true then
        return observed, true
    end
    return self:withEvaluation(function (context) ---@async
        local active = context.activeModules
        if active[uri] then
            ls.vm.markRecursion(context)
            return nil, false
        end
        active[uri] = true
        local guard <close> = setmetatable({ active = active, uri = uri }, moduleReturnGuard)
        local flow = self:getGraph(uri)?.returnFlows[ast.root]
        if not flow or flow.fallsThrough or #flow.returns ~= 1 then
            return nil, false
        end
        local result = ast.first[flow.returns[1]]
        if not result then
            return nil, false
        end
        return returnValue(context, uri, ast, result, true)
    end)
end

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
            if ls.vm.isSpeculative(input) and not ls.vm.isNilMember(input) then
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
                value = constraint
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
                        if not rawequal(result, input) then value = result end
                    elseif not fact.nonNilOnly and hasDeclaredInput(vm, uri, graph, nodeId) then
                        return ls.vm.typeValue('never')
                    end
                end
            end
        end
        ::continue::
    end
    return value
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
        local callback = read.callback
        if callback and ls.vm.isDeferredCallback(vm, uri, callback) then callback = nil end
        local guarded = callback and not callback.write
        local stored, truthy
        if not guarded then
            stored, truthy = nonNilWrite(vm, uri, read)
            if not stored and callback?.write then stored = nonNilWrite(vm, uri, callback.write) end
        end
        if stored and not graph.definitions[nodeId] then
            local _, _, direction = ls.vm.getFieldExpectedValue(vm, uri, nodeId)
            stored = direction ~= 'set' and direction ~= 'readonly'
        end
        if guarded or stored then
            local present, matches
            if truthy then
                present, matches = ls.vm.filterTruth(value, true)
            else
                present, matches = ls.vm.filterNil(value, false)
            end
            if matches then narrowed = present end
        end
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

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param functionNode integer
---@return VM.Value? value
---@return boolean complete
local function evaluateNamedVariadicValue(context, uri, ast, graph, functionNode)
    local signature, complete = ls.vm.evaluateFunction(
        context.vm, uri, ast, graph, functionNode
    )
    if not complete then
        return nil, false
    end
    if not signature then
        return nil, false
    end
    local fixedCount = ls.vm.fixedParameterCount(ast, functionNode)
    ---@param member VM.Signature
    ---@return VM.Value
    local function makePack(member)
        local fixedParameters = fixedCount
        if ls.vm.hasExplicitReceiver(ast, member) and ls.vm.isMethodSignature(context.vm, member) then
            fixedParameters = fixedParameters + 1
        end
        local integer = assert(ls.vm.typeValue('integer'))
        local indexers = {}
        local variadic = member.variadic
        local variadicValue = member.variadicValue
        if variadicValue == nil then
            variadicValue = ls.vm.typeValue(member.variadicType or 'any')
        end
        for index = fixedParameters + 1, #member.parameters do
            local entry = member.parameters[index]
            if entry.variadic or entry.spread or entry.genericPack then
                variadic = true
            else
                local value = entry.value
                if value == nil and entry.type ~= 'nil' then
                    value = ls.vm.typeValue(entry.type)
                end
                if entry.optional then
                    local values = ls.vm.createUnion()
                    values:add(value)
                    values:add(nil)
                    value = values:result()
                end
                indexers[#indexers+1] = {
                    key = index - fixedParameters,
                    value = value,
                }
            end
        end
        if variadic then
            indexers[#indexers+1] = {
                key = integer,
                value = variadicValue,
            }
        end
        local pack = #indexers > 0
            and ls.vm.createMultiIndexTable(indexers)
            or ls.vm.createType('table')
        local count = math.max(0, #member.parameters - fixedParameters)
        local countValue = integer
        if not variadic then
            local minimum = count
            for index = #member.parameters, fixedParameters + 1, -1 do
                if not member.parameters[index].optional then
                    break
                end
                minimum = minimum - 1
            end
            if minimum == count then
                countValue = count
            else
                local counts = ls.vm.createUnion()
                for value = minimum, count do
                    counts:add(value)
                end
                countValue = assert(counts:result())
            end
        end
        pack.fields = {
            { name = 'n', value = countValue },
        }
        return pack
    end
    if ls.vm.isOverloadSet(signature) then
        local packs = ls.vm.createUnion()
        for _, member in ipairs(signature.signatures) do
            packs:add(makePack(member))
        end
        return packs:result(), true
    end
    return makePack(signature), true
end

--- 求值一条可达局部赋值来源。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param graph VM.Graph
---@param source integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateLocalSource(context, uri, graph, source)
    local slot = graph.declaredReturnSlots[source]
    if slot then
        return ls.vm.evaluateNode(context, uri, slot.call, slot.index)
    end
    local initializer = graph.declaredInitializers[source]
    if initializer ~= nil then
        return ls.vm.evaluateNode(context, uri, initializer or nil)
    end
    return nil, true
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param graph VM.Graph
---@param sources integer[]
---@param declaration integer
---@param declared? VM.Value
---@return VM.Value?
local function narrowDefaultAssignment(context, uri, graph, sources, declaration, declared)
    if sources[1] == declaration or graph.castTargets[declaration] then
        return declared
    end
    local nonNil, hasValue, hasNil, complete = ls.vm.splitNil(declared)
    if not complete or not hasValue or not hasNil then
        return declared
    end
    local ast = assert(context.vm.files[uri])
    for _, source in ipairs(sources) do
        local assigned = graph.declaredInitializers[source]
        if source == declaration or type(assigned) ~= 'number' then
            return declared
        end
        while ast.kind[assigned] == 'paren' do
            assigned = ast.first[assigned]
        end
        if ast.kind[assigned] ~= 'binary' or ast.data[assigned] ~= 'or' then
            return declared
        end
        local left = ast.first[assigned]
        local fallback = ast.next[left]
        while ast.kind[left] == 'paren' do
            left = ast.first[left]
        end
        if graph.definitions[left] ~= declaration then
            return declared
        end
        local value, resolved = ls.vm.evaluateNode(context, uri, fallback)
        if not resolved then
            return declared
        end
        local _, valueExists, valueMayBeNil, valueComplete = ls.vm.splitNil(value)
        if not valueComplete or not valueExists or valueMayBeNil or not ls.vm.isSubtype(value, nonNil) then
            return declared
        end
    end
    return nonNil
end

---@param value? VM.Value
---@return boolean
local function openAssignment(value)
    local kind = ls.vm.asType(value)?.type
    return kind == 'any' or kind == 'unknown'
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param graph VM.Graph
---@param sources integer[]
---@param declaration integer
---@param declared? VM.Value
---@param facts? table<integer, integer>
---@return VM.Value?
local function narrowReassignment(context, uri, graph, sources, declaration, declared, facts)
    if graph.castTargets[declaration] or graph.capturedWrites[declaration] then
        return declared
    end
    local kind = ls.vm.asType(declared)?.type
    local retained = sources[1] == declaration
    local initial
    if retained then
        local fact = facts?[declaration]
        if not fact then return declared end
        local value, matches = ls.vm.filterSourceValue(declared, fact)
        if not matches or rawequal(value, declared) then return declared end
        initial = value
    elseif not ls.vm.asUnion(declared) and kind ~= 'any' and kind ~= 'unknown' and kind ~= 'number' then
        return declared
    end
    local merged = #sources > 1 and ls.vm.createUnion() or nil
    if retained and merged then merged:add(initial) end
    for index = retained and 2 or 1, #sources do
        local source = sources[index]
        local value, complete = ls.vm.evaluateLocalSource(context, uri, graph, source)
        if not complete or value == nil and kind == 'any' then return declared end
        local union = ls.vm.asUnion(value)
        if union then
            for _, member in union:each() do
                if openAssignment(member) then return declared end
            end
        elseif openAssignment(value) then
            return declared
        end
        if not ls.vm.isSubtype(value, declared) then return declared end
        local fact = facts?[source]
        if fact then
            local narrowed, matches = ls.vm.filterSourceValue(value, fact)
            if matches == nil then return declared end
            if not matches then goto continue end
            value = narrowed
        end
        if not merged then return value end
        local members = retained and ls.vm.asUnion(value)
        if members then
            for _, member in members:each() do
                if not ls.vm.isSubtype(member, initial) then merged:add(member) end
            end
        elseif not retained or not ls.vm.isSubtype(value, initial) then
            merged:add(value)
        end
        ::continue::
    end
    if not merged or merged.n == 0 then return declared end
    return merged:result()
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param graph VM.Graph
---@param read integer
---@param declaration integer
---@param declared? VM.Value
---@return VM.Value?
local function narrowDeclaredLocalAtRead(context, uri, graph, read, declaration, declared)
    local comparisons = graph.flowReads[read]?.initialCallComparisons
    local sources = graph.valueReads[read]
    if not sources or #sources == 0 then
        return declared
    end
    declared = ls.vm.confirmNilWrites(context, uri, graph, read, declaration, declared, sources)
    if not comparisons then
        local default = narrowDefaultAssignment(context, uri, graph, sources, declaration, declared)
        if graph.localWriteTargets[read] or not rawequal(default, declared) then return default end
        return narrowReassignment(context, uri, graph, sources, declaration, declared, graph.flowReads[read]?.sourceFacts)
    end
    local initial = narrowCallComparisons(context.vm, uri, graph, read, declared, comparisons)
    if rawequal(initial, declared) then
        return declared
    end
    local merged = ls.vm.createUnion()
    merged:add(initial)
    for _, source in ipairs(sources) do
        if source ~= declaration then
            local value, complete = ls.vm.evaluateLocalSource(context, uri, graph, source)
            if not complete or not ls.vm.isSubtype(value, declared) then
                return declared
            end
            merged:add(value)
        end
    end
    return merged:result()
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param group integer[]
---@param bindings? table<string, VM.ValuePack?>
---@return VM.OverloadSet?
---@return boolean
local function evaluateMetaOverloads(vm, uri, ast, graph, group, bindings)
    local signatures = {}
    for _, fn in ipairs(group) do
        local value, complete = ls.vm.evaluateFunction(vm, uri, ast, graph, fn, bindings)
        if not complete or not value then return nil, false end
        if ls.vm.isOverloadSet(value) then
            for _, member in ipairs(value.signatures) do
                signatures[#signatures+1] = member
            end
        else
            signatures[#signatures+1] = value
        end
    end
    return ls.vm.createOverloadSet(signatures), true
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param declared? integer
---@return VM.Value?
---@return boolean
local function bindingType(vm, uri, ast, graph, node, declared)
    if declared and ast.kind[node] ~= 'cat-entry-name' then
        return ls.vm.evaluateType(vm, uri, declared)
    end
    return ls.vm.evaluateParameter(vm, uri, ast, graph, node)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@param fieldKey? string
---@return VM.Value? value
---@return boolean complete
---@return boolean? skipNarrowing
local function evaluateInitializer(context, uri, nodeId, fieldKey)
    local vm = context.vm
    local ast = assert(vm.files[uri])
    local kind = ast.kind[nodeId]
    if kind == 'table' then
        return ls.vm.evaluateTable(context, uri, ast, nodeId)
    end
    if kind == 'function' then
        -- 声明签名只用词法绑定。只有缺少返回注解且可推断时才需要函数体的控制流。
        local graph = assert(vm:getBindings(uri))
        local group = graph.metaOverloads?[nodeId]
        if group then
            if group[1] ~= nodeId then return ls.vm.evaluateNode(context, uri, group[1]) end
            return evaluateMetaOverloads(vm, uri, ast, graph, group)
        end
        local signature, complete = ls.vm.evaluateFunction(vm, uri, ast, graph, nodeId)
        if complete and signature and not ls.vm.isOverloadSet(signature) then
            if signature.canInferReturns and ast.kind[graph.signatures[nodeId]] ~= 'cat-reference' then
                ls.vm.inferFunctionReturns(context, uri, ast, assert(vm:getGraph(uri)), nodeId, signature)
            end
        end
        return signature, complete
    end
    -- 调用节点本身没有词法声明，由被调函数和实参按需请求各自的流分析。
    if ls.vm.isCall(kind) then
        return ls.vm.evaluateCall(context, uri, ast, nodeId)
    end
    if kind == 'read' and not vm.graphs[uri]?.flowReady then
        local bindings = assert(vm:getBindings(uri))
        local name = ls.vm.sharedGlobalName(bindings, ast, nodeId)
        if name and not bindings.environmentBindings[nodeId] and not bindings.globalGuardNames[name]
        and not next(bindings.implicitEnvironmentWrites) and not bindings.environmentCastNames[name] then
            local value, complete = ls.vm.evaluateEnvironmentField(context, uri, nodeId, name, nil, fieldKey)
            return value, complete, true
        end
    end
    local graph = assert(vm:getGraph(uri))
    local declaration = graph.definitions[nodeId]
    local annotation = declaration and graph.declaredTypes[declaration]
    if declaration and declaration == ast.environment and graph.valueReads[nodeId] ~= nil then
        annotation = nil
    end
    local slot = declaration and graph.parameters[declaration]
    local assigned = slot and graph.valueReads[nodeId] and graph.reassignedLocals[declaration]
                 and not graph.signatures[slot.functionNode]
    local method = graph.implicitMethodReads[nodeId]
    if declaration and method then
        if not graph.classTypes[declaration]
        and (ast.kind[declaration] == 'field' or annotation or ast.kind[graph.declaredInitializers[declaration]] == 'field') then
            local receiver = ls.vm.contextParameter(vm, uri, ast, graph, method, 0)
            if receiver ~= nil then
                return narrowDeclaredLocalAtRead(context, uri, graph, nodeId, declaration, receiver), true
            end
        end
        local receiver = graph.methodSignatures[method]
        if receiver and graph.definitions[receiver] == declaration
        and (graph.reassignedLocals[declaration] or graph.flowReads[receiver] or graph.castReads[receiver] or graph.typeReads[receiver]) then
            return ls.vm.evaluateNode(context, uri, receiver)
        end
    end
    if declaration and (annotation or slot and not assigned) then
        local declared, complete = bindingType(vm, uri, ast, graph, declaration, annotation)
        if not complete then
            return declared, complete
        end
        return narrowDeclaredLocalAtRead(context, uri, graph, nodeId, declaration, declared), true
    end
    if declaration and graph.loopVariables[declaration] then
        return ls.vm.evaluateLoopVariable(context, uri, ast, graph, declaration)
    end
    local variadicFunction = declaration and graph.namedVarargParameters[declaration]
    if variadicFunction then
        return evaluateNamedVariadicValue(context, uri, ast, graph, variadicFunction)
    end
    local sources = graph.definitions[nodeId] and graph.valueReads[nodeId]
    if sources == false then
        return ls.vm.typeValue('any'), true
    end
    if not sources and declaration and graph.implicitMethodReads[nodeId] then
        if ast.kind[declaration] == 'read' then
            local source, class = vm:getClassTypeDeclaration(uri, declaration)
            if source and class then
                return ls.vm.evaluateType(vm, source, class)
            end
            return ls.vm.evaluateNode(context, uri, declaration)
        end
        if ast.kind[declaration] == 'field' then
            return ls.vm.evaluateNode(context, uri, declaration)
        end
    end
    if sources then
        if declaration and not slot and not graph.assumedReads?[nodeId]
        and integerCounter(ast, graph, declaration, sources) then
            return ls.vm.typeValue('integer'), true
        end
        local members = ls.vm.createUnion()
        local sourceFacts = graph.flowReads[nodeId]?.sourceFacts
        for _, source in ipairs(sources) do
            local value, complete
            if slot and source == declaration then
                value, complete = ls.vm.evaluateParameter(vm, uri, ast, graph, source)
            else
                value, complete = ls.vm.evaluateLocalSource(context, uri, graph, source)
            end
            if not complete then
                return nil, false
            end
            local fact = sourceFacts?[source]
            if fact then
                local narrowed, matches = ls.vm.filterSourceValue(value, fact)
                if matches == nil then return nil, false end
                if not matches then goto continue end
                value = narrowed
            end
            members:add(value)
            ::continue::
        end
        if graph.assumedReads?[nodeId] then
            members:add(ls.vm.speculate(nil))
        end
        return members:result(), true
    end
    local slot = graph.returnSlots[nodeId]
    if not slot and declaration then
        slot = graph.declaredReturnSlots[declaration]
    end
    if slot then
        return ls.vm.evaluateNode(context, uri, slot.call, slot.index)
    end
    local initializer = graph.initializers[nodeId]
    if initializer == nil and declaration then
        initializer = graph.declaredInitializers[declaration]
    end
    local environment = graph.environments[nodeId]
    local implicitSources = graph.implicitEnvironmentReads[nodeId]
    if implicitSources == false then
        return nil, false
    end
    if implicitSources then
        local base, complete = ls.vm.evaluateImplicitEnvironment(context, uri, nodeId)
        if not complete then
            return nil, false
        end
        local name = ast.data[nodeId]
        if name == '_ENV' then
            return base, true
        end
        if #implicitSources == 1 and implicitSources[1] ~= 0 then
            local annotation = graph.declaredTypes[implicitSources[1]] or graph.classTypes[implicitSources[1]]
            if annotation then
                local declared, resolved = ls.vm.evaluateType(vm, uri, annotation)
                if resolved then
                    local value, fieldComplete, status = ls.vm.evaluateTypeField(vm, declared, name, uri)
                    if status == 'found' then
                        return value, fieldComplete
                    end
                end
            end
        end
        if ls.vm.asUnion(base) then
            local values = ls.vm.createUnion()
            for _, source in ipairs(implicitSources) do
                local member, complete
                if source == 0 then
                    member, complete = vm.environment, true
                else
                    local slot = graph.declaredReturnSlots[source]
                    local initializer = graph.declaredInitializers[source]
                    if slot then
                        member, complete = ls.vm.evaluateNode(context, uri, slot.call, slot.index)
                    elseif initializer then
                        member, complete = ls.vm.evaluateNode(context, uri, initializer)
                    else
                        member, complete = nil, true
                    end
                end
                if not complete or type(member) ~= 'table' then
                    return nil, false
                end
                local value, resolved
                local annotation = source ~= 0 and (graph.declaredTypes[source] or graph.classTypes[source])
                if annotation then
                    local declared
                    declared, resolved = ls.vm.evaluateType(vm, uri, annotation)
                    if resolved then
                        local status
                        value, resolved, status = ls.vm.evaluateTypeField(vm, declared, name, uri)
                        if status ~= 'found' then
                            resolved = nil
                        end
                    end
                end
                if resolved == nil then
                    if member == vm.environment then
                        value, resolved = ls.vm.evaluateEnvironmentField(context, uri, nodeId, name, nil, fieldKey)
                        if resolved then
                            value, resolved = ls.vm.applyEnvironmentCasts(context, uri, ast, nodeId, value)
                        end
                    elseif getmetatable(member) == nil then
                        value, resolved = ls.vm.evaluateEnvironmentMember(context, uri, ast, nodeId, member)
                    else
                        return nil, false
                    end
                end
                if not resolved then
                    return nil, false
                end
                values:add(value)
            end
            return values:result(), true
        end
        if base == vm.environment then
            local value, resolved = ls.vm.evaluateEnvironmentField(context, uri, nodeId, name, nil, fieldKey)
            if not resolved then
                return nil, false
            end
            return ls.vm.applyEnvironmentCasts(context, uri, ast, nodeId, value)
        end
        if type(base) == 'table' then
            local value, resolved = ls.vm.evaluateEnvironmentMember(context, uri, ast, nodeId, base)
            return value, resolved
        end
        return nil, false
    end
    if environment == true then
        local name = ast.data[nodeId]
        if name == '_ENV' then
            return vm.environment, true
        end
        local value, complete = ls.vm.evaluateEnvironmentField(context, uri, nodeId, name, nil, fieldKey)
        if not complete then
            return nil, false
        end
        return ls.vm.applyEnvironmentCasts(context, uri, ast, nodeId, value)
    end
    if environment == false then
        return nil, false
    end
    if type(environment) == 'number' then
        local base, complete
        local sources = graph.environmentBindings[nodeId] and graph.valueReads[nodeId]
        if sources == false then
            return nil, false
        elseif sources then
            local members = ls.vm.createUnion()
            for _, source in ipairs(sources) do
                local initializer = graph.declaredInitializers[source]
                if type(initializer) ~= 'number' then
                    return nil, false
                end
                local value, resolved = ls.vm.evaluateNode(context, uri, initializer)
                if not resolved then
                    return nil, false
                end
                members:add(value)
            end
            base, complete = members:result(), true
        else
            base, complete = ls.vm.evaluateNode(context, uri, environment)
        end
        local name = ast.data[nodeId]
        if name == '_ENV' then
            return base, complete
        end
        if not complete or type(base) ~= 'table' then
            return nil, false
        end
        local environments = ls.vm.asUnion(base)
        if environments then
            local values = ls.vm.createUnion()
            for _, member in environments:each() do
                if type(member) ~= 'table' then
                    return nil, false
                end
                if member == vm.environment then
                    local value, resolved = ls.vm.evaluateEnvironmentField(context, uri, nodeId, name, nil, fieldKey)
                    if not resolved then
                        return nil, false
                    end
                    values:add(value)
                elseif getmetatable(member) == nil then
                    local value, resolved = ls.vm.evaluateEnvironmentMember(context, uri, ast, nodeId, member)
                    if not resolved then
                        return nil, false
                    end
                    values:add(value)
                else
                    return nil, false
                end
            end
            return values:result(), true
        end
        if base == vm.environment then
            local value, resolved = ls.vm.evaluateEnvironmentField(context, uri, nodeId, name, nil, fieldKey)
            if not resolved then
                return nil, false
            end
            return ls.vm.applyEnvironmentCasts(context, uri, ast, nodeId, value)
        end
        local binding = graph.environmentBindings[nodeId]
        local annotation = binding and graph.declaredTypes[binding]
        if annotation then
            local declared, resolved
            if binding == ast.environment then
                declared, resolved = base, complete
            else
                declared, resolved = ls.vm.evaluateType(vm, uri, annotation)
            end
            if resolved then
                local value, fieldComplete, status = ls.vm.evaluateTypeField(vm, declared, name, uri)
                if status == 'found' then
                    return value, fieldComplete
                end
            end
        end
        local value, resolved = ls.vm.evaluateEnvironmentMember(context, uri, ast, nodeId, base)
        return value, resolved
    end
    if initializer == false then
        return nil, false
    end
    if not initializer then
        return nil, true
    end
    return ls.vm.evaluateNode(context, uri, initializer)
end

local function arrayBase(value)
    if getmetatable(value) == nil then return value end
    local union = ls.vm.asUnion(value)
    if not union then return nil end
    local base
    for _, member in union:each() do
        if type(member) ~= 'table' or getmetatable(member) ~= nil then return nil end
        if not base or not next(base) then
            base = member
        elseif next(member) and base ~= member then
            return nil
        end
    end
    return base
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@param fieldKey? string
---@return VM.Value?
---@return boolean
---@return boolean?
local function evaluateWrittenRecord(context, uri, nodeId, fieldKey)
    local value, complete, skip = evaluateInitializer(context, uri, nodeId, fieldKey)
    local vm = context.vm
    local graph = vm.graphs[uri]
    if complete and not skip and type(value) == 'table'
    and graph?.arrayPlans?[graph?.definitions[nodeId] or nodeId] then
        local base = arrayBase(value)
        if base then
            local array = ls.vm.arrayAtRead(context, uri, graph, nodeId, base)
            if array then return array, true end
        end
    end
    if complete and not skip and graph and type(value) == 'table' then
        local record = ls.vm.asType(value)
        if record and (graph.callWrites and graph.fieldReadWrites[nodeId]
        or graph.fieldWrites[1] and record.aliases and record.arguments) then
            return ls.vm.recordAfterCallWrites(context, uri, assert(vm.files[uri]), graph, nodeId, record)
        end
    end
    return value, complete, skip
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@param fieldKey? string
---@return VM.Value?
---@return boolean
local function evaluateRead(context, uri, nodeId, fieldKey)
    local recursion = context.recursionCount
    local value, complete, skip = evaluateWrittenRecord(context, uri, nodeId, fieldKey)
    local vm = context.vm
    local graph = vm.graphs[uri]
    if not skip and graph?.classTypes[graph.definitions[nodeId]] then
        local class, initializer = classInitializer.stableLocalClass(assert(vm.files[uri]), graph, nodeId)
        if class and ls.vm.isCall(initializer) then
            value, complete = classInitializer.factoryValue(vm, uri, class, value, complete)
        end
    end
    if not complete then
        local binding = graph?.definitions[nodeId]
        if not context.diagnostic and not skip and graph and binding and value == nil and recursion == context.recursionCount then
            local hint = ls.vm.speculateLocalReceiver(vm, uri, graph, binding)
            if hint and recursion == context.recursionCount then
                return narrowRead(vm, uri, graph, nodeId, hint)
            end
        end
        return value, false
    end
    if graph?.implicitMethodReads[nodeId] then
        local class = ls.vm.asType(value)
        if class then value = ls.vm.instanceView(class) end
    end
    if skip then return value, true end
    graph = assert(vm:getGraph(uri))
    local narrowed, ready = narrowRead(vm, uri, graph, nodeId, value)
    local binding = graph.definitions[nodeId]
    if not context.diagnostic and ready and binding and type(narrowed) == 'table' then
        narrowed = ls.vm.speculateLocalReceiver(vm, uri, graph, binding, narrowed)
    end
    return narrowed, ready
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@return VM.Value?
---@return boolean
local function evaluateFieldRead(context, uri, ast, nodeId)
    local recursion = context.recursionCount
    local value, complete, status, skip = ls.vm.evaluateField(context, uri, ast, nodeId)
    if skip then return value, complete end
    local vm = context.vm
    if not complete then
        if not context.diagnostic and value == nil and ast.kind[nodeId] == 'field' and recursion == context.recursionCount then
            local receiver = ast.first[nodeId]
            if status == 'found' or status == 'unknown' and ast.kind[ast.next[receiver]] == 'read' then
                local graph = assert(vm:getGraph(uri))
                local hint
                if status == 'unknown' then
                    hint = recordDefault.infer(context, uri, ast, graph, nodeId)
                elseif graph.implicitMethodReads[receiver] then
                    hint = ls.vm.speculateInstanceField(vm, uri, ast, graph, nodeId)
                end
                if hint and recursion == context.recursionCount then
                    return narrowRead(vm, uri, graph, nodeId, hint)
                end
            end
        end
        return value, false
    end
    local graph = assert(vm:getGraph(uri))
    local narrowed, ready = narrowRead(vm, uri, graph, nodeId, value)
    if not context.diagnostic and ready and type(narrowed) == 'table' and ast.kind[nodeId] == 'field'
    and graph.implicitMethodReads[ast.first[nodeId]] then
        narrowed = ls.vm.speculateInstanceField(vm, uri, ast, graph, nodeId, narrowed)
    end
    return narrowed, ready
end

--- 在当前上下文中求指定节点的值，可选取指定返回槽位。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId? integer
---@param returnIndex? integer
---@param fieldKey? string 共享全局表只需读取的字段，不缓存为完整接收者
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateNode(context, uri, nodeId, returnIndex, fieldKey)
    local self = context.vm
    local ast = self.files[uri]
    if not ast or not nodeId then
        return nil, false
    end
    local kind = ast.kind[nodeId]
    if kind == 'environment-type' then
        return ls.vm.evaluateType(self, uri, nodeId)
    end
    if kind == 'unpack-source' then
        return ls.vm.evaluateNode(context, uri, ast.data[nodeId], 1, fieldKey)
    end
    local store = context.cache
    local cache = context.fieldQuery?.values or store.values
    if ls.vm.isCall(kind) and returnIndex ~= 0 then
        local results, complete = ls.vm.evaluateNode(context, uri, nodeId, 0)
        if not complete or type(results) ~= 'table' then
            return nil, false
        end
        return ls.vm.selectPackValue(results, returnIndex or 1), true
    end
    if kind == 'varargs' then
        return ls.vm.evaluateVarargs(
            context, uri, ast, nodeId,
            returnIndex ~= 0 and returnIndex or nil
        )
    end
    if kind == 'annotated-expression' then
        local expression = ast.first[nodeId]
        local annotation = ast.next[expression]
        if ast.kind[annotation] ~= 'cat-as' then
            return nil, false
        end
        return ls.vm.evaluateType(self, uri, ast.first[annotation])
    end
    if kind == 'paren' or kind == 'unary' or kind == 'binary' or kind == 'ternary' or kind == 'assignment-operator' then
        return ls.vm.evaluateOperation(context, uri, ast, nodeId, kind)
    end
    if kind == 'field' or kind == 'method' or kind == 'safe-field' or kind == 'safe-method' then
        local cached = cache[uri]?[nodeId]
        if cached ~= nil then
            return cached, true
        end
        local active = context.active[uri] or {}
        if active[nodeId] then
            ls.vm.markRecursion(context)
            return nil, false
        end
        context.active[uri] = active
        active[nodeId] = true
        local deferred = context.deferredWriteCount
        local ok, value, complete = pcall(evaluateFieldRead, context, uri, ast, nodeId)
        active[nodeId] = nil
        if not ok then
            error(value, 0)
        end
        local projection = context.fieldProjection
        if complete and value ~= nil and deferred == context.deferredWriteCount
        and not (projection and projection.uri == uri and projection.receivers?[nodeId]) then
            local values = cache[uri] or {}
            values[nodeId] = value
            cache[uri] = values
        end
        return value, complete
    end
    if kind == 'imaginary' then
        local value = ls.vm.createType('imaginary')
        value.real = 0
        value.imag = ast.data[nodeId]
        return value, true
    end
    if kind == 'integer' and ast.numberSuffixes[nodeId] then
        return ls.vm.typeValue('cdata'), true
    end
    if kind == 'integer' or kind == 'float' or kind == 'boolean' or kind == 'nil' or kind == 'string' then
        return ast.data[nodeId], true
    end
    if kind ~= 'read' and not ls.vm.isCall(kind) and kind ~= 'table' and kind ~= 'function' then
        return nil, false
    end
    local values = cache[uri]
    local cached = values?[nodeId]
    if kind == 'function' and context.fieldQuery and cached == nil then
        local signature = store.values[uri]?[nodeId]
        if ls.vm.isSignature(signature) and not signature.canInferReturns then
            return signature, true
        end
    end
    if cached ~= nil and not (fieldKey and ls.vm.asType(cached)?.classes) then
        return cached, true
    end
    local active = context.active[uri] or {}
    if active[nodeId] then
        ls.vm.markRecursion(context)
        return nil, false
    end
    context.active[uri] = active
    active[nodeId] = true
    local deferred = context.deferredWriteCount
    local evaluate = kind == 'read' and evaluateRead or evaluateInitializer
    local ok, value, complete = pcall(evaluate, context, uri, nodeId, fieldKey)
    active[nodeId] = nil
    if not ok then
        error(value, 0)
    end
    if complete and value ~= nil and not fieldKey and deferred == context.deferredWriteCount then
        values = cache[uri] or {}
        values[nodeId] = value
        cache[uri] = values
    end
    return value, complete
end

--- 对快照节点求值，并区分结果为 nil 与未能完成求值。
---@async
---@param uri Uri
---@param nodeId? integer
---@return VM.Value? value
---@return boolean complete
function M:evaluate(uri, nodeId)
    return self:withEvaluation(ls.vm.evaluateNode, uri, nodeId)
end

--- 展示节点读点可确定的值及表字段。
---@async
---@param uri Uri
---@param nodeId integer
---@param singleQuoted? boolean
---@return string? view
---@return boolean complete
function M:viewValue(uri, nodeId, singleQuoted)
    return self:withEvaluation(function (context) ---@async
        local ast = self.files[uri]
        if not ast or not ast.kind[nodeId] then
            return nil, false
        end
        local value, complete = ls.vm.evaluateNode(context, uri, nodeId)
        if not complete then
            return nil, false
        end
        value, complete = ls.vm.evaluateTableValue(context, uri, ast, value, nil, nil, nodeId)
        if not complete then
            return nil, false
        end
        return ls.vm.viewValue(value, singleQuoted, true), true
    end)
end

--- 对调用节点的全部返回值求值。
---@async
---@param uri Uri
---@param nodeId integer
---@return VM.ValuePack? pack
---@return boolean complete
function M:evaluateReturns(uri, nodeId)
    return self:withEvaluation(function (context) ---@async
        return ls.vm.evaluateNode(context, uri, nodeId, 0)
    end)
end

--- 对声明节点（局部名、形参、循环变量）求值。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
local function declarationValue(context, uri, nodeId)
    local vm = context.vm
    local ast = assert(vm.files[uri])
    local graph = assert(vm:getBindings(uri))
    local declared = graph.declaredTypes[nodeId]
    if declared or graph.parameters[nodeId] then
        return bindingType(vm, uri, ast, graph, nodeId, declared)
    end
    if graph.loopVariables[nodeId] then
        return ls.vm.evaluateLoopVariable(context, uri, ast, graph, nodeId)
    end
    local variadicFunction = graph.varargParameters?[nodeId]
    if variadicFunction then
        return ls.vm.evaluateVariadicValue(vm, uri, ast, graph, variadicFunction)
    end
    local write = graph.globalWrites?[nodeId]
    if write then
        if write.initializer == true then
            return nil, true
        end
        if type(write.initializer) ~= 'number' then
            return nil, false
        end
        local initializer = write.initializer
        return ls.vm.evaluateNode(context, uri, initializer, write.returnIndex)
    end
    local slot = graph.declaredReturnSlots[nodeId]
    if slot then
        return ls.vm.evaluateNode(context, uri, slot.call, slot.index)
    end
    local initializer = graph.initializers[nodeId]
    if initializer == nil then
        initializer = graph.declaredInitializers[nodeId]
    end
    if initializer == false then
        return nil, false
    end
    if not initializer then
        return nil, true
    end
    return ls.vm.evaluateNode(context, uri, initializer)
end

--- 求声明处的值，保留稳定局部变量从方法调用得到的推测。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@return VM.Value?
---@return boolean
function ls.vm.evaluateDeclaration(context, uri, nodeId)
    local recursion = context.recursionCount
    local value, complete = declarationValue(context, uri, nodeId)
    if context.diagnostic then return value, complete end
    if complete and type(value) == 'table'
    or not complete and value == nil and recursion == context.recursionCount then
        local graph = assert(context.vm:getBindings(uri))
        if graph.localOwners[nodeId] then
            local hint = ls.vm.speculateLocalReceiver(context.vm, uri, graph, nodeId, value)
            if complete or hint and recursion == context.recursionCount then return hint, true end
        end
    end
    return value, complete
end

--- 对声明节点求值，并区分结果为 nil 与未能完成求值。
---@async
---@param uri Uri
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
function M:evaluateDeclaration(uri, nodeId)
    return self:withEvaluation(ls.vm.evaluateDeclaration, uri, nodeId)
end

--- 求字段写入目标写入的值。
---@async
---@param uri Uri
---@param nodeId integer
---@param bindings? table<string, VM.ValuePack?>
---@return VM.Value? value
---@return boolean complete
function M:evaluateFieldWrite(uri, nodeId, bindings)
    local graph = self:getBindings(uri)
    local write = graph?.fieldWritesByNode?[nodeId] or graph?.globalFieldWritesByNode?[nodeId]
    if not write then
        return nil, false
    end
    if write.initializer == true then
        return nil, true
    end
    local initializer = write.initializer
    if type(initializer) ~= 'number' then
        return nil, false
    end
    return self:withEvaluation(function (context) ---@async
        local active = context.active[uri] or {}
        if active[nodeId] then
            ls.vm.markRecursion(context)
            return nil, false
        end
        context.active[uri] = active
        active[nodeId] = true
        local ast = self.files[uri]
        local ok, value, complete
        if bindings and graph and ast and ast.kind[initializer] == 'function' then
            local group = graph.metaOverloads?[initializer]
            if group then
                ok, value, complete = pcall(evaluateMetaOverloads, self, uri, ast, graph, group, bindings)
            else
                ok, value, complete = pcall(ls.vm.evaluateFunction, self, uri, ast, graph, initializer, bindings)
            end
        else
            ok, value, complete = pcall(ls.vm.evaluateNode, context, uri, initializer, write.returnIndex)
        end
        active[nodeId] = nil
        if not ok then
            error(value, 0)
        end
        return value, complete
    end)
end
