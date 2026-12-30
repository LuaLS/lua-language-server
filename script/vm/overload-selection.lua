local selectOverloadSignatures = require 'vm.overload-match'

---@param actual? VM.Value
---@param expected? VM.Value
---@param seen table<table, table<table, true>>
---@return boolean
local function hasUnknownRecordField(actual, expected, seen)
    local target = ls.vm.asType(expected)
    if target?.type == 'any' or target?.type == 'unknown' then
        return false
    end
    local source = ls.vm.asType(actual)
    if source?.type == 'any' or source?.type == 'unknown' then
        return true
    end
    local members = ls.vm.asUnion(actual)
    if members then
        for _, member in members:each() do
            if hasUnknownRecordField(member, expected, seen) then
                return true
            end
        end
    end
    if not source or not target then return false end
    local sourceFields, targetFields = source.fields, target.fields
    if not sourceFields or not targetFields then return false end
    local targets = seen[source]
    if not targets then
        targets = {}
        seen[source] = targets
    elseif targets[target] then
        return false
    end
    targets[target] = true
    for _, field in ipairs(targetFields) do
        for _, candidate in ipairs(sourceFields) do
            if candidate.name == field.name and hasUnknownRecordField(candidate.value, field.value, seen) then
                return true
            end
        end
    end
    return false
end

--- 按调用实参与可确定的复合泛型形参结构筛选签名。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param signatures VM.Signature[]
---@param call VM.CallArguments
---@param strict? boolean
---@return VM.Signature[]?
function ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, signatures, call, strict)
    if not strict and #signatures == 1 then return signatures end
    ---@async
    ---@param signature VM.Signature
    ---@param parameter VM.SignatureEntry
    ---@return VM.Value?
    ---@return boolean
    local function resolveGeneric(signature, parameter)
        local constraint = signature.generics[parameter.type]
        if type(constraint) ~= 'number' then
            return ls.vm.typeValue('any'), true
        end
        return ls.vm.evaluateGenericConstraint(context.vm, signature, parameter.type, constraint, signature.outerBindings)
    end

    ---@async
    ---@param signature VM.Signature
    ---@param parameter VM.SignatureEntry
    ---@param actual? VM.Value
    ---@return boolean?
    local function checkExpression(signature, parameter, actual)
        local bindings = {}
        for name, binding in pairs(signature.outerBindings or {}) do
            bindings[name] = binding
        end
        for name in pairs(signature.generics) do
            bindings[name] = { ls.vm.typeValue('any'), n = 1 }
        end
        local expected, complete = ls.vm.evaluateType(
            context.vm, assert(signature.uri), assert(parameter.expression), nil, bindings
        )
        if not complete then
            return nil
        end
        if actual == nil then
            local _, _, hasNil, nilComplete = ls.vm.splitNil(expected)
            if not nilComplete then
                return nil
            end
            return hasNil
        end
        local input = actual
        local evaluate = ls.vm.asType(expected)?.fields and ls.vm.evaluateTableValue or ls.vm.evaluateIndexedArgument
        actual, complete = evaluate(context, uri, ast, actual, call.tableValueNodes, nil, callee)
        if not complete then
            local node = call.tableValueNodes?[input]
            if not node or type(input) ~= 'table' then return nil end
            actual = ls.vm.recordInputAtRead(context.vm, uri, node, input, expected)
            if not actual or ls.vm.asType(actual)?.type == 'unknown' then return nil end
        end
        local compatible = ls.vm.canCast(actual, expected, { matchGeneric = true })
        if compatible and hasUnknownRecordField(actual, expected, {}) then
            return nil
        end
        return compatible
    end
    -- 只在筛选时补齐隐含接收者。返回原声明，保持活动重载和泛型实例的身份。
    local projected, originals
    for index, signature in ipairs(signatures) do
        local full = ls.vm.signatureForCall(context.vm, signature, false)
        if full ~= signature then
            projected = projected or table.move(signatures, 1, #signatures, 1, {})
            originals = originals or {}
            projected[index] = full
            originals[full] = signature
        end
    end
    local candidates = projected or signatures
    local recordInput
    if call.tableValueNodes and next(call.tableValueNodes) then
        local cache = {}
        recordInput = function (actual, expected) ---@async
            local node = call.tableValueNodes[actual]
            if not node then return nil end
            return ls.vm.recordInputAtRead(context.vm, uri, node, actual, expected, cache)
        end
    end
    ---@type VM.OverloadChecks
    local checks = {
        checkExpression = checkExpression,
        resolveGeneric = resolveGeneric,
        literalBases = call.literalBases,
        recordInput = recordInput,
    }
    local selected, fallback = selectOverloadSignatures(
        candidates, call.arguments, checks, strict, call.incompleteTail, call.contextArgument
    )
    if fallback and call.requireMatch then return nil end
    local position = not call.contextArgument and call.editingArgument
    if fallback and position and position <= call.arguments.n
    and not call.incompleteTail and selected and #selected > 1 then
        local partial, unmatched = selectOverloadSignatures(
            selected, call.arguments, checks, false, true
        )
        if unmatched then
            partial = selectOverloadSignatures(
                selected, call.arguments, checks, false, true, position
            )
        end
        if partial and partial[1] then selected = partial end
    end
    if position and call.signatureHelp and selected and selected[1]
    and not ls.vm.signatureParameterAt(selected[1], position) then
        local arguments = call.arguments
        local missing
        if arguments.n < position then
            arguments = table.move(arguments, 1, position - 1, 1, { n = position })
            missing = position
        end
        local longer = selectOverloadSignatures(
            candidates, arguments, checks, false, true, missing
        )
        if longer and longer[1] then selected = longer end
    end
    if originals and selected then
        for index, signature in ipairs(selected) do
            selected[index] = originals[signature] or signature
        end
    end
    return selected
end
