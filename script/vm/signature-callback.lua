local callArguments = require 'vm.call-arguments'

--- 检查实参末尾是否缺少未标为可选的泛型形参。
---@param signature VM.Signature
---@param count integer
---@return boolean
function ls.vm.omitsGenericArgument(signature, count)
    for index = math.max(count + 1, 1), #signature.parameters do
        local entry = signature.parameters[index]
        if entry.generic and not entry.optional and not entry.variadic and not entry.spread then
            return true
        end
    end
    return false
end

--- 按其他实参选择回调重载，优先保留不依赖省略泛型实参的签名。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param signatures VM.Signature[]
---@param call VM.CallArguments
---@param position integer
---@return VM.Signature[]?
---@return boolean? preferred
function ls.vm.selectCallbackOverloads(context, uri, ast, callee, signatures, call, position)
    local input = callArguments.forContext(call, position)
    local matches = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, signatures, input)
    if not matches or #matches <= 1 then return matches end
    local viable, supplied = {}, {}
    for _, match in ipairs(matches) do
        local full = ls.vm.signatureForCall(context.vm, match, false)
        local entry = ls.vm.signatureParameterAt(full, position)
        if entry and (entry.expression or entry.generic or entry.value == nil
        or ls.vm.isFunctionSignature(entry.value)
        or ls.vm.canCast(ls.vm.typeValue('function'), entry.value) ~= false) then
            viable[#viable+1] = match
            if not call.arguments.variadic and not ls.vm.omitsGenericArgument(full, call.arguments.n) then
                supplied[#supplied+1] = match
            end
        end
    end
    if #supplied > 0 and #supplied < #viable then return supplied, true end
    return viable
end

--- 检查回调实参前排除只能用省略的泛型放宽检查的重载。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param signatures VM.Signature[]
---@return VM.Signature[]
function ls.vm.suppliedCallbackOverloads(vm, uri, ast, callee, signatures)
    return vm:withEvaluation(function (context) ---@async
        local call = ls.vm.evaluateCallArguments(context, uri, ast, callee)
        if not call or call.arguments.alternatives or call.arguments.variadic then return signatures end
        for position = 1, call.arguments.n do
            if ls.vm.isSignature(call.arguments[position]) then
                local matches, preferred = ls.vm.selectCallbackOverloads(context, uri, ast, callee, signatures, call, position)
                if preferred and matches then return matches end
            end
        end
        return signatures
    end)
end

---@alias VM.PendingCallback { node: integer, value: VM.Signature|VM.OverloadSet, original?: VM.Value }

---@param value? VM.Value
---@param unbound table<table, boolean>
---@param seen? table<table, true>
---@return boolean
local function hasUnboundInput(value, unbound, seen)
    if type(value) ~= 'table' or seen?[value] then return false end
    if unbound[value] ~= nil then return unbound[value] end
    local abstract = ls.vm.asType(value)
    local slots = ls.vm.asUnion(value) or abstract?.array or abstract?.indexer or abstract?.tuple or abstract?.arguments
    if not slots and not abstract?.fields and not abstract?.indexers then return false end
    seen = seen or {}
    seen[value] = true
    if slots then
        for index = 1, slots.n do
            if hasUnboundInput(slots[index], unbound, seen) then return true end
        end
    end
    if abstract?.fields then
        for _, field in ipairs(abstract.fields) do
            if hasUnboundInput(field.value, unbound, seen) then return true end
        end
    end
    if abstract?.indexers then
        for _, field in ipairs(abstract.indexers) do
            if hasUnboundInput(field.key, unbound, seen) or hasUnboundInput(field.value, unbound, seen) then
                return true
            end
        end
    end
    return false
end

---@async
---@param target VM.Signature
---@param unbound? table<table, boolean>
---@return VM.ValuePack?
local function callbackArguments(target, unbound)
    if next(target.generics) then return nil end
    local count = 0
    for index, entry in ipairs(target.parameters) do
        if entry.generic or entry.expression or entry.variadic or entry.spread then break end
        if entry.type == 'any' or entry.type == 'unknown' then break end
        if unbound and hasUnboundInput(entry.value, unbound) then break end
        count = index
    end
    if count == 0 then return nil end
    local pack = ls.vm.signatureParameterPack(nil, target)
    if pack.n == count then return pack end
    return table.move(pack, 1, count, 1, { n = count })
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param value VM.Signature|VM.OverloadSet
---@param target VM.Signature
---@param arguments VM.ValuePack
---@param tableValueNodes? table<table, integer>
---@param comparisons? table<any, any>
---@return VM.Value? instance
---@return boolean? compatible
local function instantiateCallback(context, uri, value, target, arguments, tableValueNodes, comparisons)
    local vm = context.vm
    local ast = assert(vm.files[uri])
    ---@type VM.CallArguments
    local call = { arguments = arguments, tableLiterals = {}, tableValueNodes = tableValueNodes or {} }
    local signatures = value.signatures
    if signatures then
        signatures = ls.vm.selectCallOverloadSignatures(context, uri, ast, nil, signatures, call)
        if not signatures or not signatures[1] then return nil end
    else
        signatures = { value }
    end
    local results = ls.vm.createUnion()
    for _, signature in ipairs(signatures) do
        local full = ls.vm.signatureForCall(vm, signature, false)
        for index = arguments.n + 1, #full.parameters do
            local param = full.parameters[index]
            if not param.optional and not param.variadic and not param.spread then return nil end
        end
        local pack = ls.vm.evaluateSignatureCall(context, uri, ast, nil, signature, call)
        if not pack?.signature then return nil end
        local instance = ls.vm.signatureForCall(vm, pack.signature, false)
        local compatible = ls.vm.signatureCanCast(instance, target, false, comparisons)
        if compatible == nil then return nil end
        if compatible then results:add(instance) end
    end
    if results.n == 0 then return nil, false end
    return results:result(), true
end

--- 取需要由外层实参确定输入的泛型函数或重载。
---@async
---@param value? VM.Value
---@return VM.Signature|VM.OverloadSet|nil
function ls.vm.pendingCallback(value)
    if ls.vm.asType(value)?.aliases then
        local expanded, complete = ls.vm.expandAliases(value)
        if not complete then return nil end
        value = expanded
    end
    if ls.vm.isOverloadSet(value) then return value end
    if ls.vm.isSignature(value) and next(value.generics) then
        return value
    end
    return nil
end

--- 在具体回调输入已知时检查泛型函数的形参和返回约束。
---@async
---@param vm VM
---@param uri Uri
---@param actual? VM.Value
---@param expected? VM.Value
---@param comparisons table<any, any>
---@return boolean?
function ls.vm.checkGenericCallback(vm, uri, actual, expected, comparisons)
    local source = ls.vm.pendingCallback(actual)
    if not source then return nil end
    local target = ls.vm.callbackBranch(expected)
    if not target then return nil end
    local arguments = callbackArguments(target)
    if not arguments then return nil end
    local _, compatible = vm:withEvaluation(instantiateCallback, uri, source, target, arguments, nil, comparisons)
    return compatible
end

---@async
---@param inference VM.SignatureInference
---@return table<string, VM.ValuePack?>
---@return table<table, boolean>
local function callbackBindings(inference)
    local scope = inference.scope
    local bindings = ls.util.tableMerge({}, scope.bindings or {})
    local placeholder = ls.vm.createType('any')
    local unbound = { [placeholder] = true }
    for name in pairs(scope.generics) do
        local binding = inference.bindings[name]
        local output = inference.callbackOutputs[name]
        local input = inference.callbackInputs[name]
        if not binding and output and (not input or ls.vm.isSubtype(output:result(), input[1])) then
            binding = { output:result(), n = 1 }
        end
        local actual = binding?[1]
        if type(actual) == 'table' then unbound[actual] = false end
        bindings[name] = binding or { placeholder, n = 1 }
    end
    return bindings, unbound
end

---@async
---@param context VM.Evaluation
---@param inference VM.SignatureInference
---@param item VM.PendingCallback
---@param bindings table<string, VM.ValuePack?>
---@param unbound table<table, boolean>
---@return VM.Value?
local function resolvePendingCallback(context, inference, item, bindings, unbound)
    local vm, uri = context.vm, inference.scope.uri
    local expected, ready = ls.vm.evaluateType(vm, uri, item.node, nil, bindings)
    if not ready then return nil end
    local target = ls.vm.callbackBranch(expected, vm, inference.signature, item.node)
    if not target then return nil end
    local arguments = callbackArguments(target, unbound)
    if not arguments then return nil end
    local instance = instantiateCallback(context, inference.callUri or uri, item.value, target, arguments, inference.tableValueNodes)
    return instance
end

---@class VM.SignatureInference
local Inference = Class 'VM.SignatureInference'

--- 用独立实参与已知回调输出实例化函数实参，避免按形参的声明顺序猜测类型。
---@async
---@param pending VM.PendingCallback[]
---@return boolean
function Inference:inferPendingCallbacks(pending)
    return self.vm:withEvaluation(function (context) ---@async
        local active = context.genericCallbacks or {}
        context.genericCallbacks = active
        while #pending > 0 do
            local bindings, unbound = callbackBindings(self)
            local unresolved = {}
            for _, item in ipairs(pending) do
                local value = item.value
                local instance
                if not active[value] then
                    active[value] = true
                    instance = resolvePendingCallback(context, self, item, bindings, unbound)
                    active[value] = nil
                end
                if not instance then
                    unresolved[#unresolved+1] = item
                elseif not self:inferParameterExpression(item.node, instance) then
                    return false
                end
            end
            if #unresolved == #pending then
                for _, item in ipairs(unresolved) do
                    if not self:inferParameterExpression(item.node, item.original) then return false end
                end
                break
            end
            pending = unresolved
        end
        return true
    end)
end
