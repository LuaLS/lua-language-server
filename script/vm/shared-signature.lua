---@param entry VM.SignatureEntry
---@return VM.Value?
local function slotValue(entry)
    if entry.value ~= nil then return entry.value end
    return ls.vm.typeValue(entry.type)
end

---@async
---@param vm VM
---@param declared VM.Signature
---@param replacement VM.Signature
---@return boolean
local function compatible(vm, declared, replacement)
    if replacement.variadic then
        if #replacement.parameters > #declared.parameters then return false end
    elseif declared.variadic or #replacement.parameters ~= #declared.parameters then
        return false
    end
    if replacement.async and not declared.async then return false end
    local count = replacement.returnsInferred and #replacement.returns or replacement.inferredReturnCount
    if not count then return true end
    if declared.canInferReturns and not declared.returnsInferred then
        return count == 0 and declared.inferredReturnCount == 0
    end
    if not declared.variadicReturns and count > #declared.returns then return false end
    for i, expected in ipairs(declared.returns) do
        if expected.variadic or expected.spread then return false end
        if i > count then
            if not expected.optional and ls.vm.canCast(nil, slotValue(expected)) == false then return false end
        elseif replacement.returnsInferred and not expected.generic and not expected.expression then
            local input = ls.vm.returnedParameter(vm, replacement, i)
            local entry = input and declared.parameters[input] or replacement.returns[i]
            if not entry.generic and not entry.expression then
                local actual = slotValue(entry)
                local target = slotValue(expected)
                if entry.optional and ls.vm.canCast(nil, target) == false then return false end
                if not ls.vm.isSpeculative(actual) and ls.vm.canCast(actual, target) == false then return false end
            end
        end
    end
    return true
end

--- 跨文件重写未声明签名且与唯一显式签名相容时，沿用该签名。
---@async
---@param vm VM
---@param values VM.Union
---@return VM.Signature?
local function sharedSignature(vm, values)
    local declared, method
    for _, member in values:each() do
        if not ls.vm.isSignature(member) or not member.uri or not member.node then return nil end
        local graph = vm:getBindings(member.uri)
        if not graph then return nil end
        local receiver = graph.methodSignatures[member.node] ~= nil
        if method ~= nil and method ~= receiver then return nil end
        method = receiver
        if graph.signatures[member.node] or vm.files[member.uri].kind[member.node] == 'cat-function' then
            if declared then return nil end
            declared = member
        elseif not member.canInferReturns then
            return nil
        end
    end
    if not declared then return nil end
    for _, member in values:each() do
        if not ls.vm.isSignature(member) then return nil end
        if not rawequal(member, declared) and not compatible(vm, declared, member) then return nil end
    end
    return declared
end

return sharedSignature
