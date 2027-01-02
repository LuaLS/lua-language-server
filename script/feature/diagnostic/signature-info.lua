local M = {}

---@type table<LuaParser.Ast, table<integer, true>>
local receiverParametersBySnapshot = setmetatable({}, { __mode = 'k' })

--- 判断签名是否包含显式接收者槽位。
---@async
---@param vm VM
---@param signature VM.Signature
---@return boolean
local function hasDeclaredReceiverParameter(vm, signature)
    local uri, node = signature.uri, signature.node
    local sourceAst = uri and vm.files[uri]
    if not sourceAst then
        return false
    end
    if ls.vm.hasExplicitReceiver(sourceAst, signature) then
        return true
    end
    local functions = receiverParametersBySnapshot[sourceAst]
    if not functions then
        functions = {}
        local checkpoint = ls.await.step(500)
        for declaration, kind in ipairs(sourceAst.kind) do
            checkpoint()
            if kind == 'function-declaration' or kind == 'global-function' or kind == 'local-function' then
                local target = sourceAst.first[declaration]
                local functionNode = target and sourceAst.next[target]
                local targetKind = target and sourceAst.kind[target]
                if functionNode
                and (targetKind == 'field' or targetKind == 'safe-field' or targetKind == 'name' or targetKind == 'read') then
                    functions[functionNode] = true
                end
            end
        end
        receiverParametersBySnapshot[sourceAst] = functions
    end
    return functions[node] == true
end

--- 将书写实参序号换算为声明形参序号。点号调用需越过隐含的接收者，冒号调用已传入接收者。
---@async
---@param vm VM
---@param signature VM.Signature
---@param method boolean
---@return integer
function M.parameterOffset(vm, signature, method)
    if ls.vm.isMethodSignature(vm, signature) then
        return (method and 1 or 0) - (ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0)
    end
    return method and (signature.boundCall or hasDeclaredReceiverParameter(vm, signature)) and 1 or 0
end

--- 遍历值中的全部函数签名。
---@async
---@param value? VM.Value
---@param callback async fun(signature: VM.Signature)
---@return boolean found
function M.each(value, callback)
    if ls.vm.isSignature(value) then
        callback(value)
        return true
    end
    if ls.vm.isOverloadSet(value) then
        local checkpoint = ls.await.step(500)
        for _, signature in ipairs(value.signatures) do
            checkpoint()
            callback(signature)
        end
        return #value.signatures > 0
    end
    return false
end

local nonNilableTypes = {
    ['boolean']  = true,
    ['string']   = true,
    ['integer']  = true,
    ['float']    = true,
    ['number']   = true,
    ['table']    = true,
    ['function'] = true,
    ['thread']   = true,
    ['userdata'] = true,
    ['cdata']    = true,
}

--- 判断形参类型是否可能为 `nil`；未注解时按 `any` 处理。
---@async
---@param entry VM.SignatureEntry
---@param vm? VM
---@param signature? VM.Signature
---@return boolean
function M.nilable(entry, vm, signature)
    local value = entry.value
    if value == nil and entry.generic and not entry.genericPack and vm and signature then
        local constraint = signature.generics[entry.type]
        if type(constraint) ~= 'number' then return true end
        local bound, complete = ls.vm.evaluateGenericConstraint(
            vm, signature, entry.type, constraint, signature.outerBindings
        )
        if not complete or bound == nil then return true end
        value = bound
    end
    if value ~= nil then
        local nonNil, _, hasNil, complete = ls.vm.splitNil(value)
        if not complete or entry.generic and ls.vm.hasUnboundType(nonNil) then
            return true
        end
        return hasNil
    end
    return not nonNilableTypes[entry.type]
end

--- 返回签名要求的最少实参数量。
---@async
---@param signature VM.Signature
---@param vm? VM
---@return integer
function M.minParameters(signature, vm)
    local parameters = signature.parameters
    for index = #parameters, 1, -1 do
        local entry = parameters[index]
        if not entry.variadic and not entry.spread
        and not entry.optional and not M.nilable(entry, vm, signature) then
            return index
        end
    end
    return 0
end

--- 返回签名允许的最多实参数量，变参返回 `nil`。
---@param signature VM.Signature
---@return integer?
function M.maxParameters(signature)
    if signature.variadic then
        return nil
    end
    for _, entry in ipairs(signature.parameters) do
        if entry.variadic or entry.spread then
            return nil
        end
    end
    return #signature.parameters
end

--- 返回调用结果最少保证的数量，无法确定时返回 `nil`。
---@param signature VM.Signature
---@return integer?
function M.returnsCount(signature)
    if signature.canInferReturns and not signature.returnsInferred then
        return nil
    end
    if signature.variadicReturns then
        return nil
    end
    local count = 0
    for _, entry in ipairs(ls.vm.returnEntries(signature)) do
        if entry.variadic or entry.spread then
            return nil
        end
        if entry.optional then
            break
        end
        count = count + 1
    end
    return count
end

--- 返回注解声明的返回槽数量，无法确定时为 `nil`。
---@param signature VM.Signature
---@return integer?
function M.returnSlots(signature)
    if signature.canInferReturns or signature.variadicReturns then
        return nil
    end
    local entries = ls.vm.returnEntries(signature)
    for _, entry in ipairs(entries) do
        if entry.variadic or entry.spread then
            return nil
        end
    end
    return #entries
end

--- 返回函数必须返回的数量，无法确定时为 `nil`。
---@async
---@param signature VM.Signature
---@return integer?
function M.requiredReturns(signature)
    if signature.canInferReturns
    or signature.variadicReturns and signature.variadicReturnPrefix == nil then
        return nil
    end
    local count = 0
    for _, entry in ipairs(ls.vm.returnEntries(signature)) do
        if entry.variadic or entry.spread then
            break
        end
        if not entry.optional and not M.nilable(entry) then
            count = count + 1
        end
    end
    return count
end

--- 收集调用的实参节点。
---@async
---@param ast LuaParser.Ast
---@param call integer
---@return integer[]
function M.arguments(ast, call)
    local checkpoint = ls.await.step(500)
    local arguments = {}
    local callee = ast.first[call]
    local argument = callee and ast.next[callee]
    while argument do
        checkpoint()
        arguments[#arguments+1] = argument
        argument = ast.next[argument]
    end
    return arguments
end

--- 判断调用是否为方法语法。
---@param ast LuaParser.Ast
---@param call integer
---@return boolean
function M.isMethodCall(ast, call)
    local callee = ast.first[call]
    local kind = ast.kind[callee]
    return kind == 'method' or kind == 'safe-method'
end

--- 求调用展开后的返回值包；无法确定时为 `nil`。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return VM.ValuePack?
function M.returnPack(vm, uri, node)
    local beforeQuery = ls.await.step(1)
    beforeQuery()
    local pack, complete = vm:evaluateReturns(uri, node)
    if not complete or type(pack) ~= 'table' or not pack.n then
        return nil
    end
    return pack
end

--- 计算实参可展开的数量，无法确定时返回 `nil`。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param argument integer
---@return integer?
---@return boolean? varying
function M.expandedReturns(vm, uri, ast, argument)
    local kind = ast.kind[argument]
    if not ls.vm.isCall(kind) then
        return 1
    end
    local pack = M.returnPack(vm, uri, argument)
    if not pack or pack.variadic then
        return nil
    end
    local count, varying
    local checkpoint = ls.await.step(500)
    for _, alternative in ipairs(pack.alternatives or { pack }) do
        checkpoint()
        if alternative.variadic then
            return nil
        end
        local returns
        if alternative.signature then
            if alternative.signature.inferredReturnCount ~= nil then
                returns = alternative.signature.inferredReturnCount
            else
                returns = M.returnsCount(alternative.signature)
            end
            if returns == nil then
                return nil
            end
        else
            returns = alternative.n
        end
        if count and count ~= returns then varying = true end
        if not count or returns < count then
            count = returns
        end
    end
    return count, varying
end

--- 判断调用是否省略了数组写入声明绑定的必填值。
---@param signature VM.Signature
---@param count integer
---@return boolean
function M.omitsArrayValue(signature, count)
    if not signature.effects then return false end
    for _, effect in ipairs(signature.effects) do
        if effect.element and effect.value and effect.value > count
        and not signature.parameters[effect.value]?.optional then
            return true
        end
    end
    return false
end

---@async
---@param param Feature.Diagnostic.Param
---@param callee integer
---@param overloads VM.OverloadSet
---@return VM.OverloadSet
local function selectByCount(param, callee, overloads)
    if #overloads.signatures < 2 then return overloads end
    local ast, vm = param.ast, param.scope.vm
    local last = ast.next[callee]
    if not last then return overloads end
    local count = 1
    while ast.next[last] do
        count = count + 1
        last = ast.next[last]
    end
    local open = ast.kind[last] == 'varargs'
    if open then
        count = count - 1
    elseif ls.vm.isCall(ast.kind[last]) then
        local expanded, varying = M.expandedReturns(vm, param.uri, ast, last)
        if not expanded or varying then return overloads end
        count = count - 1 + expanded
    end
    local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
    local matches, longer = {}, {}
    local omittedGeneric = false
    local checkpoint = ls.await.step(500)
    for _, signature in ipairs(overloads.signatures) do
        checkpoint()
        local lastSlot = count + M.parameterOffset(vm, signature, method)
        if lastSlot <= 0 or ls.vm.signatureParameterAt(signature, lastSlot) then
            if open or M.minParameters(signature, vm) <= lastSlot and not M.omitsArrayValue(signature, lastSlot) then
                matches[#matches+1] = signature
                if not open and ls.vm.omitsGenericArgument(signature, lastSlot) then omittedGeneric = true end
            else
                longer[#longer+1] = signature
            end
        end
    end
    if omittedGeneric and #matches > 1 then
        matches = ls.vm.suppliedCallbackOverloads(vm, param.uri, ast, callee, matches)
    end
    local selected = #matches > 0 and matches or longer
    if #selected == 0 or #selected == #overloads.signatures then
        return overloads
    end
    local result = ls.vm.createOverloadSet(selected)
    result.groupedParameters = overloads.groupedParameters
    return result
end

--- 为同一调用的数量和类型检查复用本轮选出的参数签名。
---@async
---@param param Feature.Diagnostic.Param
---@param callee integer
---@return VM.Value?
---@return VM.OverloadSet? original
function M.forArguments(param, callee)
    local cached = param.parameterOverloads?[callee]
    if cached then
        return cached.selected, cached.original
    end
    local value = param.getCallable(callee)
    if not ls.vm.isOverloadSet(value) then
        return value, nil
    end
    local literals = ls.vm.literalCallParameters(param.scope.vm, param.uri, param.ast, callee, value)
    local selected = selectByCount(param, callee, literals)
    local original = selected ~= literals and literals or nil
    param.parameterOverloads = param.parameterOverloads or {}
    param.parameterOverloads[callee] = {
        selected = selected,
        original = original,
        beforeLiterals = literals ~= value and value or nil,
    }
    return selected, original
end

--- 在字面量预选发生冲突时，恢复同一实参数量可用的重载。
---@async
---@param param Feature.Diagnostic.Param
---@param callee integer
---@return VM.OverloadSet?
function M.prefixOverloads(param, callee)
    local all = param.parameterOverloads?[callee]?.beforeLiterals
    if not all or all.groupedParameters then return nil end
    return selectByCount(param, callee, all)
end

--- 取得值包在指定槽位的值；该槽并非所有返回路径都有时为 `nil, false`。
---@param pack VM.ValuePack
---@param index integer
---@return VM.Value? value
---@return boolean exists
function M.packSlot(pack, index)
    local alternatives = pack.alternatives
    if not alternatives then
        if index > pack.n or pack.variadic and index == pack.n then
            return nil, false
        end
        return pack[index], true
    end
    local members = ls.vm.createUnion()
    for _, alternative in ipairs(alternatives) do
        if index > alternative.n or alternative.variadic and index == alternative.n then
            return nil, false
        end
        members:add(alternative[index])
    end
    return members:result(), true
end

--- 收集 `return` 语句的值节点。
---@async
---@param ast LuaParser.Ast
---@param statement integer
---@return integer[]
function M.returnValues(ast, statement)
    local checkpoint = ls.await.step(500)
    local values = {}
    local value = ast.first[statement]
    while value do
        checkpoint()
        values[#values+1] = value
        value = ast.next[value]
    end
    return values
end

--- 取得签名槽位的期望类型，显式空值保留类型名。
---@async
---@param entry VM.SignatureEntry
---@return VM.Value? value
---@return string? view
function M.expectedOf(entry)
    if entry.value ~= nil then
        return entry.value, ls.vm.viewValue(entry.value)
    end
    local name = entry.type
    if name == 'any' or name == 'unknown' then
        return nil
    end
    return ls.vm.typeValue(name), name
end

--- 取得参数或返回槽的期望类型，未实例化的泛型按声明约束检查。
---@async
---@param vm VM
---@param uri Uri
---@param signature VM.Signature
---@param entry VM.SignatureEntry
---@return VM.Value? expect
---@return string? view
---@return boolean hasExpected
function M.expectedSlot(vm, uri, signature, entry)
    if entry.generic and entry.value == nil then
        local constraint = signature.generics[entry.type]
        if type(constraint) ~= 'number' then
            return nil, nil, false
        end
        local source = ls.vm.genericConstraintSource(signature, entry.type) or uri
        local expect, complete = ls.vm.evaluateGenericConstraint(
            vm, signature, entry.type, constraint, signature.outerBindings
        )
        if not complete then
            return nil, nil, false
        end
        if entry.genericPack and not signature.genericPacks?[entry.type]
        and vm.files[source].kind[constraint] == 'cat-array' then
            local array = ls.vm.asType(expect)?.array
            if array then expect = array[1] end
        end
        local view
        if expect ~= nil then
            view = ls.vm.viewValue(expect)
        end
        return expect, view, true
    end
    local expect, view = M.expectedOf(entry)
    return expect, view, view ~= nil
end

--- 在整个值匹配失败后，检查签名能否覆盖所有可区分的成员。
---@async
---@param value? VM.Value
---@param accept async fun(member?: VM.Value): boolean, string?
---@return boolean? covered
---@return string? expectedView
function M.acceptsEach(value, accept)
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then return nil end

    ---@async
    ---@param member? VM.Value
    ---@param single? boolean
    ---@return boolean?
    ---@return string?
    local function check(member, single)
        local basic = ls.vm.asType(member)
        if basic?.type == 'boolean' then
            local ok, view = accept(false)
            if not ok then return false, view end
            return accept(true)
        end
        if basic?.type == 'number' and not basic?.classes then
            local ok, view = accept(ls.vm.typeValue('integer'))
            if not ok then return false, view end
            return accept(ls.vm.typeValue('float'))
        end
        if not single then return accept(member) end
        return nil
    end

    local members = ls.vm.asUnion(expanded)
    if not members then
        return check(expanded, true)
    end
    for i = 1, members.n do
        local ok, view = check(members[i])
        if not ok then return false, view end
    end
    return true
end

return M
