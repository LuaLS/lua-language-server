local constructor = require 'vm.constructor-check'
local entryValue = require 'vm.signature-compatibility'.entryValue

---@async
---@param signature VM.Signature
---@param resolveGeneric? async fun(signature: VM.Signature, parameter: VM.SignatureEntry): VM.Value?, boolean
---@param checkExpression? VM.CheckExpression
---@return integer min
---@return integer? max
local function parameterRange(signature, resolveGeneric, checkExpression)
    local minimum = 0
    ---@type integer?
    local maximum = #signature.parameters
    for index, parameter in ipairs(signature.parameters) do
        if parameter.variadic or parameter.spread then
            maximum = nil
        elseif not parameter.optional then
            local expected = entryValue(parameter)
            if parameter.generic and resolveGeneric then
                local value, complete = resolveGeneric(signature, parameter)
                if complete then
                    expected = value
                end
            end
            local _, _, hasNil, complete = ls.vm.splitNil(expected)
            ---@type boolean?
            local canOmit = not complete or hasNil
            if parameter.expression and checkExpression then
                canOmit = checkExpression(signature, parameter, nil)
            end
            if canOmit == false then
                minimum = index
            end
        end
    end
    if signature.variadic then
        maximum = nil
    end
    return minimum, maximum
end

---@param signature VM.Signature
---@param arguments VM.ValuePack
---@param contextArgument? integer
---@return boolean
local function differentLiteral(signature, arguments, contextArgument)
    local fixed = arguments.variadic and arguments.n - 1 or arguments.n
    for index = 1, fixed do
        local actual = arguments[index]
        if index ~= contextArgument and type(actual) == 'string' then
            local parameter = ls.vm.signatureParameterAt(signature, index)
            if parameter and not parameter.generic and not parameter.expression
            and type(parameter.value) == 'string' and parameter.value ~= actual then
                return true
            end
        end
    end
    return false
end

---@async
---@param signature VM.Signature
---@param arguments VM.ValuePack
---@param checkExpression? VM.CheckExpression
---@param resolveGeneric? async fun(signature: VM.Signature, parameter: VM.SignatureEntry): VM.Value?, boolean
---@param strict? boolean
---@param contextArgument? integer
---@param literalBases? table<integer, VM.LiteralBase>
---@param comparisons? table<any, any>
---@return boolean
---@return VM.ArgumentMatch special
local function matchesArguments(signature, arguments, checkExpression, resolveGeneric, strict, contextArgument, literalBases, comparisons)
    local special = {}
    local count = arguments.n
    if arguments.variadic then
        count = math.max(count, #signature.parameters)
    end
    for index = 1, count do
        local actual = ls.vm.selectPackValue(arguments, index)
        local parameter = ls.vm.signatureParameterAt(signature, index)
        if not parameter then
            if arguments.variadic and index >= arguments.n then
                break
            end
            return false, special
        end
        if index == contextArgument then goto continue end
        local expected = entryValue(parameter)
        if parameter.generic and not parameter.variadic and resolveGeneric then
            local value, complete = resolveGeneric(signature, parameter)
            if complete then
                expected = value
            end
        end
        if comparisons?.recordInput and type(actual) == 'table' then
            actual = comparisons.recordInput(actual, expected) or actual
        end
        if strict then
            local kind = ls.vm.valueType(actual)
            if (kind == 'any' or kind == 'unknown') and ls.vm.valueType(expected) ~= 'any' then
                return false, special
            end
            local target = ls.vm.asType(expected)?.classes?[1]
            local value = ls.vm.asType(actual)
            if target and not value?.owner?:findAncestor(value, target) then
                return false, special
            end
        end
        local members = ls.vm.asUnion(actual)
        local matched = false
        local count = members and members.n or 1
        for memberIndex = 1, count do
            local member = actual
            if members then
                member = members[memberIndex]
            end
            if member == nil and parameter.optional then
                matched = true
            else
                if parameter.expression and checkExpression then
                    local compatible = checkExpression(signature, parameter, member)
                    if compatible == false then goto nextMember end
                end
                local base = not strict and literalBases?[index]
                local forward = base and constructor.acceptsLiteral(expected, base)
                             or ls.vm.canCast(member, expected, comparisons)
                if forward == true then
                    matched = true
                    if type(member) == 'table' and ls.vm.isSubtype(member, expected, comparisons) == false then
                        special[index] = true
                    end
                elseif not strict and type(member) == 'table'
                and ls.vm.isSubtype(expected, member, comparisons) == true then
                    matched = true
                    special[index] = true
                end
            end
            ::nextMember::
        end
        if not matched then
            return false, special
        end
        ::continue::
    end
    return true, special
end

---@async
---@param left VM.SignatureEntry?
---@param right VM.SignatureEntry?
---@return boolean?
local function isMoreExact(left, right)
    if not left or not right then
        return nil
    end
    return ls.vm.isMoreSpecific(entryValue(left), entryValue(right))
end

---@async
---@param left VM.Signature
---@param right VM.Signature
---@param arguments VM.ValuePack
---@param leftSpecial VM.ArgumentMatch
---@param rightSpecial VM.ArgumentMatch
---@param checkExpression? VM.CheckExpression
---@param strict? boolean
---@return boolean?
local function compareSignatures(left, right, arguments, leftSpecial, rightSpecial, checkExpression, strict)
    if strict then
        local preferred
        for index = 1, arguments.n do
            local a, b = left.parameters[index], right.parameters[index]
            local more = isMoreExact(a, b)
            if more == nil then
                local actual = arguments[index]
                local same = ls.vm.sameTypeMember(actual, entryValue(a))
                if same ~= ls.vm.sameTypeMember(actual, entryValue(b)) then
                    more = same
                end
            end
            if more ~= nil then
                if preferred ~= nil and preferred ~= more then
                    return nil
                end
                preferred = more
            end
        end
        return preferred
    end
    local preferred
    for index = 1, arguments.n do
        if leftSpecial[index] ~= rightSpecial[index] then
            if ls.vm.asType(arguments[index])?.type ~= 'float' then return nil end
            local moreExact = rightSpecial[index] == true
            local exact = moreExact and left or right
            local converted = moreExact and right or left
            if  ls.vm.signatureParameterAt(exact, index)?.type ~= 'float'
            or  ls.vm.signatureParameterAt(converted, index)?.type ~= 'integer' then
                return nil
            end
            if preferred ~= nil and preferred ~= moreExact then return nil end
            preferred = moreExact
        end
    end
    for index = 1, arguments.n do
        if type(arguments[index]) ~= 'table' then
            local moreExact = isMoreExact(ls.vm.signatureParameterAt(left, index), ls.vm.signatureParameterAt(right, index))
            if moreExact ~= nil then
                return moreExact
            end
        end
    end
    if not checkExpression then
        return preferred
    end
    for index = 1, arguments.n do
        if leftSpecial[index] ~= rightSpecial[index] then goto continue end
        if type(arguments[index]) == 'table' then
            local leftParameter = ls.vm.signatureParameterAt(left, index)
            local rightParameter = ls.vm.signatureParameterAt(right, index)
            if not leftParameter or not rightParameter then
                return nil
            end
            local moreExact
            if leftParameter.expression and rightParameter.generic then
                if checkExpression(left, leftParameter, arguments[index]) ~= true then
                    return nil
                end
                moreExact = true
            elseif rightParameter.expression and leftParameter.generic then
                if checkExpression(right, rightParameter, arguments[index]) ~= true then
                    return nil
                end
                moreExact = false
            elseif leftParameter.generic and rightParameter.generic then
                if leftParameter.type ~= rightParameter.type
                or left.generics[leftParameter.type] ~= right.generics[rightParameter.type] then
                    return nil
                end
            elseif leftParameter.expression or rightParameter.expression
            or leftParameter.optional ~= rightParameter.optional
            or not ls.vm.sameTypeMember(entryValue(leftParameter), entryValue(rightParameter)) then
                return nil
            end
            if moreExact ~= nil then
                if preferred ~= nil and preferred ~= moreExact then
                    return nil
                end
                preferred = moreExact
            end
        end
        ::continue::
    end
    return preferred
end

---@param signature VM.Signature
---@param argumentCount integer
---@return integer
local function arityDistance(signature, argumentCount)
    local last = signature.parameters[#signature.parameters]
    local variadic = signature.variadic or last?.variadic or last?.spread
    local count = #signature.parameters - ((last?.variadic or last?.spread) and 1 or 0)
    if variadic and argumentCount >= count then
        return 0
    end
    return math.abs(count - argumentCount)
end

---@class VM.OverloadChecks
---@field checkExpression VM.CheckExpression
---@field resolveGeneric async fun(signature: VM.Signature, parameter: VM.SignatureEntry): VM.Value?, boolean
---@field literalBases? table<integer, VM.LiteralBase>
---@field recordInput? async fun(actual: table, expected?: VM.Value): table?

--- 在一次匹配内按参数数量、类型和精确度筛选，另行标记候选回退。
---@async
---@param signatures VM.Signature[]
---@param arguments VM.ValuePack
---@param checks? VM.OverloadChecks
---@param strict? boolean
---@param incompleteTail? boolean
---@param contextArgument? integer
---@return VM.Signature[]?
---@return boolean? fallback
local function selectOverloadSignatures(signatures, arguments, checks, strict, incompleteTail, contextArgument)
    local checkExpression = checks?.checkExpression
    local resolveGeneric = checks?.resolveGeneric
    local literalBases = checks?.literalBases
    local recordInput = checks?.recordInput
    if not strict and #signatures > 1 then
        arguments = ls.vm.literalArguments(arguments)
    end
    local feasible = {}
    local argumentMin = arguments.variadic and arguments.n - 1 or arguments.n
    for _, signature in ipairs(signatures) do
        local minimum, maximum = parameterRange(signature, resolveGeneric, checkExpression)
        if (incompleteTail or arguments.variadic or arguments.n >= minimum)
        and (not maximum or argumentMin <= maximum) then
            feasible[#feasible+1] = signature
        end
    end
    if not strict and #feasible > 1 and feasible[#feasible].fieldDepth then
        local filtered = ls.vm.selectFieldSignatures(feasible, arguments, contextArgument)
        if filtered ~= feasible then
            feasible, signatures = filtered, filtered
        end
    end
    local candidates = {}
    local specialBySignature = {}
    local comparisons = #feasible > 1 and { overloadCasts = {} } or nil
    if recordInput then
        comparisons = comparisons or {}
        comparisons.recordInput = recordInput
    end
    for _, signature in ipairs(feasible) do
        if #feasible > 8 and differentLiteral(signature, arguments, contextArgument) then goto continue end
        local matched, special = matchesArguments(
            signature, arguments, checkExpression, resolveGeneric, strict, contextArgument, literalBases, comparisons
        )
        if matched then
            candidates[#candidates+1] = signature
            specialBySignature[signature] = special
        end
        ::continue::
    end
    if #candidates == 0 then
        if strict or contextArgument then return {} end
        return ls.vm.preferLiteralSignatures(signatures, arguments), true
    end
    if not strict and #candidates > 1 then
        candidates = ls.vm.preferLiteralSignatures(candidates, arguments)
    end
    if contextArgument or incompleteTail or #candidates == 1 then
        return candidates
    end
    local distance = math.huge
    for _, signature in ipairs(candidates) do
        distance = math.min(distance, arityDistance(signature, arguments.n))
    end
    local nearest = {}
    for _, signature in ipairs(candidates) do
        if arityDistance(signature, arguments.n) == distance then
            nearest[#nearest+1] = signature
        end
    end
    local best = {}
    for _, candidate in ipairs(nearest) do
        local dominated = false
        for _, other in ipairs(nearest) do
            if  other ~= candidate
            and compareSignatures(other, candidate, arguments, specialBySignature[other], specialBySignature[candidate], checkExpression, strict) == true then
                dominated = true
                break
            end
        end
        if not dominated then
            best[#best+1] = candidate
        end
    end
    if #best > 0 then
        return best
    end
end

--- 按实参与原型宽窄筛选签名。
---@async
---@param signatures VM.Signature[]
---@param arguments VM.ValuePack
---@return VM.Signature[]?
function ls.vm.selectOverloadSignatures(signatures, arguments)
    return (selectOverloadSignatures(signatures, arguments))
end

return selectOverloadSignatures
