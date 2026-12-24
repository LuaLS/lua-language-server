---@alias VM.Forwarding { callback: integer, first: integer, returns?: string }

--- 从回调和外层变参共享的泛型包识别转发关系。
---@param ast LuaParser.Ast
---@param signature VM.Signature
---@return VM.Forwarding?
function ls.vm.forwardingOf(ast, signature)
    local parameters = signature.parameters
    local tail = parameters[#parameters]
    if not tail?.genericPack then return nil end
    local function identify(i, parameter)
        local node = parameter.expression or parameter.sourceType
        if ast.kind[node] ~= 'cat-function' then return nil end
        local params = ast.first[node]
        if ast.kind[params] == 'cat-async-params' then params = ast.next[params] end
        if ast.kind[params] ~= 'cat-params' then return nil end
        local entry = ast.first[params]
        if not entry or ast.next[entry] then return nil end
        local pack = ast.first[entry]
        if ast.kind[pack] == 'cat-entry-name' then pack = ast.next[pack] end
        if ast.kind[pack] ~= 'cat-param-pack' or ast.data[pack] ~= tail.type then return nil end
        local result = ast.first[ast.next[params]]
        local child = ast.first[result]
        if ast.kind[child] == 'cat-entry-name' then child = ast.next[child] end
        local returns = ast.data[result] == 'spread' and ast.data[child] or nil
        return { callback = i, first = #parameters, returns = returns }
    end
    for i, parameter in ipairs(parameters) do
        local forwarding = identify(i, parameter)
        if forwarding then return forwarding end
    end
    return nil
end

---@param call VM.CallArguments
---@param first integer
---@return VM.CallArguments
local function forwardedCall(call, first)
    local values = call.arguments
    local tail = { n = math.max(0, values.n - first + 1), variadic = values.variadic }
    table.move(values, first, values.n, 1, tail)
    local literals = {}
    if call.tableLiterals then
        table.move(call.tableLiterals, first, values.n, 1, literals)
    end
    local bases = call.literalBases and table.move(call.literalBases, first, values.n, 1, {})
    return { arguments = tail, tableLiterals = literals, literalBases = bases, tableValueNodes = call.tableValueNodes }
end

---@async
local function specialize(context, uri, ast, callee, signature, call, forwarding)
    local offset = ls.vm.hasImplicitReceiver(context.vm, signature) and 1 or 0
    local callback = call.arguments[forwarding.callback + offset]
    local callable = ls.vm.resolveCallable(context.vm, callback)
    if not callable then return signature end
    local inner = forwardedCall(call, forwarding.first + offset)
    local signatures = callable.signatures or { callable }
    if #signatures > 1 then
        signatures = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, signatures, inner)
        if not signatures or not signatures[1] then return signature end
    end
    local returns, selected = {}, nil
    for _, candidate in ipairs(signatures) do
        local result = ls.vm.evaluateSignatureCall(context, uri, ast, callee, candidate, inner)
        if result then
            local resolved = result.signature or candidate
            selected = selected or resolved
            returns[#returns+1] = ls.vm.unresolvedCallbackReturns(resolved) or result
        end
    end
    local declaration = ls.vm.signatureForCall(context.vm, signatures[1], false)
    if selected and selected ~= signatures[1] then
        selected = ls.vm.signatureForCall(context.vm, selected, false)
    else
        selected = declaration
    end
    local instance = ls.util.tableMerge({}, signature)
    instance.forwarding = nil
    instance.forwardedParameters = { first = forwarding.first, signature = declaration }
    instance.parameters = table.move(signature.parameters, 1, forwarding.first-1, 1, {})
    instance.parameters[forwarding.callback] = {
        name = signature.parameters[forwarding.callback].name,
        deferred = signature.parameters[forwarding.callback].deferred,
        readonly = signature.parameters[forwarding.callback].readonly,
        mutable = signature.parameters[forwarding.callback].mutable,
        type = 'function', value = callback, bound = true,
    }
    table.move(selected.parameters, 1, #selected.parameters, forwarding.first, instance.parameters)
    instance.variadic = selected.variadic
    instance.variadicType = selected.variadicType
    instance.variadicValue = selected.variadicValue
    instance.variadicName = selected.variadicName
    instance.variadicDeferred = selected.variadicDeferred
    instance.variadicReadonly = selected.variadicReadonly
    instance.variadicMutable = selected.variadicMutable
    instance.generics = ls.util.tableMerge({}, signature.generics)
    instance.generics[signature.parameters[forwarding.first].type] = nil
    if forwarding.returns and #returns > 0 then
        instance.returns = {}
        for index, entry in ipairs(signature.returns) do
            if entry.spread and entry.type == forwarding.returns then
                local pack = #returns == 1 and returns[1] or ls.vm.mergeReturnPacks(returns)
                instance.returns[index] = { type = 'any', pack = pack, spread = true }
            else
                instance.returns[index] = entry
            end
        end
        instance.generics[forwarding.returns] = nil
    end
    return instance
end

--- 按本次转发实参选择回调签名，重用其形参和返回序列。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param signature VM.Signature
---@param call VM.CallArguments
---@return VM.Signature
function ls.vm.forwardedSignature(context, uri, ast, callee, signature, call)
    local forwarding = signature.forwarding
    if not forwarding or context.forwarding?[signature] then return signature end
    local active = context.forwarding or {}
    context.forwarding = active
    active[signature] = true
    local result = specialize(context, uri, ast, callee, signature, call, forwarding)
    active[signature] = nil
    return result
end

--- 按唯一读点将转发的实参位置映射到未注解的回调形参。
---@param callable VM.Value
---@param position integer
---@param index integer
---@return integer?
function ls.vm.forwardedPosition(callable, position, index)
    if not ls.vm.isFunctionSignature(callable) then return nil end
    local result
    for _, signature in ipairs(callable.signatures or { callable }) do
        local forwarding = signature.forwarding
        if forwarding and forwarding.callback == position then
            local target = forwarding.first + index - 1
            if result and result ~= target then return nil end
            result = target
        end
    end
    return result
end

--- 为当前调用的诊断取出实际转发的回调形参，后续检查共用同一结果。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param callable? VM.Signature|VM.OverloadSet
---@return VM.Signature|VM.OverloadSet|nil
function ls.vm.callSiteParameters(vm, uri, ast, callee, callable)
    if not callable then return nil end
    local signatures = callable.signatures
    if not callable.forwarding then
        if not signatures then return callable end
        local found = false
        for _, candidate in ipairs(signatures) do
            if candidate.forwarding then found = true break end
        end
        if not found then return callable end
    end
    return vm:withEvaluation(function (context) ---@async
        local call = ls.vm.evaluateCallArguments(context, uri, ast, callee)
        if not call then return callable end
        if ls.vm.isSignature(callable) then
            return ls.vm.forwardedSignature(context, uri, ast, callee, callable, call)
        end
        local result = {}
        for index, candidate in ipairs(callable.signatures) do
            result[index] = ls.vm.forwardedSignature(context, uri, ast, callee, candidate, call)
        end
        return ls.vm.createOverloadSet(result)
    end)
end

--- 按调用签名的形参位置找原始声明，转发位置沿用回调的类型参数和声明文件。
---@param signature VM.Signature
---@param index integer
---@return VM.Signature
---@return VM.SignatureEntry?
function ls.vm.parameterOrigin(signature, index)
    local source = signature.forwardedParameters
    if source and index >= source.first then
        index = index - source.first + 1
        signature = source.signature
    end
    return signature, signature.parameters[index]
end
