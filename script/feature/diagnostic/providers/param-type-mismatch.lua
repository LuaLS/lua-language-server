local assignment = require 'feature.diagnostic.assignment'
local info = require 'feature.diagnostic.signature-info'

---@alias Diagnostic.ArgumentSlot { node: integer, value: VM.Value?, complete: boolean }

---@async
---@param slot? Diagnostic.ArgumentSlot
---@return VM.Value?
local function arrayElement(slot)
    if not slot or not slot.complete or ls.vm.isSpeculative(slot.value) then return nil end
    local value, complete = ls.vm.expandAliases(slot.value)
    local target = ls.vm.asType(value)
    if not complete or not target or target.appended then return nil end
    if target.array then return target.array[1] end
    if target.classes then
        local element, found = ls.vm.classArrayElement(target)
        if found then return element end
    end
    return nil
end

--- 判断签名是否接受该实参。
---@async
---@param vm VM
---@param uri Uri
---@param signature VM.Signature
---@param index integer
---@param actual VM.Value?
---@param comparisons table<any, any>
---@return boolean accepted
---@return string? expectedView
---@return VM.FieldMismatch?
---@param slots Diagnostic.ArgumentSlot[]
---@param position integer
local function accepts(vm, uri, signature, index, actual, comparisons, slots, position)
    local argument = slots[position].node
    if index == 0 and not signature.receiver then return true end
    local entry = signature.checkedInputs?[index]
               or index == 0 and signature.receiver or ls.vm.signatureParameterAt(signature, index)
    if not entry then return false end
    local forwarded = signature.forwardedParameters
    if forwarded and index == forwarded.forwarding.callback then
        local expected = ls.vm.forwardedReturnMismatch(vm, signature, forwarded, comparisons)
        if expected then return false, assignment.typeView(expected, 'function') end
    elseif forwarded and index >= forwarded.first then
        local name = forwarded.forwarding.pack
        if type(signature.generics[name]) == 'number' then
            local expect, view, known = info.expectedSlot(vm, uri, signature, { type = name, generic = true, genericPack = true })
            if known then
                local ok, mismatch = ls.vm.canAssign(vm, uri, argument, actual, expect, comparisons)
                if ok == false then return false, assignment.typeView(expect, view or 'nil'), mismatch end
            end
        end
    end
    if signature.effects then
        for _, effect in ipairs(signature.effects) do
            if effect.element and effect.receiver == index then
                local nextIndex = ls.vm.tupleAppendIndex(actual)
                if nextIndex then
                    local expect, view = info.expectedSlot(vm, uri, signature, entry)
                    return false, assignment.typeView(expect, view), {
                        node = argument, key = nextIndex, tupleAppend = true, actual = actual,
                    }
                end
            end
            if effect.element and effect.value == index then
                local element = arrayElement(slots[position + effect.receiver - index])
                if element ~= nil and not ls.vm.isSpeculative(element) then
                    local ok, mismatch = ls.vm.canAssign(vm, uri, argument, actual, element, comparisons)
                    if ok == false then return false, assignment.typeView(element), mismatch end
                end
            end
        end
    end
    if actual == nil and entry.optional then return true end
    local expect, view, hasExpected = info.expectedSlot(vm, uri, signature, entry)
    if not hasExpected then
        return true
    end
    local ok, mismatch = ls.vm.canAssign(vm, uri, argument, actual, expect, comparisons)
    if ok == nil then ok = ls.vm.checkGenericCallback(vm, uri, actual, expect, comparisons) end
    if ok == false then
        return false, view and assignment.typeView(expect, view), mismatch
    end
    return true
end

---@async
---@param vm VM
---@param uri Uri
---@param signatures VM.Signature[]
---@param index integer
---@param actual VM.Value?
---@param methodCall boolean
---@param comparisons table<any, any>
---@param checkpoint async fun()
---@return boolean accepted
---@return string? expectedView
---@return VM.FieldMismatch?
---@param slots Diagnostic.ArgumentSlot[]
---@param hasNext boolean
---@param getAlternatives? async fun(): VM.Signature[]
local function acceptsAcrossSignatures(vm, uri, signatures, index, actual, methodCall, comparisons, checkpoint, slots, hasNext, getAlternatives)
    ---@async
    local function acceptsSignature(signature, actualValue)
        local parameterIndex = index + info.parameterOffset(vm, signature, methodCall)
        return accepts(vm, uri, signature, parameterIndex, actualValue, comparisons, slots, index)
    end
    ---@async
    ---@param value? VM.Value
    ---@param narrow? boolean
    ---@param candidates? VM.Signature[]
    ---@return boolean accepted
    ---@return string? expectedView
    ---@return VM.FieldMismatch?
    local function acceptsWhole(value, narrow, candidates)
        local expectedView, mismatch, fieldView
        local count = 0
        for _, signature in ipairs(candidates or signatures) do
            checkpoint()
            if candidates and signature.effects
            and info.omitsArrayValue(signature, #slots + info.parameterOffset(vm, signature, methodCall)) then
                goto continue
            end
            local accepted, view, detail = acceptsSignature(signature, value)
            if accepted then
                if not narrow then return true end
                count = count + 1
                signatures[count] = signature
            else
                expectedView = expectedView or view
                if detail then
                    mismatch = ls.vm.mergeFieldMismatch(mismatch, detail)
                    fieldView = fieldView or view
                end
            end
            ::continue::
        end
        if count > 0 then
            for i = count + 1, #signatures do signatures[i] = nil end
            return true
        end
        if mismatch then return false, fieldView, mismatch end
        return false, expectedView
    end

    local narrow = hasNext and #signatures > 1 and not ls.vm.asUnion(actual)
               and ls.vm.asType(actual)?.type ~= 'boolean'
    local accepted, expectedView, detail = acceptsWhole(actual, narrow)
    if accepted then
        return true
    end

    local matched = false
    ---@async
    local function acceptsPart(part)
        local ok, view = acceptsWhole(part)
        if ok then
            matched = true
            return true
        end
        if getAlternatives and acceptsWhole(part, false, getAlternatives()) then
            return true
        end
        return false, view
    end

    local covered, view = info.acceptsEach(actual, acceptsPart)
    if covered == nil then return false, expectedView, detail end
    return covered and matched, view or expectedView
end

--- 收集实参求值后的槽位；末位调用按返回值展开。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param arguments integer[]
---@param checkpoint async fun()
---@return Diagnostic.ArgumentSlot[]
local function argumentSlots(vm, uri, ast, arguments, checkpoint)
    local slots = {}
    for index, argument in ipairs(arguments) do
        checkpoint()
        if index == #arguments and ls.vm.isCall(ast.kind[argument]) then
            local pack = info.returnPack(vm, uri, argument)
            if pack then
                for slotIndex = 1, pack.n do
                    checkpoint()
                    local value, exists = info.packSlot(pack, slotIndex)
                    slots[#slots+1] = { node = argument, value = value, complete = exists }
                end
            else
                slots[#slots+1] = { node = argument, complete = false }
            end
        else
            local value, complete = vm:evaluate(uri, argument)
            slots[#slots+1] = { node = argument, value = value, complete = complete }
        end
    end
    return slots
end

local function mayBeCorrelated(slots)
    if #slots < 2 then return false end
    local found
    for _, slot in ipairs(slots) do
        if slot.complete and (ls.vm.asUnion(slot.value) or ls.vm.asType(slot.value)?.type == 'boolean') then
            if found then return true end
            found = true
        end
    end
    return false
end

---@async
local function groupedMismatch(vm, uri, ast, callee, slots, signatures, method, comparisons, grouped)
    local call = vm:withEvaluation(function (context) ---@async
        return ls.vm.evaluateCallArguments(context, uri, ast, callee)
    end)
    if not call or not grouped and not call.arguments.alternatives then return nil end
    local offset = method and 1 or 0
    for _, pack in ipairs(call.arguments.alternatives or { call.arguments }) do
        local candidates = signatures
        for index, slot in ipairs(slots) do
            local actual = ls.vm.selectPackValue(pack, index + offset)
            if not grouped and (not slot.complete or ls.vm.asUnion(actual) or ls.vm.asType(actual)?.type == 'boolean') then
                goto continue
            end
            local matches = {}
            local expected
            for _, signature in ipairs(candidates) do
                local position = index + info.parameterOffset(vm, signature, method)
                local accepted, view = accepts(vm, uri, signature, position, actual, comparisons, slots, index)
                if accepted then
                    matches[#matches+1] = signature
                else
                    expected = expected or view
                end
            end
            if #matches == 0 then return index, expected, actual end
            candidates = matches
            ::continue::
        end
    end
    return nil
end

---@async
---@param vm VM
---@param signatures VM.Signature[]
---@param method boolean
---@param index integer
---@param actual? VM.Value
---@param checkpoint async fun()
---@return string?
local function literalMismatch(vm, signatures, method, index, actual, checkpoint)
    if #signatures < 2 then return nil end
    local seen, names, count = {}, {}, 0
    for _, signature in ipairs(signatures) do
        checkpoint()
        local position = index + info.parameterOffset(vm, signature, method)
        local name = ls.vm.signatureParameterAt(signature, position)?.value
        if type(name) ~= 'string' then return nil end
        if not seen[name] then
            seen[name] = true
            count = count + 1
            if count <= 3 then names[count] = ls.vm.viewValue(name) end
        end
    end
    if count < 2 then return nil end
    if count > 3 then names[4] = '…' end
    return ~'No overload accepts `{}` here. Expected one of {} string literals ({}).' % {
        ls.vm.viewValue(actual), count, table.concat(names, ', '),
    }
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param value? VM.Value
---@return VM.Signature[]
local function checkedSignatures(vm, uri, ast, callee, value)
    local signatures = {}
    info.each(value, function (signature)
        signatures[#signatures+1] = ls.vm.argumentCheckSignature(vm, uri, ast, callee, signature)
    end)
    return signatures
end

---@async
---@param param Feature.Diagnostic.Param
---@param callee integer
---@param slots Diagnostic.ArgumentSlot[]
---@param index integer
---@param method boolean
---@param comparisons table
---@param checkpoint async fun()
---@return VM.Signature[]?
local function prefixCandidates(param, callee, slots, index, method, comparisons, checkpoint)
    local all = info.prefixOverloads(param, callee)
    if not all then return nil end
    local vm, uri = param.scope.vm, param.uri
    local candidates = checkedSignatures(vm, uri, param.ast, callee, all)
    for position, slot in ipairs(slots) do
        checkpoint()
        local kind = ls.vm.asType(slot.value)?.type
        if not slot.complete or ls.vm.asUnion(slot.value) or ls.vm.isSpeculative(slot.value)
        or kind == 'boolean' or kind == 'any' or kind == 'unknown' then return nil end
        local accepted, expected = acceptsAcrossSignatures(vm, uri, candidates, position, slot.value,
            method, comparisons, checkpoint, slots, position < #slots)
        if not accepted then
            if position > index and expected and type(slot.value) ~= 'table' then return candidates end
            return nil
        end
    end
    return nil
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function paramTypeMismatchProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    local checkpoint = ls.await.step(500)
    -- 只在本文件的本轮参数检查中复用非泛型类字段。递归标记在每次比较结束时清除。
    local comparisons = param.comparisons or {}
    for _, node in ipairs(param.nodes.calls) do
        checkpoint()
        local arguments = info.arguments(ast, node)
        local callee = ast.first[node]
        if callee and arguments[1] then
            local methodCall = info.isMethodCall(ast, node)
            local value, original = info.forArguments(param, callee)
            local signatures = checkedSignatures(vm, uri, ast, callee, value)
            if #signatures > 0 then
                local slots = argumentSlots(vm, uri, ast, arguments, checkpoint)
                local mismatch, expected, actual
                local getAlternatives
                local grouped = ls.vm.isOverloadSet(value) and value.groupedParameters or nil
                if grouped or #signatures > 1 and mayBeCorrelated(slots) then
                    mismatch, expected, actual = groupedMismatch(vm, uri, ast, callee, slots, signatures, methodCall, comparisons, grouped)
                end
                if original and not grouped then
                    local alternatives
                    getAlternatives = function () ---@async
                        alternatives = alternatives or checkedSignatures(vm, uri, ast, callee, original)
                        return alternatives
                    end
                end
                for index, slot in ipairs(slots) do
                    checkpoint()
                    if slot.complete then
                        local accepted, expectedView, detail
                        if grouped or mismatch == index then
                            accepted, expectedView = index ~= mismatch, expected
                        else
                            accepted, expectedView, detail = acceptsAcrossSignatures(
                                vm,
                                uri,
                                signatures,
                                index,
                                slot.value,
                                methodCall,
                                comparisons,
                                checkpoint,
                                slots,
                                index < #slots,
                                getAlternatives
                            )
                        end
                        if not accepted and expectedView and index < #slots and not grouped and not mismatch then
                            local candidates = prefixCandidates(param, callee, slots, index, methodCall, comparisons, checkpoint)
                            if candidates then
                                signatures = candidates
                                accepted = true
                            end
                        end
                        if not accepted and expectedView then
                            local source = slot.value
                            if mismatch == index then source = actual end
                            local message = literalMismatch(vm, signatures, methodCall, index, source, checkpoint)
                                         or ~'Cannot assign `{}` to parameter `{}`.' % {
                                             assignment.sourceView(vm, uri, slot.node, source), expectedView,
                                         }
                            callback(assignment.mismatch(ast, 'param-type-mismatch', slot.node, message, detail))
                        end
                    end
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(paramTypeMismatchProvider, 'param-type-mismatch')
