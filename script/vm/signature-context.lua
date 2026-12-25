local guide = require 'parser.guide'
local classField = require 'vm.class-field'
local appendFlow = require 'vm.flow-append'

---@class VM.Graph
---@field uniqueCalls? table<integer, VM.UniqueCall>
---@field parameterMethods? table<integer, table<integer, VM.ReceiverMethods>>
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

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, VM.UniqueCall>
local function indexUses(ast, graph)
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
            if ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method' then
                local receiver = ast.first[callee]
                local declaration = graph.definitions[receiver]
                local slot = graph.parameters[declaration]
                if slot and not slot.typeNode and not graph.reassignedLocals[declaration] then
                    local key = ast.data[ast.next[receiver]]
                    if type(key) == 'string' then
                        graph.parameterMethods = graph.parameterMethods or {}
                        local methods = graph.parameterMethods[slot.functionNode] or {}
                        graph.parameterMethods[slot.functionNode] = methods
                        local previous = methods[slot.index]
                        if not previous then
                            methods[slot.index] = key
                        elseif type(previous) == 'table' then
                            previous[key] = true
                        elseif previous ~= key then
                            methods[slot.index] = { [previous] = true, [key] = true }
                        end
                    end
                end
            end
            local current, index = callee, 0
            while current do
                local argument = current
                while ast.kind[argument] == 'paren' do
                    argument = ast.first[argument]
                end
                local declaration = graph.definitions[argument]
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
        local key = receiver and ast.kind[ast.next[receiver]]
        local fn = write.initializer
        local kind = ast.kind[write.target]
        if type(fn) == 'number' and (kind == 'field' or kind == 'index' or kind == 'method') then
            while ast.kind[fn] == 'paren' do fn = ast.first[fn] end
            if  ast.kind[fn] == 'function'
            and (not graph.methodOwners[fn] or ast.kind[receiver] == 'field'
                or graph.declaredTypes[declaration] or ast.kind[graph.declaredInitializers[declaration]] == 'field') then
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
    graph.directCalls = direct
    graph.uniqueCalls = sites
    return sites
end

---@param ast LuaParser.Ast
---@param callee integer
---@param index integer
---@return integer?
local function directArgument(ast, callee, index)
    local node = callee
    for _ = 1, index do
        node = ast.next[node]
        if not node then return nil end
    end
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    return node
end

--- 取局部函数唯一直接调用的实参及调用位置。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@param index integer
---@return integer? argument
---@return integer? callee
function ls.vm.uniqueCallArgument(ast, graph, fn, index)
    local sites = graph.uniqueCalls or indexUses(ast, graph)
    local site = sites[fn]
    if not site or site.position ~= 0 then return nil end
    return directArgument(ast, site.callee, index), site.callee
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
local function parameterValue(entry)
    if not entry or entry.generic or entry.expression or entry.spread then return nil end
    if entry.inputValue ~= nil then return entry.inputValue end
    if entry.value ~= nil then return entry.value end
    return ls.vm.typeValue(entry.type)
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
local function signatureInput(vm, signature, colon, index)
    if not signature then return nil end
    local declaration = signature.uri and vm.files[signature.uri]
    if colon and declaration and ls.vm.hasExplicitReceiver(declaration, signature) then
        index = index + 1
    elseif index == 0 then
        return nil
    end
    return parameterValue(signature.parameters[index])
end

---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param fn integer
---@param index integer
---@return VM.Value?
local function assignedInput(vm, uri, graph, fn, index)
    local target = graph.assignedCallbacks?[fn]
    if not target then return nil end
    local field, complete, direction = ls.vm.getFieldExpectedValue(vm, uri, target)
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
local function methodInput(vm, uri, ast, graph, fn, index)
    local receiver = graph.methodOwners[fn]
    local source, class = vm:getClassTypeDeclaration(uri, receiver)
    if not source or not class then return nil end
    local owner = ls.vm.asType(ls.vm.evaluateType(vm, source, class))
    if not owner?.classes then return nil end
    local name = ast.data[ast.next[receiver]]
    local field, complete = classField.evaluateClassField(vm, owner.classes, name, false, owner.arguments, {
        source = 'annotations',
        hideInheritedPrivate = true,
    })
    if not complete then return nil end
    return signatureInput(vm, fixedSignature(field), graph.methodSignatures[fn] ~= nil, index)
end

---@async
---@param vm VM
---@param signatures VM.Signature[]
---@param arguments VM.ValuePack
---@param position integer
---@return VM.Signature?
local function forwardedCallback(vm, signatures, arguments, position)
    local target, index
    for _, signature in ipairs(signatures) do
        local forwarding = signature.forwarding
        if forwarding then
            local offset = ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0
            local source = forwarding.callback + offset
            local slot = position - forwarding.first - offset + 1
            if slot < 1 or target and (target ~= source or index ~= slot) then return nil end
            target, index = source, slot
        else
            local entry = ls.vm.signatureParameterAt(ls.vm.signatureForCall(vm, signature, false), position)
            if entry and (entry.type ~= 'any' or entry.expression or entry.generic) then return nil end
        end
    end
    if not target then return nil end
    local signature = fixedSignature(arguments[target])
    if not signature then return nil end
    return fixedSignature(ls.vm.signatureForCall(vm, signature, false).parameters[index]?.value)
end

---@param vm VM
---@param signature VM.Signature
---@param position integer
---@return boolean
local function deferredSlot(vm, signature, position)
    if ls.vm.hasImplicitReceiver(vm, signature) then position = position - 1 end
    return position > 0 and ls.vm.signatureParameterAt(signature, position)?.deferred == true
end

---@param signature VM.Signature
---@param slot integer
---@return boolean
local function writesSlot(signature, slot)
    if not signature.effects then return false end
    for _, effect in ipairs(signature.effects) do
        if effect.receiver == slot then return true end
    end
    return false
end

local function mutableSlot(vm, signature, position)
    if ls.vm.hasImplicitReceiver(vm, signature) then
        if position == 1 then return signature.receiver?.mutable == true end
        position = position - 1
    end
    local entry = ls.vm.signatureParameterAt(signature, position)
    return entry?.mutable == true and not entry?.readonly and not writesSlot(signature, position)
end

---@async
local function mayAddElements(vm, signature, position)
    local slot = position
    if ls.vm.hasImplicitReceiver(vm, signature) then slot = slot - 1 end
    if slot <= 0 or writesSlot(signature, slot) then return false end
    local entry = ls.vm.signatureParameterAt(signature, slot)
    if not entry or entry.readonly or not entry.value then return false end
    local item = ls.vm.filterNil(entry.value, false)
    return ls.vm.asType(ls.vm.expandAliases(item))?.array ~= nil
end

local function changesList(vm, signature, position)
    if mutableSlot(vm, signature, position) then return true end
    if ls.vm.hasImplicitReceiver(vm, signature) then position = position - 1 end
    return writesSlot(signature, position)
end

local function unknownEffect(test)
    return test ~= mayAddElements and test ~= mutableSlot and test ~= changesList
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param signatures VM.Signature[]
---@param position integer
---@param test async fun(vm: VM, signature: VM.Signature, position: integer): boolean
---@return boolean
local function overloadEffect(context, uri, ast, callee, signatures, position, test)
    local incomplete = test == deferredSlot and position or nil
    local call, complete = ls.vm.evaluateCallArguments(context, uri, ast, callee, incomplete)
    if not complete or not call or call.arguments.alternatives then return unknownEffect(test) end
    call.contextArgument = incomplete
    local matches = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, signatures, call)
    if not matches or #matches == 0 then return unknownEffect(test) end
    for _, match in ipairs(matches) do
        if test(context.vm, match, position) then return true end
    end
    return false
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param position integer
---@param value? VM.Value
---@param test async fun(vm: VM, signature: VM.Signature, position: integer): boolean
---@return boolean
local function argumentEffect(vm, uri, ast, callee, position, value, test)
    local callable = ls.vm.resolveCallable(vm, value)
    if not callable then return test ~= deferredSlot and unknownEffect(test) end
    if ls.vm.isSignature(callable) then return test(vm, callable, position) end
    local signatures = callable.signatures
    local result
    for _, signature in ipairs(signatures) do
        local current = test(vm, signature, position)
        if result ~= nil and result ~= current then
            return vm:withEvaluation(overloadEffect, uri, ast, callee, signatures, position, test)
        end
        result = current
    end
    return result == true
end

local function canSkipWrite(vm, signature, position)
    return not changesList(vm, signature, position)
end

--- 只有所有匹配签名都承诺写入该实参时才认定调用违反只读约束。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param position integer
---@return boolean
function ls.vm.writesArgument(vm, uri, ast, callee, position)
    local value, ready = vm:evaluate(uri, callee)
    return ready and argumentEffect(vm, uri, ast, callee, position, value, canSkipWrite) == false
end

local function mayAddFields(vm, signature, position)
    local slot = position
    if ls.vm.hasImplicitReceiver(vm, signature) then slot = slot - 1 end
    if slot > 0 and ls.vm.signatureParameterAt(signature, slot)?.readonly then return false end
    return not writesSlot(signature, slot)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param position integer
---@param test async fun(vm: VM, signature: VM.Signature, position: integer): boolean
---@return boolean
local function callMayWrite(context, uri, ast, callee, position, test)
    local value, complete = ls.vm.evaluateNode(context, uri, callee)
    local expanded, resolved
    if complete then expanded, resolved = ls.vm.expandAliases(value) end
    if not resolved then return unknownEffect(test) end
    local union = ls.vm.asUnion(expanded)
    if not union then
        return argumentEffect(context.vm, uri, ast, callee, position, expanded, test)
    end
    for member in union:each() do
        if member and argumentEffect(context.vm, uri, ast, callee, position, member, test) then return true end
    end
    return false
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param receiver integer
---@return boolean
local function mayWriteBeforeCallback(context, uri, ast, graph, receiver)
    local binding = appendFlow.capturedEmptyTable(ast, graph, receiver)
    if not binding then return false end
    local sites = graph.uniqueCalls or indexUses(ast, graph)
    local site = sites[graph.readOwners[receiver]]
    if not site or site.position == 0 then return false end
    local callee = site.callee
    local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
    local current, position = ast.next[callee], method and 2 or 1
    while current do
        local arg = current
        while ast.kind[arg] == 'paren' do arg = ast.first[arg] end
        if ast.kind[arg] == 'read' and graph.definitions[arg] == binding
        and callMayWrite(context, uri, ast, callee, position, mayAddFields) then
            return true
        end
        current, position = ast.next[current], position + 1
    end
    return false
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver? integer
---@param test async fun(vm: VM, signature: VM.Signature, position: integer): boolean
---@return boolean
local function mayWriteArgument(context, uri, ast, receiver, test)
    if not receiver or ast.kind[receiver] ~= 'read' then return false end
    local graph = context.vm:getGraph(uri)
    if not graph then return false end
    local plan = graph.tableArguments?[receiver]
    while plan do
        for index, step in ipairs(plan.steps) do
            if plan.mask & (1 << (index - 1)) ~= 0
            and callMayWrite(context, uri, ast, step.callee, step.position, test) then
                return true
            end
        end
        plan = plan.previous
    end
    return test == mayAddFields and mayWriteBeforeCallback(context, uri, ast, graph, receiver)
end

--- 按调用实际匹配的签名判断读点前是否显式允许改写这个实参。
---@async
---@param vm VM
---@param uri Uri
---@param changes VM.TableArgument[]
---@param after? integer 只检查断言之后的调用
---@return boolean
function ls.vm.argumentMutated(vm, uri, changes, after)
    local ast = assert(vm.files[uri])
    local start = after and guide.getRange(ast, after)
    for _, step in ipairs(changes) do
        if (not start or guide.getRange(ast, step.callee) > start)
        and vm:withEvaluation(callMayWrite, uri, ast, step.callee, step.position, mutableSlot) then
            return true
        end
    end
    return false
end

--- 检查局部列表在迭代前是否传给可能改写元素的调用。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver integer
---@return boolean
function ls.vm.mayChangeList(context, uri, ast, receiver)
    return mayWriteArgument(context, uri, ast, receiver, changesList)
end

--- 仅在未注解局部表缺少字段时检查可达调用是否可能补充未知字段。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver? integer
---@return boolean
function ls.vm.mayWriteTableArgument(context, uri, ast, receiver)
    return mayWriteArgument(context, uri, ast, receiver, mayAddFields)
end

--- 检查局部空表在读点前是否作为可写数组传入调用。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver? integer
---@return boolean
function ls.vm.mayWriteArrayArgument(context, uri, ast, receiver)
    return mayWriteArgument(context, uri, ast, receiver, mayAddElements)
end

--- 按调用实际匹配的形参检查内联回调是否可能延迟执行。
---@async
---@param vm VM
---@param uri Uri
---@param site VM.UniqueCall
---@return boolean
function ls.vm.isDeferredCallback(vm, uri, site)
    local ast = assert(vm.files[uri])
    local kind = ast.kind[site.callee]
    local position = site.position + ((kind == 'method' or kind == 'safe-method') and 1 or 0)
    local value, complete = vm:evaluate(uri, site.callee)
    if not complete then return false end
    local expanded, resolved = ls.vm.expandAliases(value)
    if not resolved then return false end
    local union = ls.vm.asUnion(expanded)
    if not union then return argumentEffect(vm, uri, ast, site.callee, position, expanded, deferredSlot) end
    for _, member in union:each() do
        if member and argumentEffect(vm, uri, ast, site.callee, position, member, deferredSlot) then return true end
    end
    return false
end

---@async
---@param value? VM.Value
---@return VM.Signature?
local function callbackBranch(value)
    if value == nil then return nil end
    if ls.vm.isSignature(value) then
        return value
    end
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
            if  kind ~= 'table' and kind ~= 'string' and kind ~= 'number'
            and kind ~= 'integer' and kind ~= 'boolean' then
                return nil
            end
        end
    end
    return signature
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param callable VM.Signature|VM.OverloadSet
---@param position integer
---@return VM.Signature?
local function callbackSignature(context, uri, ast, callee, callable, position)
    local vm = context.vm
    if not callable.signatures and not callable.forwarding then
        local entry = ls.vm.signatureForCall(vm, callable, false).parameters[position]
        if not entry?.expression then return callbackBranch(entry?.value) end
    end
    local call, complete = ls.vm.evaluateCallArguments(context, uri, ast, callee, position)
    if not complete or not call or call.arguments.alternatives then return nil end
    if ls.vm.isOverloadSet(callable) then
        local signatures = callable.signatures
        local forwarded = forwardedCallback(vm, signatures, call.arguments, position)
        if forwarded then return forwarded end
        call.contextArgument = position
        local matches = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, signatures, call)
        if not matches or #matches == 0 then return nil end
        if #matches > 1 then
            if not matches[#matches].fieldDepth then return nil end
            local shared
            for _, match in ipairs(matches) do
                local entry = ls.vm.signatureForCall(vm, match, false).parameters[position]
                if not entry or entry.expression or not entry.value then return nil end
                if shared and not ls.vm.sameTypeMember(shared, entry.value) then return nil end
                shared = entry.value
            end
            return callbackBranch(shared)
        end
        callable = matches[1]
    end
    if callable.forwarding and position >= callable.forwarding.first + (ls.vm.hasImplicitReceiver(vm, callable) and 1 or 0) then
        return forwardedCallback(vm, { callable }, call.arguments, position)
    end
    local entry = ls.vm.signatureForCall(vm, callable, false).parameters[position]
    if entry?.expression then
        local value, resolved = ls.vm.inferExpectedParameter(context, uri, ast, callable, entry, call, position)
        if not resolved then return nil end
        return callbackBranch(value)
    end
    return callbackBranch(entry?.value)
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
function ls.vm.contextParameter(vm, uri, ast, graph, fn, index)
    if index == 0 then
        if not graph.uniqueCalls then indexUses(ast, graph) end
        return assignedInput(vm, uri, graph, fn, index)
    end
    local annotation = graph.signatures[fn]
    if annotation and ls.vm.hasOverloads(ast, annotation) then
        local value = ls.vm.overloadInput(vm, uri, graph, fn, index)
        return value
    end
    if graph.methodOwners[fn] then
        local value = methodInput(vm, uri, ast, graph, fn, index)
        if value ~= nil then return value end
    end
    local sites = graph.uniqueCalls or indexUses(ast, graph)
    local site = sites[fn]
    local method = graph.parameterMethods?[fn]?[index]
    if not site then
        local value = assignedInput(vm, uri, graph, fn, index)
        if value ~= nil then return value end
        local lookup = graph.lookupCallbacks?[fn]
        if lookup then
            return vm:withEvaluation(ls.vm.lookupCallbackInput, uri, ast, lookup, index)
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
        local node = directArgument(ast, site.callee, index)
        if node then
            local value, complete = vm:evaluate(uri, node)
            if complete and not (method and ls.vm.asType(value)?.type == 'any') then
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
                return value
            end
        end
    else
        local callee, complete = vm:evaluate(uri, site.callee)
        if complete and callee then
            local kind = ast.kind[site.callee]
            local offset = (kind == 'method' or kind == 'safe-method') and 1 or 0
            local position = ls.vm.forwardedPosition(callee, site.position + offset, index)
            if position then
                local node = site.callee
                for _ = 1, position - offset do node = ast.next[node] end
                if node then
                    local value, resolved = vm:evaluate(uri, node)
                    if resolved then return value end
                end
            end
            local callable = ls.vm.resolveCallable(vm, callee)
            if not callable then return nil end
            local callback = vm:withEvaluation(callbackSignature, uri, ast, site.callee, callable, site.position + offset)
            if callback then
                local value = parameterValue(ls.vm.signatureParameterAt(callback, index))
                if value ~= nil and ls.vm.isSpeculative(callee) then return ls.vm.speculate(value) end
                return value
            end
        end
    end
    if method then return ls.vm.speculateReceiver(vm, uri, method) end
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
    local graph = vm:getGraph(uri)
    if not graph then
        return signature
    end
    local copy
    for index, entry in ipairs(signature.parameters) do
        if signature.inferredParams?[index] or entry.type == 'any' and not entry.sourceType then
            local value = ls.vm.contextParameter(vm, uri, ast, graph, fn, index)
            if value ~= nil and not (signature.inferredParams?[index] and graph.directCalls?[fn]) then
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
