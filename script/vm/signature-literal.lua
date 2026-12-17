---@param parameter VM.SignatureEntry
---@return boolean
local function canSpecifyLiteral(parameter)
    if parameter.generic or parameter.expression then
        return false
    end
    local expected = parameter.value
    if expected == nil then
        return parameter.type == 'nil'
    end
    return type(expected) ~= 'table'
        or ls.vm.asUnion(expected) ~= nil
        or ls.vm.asType(expected)?.aliases ~= nil
end

---@param parameter? VM.SignatureEntry
---@param actual? VM.Value
---@return boolean
local function matchesLiteral(parameter, actual)
    if not parameter or not canSpecifyLiteral(parameter) then
        return false
    end
    local expected = parameter.value
    if type(expected) ~= 'table' then
        return expected == actual
    end
    local expanded, complete = ls.vm.expandAliases(expected)
    if not complete then
        return false
    end
    local union = ls.vm.asUnion(expanded)
    if not union then
        return expanded == actual
    end
    local matched = false
    for index = 1, union.n do
        local member = union[index]
        if type(member) == 'table' then
            return false
        end
        if member == actual then
            matched = true
        end
    end
    return matched
end

--- 按已知实参从左到右优先保留命中字面量或字面量联合的重载。
---@param signatures VM.Signature[]
---@param arguments VM.ValuePack
---@return VM.Signature[]
function ls.vm.preferLiteralSignatures(signatures, arguments)
    local count = arguments.variadic and arguments.n - 1 or arguments.n
    for index = 1, count do
        if #signatures <= 1 then
            break
        end
        local actual = ls.vm.selectPackValue(arguments, index)
        if type(actual) ~= 'table' then
            local matches
            for _, signature in ipairs(signatures) do
                if matchesLiteral(ls.vm.signatureParameterAt(signature, index), actual) then
                    matches = matches or {}
                    matches[#matches+1] = signature
                end
            end
            if matches and #matches < #signatures then
                signatures = matches
            end
        end
    end
    return signatures
end

---@param signatures VM.Signature[]
---@return boolean
local function hasLiteralParameter(signatures)
    for _, signature in ipairs(signatures) do
        for _, parameter in ipairs(signature.parameters) do
            if canSpecifyLiteral(parameter) then
                return true
            end
        end
    end
    return false
end

--- 仅在字面量能区分重载时，为参数检查选择整组调用签名。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param overloads VM.OverloadSet
---@return VM.OverloadSet
function ls.vm.literalCallParameters(vm, uri, ast, callee, overloads)
    local signatures = overloads.signatures
    if #signatures < 2 or not ast.next[callee] or not hasLiteralParameter(signatures) then
        return overloads
    end
    return vm:withEvaluation(function (context)
        local call = ls.vm.evaluateCallArguments(context, uri, ast, callee)
        if not call or call.arguments.alternatives then
            return overloads
        end
        local selected = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, signatures, call)
        if not selected or #selected >= #signatures then
            return overloads
        end
        local arguments = call.arguments
        local count = arguments.variadic and arguments.n - 1 or arguments.n
        for _, signature in ipairs(selected) do
            local full = ls.vm.signatureForCall(vm, signature, false)
            for index = 1, count do
                local actual = arguments[index]
                if type(actual) ~= 'table' and matchesLiteral(ls.vm.signatureParameterAt(full, index), actual) then
                    local result = ls.vm.createOverloadSet(selected)
                    result.groupedParameters = overloads.groupedParameters
                    return result
                end
            end
        end
        return overloads
    end)
end
