local callArguments = require 'vm.call-arguments'
local classTable = require 'vm.class-table'
local returnedTable = require 'vm.returned-table'
local speculativeFactory = require 'vm.speculative-factory'
local receiverHint = require 'vm.speculative-receiver'
local signatureInfo = require 'vm.signature'
local signatureKind = signatureInfo.signatureKind
local unwrapSignatureType = signatureInfo.unwrapSignatureType
local containsGeneric = signatureInfo.containsGeneric
local unknownReturnSlots = signatureInfo.unknownReturnSlots
local parameterInput = require 'vm.signature-declaration'.parameterInput

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param value? VM.Value
---@return VM.Value?
---@return boolean
local function tupleArgument(context, uri, ast, node, value)
    local union = ls.vm.asUnion(value)
    if union then
        local result
        for index, member in union:each() do
            local current, complete = tupleArgument(context, uri, ast, node, member)
            if not complete then return nil, false end
            if not result and current ~= member then
                result = ls.vm.createUnion()
                for i = 1, index - 1 do result:add(union[i]) end
            end
            if result then result:add(current) end
        end
        if not result then return value, true end
        return result:result(), true
    end
    local source = ls.vm.asType(value)
    if not source or not source.tuple then return value, true end
    local tuple = ls.vm.sequenceAtRead(context, uri, ast, node, source.tuple)
    if not tuple then return nil, false end
    if tuple == source.tuple then return value, true end
    local copy = ls.util.tableMerge(ls.vm.createType('table'), source)
    copy.tuple = tuple
    return copy, true
end

--- 在类型表达式中使用实参表的结构类型，并保留外层泛型。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param inference VM.SignatureInference
---@param bindings table<string, VM.ValuePack?>
---@param call VM.CallArguments
---@param spread? boolean
---@return table<string, VM.ValuePack?>?
local function expressionBindings(context, uri, ast, inference, bindings, call, spread)
    local signature = inference.signature
    local result = {}
    for name, binding in pairs(signature.outerBindings or {}) do
        result[name] = binding
    end
    local seen = {}
    for name, binding in pairs(bindings) do
        local value, complete = ls.vm.evaluateIndexedArgument(
            context, uri, ast, binding[1], call.tableValueNodes, seen
        )
        if not complete then
            local actual = binding[1]
            local point = call.tableValueNodes?[actual]
            if point and type(actual) == 'table' and not getmetatable(actual) and not ls.vm.asType(actual) then
                local keys = inference:argumentIndexKeys(name, bindings)
                if keys then
                    seen = {}
                    value, complete = ls.vm.evaluateArgumentIndexes(context, uri, ast, actual, point, keys)
                end
            end
        end
        if not complete then
            local signatureAst = context.vm.files[signature.uri]
            if not signatureAst then return nil end
            local generic = { [name] = true }
            for _, entry in ipairs(signature.parameters) do
                if containsGeneric(signatureAst, entry.expression, generic) then return nil end
            end
            value = binding[1]
            for _, entry in ipairs(signature.returns) do
                local expression = entry.expression
                if expression and containsGeneric(signatureAst, expression, generic) then
                    local constraint = inference.constraints[name]?[1]
                    if not ls.vm.asType(constraint)?.array or inference:arrayHeadName(expression) ~= name then
                        return nil
                    end
                    value = constraint
                end
            end
            seen = {}
        end
        local constraint = inference.constraints[name]
        local record = constraint and ls.vm.asType(value)
        local origin = record?.classOrigin
        if constraint and origin?.classes then
            local expanded = ls.vm.expandAliases(constraint[1])
            if ls.vm.asType(expanded)?.classes then
                local class = ls.util.tableMerge(ls.vm.createType(origin.type), origin)
                classTable.attachExportRecord(context.vm, class, record)
                value = class
            end
        end
        local node = spread and call.tableValueNodes?[binding[1]]
        if node and ast.kind[node] == 'read' and (ls.vm.asType(binding[1])?.tuple or ls.vm.asUnion(binding[1])) then
            value, complete = tupleArgument(context, uri, ast, node, value)
            if not complete then return nil end
        end
        result[name] = { value, n = 1, genericPack = binding.genericPack }
    end
    return result
end

--- 使用当前调用允许的证据计算复合形参的期望类型。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param signature VM.Signature
---@param entry VM.SignatureEntry
---@param call VM.CallArguments
---@param incompleteArgument? integer
---@param checks? table<string, VM.ValuePack?>
---@return VM.Value?
---@return boolean
local function expectedParameter(context, uri, ast, signature, entry, call, incompleteArgument, checks)
    local inference = New 'VM.SignatureInference' (context.vm, signature, uri, call.tableValueNodes)
    inference.ambiguousCallbacks = call.ambiguousCallbacks
    local requiredInputs
    if call.deferredCallbacks then
        local declaration = assert(context.vm.files[inference.scope.uri])
        local fn = unwrapSignatureType(declaration, entry.expression)
        requiredInputs = declaration.first[fn]
        if declaration.kind[fn] ~= 'cat-function' or declaration.kind[requiredInputs] ~= 'cat-params' then
            return nil, false
        end
    end
    local bindings = inference:inferTypeArguments(call.arguments, call.tableLiterals or {}, incompleteArgument, requiredInputs)
    if not bindings then
        return nil, false
    end
    if entry.generic then
        return bindings[entry.type]?[1], true
    end
    if checks then
        for name, binding in pairs(checks) do bindings[name] = binding end
    end
    local actual = call.arguments[incompleteArgument]
    local callback = ls.vm.isSignature(actual) and actual or nil
    for name in pairs(signature.generics) do
        inference:widenCallbackInput(entry.expression, name, callback)
    end
    local types = expressionBindings(context, uri, ast, inference, bindings, call)
    if not types then
        return nil, false
    end
    local check = inference.inputChecks?[entry.expression]
    if check == false then return ls.vm.typeValue('any'), true end
    return ls.vm.evaluateType(context.vm, assert(signature.uri), check or assert(entry.expression), nil, types)
end

--- 补全只实例化当前形参，不求返回值，也不改写共享声明。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param signature VM.Signature
---@param entry VM.SignatureEntry
---@param call VM.CallArguments
---@param incompleteArgument integer
---@return VM.Value?
---@return boolean
function ls.vm.inferExpectedParameter(context, uri, ast, signature, entry, call, incompleteArgument)
    return expectedParameter(context, uri, ast, signature, entry, call, incompleteArgument)
end

---@async
---@param vm VM
---@param uri Uri
---@param source VM.TupleInput
---@param bindings table<string, VM.ValuePack?>
---@return VM.ValuePack?
local function boundTuple(vm, uri, source, bindings)
    local value, complete = ls.vm.evaluateType(vm, uri, source.expression, nil, bindings)
    if not complete then return nil end
    local pack = ls.vm.expandSequence(value, true)
    if not pack or pack.variadic then return nil end
    if source.alternatives ~= (pack.alternatives and #pack.alternatives or nil) then return nil end
    if source.branch then pack = pack.alternatives?[source.branch] end
    if pack and pack.n == source.length then return pack end
end

---@async
---@param inference VM.SignatureInference
---@param bindings table<string, VM.ValuePack?>
---@param packs table<string, VM.ValuePack?>
---@param typeBindings? table<string, VM.ValuePack?>
---@param callUri Uri
---@param callee? integer
---@param call VM.CallArguments
---@return VM.Signature?
local function instantiateSignature(inference, bindings, packs, typeBindings, callUri, callee, call)
    local vm, signature = inference.vm, inference.signature
    local uri = assert(signature.uri)
    if signature.outerBindings then
        local combined = {}
        for name, binding in pairs(signature.outerBindings) do
            combined[name] = binding
        end
        for name, binding in pairs(bindings) do
            combined[name] = binding
        end
        bindings = combined
    end
    ---@type VM.Signature
    local instance = {
        [signatureKind] = true,
        uri = uri,
        node = signature.node,
        name = signature.name,
        methodOrigin = signature.methodOrigin,
        boundCall = signature.boundCall,
        parameters = {},
        returns = {},
        generics = inference.openGenerics or {},
        forwardedInput = signature.forwardedInput,
        forwardedView = signature.forwardedView,
        forwardedOverloads = signature.forwardedOverloads,
        variadic = signature.variadic,
        variadicName = signature.variadicName,
        variadicType = signature.variadicType,
        variadicValue = signature.variadicValue,
        variadicSource = signature.variadicSource,
        variadicDeferred = signature.variadicDeferred,
        variadicReadonly = signature.variadicReadonly,
        variadicMutable = signature.variadicMutable,
        noReturn = signature.noReturn,
        inferredReturnCount = signature.inferredReturnCount,
        returnAlternatives = signature.returnAlternatives,
        returnCases = signature.returnCases,
        passthrough = signature.passthrough,
        variadicReturns = signature.variadicReturns,
        variadicReturnPrefix = signature.variadicReturnPrefix,
        async = signature.async,
        asyncParameters = signature.asyncParameters,
        asyncSlots = signature.asyncSlots,
        nodiscard = signature.nodiscard,
        nodiscardReason = signature.nodiscardReason,
        narrowArguments = signature.narrowArguments,
        reader = signature.reader,
        effects = signature.effects,
    }
    if inference.openGenerics and next(instance.generics) then
        local displayed = {}
        for name, binding in pairs(typeBindings or bindings) do
            if binding and not instance.generics[name] and not binding.genericPack then
                local value = binding[1]
                local text = ls.vm.viewValue(value, true)
                displayed[name] = (ls.vm.asUnion(value) or ls.vm.asType(value)?.refinement) and '(' .. text .. ')' or text
            end
        end
        instance.displayBindings = displayed
    end
    for group = 1, 2 do
        local isReturn = group == 2
        local slots = isReturn and instance.returns or instance.parameters
        local entries = isReturn and signature.returns or signature.parameters
        local first = not isReturn and signature.receiver and 0 or 1
        local forwarded = not isReturn and signature.forwardedParameters
        local tuple, start
        for index = first, #entries do
            local entry = index == 0 and assert(signature.receiver) or entries[index]
            local result = entry
            local own = not forwarded or index < forwarded.first
            if own and entry.tupleInput and call.signatureHelp and typeBindings then
                tuple = boundTuple(vm, uri, entry.tupleInput, typeBindings)
                start = index
            end
            if tuple and start then
                local position = index - start + 1
                result = ls.util.tableMerge({}, entry)
                result.value = tuple[position]
                result.type = ls.vm.valueType(result.value)
                if position == tuple.n then tuple = nil end
            elseif own and (entry.generic or entry.expression) then
                local value, pack
                local expression = entry.expression
                if expression then
                    local resolved
                    local check = inference.inputChecks?[expression]
                    if not isReturn and check ~= nil then
                        if check == false then
                            value, resolved = ls.vm.typeValue('any'), true
                        else
                            expression = check
                        end
                    elseif isReturn and typeBindings and callee then
                        value, resolved = inference:arrayHeadReturn(expression, typeBindings, callUri, callee)
                    elseif not isReturn and entry.variadic then
                        value, resolved = parameterInput(vm, signature, entry, inference.receiverBindings)
                        if resolved then
                            local item = ls.vm.signatureInputElement(entry, value)
                            resolved = not ls.vm.callbackBranch(item, vm, signature, expression)
                                   and not ls.vm.genericParameterClass(item)
                        end
                    end
                    if not resolved then
                        value, resolved = ls.vm.evaluateType(vm, uri, expression, nil, typeBindings, isReturn and callUri or nil)
                        if not resolved and not isReturn and index > 0 and check == nil then
                            local other = inference:boundRecordCheck(entry, index, call.arguments, typeBindings)
                            if other then
                                value, resolved = ls.vm.evaluateType(vm, uri, other, nil, typeBindings)
                            end
                        end
                        if not resolved then return nil end
                        if isReturn and signature.genericPacks and ls.vm.isSignature(value) then
                            value = ls.vm.returnedCallback(vm, signature, call.arguments, expression, value) or value
                        end
                    end
                elseif not isReturn and entry.repeated then
                    local ready
                    value, ready = parameterInput(vm, signature, entry, inference.receiverBindings)
                    if not ready then return nil end
                else
                    local binding = assert(bindings[entry.type])
                    value = binding[1]
                    if entry.spread or entry.variadic then
                        pack = packs[entry.type]
                    end
                end
                result = {
                    name = entry.name,
                    type = ls.vm.valueType(value),
                    bound = true,
                    expression = instance.displayBindings and entry.expression or nil,
                    value = value,
                    optional = entry.optional,
                    defaultText = entry.defaultText,
                    deferred = entry.deferred,
                    readonly = entry.readonly,
                    mutable = entry.mutable,
                    variadic = entry.variadic,
                    repeated = entry.repeated,
                    spread = entry.spread,
                    pack = pack,
                }
            end
            if index == 0 then
                instance.receiver = result
            else
                slots[index] = result
            end
        end
    end
    return ls.vm.expandSignaturePacks(instance)
end

---@async
---@param signature VM.Signature
---@param arguments? VM.ValuePack
---@return VM.ValuePack
local function getReturnPack(signature, arguments)
    if signature.inferredReturnCount and signature.inferredReturnCount > 1 then
        local results = unknownReturnSlots(signature.inferredReturnCount)
        results.signature = signature
        return results
    end
    local results = {
        n = 0,
        signature = signature,
    }
    if signature.variadicReturns then
        results.variadic = true
    end
    for _, result in ipairs(signature.returns) do
        local pack = result.pack
        if result.spread and pack then
            results = ls.vm.appendCallTail(results, pack)
            results.signature = signature
        else
            local value = result.value
            if value == nil then
                value = ls.vm.typeValue(result.type)
            end
            if results.alternatives then
                results = ls.vm.appendCallTail(results, { value, n = 1 })
                results.signature = signature
            else
                results.n = results.n + 1
                results[results.n] = value
            end
            if result.spread or result.variadic then
                results.variadic = true
            end
        end
    end
    local passthrough = signature.passthrough
    local alternatives = signature.returnAlternatives
    if signature.returnCases and arguments then
        local filtered = ls.vm.filterBodyReturns(signature.returnCases, arguments)
        if filtered then
            filtered.signature = signature
            if not passthrough then return filtered end
            for slot in pairs(passthrough) do
                filtered[slot] = results[slot]
            end
            results = filtered
            alternatives = filtered.alternatives
        end
    end
    if alternatives and passthrough then
        results.alternatives = {}
        for index, branch in ipairs(alternatives) do
            local copy = table.move(branch, 1, branch.n, 1, { n = branch.n })
            for slot in pairs(passthrough) do
                copy[slot] = results[slot]
            end
            results.alternatives[index] = copy
        end
    else
        results.alternatives = alternatives or results.alternatives
    end
    return results
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param signature VM.Signature
---@param call? VM.CallArguments
---@return VM.ValuePack? results
---@return boolean complete
local function evaluateSignature(context, uri, ast, callee, signature, call)
    if signature.canInferReturns
    and not signature.returnsInferred
    and type(signature.node) == 'number' then
        local vm = context.vm
        local signatureUri = signature.uri or uri
        local signatureAst = vm.files[signatureUri]
        local graph = vm:getNodeGraph(signatureUri, signature.node)
        if signatureAst and graph then
            if context.inferring[signatureUri]?[signature.node] then
                ls.vm.markRecursion(context)
                return nil, false
            end
            local recursion = context.recursionCount
            ls.vm.inferFunctionReturns(
                context,
                signatureUri,
                signatureAst,
                graph,
                signature.node,
                signature
            )
            if not signature.returnsInferred and recursion ~= context.recursionCount then return nil, false end
        end
    end
    if not next(signature.generics) and not signature.reader?.infer then
        local arguments = call?.arguments
        if signature.returnCases and not arguments and callee then
            arguments = ls.vm.bodyCallArguments(context, uri, ast, callee, signature.returnCases)
        end
        return getReturnPack(signature, arguments), true
    end
    if not call then
        local complete
        call, complete = ls.vm.evaluateCallArguments(context, uri, ast, callee, nil, true)
        if not complete or not call then
            return nil, false
        end
    end
    local arguments = call.arguments
    local alternatives = arguments.alternatives
    if alternatives then
        local results = {}
        local ambiguous = ls.vm.ambiguousCallbacks(context, uri, ast, callee, signature, call)
        local queries = callArguments.alternativeQueries(call, signature)
        for index, alternative in ipairs(alternatives) do
            local input = callArguments.forInstance(call, alternative, ambiguous, queries, index)
            local pack, complete = evaluateSignature(context, uri, ast, callee, signature, input)
            if not complete or not pack then
                return nil, false
            end
            results[#results+1] = pack
        end
        return ls.vm.mergeReturnPacks(results), true
    end
    if signature.reader?.infer and not next(signature.generics) then
        return getReturnPack(ls.vm.readReturnSignature(context, uri, ast, signature, call), arguments), true
    end
    if signature.forwarding then
        signature = ls.vm.forwardedSignature(context, uri, ast, callee, signature, call)
        if not next(signature.generics) then return getReturnPack(signature), true end
    end
    local inference = New 'VM.SignatureInference' (context.vm, signature, uri, call.tableValueNodes)
    inference.ambiguousCallbacks = call.ambiguousCallbacks
    if call.signatureHelp and not arguments.variadic then
        inference.openGenerics = {}
    end
    local bindings, packs = inference:inferTypeArguments(arguments, call.tableLiterals or {})
    if not bindings or not packs then
        return nil, false
    end
    if signature.projectedField then
        local actual = ls.vm.selectPackValue(arguments, 1)
        local literal = call.tableLiterals?[1]
        if not literal and type(actual) == 'table' and not getmetatable(actual) then
            local resolved, ready = ls.vm.evaluateTableValue(context, uri, ast, actual, call.tableValueNodes, nil, callee)
            if not ready then return nil, false end
            actual = resolved
        end
        local member = ls.vm.projectArgumentField(context.vm, actual, signature.projectedField, literal)
        bindings.T = { member, n = 1 }
    end
    local hasExpression = signature.receiver?.expression ~= nil or signature.reader?.infer == true
    local spreadExpression = false
    for _, entry in ipairs(signature.returns) do
        if entry.expression then
            hasExpression = true
            if entry.spread then spreadExpression = true end
        end
        local constraint = signature.generics[entry.type]
        if entry.spread and entry.generic and not packs[entry.type]
        and type(constraint) == 'number' then
            local source = assert(ls.vm.genericConstraintSource(signature, entry.type))
            local signatureAst = assert(context.vm.files[source])
            if signatureAst.kind[constraint] == 'cat-array' then
                local binding = assert(bindings[entry.type])
                local value, complete = ls.vm.evaluateTableValue(
                    context, uri, ast, binding[1], call.tableValueNodes, nil, callee
                )
                if not complete then
                    return nil, false
                end
                value, complete = ls.vm.expandAliases(value)
                if not complete then
                    return nil, false
                end
                local sequence = ls.vm.expandSequence(value, true)
                if sequence then
                    local node = call.tableValueNodes?[binding[1]]
                    if not node then
                        local argument = ast.next[callee]
                        for index, parameter in ipairs(signature.parameters) do
                            if parameter.generic and parameter.type == entry.type and arguments[index] then
                                node = call.tableValueNodes?[arguments[index]] or argument
                                break
                            end
                            argument = ast.next[argument]
                        end
                    end
                    packs[entry.type] = ls.vm.sequenceAtRead(context, uri, ast, node, sequence)
                    if not packs[entry.type] then return nil, false end
                elseif ls.vm.asType(value)?.fields then
                    packs[entry.type] = { n = 0 }
                else
                    return nil, false
                end
            end
        end
    end
    if not hasExpression then
        for _, entry in ipairs(signature.parameters) do
            if entry.expression or call.signatureHelp and entry.tupleInput then
                hasExpression = true
                break
            end
        end
    end
    local typeBindings
    if hasExpression then
        typeBindings = expressionBindings(context, uri, ast, inference, bindings, call, spreadExpression)
        if not typeBindings then
            return nil, false
        end
    end
    local instance = instantiateSignature(inference, bindings, packs, typeBindings, uri, callee, call)
    if not instance then
        return nil, false
    end
    if instance.reader?.infer then
        instance = ls.vm.readReturnSignature(context, uri, ast, instance, call, typeBindings)
    end
    return getReturnPack(instance, arguments), true
end

--- 为调用后验证的读写注解恢复本次调用的泛型绑定。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param signature VM.Signature
---@param write? VM.WriteEffect
---@return table<string, VM.ValuePack?>?
---@return boolean
function ls.vm.effectBindings(context, uri, ast, callee, signature, write)
    if not next(signature.generics) then return signature.outerBindings, true end
    local skip = write?.element and write.receiver or nil
    local call, ready = ls.vm.evaluateCallArguments(context, uri, ast, callee, skip, write ~= nil)
    if not call or not ready then return nil, false end
    local inference = New 'VM.SignatureInference' (context.vm, signature, uri, call.tableValueNodes)
    local inferred = inference:inferTypeArguments(call.arguments, call.tableLiterals or {}, skip)
    if not inferred then return nil, false end
    local bindings = expressionBindings(context, uri, ast, inference, inferred, call)
    return bindings, bindings ~= nil
end

--- 按本次调用的泛型绑定求出写入注解中的类型。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param signature VM.Signature
---@param effect VM.WriteEffect
---@param expression integer
---@return VM.Value?
---@return boolean
function ls.vm.evaluateWriteType(context, uri, ast, callee, signature, effect, expression)
    local bindings, ready = ls.vm.effectBindings(context, uri, ast, callee, signature, effect)
    if not ready then return nil, false end
    return ls.vm.evaluateType(context.vm, effect.uri, expression, nil, bindings, uri)
end

--- 根据已匹配的函数签名求取调用返回值。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param signature VM.Signature
---@param call? VM.CallArguments 已形成的实参，省略时按需计算
---@return VM.ValuePack? results
---@return boolean complete
function ls.vm.evaluateSignatureCall(context, uri, ast, callee, signature, call)
    return evaluateSignature(context, uri, ast, callee, signature, call)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param signature? VM.Value
---@return VM.ValuePack? results
---@return boolean complete
local function evaluateCallTarget(context, uri, ast, nodeId, signature)
    local callee = ast.first[nodeId]
    if not callee then return nil, false end
    local callable = ls.vm.resolveCallSite(context.vm, uri, callee, signature)
    if not callable then
        return nil, false
    end
    if ls.vm.isSpeculative(signature) then
        local pack, complete = evaluateCallTarget(context, uri, ast, nodeId, ls.vm.speculativeBase(signature))
        if not complete or not pack then return nil, false end
        return ls.vm.speculatePack(pack), true
    end
    if ls.vm.isOverloadSet(callable) then
        return ls.vm.evaluateOverloadCall(context, uri, ast, nodeId, callable)
    end
    local results, resolved = evaluateSignature(context, uri, ast, callee, callable)
    if not context.diagnostic and resolved and results and callee and results.n == 1 and not results.variadic
    and not results.alternatives and ls.vm.asType(results[1])?.type == 'any' then
        local inferred = speculativeFactory.infer(context, uri, ast, callee, callable)
        if inferred then
            results = ls.util.tableMerge({}, results)
            results[1] = inferred
        end
    end
    if resolved and results and callee and callable.returnedTables then
        results = returnedTable.instantiate(context.vm, uri, ast, callee, callable.returnedTables, results)
    end
    if callable.classFactory?.prototype and callee then
        local literal = ls.vm.factoryNameNode(ast, callee, callable)
        if literal then
            local value, ready = ls.vm.evaluateNamedType(context.vm, uri, ast.data[literal])
            if ready and ls.vm.asType(value)?.classes then
                results = results or { n = 0 }
                local prototype = ls.vm.asType(value)
                if prototype then
                    prototype.prototype = true
                end
                results[1] = value
                results.n = math.max(results.n, 1)
                return results, true
            end
        end
    end
    return results, resolved
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param signature? VM.Value
---@param shortCircuit? VM.ValuePack
---@return VM.ValuePack? results
---@return boolean complete
local function evaluateCallTargets(context, uri, ast, nodeId, signature, shortCircuit)
    local union = ls.vm.asUnion(signature)
    if not union and not shortCircuit then
        return evaluateCallTarget(context, uri, ast, nodeId, signature)
    end
    if union?.n == 0 then
        return nil, false
    end
    local targets = union or { signature, n = 1 }
    local packs = {}
    for index = 1, targets.n do
        local results, complete = evaluateCallTarget(context, uri, ast, nodeId, targets[index])
        if not complete or not results then
            return nil, false
        end
        packs[index] = results
    end
    if shortCircuit then
        packs[#packs+1] = shortCircuit
    end
    return ls.vm.mergeReturnPacks(packs), true
end

--- 根据可选调用目标合并正常返回与短路路径。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param signature? VM.Value
---@return VM.ValuePack? results
---@return boolean complete
function ls.vm.evaluateOptionalCall(context, uri, ast, nodeId, signature)
    local hasValue, hasSkipped, complete, skipped
    signature, hasValue, hasSkipped, complete, skipped = ls.vm.splitChain(
        context.vm, uri, ast.first[nodeId], signature, ast.kind[nodeId] == 'safe-call', context.fieldQuery)
    if not complete then
        return nil, false
    end
    if not hasValue then
        if ast.optionalChainFalsy then
            ls.vm.recordOptionalStep(context, uri, nodeId, nil, false, skipped)
        end
        return { skipped, n = 1 }, true
    end
    local shortCircuit = hasSkipped and { skipped, n = 1 } or nil
    if ast.optionalChainFalsy and shortCircuit then
        local results, resolved = evaluateCallTargets(context, uri, ast, nodeId, signature)
        if not resolved or not results then return nil, false end
        ls.vm.recordOptionalStep(context, uri, nodeId, ls.vm.selectPackValue(results, 1), true, skipped)
        return ls.vm.mergeReturnPacks { results, shortCircuit }, true
    end
    return evaluateCallTargets(context, uri, ast, nodeId, signature, shortCircuit)
end

--- 根据被调函数的签名求取调用返回值。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@return VM.ValuePack? results
---@return boolean complete
function ls.vm.evaluateCall(context, uri, ast, nodeId)
    local callee = ast.first[nodeId]
    if not callee then return nil, false end
    local signature, complete = ls.vm.evaluateNode(context, uri, callee)
    if not context.diagnostic and not complete and ast.kind[callee] == 'method' and not context.active[uri]?[callee]
    and ast.kind[nodeId] ~= 'safe-call' and not ls.vm.hasSafeChain(ast, callee) then
        local recursion = context.recursionCount
        local hint = ls.vm.speculateMethodResult(context, uri, ast, callee)
        if hint and recursion == context.recursionCount then return hint, true end
    end
    if not complete then
        return nil, false
    end
    if ast.kind[nodeId] == 'safe-call' or ls.vm.hasSafeChain(ast, callee) then
        return ls.vm.evaluateOptionalCall(context, uri, ast, nodeId, signature)
    end
    if ls.vm.isFunctionSignature(signature) then
        if not context.diagnostic and ast.kind[ast.next[nodeId]] == 'field-name' and ls.vm.isSignature(signature) then
            local recursion = context.recursionCount
            local results, ready = evaluateCallTarget(context, uri, ast, nodeId, signature)
            if ready and results and recursion == context.recursionCount then
                results = receiverHint.chained(context, uri, ast, nodeId, signature, results)
            end
            return results, ready
        end
        return evaluateCallTarget(context, uri, ast, nodeId, signature)
    end
    signature, complete = ls.vm.expandAliases(signature)
    if not complete then
        return nil, false
    end
    return evaluateCallTargets(context, uri, ast, nodeId, ls.vm.accessValue(signature))
end

return {
    expectedParameter = expectedParameter,
}
