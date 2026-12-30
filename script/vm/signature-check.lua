local parameterInput = require 'vm.signature-declaration'.parameterInput
local bindingInputs = require 'vm.signature-binding'
local dependentInput = bindingInputs.dependentInput
local collectInputs = bindingInputs.collectInputs
local expectedParameter = require 'vm.signature-instance'.expectedParameter

---@param signature VM.Signature
---@param tail? VM.Signature
---@return integer
local function inputCount(signature, tail)
    if signature.variadic and (tail or signature).variadicExpression then
        return #signature.parameters + 1
    end
    return #signature.parameters
end

---@param signature VM.Signature
---@param slot integer
---@param tail? VM.Signature
---@return VM.SignatureEntry
local function inputDeclaration(signature, slot, tail)
    if slot == 0 then return assert(signature.receiver) end
    return signature.parameters[slot] or {
        type = 'any', expression = (tail or signature).variadicExpression, variadic = true, repeated = true,
    }
end

---@async
---@param vm VM
---@param uri Uri
---@param signature VM.Signature
---@param instance VM.Signature
---@param classes table<integer, VM.Type>
---@param call VM.CallArguments
---@param first? integer
local function checkClassInputs(vm, uri, signature, instance, classes, call, first)
    if call.arguments.alternatives then return end
    local inference = New 'VM.SignatureInference' (vm, signature, uri, call.tableValueNodes)
    local offset = collectInputs(inference, call.arguments, call.tableLiterals or {}, nil, classes)
    if not offset then return end
    local tail = signature.parameters[#signature.parameters]
    local expanded
    if tail?.variadic and not tail?.repeated and tail?.expression and not classes[#signature.parameters] then
        local value, complete = parameterInput(vm, signature, tail, inference.receiverBindings)
        if not complete then return end
        local _, array = ls.vm.signatureInputElement(tail, value)
        expanded = array
    end
    if not inference:collectVariadicInputs(call, offset, classes, expanded) then return end
    if not first and not next(inference.bindings) then return end
    for slot, class in pairs(classes) do
        local entry = inputDeclaration(signature, slot)
        local start = slot + offset
        local last = entry.variadic and call.arguments.n or start
        if start > last then goto continue end
        local value, complete = parameterInput(vm, signature, entry, inference.bindings)
        if not complete then goto continue end
        value = ls.vm.signatureInputElement(entry, value)
        local fallback
        if first and entry.variadic then
            local declared = parameterInput(vm, signature, entry, inference.receiverBindings)
            fallback = ls.vm.signatureInputElement(entry, declared)
        end
        local conflict, ordinary
        for position = start, last do
            local actual = call.arguments[position]
            if type(actual) ~= 'table' then goto nextPosition end
            local expected
            if ls.vm.classArgumentConflict(vm, actual, class, value) then
                conflict = conflict or { type = ls.vm.valueType(value), value = value, optional = entry.optional }
                expected = conflict
            elseif fallback ~= nil then
                ordinary = ordinary or { type = ls.vm.valueType(fallback), value = fallback, optional = entry.optional }
                expected = ordinary
            end
            if expected then
                local index = first and first + position - 1 or position - offset
                instance.checkedInputs = instance.checkedInputs or {}
                instance.checkedInputs[index] = expected
            end
            ::nextPosition::
        end
        ::continue::
    end
end

---@param signature VM.Signature
---@return VM.Signature
local function copyForCheck(signature)
    local instance = ls.util.tableMerge({}, signature)
    instance.parameters = table.move(signature.parameters, 1, #signature.parameters, 1, {})
    return instance
end

---@async
---@param vm VM
---@param target VM.Signature
---@return table<integer, VM.Type>?
local function forwardedClasses(vm, target)
    local classes
    for index = 1, inputCount(target) do
        local entry = inputDeclaration(target, index)
        if entry ~= target.receiver and entry.expression then
            local value, complete = parameterInput(vm, target, entry)
            local item = ls.vm.signatureInputElement(entry, value)
            local class = complete and ls.vm.genericParameterClass(item)
            if class then
                classes = classes or {}
                classes[index] = class
            end
        end
    end
    return classes
end

---@param signature VM.Signature
---@param item? VM.Value
---@return boolean
local function needsCallbackClasses(signature, item)
    local shape = ls.vm.asType(item)
    if not ls.vm.isSignature(item) and not ls.vm.asUnion(item) and not shape?.fields and not shape?.aliases then
        return false
    end
    for _, constraint in pairs(signature.generics) do
        if type(constraint) == 'number' then return true end
    end
    return false
end

---@async
---@param vm VM
---@param uri Uri
---@param signature VM.Signature
---@param call? VM.CallArguments
---@return table<integer, table<string, VM.ValuePack?>>
local function callbackClassChecks(vm, uri, signature, call)
    if not call or call.arguments.alternatives then return {} end
    local inference = New 'VM.SignatureInference' (vm, signature, uri, call.tableValueNodes)
    inference.ambiguousCallbacks = call.ambiguousCallbacks
    inference.callbackChecks = {}
    local offset, pending = collectInputs(inference, call.arguments, call.tableLiterals or {})
    if not offset or pending and not inference:inferPendingCallbacks(pending) then return {} end
    return inference:checkedCallbackClasses()
end

--- 按声明约束检查复合形参，回调与泛型类额外使用本次调用的独立输入。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param signature VM.Signature
---@return VM.Signature
function ls.vm.argumentCheckSignature(vm, uri, ast, callee, signature)
    if not next(signature.generics) then return signature end
    local receiverBindings
    local fullCall
    if signature.receiver?.expression then
        fullCall = vm:withEvaluation(ls.vm.evaluateCallArguments, uri, ast, callee)
        if fullCall and fullCall.arguments.n > 0 and not fullCall.arguments.alternatives then
            local inference = New 'VM.SignatureInference' (vm, signature, uri)
            if inference:bindReceiver(fullCall.arguments) then
                receiverBindings = inference.receiverBindings
            end
        end
    end
    local instance
    ---@type table<integer, VM.Type>?
    local classes
    local first = signature.receiver?.expression and 0 or 1
    local input = signature.forwardedInput
    local count = inputCount(signature, input?.signature)
    local directChecks, forwardedChecks
    local expand
    for index = first, count do
        local forwarded = input and index >= input.first and input.signature or nil
        local extra = index > #signature.parameters
        local entry = inputDeclaration(signature, index, forwarded)
        if not entry.expression and not (entry.generic and (forwarded or receiverBindings?[entry.type])) then goto continue end
        local value, complete, item, checks
        local dependent = index > 0 and entry ~= signature.receiver and dependentInput(vm, forwarded or signature, entry)
        if dependent then
            value, complete = vm:withEvaluation(function (context) ---@async
                fullCall = fullCall or ls.vm.evaluateCallArguments(context, uri, ast, callee)
                if not fullCall or fullCall.arguments.alternatives?[2] then return nil, false end
                local call = fullCall
                if forwarded and input then
                    local start = input.first + (ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0)
                    call = ls.vm.forwardedCall(fullCall, start)
                end
                return expectedParameter(context, uri, ast, forwarded or signature, entry, call)
            end)
        elseif forwarded then
            value, complete = parameterInput(vm, forwarded, entry)
        else
            value, complete = parameterInput(vm, signature, entry, receiverBindings)
        end
        if not complete then goto continue end
        if dependent then goto checked end
        item = ls.vm.signatureInputElement(entry, value)
        if index > 0 and entry.expression and entry ~= signature.receiver and needsCallbackClasses(forwarded or signature, item) then
            fullCall = fullCall or vm:withEvaluation(ls.vm.evaluateCallArguments, uri, ast, callee)
            if forwarded and input then
                if not forwardedChecks and fullCall and not fullCall.arguments.alternatives then
                    local start = input.first + (ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0)
                    forwardedChecks = callbackClassChecks(vm, uri, forwarded, ls.vm.forwardedCall(fullCall, start))
                end
                checks = forwardedChecks?[entry.expression]
            else
                directChecks = directChecks or callbackClassChecks(vm, uri, signature, fullCall)
                checks = directChecks[entry.expression]
            end
        end
        if (not forwarded or extra) and index > 0 and ls.vm.callbackBranch(item, vm, forwarded or signature, entry.expression) then
            local offset = ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0
            local position = index + offset
            local inferred, ready = vm:withEvaluation(function (context) ---@async
                fullCall = fullCall or ls.vm.evaluateCallArguments(context, uri, ast, callee)
                local call = fullCall or ls.vm.evaluateCallArguments(context, uri, ast, callee, position)
                if not call or call.arguments.alternatives then return nil, false end
                if forwarded and input then
                    call = ls.vm.forwardedCall(call, input.first + offset)
                    position = index - input.first + 1
                end
                return expectedParameter(context, uri, ast, forwarded or signature, entry, call, position, checks)
            end)
            if ready then value = inferred end
        elseif checks then
            local bindings = not forwarded and receiverBindings and ls.util.tableMerge(checks, receiverBindings) or checks
            local inferred, ready = parameterInput(vm, forwarded or signature, entry, bindings)
            if ready then value = inferred end
        elseif not forwarded and index > 0 and entry ~= signature.receiver and entry.expression and count > 1 then
            local class = ls.vm.genericParameterClass(item)
            if class then
                classes = classes or {}
                classes[index] = class
            end
        end
        ::checked::
        instance = instance or copyForCheck(signature)
        if extra then
            instance.variadicType = ls.vm.valueType(value)
            instance.variadicValue = value
            goto continue
        end
        if entry.variadic and not entry.repeated and entry.expression then expand = true end
        local parameter = ls.util.tableMerge({}, entry)
        parameter.type = ls.vm.valueType(value)
        parameter.value = value
        if index == 0 then
            instance.receiver = parameter
        else
            instance.parameters[index] = parameter
        end
        ::continue::
    end
    local innerClasses = input and inputCount(input.signature) > 1 and next(input.signature.generics)
                     and forwardedClasses(vm, input.signature)
    if classes or innerClasses then
        fullCall = fullCall or vm:withEvaluation(ls.vm.evaluateCallArguments, uri, ast, callee)
        if fullCall and not fullCall.arguments.alternatives then
            instance = instance or copyForCheck(signature)
            if classes then
                checkClassInputs(vm, uri, signature, instance, classes, fullCall)
            end
            if input and innerClasses then
                local first = input.first + (ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0)
                local inner = ls.vm.forwardedCall(fullCall, first)
                checkClassInputs(vm, uri, input.signature, instance, innerClasses, inner, input.first)
            end
        end
    end
    if expand and instance then return ls.vm.expandSignaturePacks(instance) or instance end
    return instance or signature
end
