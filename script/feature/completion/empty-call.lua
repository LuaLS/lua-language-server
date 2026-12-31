local guide = require 'parser.guide'

---@param vm VM
---@param callable? VM.Signature | VM.OverloadSet
---@param index integer
---@return boolean
local function noSlot(vm, callable, index)
    if not callable or ls.vm.isSpeculative(callable) then return false end
    local signatures = callable.signatures or { callable }
    for _, signature in ipairs(signatures) do
        local full = ls.vm.signatureForCall(vm, signature, false)
        if ls.vm.signatureParameterAt(full, index) then return false end
    end
    return #signatures > 0
end

---@async
---@param param Feature.Completion.Param
---@param callee integer
---@return boolean
local function noParameters(param, callee)
    local vm, uri = param.vm, param.uri
    local value, complete = vm:evaluate(uri, callee)
    if not complete or ls.vm.isSpeculative(value) then return false end
    if ls.vm.asType(value)?.aliases then
        value, complete = ls.vm.expandAliases(value)
        if not complete then return false end
    end
    local kind = param.snapshot.kind[callee]
    local index = (kind == 'method' or kind == 'safe-method') and 2 or 1
    local callable = ls.vm.resolveCallSite(vm, uri, callee, value)
    if callable then return noSlot(vm, callable, index) end
    local union = ls.vm.asUnion(value)
    if not union or union.speculative or union.n == 0 then return false end
    for _, member in union:each() do
        if not noSlot(vm, ls.vm.resolveCallable(vm, member), index) then return false end
    end
    return true
end

--- 仅当左括号触发的调用确定没有要填写的实参时，跳过全部补全提供器。
---@async
---@param param Feature.Completion.Param
---@return boolean
return function (param)
    if param.context?.triggerKind ~= ls.spec.CompletionTriggerKind.TriggerCharacter
    or param.context?.triggerCharacter ~= '(' or param.inComment or param.inString then
        return false
    end
    local ast = param.snapshot
    for _, node in ipairs(param.sourcesAtCursor) do
        if ls.vm.isCall(ast.kind[node]) then
            local callee = ast.first[node]
            if not callee then return false end
            local _, finish = guide.getRange(ast, callee)
            if finish < param.offset then
                return param.document.text:sub(finish + 1, param.offset):match('^%s*%??%($') ~= nil
                   and noParameters(param, callee)
            end
        end
    end
    return false
end
