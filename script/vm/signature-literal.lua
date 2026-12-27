---@async
---@param value? VM.Value
---@return VM.Value?
local function literalArgument(value)
    if ls.vm.asType(value)?.aliases then
        local expanded, complete = ls.vm.expandAliases(value)
        if complete and type(expanded) ~= 'table' then return expanded end
    end
    return value
end

--- 只为重载比较展开单值别名，保留调用原值供泛型绑定。
---@async
---@param arguments VM.ValuePack
---@return VM.ValuePack
function ls.vm.literalArguments(arguments)
    local normalized
    for index = 1, arguments.n do
        local actual = arguments[index]
        local value = literalArgument(actual)
        if not rawequal(value, actual) then
            normalized = normalized or ls.util.tableMerge({}, arguments)
            normalized[index] = value
        end
    end
    return normalized or arguments
end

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

---@async
---@param parameter? VM.SignatureEntry
---@param actual? VM.Value
---@return boolean? # 非字面量约束不作判定
local function matchesLiteral(parameter, actual)
    if not parameter or not canSpecifyLiteral(parameter) then
        return nil
    end
    local expected = parameter.value
    if type(expected) ~= 'table' then
        return expected == actual
    end
    local expanded, complete = ls.vm.expandAliases(expected)
    if not complete then
        return nil
    end
    local union = ls.vm.asUnion(expanded)
    if not union then
        if type(expanded) == 'table' then return nil end
        return expanded == actual
    end
    local matched = false
    for index = 1, union.n do
        local member = union[index]
        if type(member) == 'table' then
            return nil
        end
        if member == actual then
            matched = true
        end
    end
    return matched
end

---@async
---@param signature VM.Signature
---@param arguments VM.ValuePack
---@param contextArgument? integer
---@return boolean?
local function matchFieldLiterals(signature, arguments, contextArgument)
    local count = arguments.variadic and arguments.n - 1 or arguments.n
    local hit
    for index = 1, count do
        if index == contextArgument then goto continue end
        local actual = ls.vm.selectPackValue(arguments, index)
        if type(actual) == 'table' then goto continue end
        local parameter = ls.vm.signatureParameterAt(signature, index)
        if actual == nil and parameter?.optional then goto continue end
        local matched = matchesLiteral(parameter, actual)
        if matched == false then return false end
        if matched then hit = true end
        ::continue::
    end
    return hit
end

--- 先用确定的字面量区分继承的函数字段，避免父类宽签名掩盖子类的实参错误。
---@async
---@param signatures VM.Signature[]
---@param arguments VM.ValuePack
---@param contextArgument? integer
---@return VM.Signature[]
function ls.vm.selectFieldSignatures(signatures, arguments, contextArgument)
    local depth, selected
    for _, signature in ipairs(signatures) do
        local level = signature.fieldDepth or 0
        if depth and level > depth then break end
        local hit = matchFieldLiterals(signature, arguments, contextArgument)
        if hit == false then goto continue end
        selected = selected or {}
        selected[#selected+1] = signature
        if hit then depth = level end
        ::continue::
    end
    if selected and #selected < #signatures then return selected end
    return signatures
end

--- 按已知实参从左到右优先保留命中字面量或字面量联合的重载。
---@async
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
---@async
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
    return vm:withEvaluation(function (context) ---@async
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
                local actual = literalArgument(arguments[index])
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
