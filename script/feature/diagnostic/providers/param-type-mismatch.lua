local guide = require 'parser.guide'
local info = require 'feature.diagnostic.signature-info'

--- 取得实参对应的签名槽位。
---@param signature VM.Signature
---@param index integer
---@return VM.SignatureEntry?
local function parameterEntry(signature, index)
    local parameters = signature.parameters
    local entry = parameters[index]
    if entry then
        return entry
    end
    local last = parameters[#parameters]
    if last and (last.variadic or last.spread) then
        return last
    end
    if signature.variadic then
        return {
            type  = signature.variadicType or 'any',
            value = signature.variadicValue,
        }
    end
end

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
---@return boolean accepted
---@return string? expectedView
local function accepts(vm, uri, signature, index, actual)
    local entry = parameterEntry(signature, index)
    if not entry then
        return true
    end
    local expect, view, hasExpected = expectedParameter(vm, uri, signature, entry)
    if not hasExpected then
        return true
    end
    if ls.vm.canCast(actual, expect) == false then
        return false, view
    end
    return true
end

---@param vm VM
---@param uri Uri
---@param signatures VM.Signature[]
---@param index integer
---@param actual VM.Value?
---@return boolean accepted
---@return string? expectedView
local function acceptsAcrossSignatures(vm, uri, signatures, index, actual)
    local expectedView
    for _, signature in ipairs(signatures) do
        local accepted, view = accepts(vm, uri, signature, index, actual)
        if accepted then
            return true
        end
        expectedView = expectedView or view
    end
    local members = ls.vm.asUnion(actual)
    if not members then
        return false, expectedView
    end
    local count = members.n
    for memberIndex = 1, count do
        local member = members[memberIndex]
        local accepted = false
        local memberExpectedView
        for _, signature in ipairs(signatures) do
            local memberAccepted, view = accepts(vm, uri, signature, index, member)
            if memberAccepted then
                accepted = true
                break
            end
            memberExpectedView = memberExpectedView or view
        end
        if not accepted then
            return false, memberExpectedView or expectedView
        end
    end
    return true
end

--- 收集实参求值后的槽位；末位调用按返回值展开。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param arguments integer[]
---@return { node: integer, value: VM.Value?, complete: boolean }[]
local function argumentSlots(vm, uri, ast, arguments)
    local slots = {}
    for index, argument in ipairs(arguments) do
        if index == #arguments and ls.vm.isCall(ast.kind[argument]) then
            local pack = info.returnPack(vm, uri, argument)
            if pack then
                for slotIndex = 1, pack.n do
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
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function paramTypeMismatchProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    for node, kind in ipairs(ast.kind) do
        if kind == 'call' or kind == 'safe-call' then
            local arguments = info.arguments(ast, node)
            if arguments[1] then
                local callee = ast.first[node]
                local value = callee and vm:evaluate(uri, callee)
                local signatures = {}
                info.each(value, function (signature)
                    signatures[#signatures+1] = signature
                end)
                if #signatures > 0 then
                    local slots = argumentSlots(vm, uri, ast, arguments)
                    for index, slot in ipairs(slots) do
                        if slot.complete then
                            local accepted, expectedView = acceptsAcrossSignatures(
                                vm,
                                uri,
                                signatures,
                                index,
                                slot.value
                            )
                            if not accepted and expectedView then
                                local start, finish = guide.getRange(ast, slot.node)
                                callback {
                                    code    = 'param-type-mismatch',
                                    level   = 0,
                                    start   = start,
                                    finish  = finish,
                                    message = 'Cannot assign `{}` to parameter `{}`.' % {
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
end

ls.feature.provider.diagnostic(paramTypeMismatchProvider)
