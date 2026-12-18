local guide = require 'parser.guide'
local info = require 'feature.diagnostic.signature-info'

---@param vm VM
---@param uri Uri
---@param signature VM.Signature
---@param entry VM.SignatureEntry
---@return VM.Value? expect
---@return string? view
---@return boolean hasExpected
local function expectedParameter(vm, uri, signature, entry)
    if entry.generic and not entry.value then
        local constraint = signature.generics[entry.type]
        if type(constraint) ~= 'number' then
            return nil, nil, false
        end
        local expect, complete = ls.vm.evaluateType(
            vm,
            signature.uri or uri,
            constraint,
            nil,
            signature.outerBindings
        )
        if not complete then
            return nil, nil, false
        end
        local view
        if expect ~= nil then
            view = ls.vm.viewValue(expect)
        end
        return expect, view, true
    end
    local expect, view = info.expectedOf(entry)
    return expect, view, expect ~= nil
end

--- 判断签名是否接受该实参。
---@param vm VM
---@param uri Uri
---@param signature VM.Signature
---@param index integer
---@param actual VM.Value?
---@param comparisons table<any, any>
---@return boolean accepted
---@return string? expectedView
---@param argument integer
local function accepts(vm, uri, signature, index, actual, comparisons, argument)
    local entry = ls.vm.signatureParameterAt(signature, index)
    if not entry or (actual == nil and entry.optional) then
        return true
    end
    local expect, view, hasExpected = expectedParameter(vm, uri, signature, entry)
    if not hasExpected then
        return true
    end
    if ls.vm.canAssign(vm, uri, argument, actual, expect, comparisons) == false then
        return false, view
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
---@param argument integer
---@param hasNext boolean
local function acceptsAcrossSignatures(vm, uri, signatures, index, actual, methodCall, comparisons, checkpoint, argument, hasNext)
    ---@async
    local function acceptsSignature(signature, actualValue)
        local parameterIndex = index + info.parameterOffset(vm, signature, methodCall)
        if parameterIndex == 0 then
            return true
        end
        return accepts(vm, uri, signature, parameterIndex, actualValue, comparisons, argument)
    end
    ---@async
    ---@param value? VM.Value
    ---@param narrow? boolean
    ---@return boolean accepted
    ---@return string? expectedView
    local function acceptsWhole(value, narrow)
        local expectedView
        local count = 0
        for _, signature in ipairs(signatures) do
            checkpoint()
            local accepted, view = acceptsSignature(signature, value)
            if accepted then
                if not narrow then return true end
                count = count + 1
                signatures[count] = signature
            else
                expectedView = expectedView or view
            end
        end
        if count > 0 then
            for i = count + 1, #signatures do signatures[i] = nil end
            return true
        end
        return false, expectedView
    end

    local narrow = hasNext and #signatures > 1 and not ls.vm.asUnion(actual)
               and ls.vm.asType(actual)?.type ~= 'boolean'
    local accepted, expectedView = acceptsWhole(actual, narrow)
    if accepted then
        return true
    end

    ---@async
    ---@param member? VM.Value
    ---@return boolean accepted
    ---@return string? expectedView
    local function acceptsMember(member)
        if ls.vm.asType(member)?.type == 'boolean' then
            local acceptsFalse, falseView = acceptsWhole(false)
            if not acceptsFalse then
                return false, falseView
            end
            return acceptsWhole(true)
        end
        return acceptsWhole(member)
    end

    local expanded, complete = ls.vm.expandAliases(actual)
    local members = complete and ls.vm.asUnion(expanded)
    if not members then
        if complete and ls.vm.asType(expanded)?.type == 'boolean' then
            return acceptsMember(expanded)
        end
        return false, expectedView
    end
    for memberIndex = 1, members.n do
        local memberAccepted, view = acceptsMember(members[memberIndex])
        if not memberAccepted then
            return false, view or expectedView
        end
    end
    return true
end

--- 收集实参求值后的槽位；末位调用按返回值展开。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param arguments integer[]
---@param checkpoint async fun()
---@return { node: integer, value: VM.Value?, complete: boolean }[]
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

---@async
local function groupedMismatch(vm, uri, ast, callee, slots, signatures, method, comparisons)
    local call = vm:withEvaluation(function (context)
        return ls.vm.evaluateCallArguments(context, uri, ast, callee)
    end)
    if not call then return nil end
    local offset = method and 1 or 0
    for _, pack in ipairs(call.arguments.alternatives or { call.arguments }) do
        local candidates = signatures
        for index, slot in ipairs(slots) do
            local actual = ls.vm.selectPackValue(pack, index + offset)
            local matches = {}
            local expected
            for _, signature in ipairs(candidates) do
                local position = index + info.parameterOffset(vm, signature, method)
                local accepted, view = accepts(vm, uri, signature, position, actual, comparisons, slot.node)
                if accepted then
                    matches[#matches+1] = signature
                else
                    expected = expected or view
                end
            end
            if #matches == 0 then return index, expected end
            candidates = matches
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
        if arguments[1] then
            local callee = ast.first[node]
            local methodCall = info.isMethodCall(ast, node)
            local value = callee and info.forArguments(param, callee)
            local signatures = {}
            info.each(value, function (signature)
                signatures[#signatures+1] = signature
            end)
            if #signatures > 0 then
                local slots = argumentSlots(vm, uri, ast, arguments, checkpoint)
                local mismatch, expected
                if value?.groupedParameters then
                    mismatch, expected = groupedMismatch(vm, uri, ast, callee, slots, signatures, methodCall, comparisons)
                end
                for index, slot in ipairs(slots) do
                    checkpoint()
                    if slot.complete then
                        local accepted, expectedView
                        if value?.groupedParameters then
                            accepted, expectedView = index ~= mismatch, expected
                        else
                            accepted, expectedView = acceptsAcrossSignatures(
                                vm,
                                uri,
                                signatures,
                                index,
                                slot.value,
                                methodCall,
                                comparisons,
                                checkpoint,
                                slot.node,
                                index < #slots
                            )
                        end
                        if not accepted and expectedView then
                            local start, finish = guide.getRange(ast, slot.node)
                            callback {
                                code    = 'param-type-mismatch',
                                level   = 0,
                                start   = start,
                                finish  = finish,
                                message = ~'Cannot assign `{}` to parameter `{}`.' % {
                                    ls.vm.viewValue(slot.value),
                                    expectedView,
                                },
                            }
                        end
                    end
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(paramTypeMismatchProvider, 'param-type-mismatch')
