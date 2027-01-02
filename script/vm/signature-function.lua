local returnedTable = require 'vm.returned-table'
local signatureInfo = require 'vm.signature'
local signatureKind = signatureInfo.signatureKind
local containsGeneric = signatureInfo.containsGeneric
local signatureDeclaration = require 'vm.signature-declaration'
local asyncNames = signatureDeclaration.asyncNames
local parameterInput = signatureDeclaration.parameterInput
local annotatedSignature = signatureDeclaration.annotatedSignature
local groupNodes = signatureDeclaration.groupNodes
local signatureTypeEntry = signatureDeclaration.signatureTypeEntry
local declaredSignature = signatureDeclaration.declaredSignature

---@async
---@param value? VM.Value
---@return boolean
function ls.vm.isAsyncCallback(value)
    if ls.vm.asType(value)?.aliases then
        value = ls.vm.expandAliases(value)
    end
    local union = ls.vm.asUnion(value)
    if union then
        for _, member in union:each() do
            if ls.vm.isAsyncCallback(member) then
                return true
            end
        end
    end
    if ls.vm.isSignature(value) then
        return value.async == true
    end
    if ls.vm.isOverloadSet(value) then
        for _, signature in ipairs(value.signatures) do
            if signature.async then
                return true
            end
        end
    end
    return false
end

---@async
---@param vm VM
---@param signature VM.Signature
---@param graph VM.Graph
---@param ast LuaParser.Ast
---@param node integer
---@param annotation? integer
local function bindAsync(vm, signature, graph, ast, node, annotation)
    if annotation then
        signature.asyncParameters = asyncNames(ast, annotation)
        signature.async = not signature.asyncParameters or nil
    end
    if signature.async or signature.asyncParameters then
        return
    end
    local param = ast.first[ast.first[node]]
    while param do
        local slot = graph.parameters[param]
        if slot and slot.invoked and not graph.reassignedLocals[param] and not graph.capturedWrites[param] then
            local entry = signature.parameters[slot.index]
            if entry and entry.name and ls.vm.acceptsAsyncCallback(vm, signature, entry) then
                signature.asyncParameters = signature.asyncParameters or {}
                signature.asyncParameters[entry.name] = true
            end
        end
        param = ast.next[param]
    end
end

---@param signature VM.Signature
local function bindSelfReturns(signature)
    if signature.generics.self or signature.outerBindings?.self then return end
    for index, entry in ipairs(signature.returns) do
        if entry.type == 'self' then
            if not signature.returnsSelf then
                signature.returnsSelf = true
                signature.generics = ls.util.tableMerge({}, signature.generics)
                signature.generics.self = true
                signature.returns = ls.util.tableMerge({}, signature.returns)
            end
            local copy = ls.util.tableMerge({}, entry)
            copy.generic = true
            copy.value = nil
            signature.returns[index] = copy
        end
    end
end

--- 从函数声明构造签名，不读取函数体。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param nodeId integer
---@param bindings? table<string, VM.ValuePack?>
---@return (VM.Signature|VM.OverloadSet)? signature
---@return boolean complete
function ls.vm.evaluateFunction(vm, uri, ast, graph, nodeId, bindings)
    local annotation = graph.signatures[nodeId]
    local site = not annotation and graph.functionNames[nodeId] and graph.callbackContexts[nodeId]
    if site and site.source == 'type' and not site.path then
        local declared = vm:withEvaluation(ls.vm.expectedCallback, uri, ast, graph, site)
        if declared then
            local signature = ls.vm.bindMethodReceiver(vm, uri, graph, nodeId, ls.util.tableMerge({}, declared))
            signature.name = graph.functionNames[nodeId]
            bindAsync(vm, signature, graph, ast, nodeId, ast.asyncFunctions?[nodeId])
            return signature, true
        end
    end
    if ast.kind[annotation] == 'cat-reference' then
        local original, complete = ls.vm.evaluateType(vm, uri, annotation)
        if not complete or not ls.vm.isFunctionSignature(original) then
            return nil, false
        end
        return ls.util.tableMerge({}, original), true
    end
    if annotation and ls.vm.hasOverloads(ast, annotation) then
        local signatures, complete = ls.vm.evaluateOverloadFunction(vm, uri, ast, graph, nodeId, annotation, bindings)
        if signatures then
            local contract = ast.asyncFunctions?[nodeId]
            for _, node in ipairs(groupNodes(ast, ast.annotationGroups[annotation]) or {}) do
                if ast.kind[node] == 'cat-async' then
                    contract = node
                end
            end
            for _, member in ipairs(signatures.signatures) do
                if graph.methodSignatures[nodeId] then bindSelfReturns(member) end
                bindAsync(vm, member, graph, ast, nodeId, contract)
            end
        end
        return signatures, complete
    end
    local signature, complete
    if ast.kind[annotation] == 'cat-function' then
        signature, complete = annotatedSignature(vm, uri, ast, annotation, nil, bindings)
        if signature then
            signature = ls.vm.bindMethodReceiver(vm, uri, graph, nodeId, signature)
        end
    else
        signature, complete = declaredSignature(vm, uri, ast, nodeId, annotation, bindings)
    end
    if signature then
        if graph.methodSignatures[nodeId] then bindSelfReturns(signature) end
        signature.forwarding = signature.forwarding or ls.vm.forwardingOf(ast, signature, vm)
        if signature.parameterAlternatives and #signature.returns == 0 then
            signature.canInferReturns = true
        end
        signature.node = nodeId
        signature.name = graph.functionNames?[nodeId]
        signature.narrowArguments = graph.narrowSignatures[nodeId]
        bindAsync(vm, signature, graph, ast, nodeId, ast.asyncFunctions?[nodeId])
    end
    return signature, complete
end

---@type table<VM.FieldWrite, VM.Signature?>
local completionSignatures = setmetatable({}, { __mode = 'kv' })

--- 从唯一的函数实现提取补全形参，需解释注解才能确定参数列表时走完整求值。
---@param vm VM
---@param writes VM.Declarations
---@return VM.Signature?
function ls.vm.completionSignature(vm, writes)
    local uri, targets = next(writes)
    if not uri or not targets or targets[2] or next(writes, uri) then return nil end
    local target = targets[1]
    local graph = assert(vm:getBindings(uri))
    local write = graph.fieldWritesByNode[target]
    if not write then return nil end
    local cached = completionSignatures[write]
    if cached then return cached end
    local node = write.initializer
    local ast = assert(vm.files[uri])
    if type(node) ~= 'number' or ast.kind[node] ~= 'function'
    or graph.classTypes[target] or write.returnIndex or write.declaredType then
        return nil
    end
    local annotation = graph.signatures[node]
    local optional
    if annotation then
        local group = ast.annotationGroups[annotation]
        while annotation and ast.annotationGroups[annotation] == group do
            local kind = ast.kind[annotation]
            if kind == 'cat-overload' or kind == 'cat-reference' or kind == 'cat-function' then
                return nil
            end
            if kind == 'cat-param' and not ast.trailingAnnotations[annotation] then
                local entry = ast.first[annotation]
                local name = ast.first[entry]
                if ast.kind[ast.next[name]] == 'cat-param-pack' then return nil end
                if ast.data[entry] == 'optional' and ast.data[name] then
                    optional = optional or {}
                    optional[ast.data[name]] = true
                end
            end
            annotation = ast.next[annotation]
        end
    end
    local parameters = {}
    local param = ast.first[ast.first[node]]
    while ast.kind[param] == 'param' do
        local name = ast.data[param]
        parameters[#parameters+1] = { name = name, type = 'any', optional = optional?[name] }
        param = ast.next[param]
    end
    ---@type VM.Signature
    local signature = {
        [signatureKind] = true,
        completionWrite = target,
        uri = uri,
        node = node,
        name = graph.functionNames?[node],
        parameters = parameters,
        variadic = param ~= nil,
        returns = {},
        generics = {},
    }
    completionSignatures[write] = signature
    return signature
end

--- 普通变参和具名变参都从实现的固定参数之后开始。
---@param ast LuaParser.Ast
---@param functionNode integer
---@return integer
function ls.vm.fixedParameterCount(ast, functionNode)
    local count = 0
    local parameter = ast.first[ast.first[functionNode]]
    while ast.kind[parameter] == 'param' do
        count = count + 1
        parameter = ast.next[parameter]
    end
    return count
end

--- 求函数 `...` 的元素值，或固定参数重载的指定位置；无注解时按 any 处理。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param functionNode integer
---@param index? integer 指定重载参数位置
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateVariadicValue(vm, uri, ast, graph, functionNode, index)
    local signature = ls.vm.evaluateFunction(vm, uri, ast, graph, functionNode)
    if ls.vm.isOverloadSet(signature) then
        local values = ls.vm.createUnion()
        local prefixCount = ls.vm.fixedParameterCount(ast, functionNode)
        local method = graph.methodSignatures[functionNode] ~= nil
        for _, member in ipairs(signature.signatures) do
            local first = prefixCount + 1
            if method and ls.vm.hasExplicitReceiver(ast, member) then
                first = first + 1
            end
            if index then
                local slot = first + index - 1
                local fixed = {}
                local variadicEntry
                for _, parameter in ipairs(member.parameters) do
                    if parameter.variadic or parameter.spread then
                        variadicEntry = parameter
                        break
                    end
                    fixed[#fixed+1] = parameter
                end
                if slot <= #fixed then
                    local parameter = fixed[slot]
                    values:add(parameter.value ~= nil and parameter.value or ls.vm.typeValue(parameter.type or 'any'))
                    if parameter.optional then
                        values:add(ls.vm.typeValue('nil'))
                    end
                else
                    local hasVariadic = variadicEntry ~= nil
                                     or member.variadic
                                     or member.variadicType ~= nil
                                     or member.variadicValue ~= nil
                    if hasVariadic then
                        local variadicValue
                        if variadicEntry and variadicEntry.value ~= nil then
                            variadicValue = variadicEntry.value
                        elseif variadicEntry and variadicEntry.type then
                            variadicValue = ls.vm.typeValue(variadicEntry.type)
                        elseif member.variadicValue ~= nil then
                            variadicValue = member.variadicValue
                        else
                            variadicValue = ls.vm.typeValue(member.variadicType or 'any')
                        end
                        values:add(variadicValue)
                        if #fixed > 0 or slot > 1 then
                            values:add(ls.vm.typeValue('nil'))
                        end
                    else
                        values:add(ls.vm.typeValue('nil'))
                    end
                end
            elseif member.variadicValue == nil then
                if member.variadicType then
                    values:add(ls.vm.typeValue(member.variadicType))
                elseif member.variadic then
                    values:add(ls.vm.typeValue('any'))
                else
                    for slot = first, #member.parameters do
                        local parameter = member.parameters[slot]
                        if parameter.value ~= nil then
                            values:add(parameter.value)
                        else
                            values:add(ls.vm.typeValue(parameter.type))
                        end
                    end
                end
            else
                values:add(member.variadicValue)
            end
        end
        return values:result(), true
    end
    if not ls.vm.isSignature(signature) then
        return nil, false
    end
    if signature.variadicValue ~= nil then
        return signature.variadicValue, true
    end
    return ls.vm.typeValue(signature.variadicType or 'any'), true
end

--- 求 `...` 表达式展开的元素值或指定重载槽位。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param index? integer 指定重载参数位置
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateVarargs(context, uri, ast, nodeId, index)
    local vm = context.vm
    local graph = assert(vm:getNodeGraph(uri, nodeId))
    local functionNode = graph.varargs?[nodeId]
    if functionNode == ast.root then
        if vm.chunkArguments then return vm.chunkArguments[index or 1], true end
        local load = context.cache.moduleLoad
        if load and load.uri == uri and (not index or index == 1) then
            return load.name, true
        end
    end
    if not functionNode then
        return ls.vm.typeValue('any'), true
    end
    return ls.vm.evaluateVariadicValue(vm, uri, ast, graph, functionNode, index)
end

--- 按函数入口可达的返回位置推断返回类型；已有返回注解时跳过。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param nodeId integer
---@param signature VM.Signature
---@param displayOnly? boolean
local function inferReturns(context, uri, ast, graph, nodeId, signature, displayOnly)
    local flow = graph.returnFlows[nodeId]
    local inferring = context.inferring[uri]
    if not flow or inferring?[nodeId] or not signature.canInferReturns then
        return
    end
    inferring = inferring or {}
    context.inferring[uri] = inferring
    inferring[nodeId] = true
    local body = graph.bodySignatures[nodeId]
    if body and ls.vm.inferBodySignature(context, uri, body, signature) then
        inferring[nodeId] = nil
        return
    end
    local packs = {}
    local returnedTables = {}
    local logical
    local unresolved = displayOnly and {} or nil
    local complete = true
    for _, statement in ipairs(flow.returns) do
        local tail = ast.first[statement]
        while ast.next[tail] do
            tail = ast.next[tail]
        end
        ---@type { n: integer, unknownFrom?: integer, [integer]: VM.Value? }
        local values = { n = 0 }
        local child = ast.first[statement]
        while child do
            local following = ast.next[child]
            local value, childComplete = ls.vm.evaluateNode(context, uri, child, child == tail and 0 or nil)
            local multiple = child == tail and (ls.vm.isCall(ast.kind[child]) or ast.kind[child] == 'varargs')
            if not childComplete then
                if not displayOnly then
                    complete = false
                    break
                end
                if multiple then
                    values.unknownFrom = values.n + 1
                end
            elseif not multiple
            and (ast.kind[child] == 'read' or ast.kind[child] == 'paren' or ls.vm.asType(value)?.fieldInitializer) then
                value = ls.vm.exportDeclaredTable(context, uri, ast, child, value, true) or value
            end
            if not displayOnly and type(value) == 'table' then
                if multiple and value.n then
                    for i = 1, value.n do
                        returnedTable.record(context.vm, uri, ast, graph, nodeId, statement, value[i], returnedTables)
                    end
                else
                    returnedTable.record(context.vm, uri, ast, graph, nodeId, statement, value, returnedTables)
                end
            end
            if childComplete and multiple and type(value) == 'table' and value.n then
                if value.variadic and not displayOnly then
                    complete = false
                    break
                end
                values = ls.vm.appendCallTail(values, value)
                if value.variadic then
                    values.n = values.n + 1
                    values.unknownFrom = values.n
                end
            else
                values.n = values.n + 1
                if childComplete then
                    values[values.n] = value
                else
                    values[values.n] = unresolved
                end
            end
            child = following
        end
        if not complete then
            break
        end
        if not displayOnly then
            values = ls.vm.projectPackReads(context.vm, uri, ast, ast.first[statement], 0, values)
            if #flow.returns == 1 and not flow.fallsThrough and tail and ast.first[statement] == tail
            and (ast.kind[tail] == 'binary' or ast.kind[tail] == 'paren') then
                logical = ls.vm.logicalReturn(context, uri, ast, graph, nodeId, tail, values[1])
            end
        end
        packs[#packs+1] = values
    end
    inferring[nodeId] = nil
    if not complete then
        local count = 0
        for _, statement in ipairs(flow.returns) do
            local child = ast.first[statement]
            local width = 0
            while child do
                local following = ast.next[child]
                if not following and (ls.vm.isCall(ast.kind[child]) or ast.kind[child] == 'varargs') then
                    return
                end
                width = width + 1
                child = following
            end
            count = math.max(count, width)
        end
        signature.inferredReturnCount = count
        return
    end
    signature.inferredReturnCount = nil
    if next(returnedTables) then signature.returnedTables = returnedTables end
    if flow.fallsThrough then
        packs[#packs+1] = { n = 0 }
    end
    local count = 0
    for _, values in ipairs(packs) do
        count = math.max(count, values.n)
    end
    if count == 0 then
        if #packs > 0 then
            signature.inferredReturnCount = 0
        end
        return
    end
    local returns = {}
    for index = 1, count do
        local members = ls.vm.createUnion()
        for _, values in ipairs(packs) do
            if displayOnly and (values[index] == unresolved or values.unknownFrom and index >= values.unknownFrom) then
                returns[index] = { type = 'unknown?' }
                break
            end
            members:add(values[index])
        end
        if not returns[index] then
            local value = members:result()
            returns[index] = { type = ls.vm.valueType(value), value = value }
        end
    end
    if not displayOnly and count > 1 and (#packs > 1 or packs[1].alternatives) then
        signature.returnAlternatives = ls.vm.mergeReturnPacks(packs).alternatives
    end
    if not displayOnly and (flow.guards or logical) then
        signature.returnCases = { flow = flow, packs = packs, logical = logical }
    end
    signature.returns = returns
    signature.returnsInferred = true
    ls.vm.inferPassthrough(ast, graph, nodeId, signature)
end

--- 仅将完整的推断结果写入语义签名。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param nodeId integer
---@param signature VM.Signature
function ls.vm.inferFunctionReturns(context, uri, ast, graph, nodeId, signature)
    inferReturns(context, uri, ast, graph, nodeId, signature)
end

--- 为交互展示补齐无法完整推断的返回槽，不修改原签名。
---@async
---@param vm VM
---@param signature VM.Signature
---@return VM.Signature
function ls.vm.signatureForDisplay(vm, signature)
    local uri, node = signature.uri, signature.node
    if not signature.canInferReturns or signature.returnsInferred or signature.inferredReturnCount == 0
    or not uri or not node or vm.files[uri]?.kind[node] ~= 'function' then
        return ls.vm.contextSignature(vm, signature)
    end
    local copy = ls.util.tableMerge({}, signature)
    vm:withEvaluation(inferReturns, uri, vm.files[uri], assert(vm:getNodeGraph(uri, node)), node, copy, true)
    return ls.vm.contextSignature(vm, copy)
end

--- 判断形参允许异步回调、只接收同步回调，或缺少明确的回调约束。
---@async
---@param vm VM
---@param signature VM.Signature
---@param entry VM.SignatureEntry
---@return boolean?
function ls.vm.acceptsAsyncCallback(vm, signature, entry)
    if entry.acceptsAsync ~= nil then return entry.acceptsAsync end
    local value = entry.value
    if value == nil and (entry.expression or entry.generic and type(signature.generics[entry.type]) == 'number') then
        local ast = signature.uri and vm.files[signature.uri]
        if ast?.kind[entry.expression] == 'cat-function' then
            return ast?.data[entry.expression] == true
        end
        local complete
        value, complete = parameterInput(vm, signature, entry)
        if not complete then return nil end
    end
    if ls.vm.isAsyncCallback(value) then return true end
    if entry.type == 'function' or ls.vm.isFunctionSignature(value)
    or ls.vm.asType(value)?.type == 'function' or ls.vm.callbackBranch(value) then
        return false
    end
    return nil
end

--- 为省略接收者的重载保留主签名约束，隔离别名及重载自身的同名泛型。
---@async
---@param vm VM
---@param signature VM.Signature
---@param overload VM.Signature
---@return VM.SignatureEntry
function ls.vm.overloadReceiver(vm, signature, overload)
    local receiver = assert(signature.receiver)
    if not receiver.generic and not receiver.expression then return receiver end
    local ast = assert(vm.files[assert(signature.uri)])
    if overload.uri == signature.uri and overload.node then
        local inherited
        for name, constraint in pairs(signature.generics) do
            local used = receiver.generic and receiver.type == name
                      or receiver.expression and ls.vm.signatureUsesGeneric(ast, receiver.expression, name)
            if used and not ls.vm.signatureUsesGeneric(ast, overload.node, name) then
                if overload.generics[name] then goto shadowed end
                inherited = inherited or ls.util.tableMerge({}, overload.generics)
                inherited[name] = constraint
            end
        end
        if inherited then overload.generics = inherited end
        return receiver
    end
    ::shadowed::
    local value, complete = parameterInput(vm, signature, receiver)
    if not complete or receiver.generic and signature.generics[receiver.type] == true then
        value = ls.vm.typeValue('any')
    end
    return {
        name = 'self', type = ls.vm.valueType(value), value = value, bound = true,
        readonly = receiver.readonly, mutable = receiver.mutable,
    }
end

---@async
---@param vm VM
---@param signature VM.Signature
---@param entry? VM.SignatureEntry
---@return VM.Value? value
---@return boolean complete
local function overloadSlot(vm, signature, entry)
    if not entry then return nil, true end
    if entry.spread or entry.generic and type(signature.generics[entry.type]) ~= 'number' then
        return ls.vm.typeValue('any'), true
    end
    local value, resolved = parameterInput(vm, signature, entry)
    if not resolved then return nil, false end
    if entry.optional then value = signatureDeclaration.optionalInput(value) end
    return value, true
end

--- 将各重载的输入按实现中的固定形参位置对齐，缺少的位置取空值。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param fn integer
---@param overloads VM.OverloadSet
---@return VM.ValuePack[]?
function ls.vm.overloadParameterPacks(vm, uri, graph, fn, overloads)
    local ast = vm.files[uri]
    if not ast then return nil end
    local count = ls.vm.fixedParameterCount(ast, fn)
    local colon = graph.methodSignatures[fn] ~= nil
    local packs = {}
    for _, signature in ipairs(overloads.signatures) do
        local view = ls.vm.signatureForCall(vm, signature, colon)
        local pack = { n = count }
        local implicit = 0
        for index = 1, count do
            local entry = ls.vm.signatureParameterAt(view, index)
            if entry and signature.uri == uri and signature.node == fn and not entry.sourceType then
                implicit = implicit + 1
            else
                local value, resolved = overloadSlot(vm, signature, entry)
                if not resolved then return nil end
                pack[index] = value
            end
        end
        if implicit == 0 then
            packs[#packs+1] = pack
        elseif implicit < count then
            return nil
        end
    end
    if #packs > 1 then return packs end
    return nil
end

--- 以实现的形参顺序合并对外签名的输入，保留各签名独立的调用约束。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param fn integer
---@param index integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.overloadInput(vm, uri, graph, fn, index)
    local overloads, complete = vm:evaluate(uri, fn)
    if not complete or not ls.vm.isOverloadSet(overloads) then return nil, false end
    local members = ls.vm.createUnion()
    local colon = graph.methodSignatures[fn] ~= nil
    for _, signature in ipairs(overloads.signatures) do
        local view = ls.vm.signatureForCall(vm, signature, colon)
        local entry = ls.vm.signatureParameterAt(view, index)
        if entry and signature.uri == uri and signature.node == fn and not entry.sourceType then
            goto continue
        end
        local value, resolved = overloadSlot(vm, signature, entry)
        if not resolved then return nil, false end
        if ls.vm.asType(value)?.type == 'any' then return value, true end
        members:add(value)
        ::continue::
    end
    if members.n == 0 then return ls.vm.typeValue('any'), true end
    return members:result(), true
end

--- 取得形参在所属函数签名上的声明类型；无确定注解时保持未求值状态。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateParameter(vm, uri, ast, graph, nodeId)
    local slot = graph.parameters[nodeId]
    if not slot then
        local declared = graph.declaredTypes[nodeId]
        if not declared or ast.kind[nodeId] ~= 'cat-entry-name' then return nil, false end
        local method = graph.localOwners[nodeId]
        local generics = ls.vm.collectSignatureGenerics(ast, graph.signatures[method])
        if not next(generics) or not containsGeneric(ast, declared, generics) then
            return ls.vm.evaluateType(vm, uri, declared)
        end
        local entry = signatureTypeEntry(vm, uri, ast, declared, generics)
        return parameterInput(vm, { uri = uri, generics = generics }, entry)
    end
    local annotation = graph.signatures[slot.functionNode]
    if annotation and ls.vm.hasOverloads(ast, annotation) then
        return ls.vm.overloadInput(vm, uri, graph, slot.functionNode, slot.index)
    end
    local signature, complete = ls.vm.evaluateFunction(vm, uri, ast, graph, slot.functionNode)
    if not complete then
        return nil, false
    end
    if not signature or ls.vm.isOverloadSet(signature) then
        return nil, true
    end
    local entry = ls.vm.signatureParameterAt(signature, slot.index)
    if not entry then
        return nil, true
    end
    if entry.type == 'any' and not entry.sourceType and not entry.expression then
        local inferred, knownNil = ls.vm.contextParameter(vm, uri, ast, graph, slot.functionNode, slot.index)
        if inferred ~= nil or knownNil then
            return inferred, true
        end
    end
    local value, ready = parameterInput(vm, signature, entry)
    if ready and entry.optional then
        return signatureDeclaration.optionalInput(value), true
    end
    return value, ready
end
