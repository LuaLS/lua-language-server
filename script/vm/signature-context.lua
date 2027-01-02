local callArguments = require 'vm.call-arguments'
local optionalInput = require 'vm.signature-declaration'.optionalInput
local valueCache = require 'vm.value-cache'
local guide = require 'parser.guide'
local classField = require 'vm.class-field'
local moduleHint = require 'vm.speculative-module'
local assignment = require 'vm.speculative-assignment'
local inputHint = require 'vm.speculative-input'

---@class VM.Graph
---@field uniqueCalls? table<integer, VM.UniqueCall>
---@field directCalls? table<integer, integer[]>
---@field entryCalls? table<integer, integer>
---@field assignedCallbacks? table<integer, integer>
---@field capturedTableWrites? table<integer, true>

---@alias VM.UniqueCall { callee: integer, position: integer }
---@class VM.Signature
---@field passthrough? table<integer, integer>
---@field inferredParams? table<integer, boolean>

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@return integer?
local function entryCallee(ast, graph, fn)
    local statement = ast.first[ast.next[ast.first[fn]]]
    if ast.kind[statement] == 'return' then
        statement = ast.first[statement]
    end
    if ast.kind[statement] ~= 'call' then return nil end
    local callee = ast.first[statement]
    if ast.kind[callee] ~= 'read' then return nil end
    local declaration = graph.definitions[callee]
    local target = graph.declaredInitializers[declaration]
    if not target or not graph.signatures[target] or graph.reassignedLocals[declaration]
    or graph.capturedWrites[declaration] or graph.castReads[callee] then
        return nil
    end
    return callee
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@param callee integer
---@param index integer
---@return VM.Value?
local function forwardedInput(vm, uri, ast, graph, fn, callee, index)
    local arg = ast.next[callee]
    local position, found = 1, nil
    while arg do
        local slot = graph.parameters[graph.definitions[arg]]
        if ast.kind[arg] == 'read' and slot and slot.functionNode == fn and slot.index == index then
            if found or graph.castReads[arg] then return nil end
            found = position
        end
        position = position + 1
        arg = ast.next[arg]
    end
    if not found then return nil end
    local target = graph.declaredInitializers[graph.definitions[callee]]
    if not target then return nil end
    local signature, complete = ls.vm.evaluateFunction(vm, uri, ast, graph, target)
    if not complete or not ls.vm.isSignature(signature) then return nil end
    local entry = signature.parameters[found]
    if not entry or entry.optional or entry.variadic or entry.generic or entry.expression
    or not entry.sourceType or ast.kind[entry.sourceType] ~= 'cat-name' then
        return nil
    end
    if entry.type == 'any' or entry.type == 'unknown' or entry.type == 'never' then return nil end
    return entry.value or ls.vm.typeValue(entry.type)
end

--- 判断方法能否从接收者的声明或初始值取得独立的回调签名。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@return boolean
function ls.vm.mayDeclareCallback(ast, graph, binding)
    if ast.kind[binding] == 'field' or graph.declaredTypes[binding] then return true end
    local kind = ast.kind[graph.declaredInitializers[binding]]
    return kind == 'field' or (kind == 'call' and not graph.classTypes[binding])
end

--- 按文件收集直接调用、回调上下文和接收者用法。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, VM.UniqueCall>
function ls.vm.indexCallUses(ast, graph)
    local uses, sites, direct = {}, {}, {}
    local results = {}
    for read, declaration in pairs(graph.definitions) do
        local fn = graph.declaredInitializers[declaration]
        if ast.kind[fn] == 'call' and ast.kind[read] == 'read' then
            results[fn] = results[fn] == nil and read or false
        elseif ast.kind[fn] == 'function' and ast.kind[read] == 'read' then
            if graph.reassignedLocals[declaration] or graph.capturedWrites[declaration] then
                uses[fn] = 0
            else
                uses[fn] = (uses[fn] or 0) + 1
            end
        end
    end
    for call, kind in guide.eachKind(ast, 'call', 'safe-call', 'field') do
        if kind == 'field' then
            local receiver = ast.first[call]
            local binding = graph.definitions[receiver]
            local initializer = graph.declaredInitializers[binding]
            if binding and initializer and results[initializer] == receiver then
                ls.vm.indexLookupCallbacks(ast, graph, call, binding, initializer)
            end
        else
            local callee = ast.first[call]
            if callee then moduleHint.indexCall(ast, graph, callee) end
            if ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method' then
                local receiver = ast.first[callee]
                if kind == 'call' and ast.kind[callee] == 'method' and ast.kind[receiver] == 'call' then
                    local name = ast.data[ast.next[receiver]]
                    if type(name) == 'string' then
                        graph.chainedMethods = graph.chainedMethods or {}
                        graph.chainedMethods[receiver] = name
                    end
                elseif receiver then
                    ls.vm.indexReceiverMethod(ast, graph, receiver)
                end
            end
            local current, index = callee, 0
            while current do
                local argument = current
                while ast.kind[argument] == 'paren' do
                    argument = ast.first[argument]
                end
                local declaration = graph.definitions[argument]
                if index > 0 and callee and graph.parameters[declaration] and ast.kind[argument] == 'read' then
                    ls.vm.indexArgumentHint(ast, graph, callee, argument, index)
                end
                local fn = graph.declaredInitializers[declaration]
                if index > 0 and ast.kind[argument] == 'function'
                and (ast.first[ast.first[argument]] or index > 1 or ast.next[current]) then
                    sites[argument] = { callee = callee, position = index }
                elseif fn and uses[fn] and ast.kind[argument] == 'read' and graph.readOwners[argument] ~= fn then
                    if uses[fn] == 1 then
                        sites[fn] = { callee = callee, position = index }
                    elseif uses[fn] > 1 and index == 0 and kind == 'call'
                    and not graph.castReads[argument] and not graph.signatures[fn] and not graph.bodySignatures[fn] then
                        local calls = direct[fn] or {}
                        calls[#calls+1] = callee
                        direct[fn] = calls
                    end
                end
                current = ast.next[current]
                index = index + 1
            end
        end
    end
    local mutable = {}
    for _, write in ipairs(graph.fieldWrites or {}) do
        local receiver = ast.first[write.target]
        local declaration = receiver and graph.definitions[receiver]
        if declaration and graph.moduleHints then graph.moduleHints[declaration] = nil end
        local key = receiver and ast.kind[ast.next[receiver]]
        local fn = write.initializer
        local kind = ast.kind[write.target]
        if type(fn) == 'number' and (kind == 'field' or kind == 'index' or kind == 'method') then
            while ast.kind[fn] == 'paren' do fn = ast.first[fn] end
            if kind == 'field' and receiver and graph.implicitMethodReads[receiver] and ast.kind[fn] == 'read' then
                assignment.index(ast, graph, write, receiver, fn)
            end
            if  receiver and ast.kind[fn] == 'function'
            and (not graph.methodOwners[fn] or ls.vm.mayDeclareCallback(ast, graph, declaration or receiver)) then
                graph.assignedCallbacks = graph.assignedCallbacks or {}
                graph.assignedCallbacks[fn] = write.target
            end
        end
        if declaration and ast.kind[write.target] == 'field'
        and key ~= 'field-name' and key ~= 'string' and key ~= 'integer'
        and graph.localOwners[declaration] ~= graph.readOwners[receiver] then
            mutable[declaration] = true
        end
    end
    graph.capturedTableWrites = mutable
    for fn, calls in pairs(direct) do
        if #calls ~= uses[fn] then direct[fn] = nil end
    end
    for fn in pairs(graph.functionParents) do
        if not uses[fn] and not graph.signatures[fn] and not graph.bodySignatures[fn] then
            local callee = entryCallee(ast, graph, fn)
            if callee then
                graph.entryCalls = graph.entryCalls or {}
                graph.entryCalls[fn] = callee
            end
        end
    end
    ls.vm.indexCallbackContexts(ast, graph, uses)
    graph.directCalls = direct
    graph.uniqueCalls = sites
    return sites
end

--- 按需取得函数的外层声明，供嵌套的返回值查询使用。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@return VM.CallbackContext?
function ls.vm.functionExpectedContext(ast, graph, fn)
    if not graph.uniqueCalls then ls.vm.indexCallUses(ast, graph) end
    return graph.callbackContexts[fn]
end

---@param ast LuaParser.Ast
---@param callee integer
---@param index integer
---@return integer? node
---@return integer? slot
local function directArgument(ast, callee, index)
    local node = ast.next[callee]
    while node and index > 1 and ast.next[node] do
        node, index = ast.next[node], index - 1
    end
    if not node then return nil end
    if index > 1 and not ls.vm.isCall(ast.kind[node]) and ast.kind[node] ~= 'varargs' then return nil end
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    return node, index
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param index integer
---@return VM.Value?
---@return boolean complete
---@return integer? node
local function argumentAt(vm, uri, ast, callee, index)
    local node, slot = directArgument(ast, callee, index)
    if not node or not slot then return nil, false end
    if ast.kind[node] == 'varargs' then
        local value, complete = vm:withEvaluation(ls.vm.evaluateVarargs, uri, ast, node, slot)
        return value, complete, node
    end
    if slot > 1 then
        local pack, complete = vm:evaluateReturns(uri, node)
        if not complete or not pack or not pack.variadic and slot > pack.n then return nil, false end
        return ls.vm.selectPackValue(pack, slot), true, node
    end
    local value, complete = vm:evaluate(uri, node)
    return value, complete, node
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param signature VM.Signature
---@param position integer
---@param index integer
---@param method? VM.ReceiverMethods
---@return VM.Value?
local function invokedArgument(context, uri, signature, position, index, method)
    local vm = context.vm
    local owner = signature.uri
    local fn = signature.node
    local ast = owner and vm.files[owner]
    if not ast or not owner or ast.kind[fn] ~= 'function' or signature.parameterAlternatives
    or signature.forwarding or next(signature.generics) then return nil end
    if ls.vm.hasImplicitReceiver(vm, signature) then position = position - 1 end
    local input = signature.parameters[position]
    if not input or input.type ~= 'any' or input.variadic or input.sourceType or input.generic or input.expression then return nil end
    local graph = assert(vm:getBindings(owner))
    local binding = ast.first[ast.first[fn]]
    for _ = 2, position do binding = ast.next[binding] end
    local slot = graph.parameters[binding]
    local callee = slot?.invocation
    if not callee or slot?.typeNode or ast.data[binding] ~= input.name
    or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
    or graph.castTargets[binding] or graph.castReads[callee] then return nil end
    if owner ~= uri then vm:observeFile(uri, owner) end
    local recursion = context.recursionCount
    local value, complete, node = argumentAt(vm, owner, ast, callee, index)
    if not complete or recursion ~= context.recursionCount then return nil end
    local hint = node and inputHint.forwarded(vm, uri, owner, ast, graph, node, value, method)
    if recursion ~= context.recursionCount then return nil end
    return hint or ls.vm.argumentClassHint(vm, uri, owner, value, method)
end

--- 取局部函数唯一直接调用的实参及调用位置。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@param index integer
---@return integer? argument
---@return integer? callee
function ls.vm.uniqueCallArgument(ast, graph, fn, index)
    local sites = graph.uniqueCalls or ls.vm.indexCallUses(ast, graph)
    local site = sites[fn]
    if not site or site.position ~= 0 then return nil end
    local node, slot = directArgument(ast, site.callee, index)
    return slot == 1 and node or nil, site.callee
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@param signature VM.Signature
---@param index integer
---@return integer?
local function originalParameter(ast, graph, fn, signature, index)
    local flow = graph.returnFlows[fn]
    if not flow or flow.fallsThrough then
        return nil
    end
    local result
    for _, statement in ipairs(flow.returns) do
        local node = ast.first[statement]
        for _ = 2, index do
            node = ast.next[node]
        end
        local slot
        local visited = {}
        while not slot do
            while ast.kind[node] == 'paren' do
                node = ast.first[node]
            end
            local param = graph.definitions[node]
            if ast.kind[node] ~= 'read' or not param or visited[param] or graph.castReads[node]
            or graph.reassignedLocals[param] or graph.capturedWrites[param] then
                return nil
            end
            slot = graph.parameters[param]
            if not slot then
                if graph.localOwners[param] ~= fn or graph.declaredTypes[param] or graph.classTypes[param]
                or graph.declaredReturnSlots[param] then
                    return nil
                end
                visited[param] = true
                node = graph.declaredInitializers[param]
            end
        end
        if slot.functionNode ~= fn or result and result ~= slot.index then
            return nil
        end
        local entry = signature.parameters[slot.index]
        if not entry or entry.sourceType or entry.expression or entry.type ~= 'any' and not signature.inferredParams?[slot.index] then
            return nil
        end
        result = slot.index
    end
    return result
end

--- 查询返回槽直接转发的形参位置，不改写方法签名。
---@async
---@param vm VM
---@param signature VM.Signature
---@param index integer
---@return integer?
function ls.vm.returnedParameter(vm, signature, index)
    local input = signature.passthrough?[index]
    if input then return input end
    local uri, node = signature.uri, signature.node
    if not uri or not node or signature.returns[index]?.type ~= 'any' then return nil end
    local graph = vm:getNodeGraph(uri, node)
    if not graph or not graph.methodOwners[node] then return nil end
    return originalParameter(assert(vm.files[uri]), graph, node, signature, index)
end

--- 为所有可达路径都原样返回的形参建立签名关系。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@param signature VM.Signature
function ls.vm.inferPassthrough(ast, graph, fn, signature)
    if graph.methodOwners[fn] then
        return
    end
    for index = 1, #signature.returns do
        local position = originalParameter(ast, graph, fn, signature, index)
        if position then
            local entry = signature.parameters[position]
            if not signature.inferredParams?[position] then
                local name, suffix = 'T', 1
                while signature.generics[name] do
                    suffix = suffix + 1
                    name = 'T' .. suffix
                end
                signature.generics[name] = true
                entry.type, entry.value, entry.generic = name, nil, true
                signature.inferredParams = signature.inferredParams or {}
                signature.inferredParams[position] = true
            end
            signature.passthrough = signature.passthrough or {}
            signature.passthrough[index] = position
            signature.returns[index] = { type = entry.type, generic = true }
        end
    end
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return string?
local function inputType(vm, uri, ast, graph, node)
    local kind = ast.kind[node]
    if kind == 'integer' or kind == 'float' or kind == 'string' or kind == 'boolean' then
        return kind
    end
    if kind ~= 'read' then return nil end
    local declaration = graph.definitions[node]
    if not declaration or graph.reassignedLocals[declaration] or graph.capturedWrites[declaration]
    or graph.castReads[node] then
        return nil
    end
    local slot = graph.parameters[declaration]
    local source = slot?.typeNode or graph.declaredTypes[declaration]
    if ast.kind[source] ~= 'cat-name' then return nil end
    local name = ast.data[source]
    if not name or name == 'any' or name == 'unknown' or name == 'never' or name == 'nil' then
        return nil
    end
    if slot then
        local annotation = graph.signatures[slot.functionNode]
        if not annotation or ls.vm.hasOverloads(ast, annotation) then return nil end
        local signature, ready = ls.vm.evaluateDeclaredSignature(vm, uri, ast, slot.functionNode, annotation)
        local entry = signature?.parameters[slot.index]
        if not ready or not entry or entry.generic or entry.optional or entry.expression then return nil end
    end
    if not ls.vm.isBasicType(name) and #vm:getTypeDeclarations(uri, name) == 0 then return nil end
    return name
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param calls integer[]
---@param index integer
---@return VM.Value?
local function commonArgument(vm, uri, ast, graph, calls, index)
    local agreed
    for _, callee in ipairs(calls) do
        local node = callee
        for _ = 1, index do
            node = ast.next[node]
            if not node then return nil end
        end
        local name = inputType(vm, uri, ast, graph, node)
        if not name or agreed and agreed ~= name then return nil end
        agreed = name
    end
    if not agreed then return nil end
    local value, complete = ls.vm.evaluateNamedType(vm, uri, agreed)
    if complete then return value end
    return nil
end

---@param entry? VM.SignatureEntry
---@return VM.Value?
---@return boolean? knownNil
local function parameterValue(entry)
    if not entry or entry.generic or entry.expression or entry.spread then return nil end
    if entry.inputValue ~= nil then return entry.inputValue end
    local value = entry.value
    if value == nil then value = ls.vm.typeValue(entry.type) end
    if entry.optional then value = optionalInput(value) end
    return value, entry.type == 'nil'
end

---@async
---@param value? VM.Value
---@return VM.Signature?
local function fixedSignature(value)
    if value == nil then return nil end
    if not ls.vm.isSignature(value) then
        local nonNil, hasValue, _, complete = ls.vm.splitNil(value)
        if not complete or not hasValue or not ls.vm.isSignature(nonNil) then return nil end
        value = nonNil
    end
    return value
end

---@param vm VM
---@param signature? VM.Signature
---@param colon boolean
---@param index integer
---@return VM.Value?
---@return boolean? knownNil
local function signatureInput(vm, signature, colon, index)
    if not signature then return nil end
    local declaration = signature.uri and vm.files[signature.uri]
    if colon and declaration and ls.vm.hasExplicitReceiver(declaration, signature) then
        index = index + 1
    elseif index == 0 then
        return nil
    end
    return parameterValue(ls.vm.signatureParameterAt(signature, index))
end

---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param fn integer
---@param index integer
---@return VM.Value?
---@return boolean? knownNil
local function assignedInput(vm, uri, graph, fn, index)
    local target = graph.assignedCallbacks?[fn]
    if not target then return nil end
    local field, complete, direction = ls.vm.callbackFieldDeclaration(vm, uri, target)
    if not complete or not direction then return nil end
    return signatureInput(vm, fixedSignature(field), graph.methodSignatures[fn] ~= nil, index)
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@param index integer
---@return VM.Value?
---@return boolean? knownNil
---@return VM.Type? owner
local function methodInput(vm, uri, ast, graph, fn, index)
    local receiver = graph.methodOwners[fn]
    local source, class = vm:getClassTypeDeclaration(uri, receiver)
    if not source or not class then return nil end
    local owner = ls.vm.asType(ls.vm.evaluateType(vm, source, class))
    if not owner?.classes then return nil end
    local name = ast.data[ast.next[receiver]]
    local field, complete, status = classField.evaluateClassField(vm, owner.classes, name, false, owner.arguments, {
        source = 'annotations',
        hideInheritedPrivate = true,
    })
    if status == 'missing' then return nil, nil, owner end
    if not complete then return nil end
    return signatureInput(vm, fixedSignature(field), graph.methodSignatures[fn] ~= nil, index)
end

--- 将所选重载共同转发的实参位置映射到内层调用。
---@async
---@param vm VM
---@param signatures VM.Signature[]
---@param call VM.CallArguments
---@param position integer
---@return VM.Signature|VM.OverloadSet|nil
---@return VM.CallArguments? inputs
---@return integer? index
function ls.vm.forwardedTarget(vm, signatures, call, position)
    local target, first
    for _, signature in ipairs(signatures) do
        local forwarding = signature.forwarding
        if forwarding then
            local offset = ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0
            local source = forwarding.callback + offset
            local start = forwarding.first + offset
            if start > position or target and (target ~= source or first ~= start) then return nil end
            target, first = source, start
        else
            local entry = ls.vm.signatureParameterAt(ls.vm.signatureForCall(vm, signature, false), position)
            if entry and (entry.type ~= 'any' or entry.expression or entry.generic) then return nil end
        end
    end
    if not target or not first or first <= 1 then return nil end
    local source = call.arguments[target]
    local inner = ls.vm.resolveCallable(vm, source) or fixedSignature(source)
    if not inner then return nil end
    local inputs = ls.vm.forwardedCall(call, first)
    return inner, inputs, position - first + 1
end

---@async
---@param vm VM
---@param signature VM.Signature
---@param expression integer
---@return boolean
local function hasGenericFallback(vm, signature, expression)
    local bindings = ls.util.tableMerge({}, signature.outerBindings or {})
    local placeholders = {}
    for name in pairs(signature.generics) do
        local placeholder = ls.vm.createType(name)
        bindings[name] = { placeholder, n = 1 }
        placeholders[placeholder] = true
    end
    local value, complete = ls.vm.evaluateType(vm, assert(signature.uri), expression, nil, bindings)
    if not complete then return false end
    value, complete = ls.vm.expandAliases(value)
    if not complete then return false end
    local union = ls.vm.asUnion(value)
    if not union then return false end
    local found = false
    for _, member in union:each() do
        if placeholders[member] then found = true end
        if ls.vm.valueType(member) == 'any' then return false end
    end
    return found
end

--- 从联合形参中选择唯一明确的回调，区分裸泛型回退和显式 any。
---@async
---@param value? VM.Value
---@param vm? VM
---@param owner? VM.Signature
---@param expression? integer
---@return VM.Signature?
function ls.vm.callbackBranch(value, vm, owner, expression)
    if value == nil then return nil end
    if ls.vm.isSignature(value) then return value end
    if not ls.vm.asUnion(value) and not ls.vm.asType(value)?.aliases then return nil end
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then return nil end
    local union = ls.vm.asUnion(expanded)
    if not union then return fixedSignature(expanded) end
    local signature
    for _, member in union:each() do
        if ls.vm.isSignature(member) then
            if signature then return nil end
            signature = member
        elseif member ~= nil then
            local kind = ls.vm.valueType(member)
            local named = ls.vm.asType(member)
            if named and not named.classes and not ls.vm.isBasicType(kind) then return nil end
            if kind == 'any' then
                if not vm or not owner or not expression or not hasGenericFallback(vm, owner, expression) then
                    return nil
                end
            elseif ls.vm.isSubtype(ls.vm.typeValue('function'), member) ~= false then
                return nil
            end
        end
    end
    return signature
end

---@async
---@param vm VM
---@param signature VM.Signature
---@param entry? VM.SignatureEntry
---@return boolean
local function needsCallbackInference(vm, signature, entry)
    if entry?.expression then return true end
    if not entry?.generic or entry.genericPack or not signature.uri then return false end
    local ast = vm.files[signature.uri]
    if not ast then return false end
    local captured = false
    for _, input in ipairs(signature.parameters) do
        if input == entry then goto continue end
        if input.generic and input.type == entry.type then return false end
        local expression = input.typeNameExpression or input.expression
        if expression and ls.vm.signatureUsesGeneric(ast, expression, entry.type) then
            if not input.typeNameExpression or captured then return false end
            captured = true
        end
        ::continue::
    end
    return captured
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param callable VM.Signature|VM.OverloadSet
---@param position integer
---@param call VM.CallArguments
---@return VM.Signature?
local function inferCallbackSignature(context, uri, ast, callee, callable, position, call)
    local vm = context.vm
    local alternatives = call.arguments.alternatives
    if alternatives then
        local shared
        for _, alternative in ipairs(alternatives) do
            local branch = callArguments.withArguments(call, alternative)
            local callback = inferCallbackSignature(context, uri, ast, callee, callable, position, branch)
            if not callback or shared and not ls.vm.sameCallbackInputs(shared, callback) then return nil end
            shared = callback
        end
        return shared
    end
    ---@type VM.Signature[]?
    local matches
    if ls.vm.isOverloadSet(callable) then
        matches = ls.vm.selectCallbackOverloads(context, uri, ast, callee, callable.signatures, call, position)
        if not matches or #matches == 0 then return nil end
        local inputs = ls.vm.forwardedInputs(vm, matches, position, call.arguments)
        if inputs then return inputs end
    else
        matches = { callable }
    end
    local signature = matches[1]
    if #matches > 1 or signature.forwarding then
        local inner, inputs, index = ls.vm.forwardedTarget(vm, matches, call, position)
        if inner and inputs and index then
            return inferCallbackSignature(context, uri, ast, callee, inner, index, inputs)
        end
    end
    if #matches > 1 then
        local shared
        for _, match in ipairs(matches) do
            local entry = ls.vm.signatureParameterAt(ls.vm.signatureForCall(vm, match, false), position)
            if not entry or entry.expression then return nil end
            local callback = ls.vm.callbackBranch(entry.value)
            if not callback or shared and not ls.vm.sameCallbackInputs(shared, callback) then return nil end
            shared = callback
        end
        return shared
    end
    local entry = ls.vm.signatureParameterAt(ls.vm.signatureForCall(vm, signature, false), position)
    if entry and needsCallbackInference(vm, signature, entry) then
        local value, resolved = ls.vm.inferExpectedParameter(context, uri, ast, signature, entry, call, position)
        if not resolved then return nil end
        local item = ls.vm.signatureInputElement(entry, value)
        return ls.vm.callbackBranch(item, vm, signature, entry.expression)
    end
    return ls.vm.callbackBranch(entry?.value)
end

--- 找出各组实参未能共同确定输入的原样返回回调。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param callable VM.Signature|VM.OverloadSet
---@param call VM.CallArguments
---@return table<integer, true>?
function ls.vm.ambiguousCallbacks(context, uri, ast, callee, callable, call)
    local arguments = call.arguments
    if not arguments.alternatives or #arguments.alternatives < 2 then return call.ambiguousCallbacks end
    local ambiguous
    for position = 1, arguments.n do
        local callback = arguments[position]
        if ls.vm.isSignature(callback) and callback.inferredParams
        and (not callee or not inferCallbackSignature(context, uri, ast, callee, callable, position, call)) then
            ambiguous = ambiguous or {}
            ambiguous[position] = true
        end
    end
    return ambiguous
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param site VM.UniqueCall
---@param callable VM.Signature|VM.OverloadSet
---@param position integer
---@return VM.Signature?
local function callbackSignature(context, uri, ast, site, callable, position)
    local direct
    if not callable.signatures and not callable.forwarding then
        local signature = ls.vm.signatureForCall(context.vm, callable, false)
        local entry = ls.vm.signatureParameterAt(signature, position)
        if not needsCallbackInference(context.vm, signature, entry) then return ls.vm.callbackBranch(entry?.value) end
        if not context.diagnostic then direct = signature end
    end
    local outer = context.callbacks
    local cached = outer?[site]
    if cached ~= nil then return cached or nil end
    local callbacks = outer or {}
    context.callbacks = callbacks
    callbacks[site] = false
    local function infer(defer) ---@async
        local call = ls.vm.evaluateCallArguments(context, uri, ast, site.callee, position, direct ~= nil, defer)
        if not call then return nil end
        if call.unresolvedSlots then
            if not direct then return nil end
            for _, slot in ipairs(call.unresolvedSlots) do
                local entry = ls.vm.signatureParameterAt(direct, slot)
                if not entry or entry.generic or entry.expression then return nil end
            end
        end
        local result = inferCallbackSignature(context, uri, ast, site.callee, callable, position, call)
        if result and call.unresolvedSlots then
            local hint = ls.vm.speculate(result)
            if ls.vm.isSignature(hint) then return hint end
            return nil
        end
        return result, call.deferredCallbacks
    end
    local result, retry = infer(true)
    if not result and retry then result = infer(false) end
    callbacks[site] = result
    context.callbacks = outer
    return result
end

---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param method? VM.ReceiverMethods
---@param member? integer
---@param value? VM.Value
---@param knownNil? boolean
---@param undeclared? boolean
---@return VM.Value?
---@return boolean? knownNil
local function callbackInput(vm, uri, graph, method, member, value, knownNil, undeclared)
    if (method or member) and (undeclared or ls.vm.asType(value)?.type == 'any') then
        local hint = method and ls.vm.speculateReceiver(vm, uri, method)
                  or member and ls.vm.speculateMemberOwner(vm, uri, graph, member, method)
        if hint then return hint end
    end
    return value, knownNil
end

--- 从已声明的方法签名或调用上下文中查询未标注形参的入口值。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@param index integer # 0 表示冒号定义的隐式接收者
---@return VM.Value?
---@return boolean? knownNil
function ls.vm.contextParameter(vm, uri, ast, graph, fn, index)
    if index == 0 then
        if not graph.uniqueCalls then ls.vm.indexCallUses(ast, graph) end
        return assignedInput(vm, uri, graph, fn, index)
    end
    local annotation = graph.signatures[fn]
    if annotation and ls.vm.hasOverloads(ast, annotation) then
        local value, complete = ls.vm.overloadInput(vm, uri, graph, fn, index)
        return value, complete and value == nil
    end
    local sites = graph.uniqueCalls or ls.vm.indexCallUses(ast, graph)
    local lookup = graph.lookupCallbacks?[fn]
    if lookup then
        local value = vm:withEvaluation(ls.vm.lookupCallbackInput, uri, ast, lookup, index)
        if value ~= nil then return value end
    end
    local diagnostic = valueCache.diagnostic(vm)
    local method, member
    if not diagnostic then
        if not graph.propertyBindings then ls.vm.indexPropertyBindings(ast, graph) end
        member = graph.receiverParameters?[fn]?[index]
        if member then
            method = ls.vm.receiverMethods(vm, uri, graph, member)
            if not method and not graph.memberBindings?[member] and not graph.propertyBindings?[member] then member = nil end
        end
    end
    local expected = graph.callbackContexts[fn]
    if expected and (expected.path or expected.source == 'type' or expected.source == 'return') then
        local signature, undeclared = vm:withEvaluation(ls.vm.expectedCallback, uri, ast, graph, expected)
        local value, knownNil = signatureInput(vm, signature, graph.methodSignatures[fn] ~= nil, index)
        if value ~= nil and ls.vm.isSpeculative(signature) then value = ls.vm.speculate(value) end
        if not expected.path and expected.source == 'type' then return value, knownNil end
        return callbackInput(vm, uri, graph, method, member, value, knownNil, undeclared)
    end
    local owner
    if graph.methodOwners[fn] then
        local value, knownNil
        value, knownNil, owner = methodInput(vm, uri, ast, graph, fn, index)
        if value ~= nil or knownNil then return value, knownNil end
    end
    local site = sites[fn]
    if not site then
        local value, knownNil = assignedInput(vm, uri, graph, fn, index)
        if value ~= nil or knownNil then
            return callbackInput(vm, uri, graph, method, member, value, knownNil)
        end
        local calls = graph.directCalls?[fn]
        if calls then
            local common = commonArgument(vm, uri, ast, graph, calls, index)
            if common ~= nil then return common end
        end
        local entry = graph.entryCalls?[fn]
        if entry then
            local forwarded = forwardedInput(vm, uri, ast, graph, fn, entry, index)
            if forwarded ~= nil then return forwarded end
        end
    elseif site.position == 0 then
        local value, complete, node = argumentAt(vm, uri, ast, site.callee, index)
        if complete and node and not ((method or member) and ls.vm.asType(value)?.type == 'any') then
            local declaration = graph.definitions[node]
            if declaration and type(value) == 'table' and not getmetatable(value) then
                if graph.capturedTableWrites?[declaration] then
                    return ls.vm.createIndexTable(ls.vm.typeValue('any'), ls.vm.typeValue('any'))
                end
                if (graph.fieldReadWrites[node] or graph.fieldWrites[1]) and vm.tableSources[value]?.uri == uri then
                    local fields = vm:withEvaluation(ls.vm.constructionAtRead, uri, node, value)
                    return fields or value
                end
            end
            return value, value == nil
        end
    else
        local callee, complete = vm:evaluate(uri, site.callee)
        if complete and callee then
            local kind = ast.kind[site.callee]
            local offset = (kind == 'method' or kind == 'safe-method') and 1 or 0
            local callable = ls.vm.resolveCallSite(vm, uri, site.callee, callee)
            if not callable then return nil end
            local position = ls.vm.forwardedPosition(callable, site.position + offset, index, vm)
            if position then
                local value, ready = argumentAt(vm, uri, ast, site.callee, position - offset)
                if ready then return value, value == nil end
                return nil
            end
            local callback = vm:withEvaluation(callbackSignature, uri, ast, site, callable, site.position + offset)
            if callback then
                local value, knownNil = callbackInput(vm, uri, graph, method, member,
                    parameterValue(ls.vm.signatureParameterAt(callback, index)))
                if ls.vm.isSpeculative(callee) or ls.vm.isSpeculative(callback) then
                    if value ~= nil then return ls.vm.speculate(value) end
                    return nil
                end
                return value, knownNil
            end
            if not diagnostic and ls.vm.isSignature(callable) then
                local hint = vm:withEvaluation(invokedArgument, uri, callable, site.position + offset, index, method)
                if hint then return hint end
            end
        end
    end
    if diagnostic then return nil end
    if method then
        local hint = ls.vm.speculateReceiver(vm, uri, method)
        if hint then return hint end
    end
    local argument = graph.argumentHints?[fn]?[index]
    if argument then
        local hint = ls.vm.speculateArgument(vm, uri, ast, graph, argument, method)
        if hint then return hint end
    end
    if owner then
        local hint = inputHint.override(vm, uri, ast, graph, fn, index, owner, method)
        if hint then return hint end
    end
    if member then
        local hint = ls.vm.speculateMemberOwner(vm, uri, graph, member, method)
        if hint or method or graph.memberBindings?[member] then return hint end
    end
    local fields = graph.parameterAssignments?[fn]?[index]
    if fields and not method and argument == nil then
        local candidate = assignment.infer(vm, uri, ast, graph, fields)
        if candidate then return ls.vm.speculate(candidate) end
    end
    return nil
end

--- 为展示复制具有唯一上下文的签名，调用继续使用原始签名。
---@async
---@param vm VM
---@param signature VM.Signature
---@return VM.Signature
function ls.vm.contextSignature(vm, signature)
    local uri, fn = signature.uri, signature.node
    local ast = uri and vm.files[uri]
    if not uri or not ast or not fn or ast.kind[fn] ~= 'function' then
        return signature
    end
    local graph = vm:getNodeGraph(uri, fn)
    if not graph then
        return signature
    end
    local copy
    for index, entry in ipairs(signature.parameters) do
        if signature.inferredParams?[index] or entry.type == 'any' and not entry.sourceType then
            local value, knownNil = ls.vm.contextParameter(vm, uri, ast, graph, fn, index)
            if (value ~= nil or knownNil) and not (signature.inferredParams?[index] and graph.directCalls?[fn]) then
                if not copy then
                    copy = ls.util.tableMerge({}, signature)
                    copy.parameters = ls.util.tableMerge({}, signature.parameters)
                    copy.returns = ls.util.tableMerge({}, signature.returns)
                    copy.generics = ls.util.tableMerge({}, signature.generics)
                end
                if type(value) == 'table' and not getmetatable(value) then
                    local fields = {}
                    for name, member in pairs(value) do
                        if type(name) == 'string' then
                            fields[#fields+1] = { name = name, value = member }
                        end
                    end
                    table.sort(fields, function (a, b) return a.name < b.name end)
                    value = ls.vm.createRecord(fields)
                end
                local typed = { type = ls.vm.valueType(value), value = value, bound = type(value) == 'table' or nil }
                copy.parameters[index] = { name = entry.name, type = typed.type, value = value, bound = typed.bound }
                if signature.inferredParams?[index] then
                    copy.generics[entry.type] = nil
                    for slot, position in pairs(signature.passthrough or {}) do
                        if position == index then
                            copy.returns[slot] = typed
                        end
                    end
                end
            end
        end
    end
    if signature.projectedField then
        if copy then
            local field = ls.vm.projectArgumentField(vm, copy.parameters[1].value, signature.projectedField)
            copy.generics.T = nil
            copy.returns[1] = { type = ls.vm.valueType(field), value = field }
        else
            copy = ls.util.tableMerge({}, signature)
            copy.parameters = { {
                name = signature.parameters[1].name,
                type = '{ ' .. signature.projectedField .. ': T }',
            } }
        end
    end
    return copy or signature
end
