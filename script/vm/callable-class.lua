---@param value? VM.Value
---@param instances table<VM.Value, true>
---@param class VM.Type
---@return VM.Value?
local function instanceValue(value, instances, class)
    if instances[value] then return class end
    local union = ls.vm.asUnion(value)
    if not union then return nil end
    for _, member in union:each() do
        if instances[member] then
            local result = ls.vm.createUnion()
            for _, item in union:each() do
                result:add(instances[item] and class or item)
            end
            return result:result()
        end
    end
    return nil
end

---@async
---@param signature VM.Signature
---@param instances table<VM.Value, true>
---@param class VM.Type
---@return VM.Signature
local function instanceReturns(signature, instances, class)
    local returns
    for index, slot in ipairs(signature.returns) do
        local value = instanceValue(slot.value, instances, class)
        if value then
            returns = returns or ls.util.tableMerge({}, signature.returns)
            local copy = ls.util.tableMerge({}, slot)
            copy.value = value
            copy.type = ls.vm.viewValue(value)
            returns[index] = copy
        end
    end
    if not returns then return signature end
    local result = ls.util.tableMerge({}, signature)
    result.returns = returns
    return result
end

--- 按声明构造带调用签名的类，原类表作为返回值时保留实例身份。
---@async
---@param class VM.Type
---@param member VM.Signature|VM.OverloadSet
---@param record? VM.Type
---@param alias? VM.Type
---@return VM.Type
local function callableClass(class, member, record, alias)
    local result = ls.util.tableMerge(ls.vm.createType(class.type), class)
    local instances
    if record then
        instances = { [record] = true }
        if alias then instances[alias] = true end
    end
    if ls.vm.isSignature(member) then
        result.callSignatures = ls.vm.createOverloadSet({
            instances and instanceReturns(member, instances, class) or member,
        })
    elseif instances then
        local signatures = {}
        for i, signature in ipairs(member.signatures) do
            signatures[i] = instanceReturns(signature, instances, class)
        end
        local overloads = ls.util.tableMerge({}, member)
        overloads.signatures = signatures
        result.callSignatures = overloads
    else
        result.callSignatures = member
    end
    return result
end

return callableClass
