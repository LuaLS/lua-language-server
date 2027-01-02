local guide = require 'parser.guide'
local blockScope = require 'feature.diagnostic.block-scope'

---@param signatures VM.Signature[]
---@return boolean required
---@return string? reason
---@return boolean? varies
local function commonRequirement(signatures)
    local first = signatures[1]
    if not first then return false end
    local required = first.nodiscard == true
    local reason, varies = first.nodiscardReason, false
    for i = 2, #signatures do
        local signature = signatures[i]
        if (signature.nodiscard == true) ~= required then return false, nil, true end
        if signature.nodiscardReason ~= reason then reason, varies = nil, true end
    end
    return required, reason, varies
end

---@async
---@param param Feature.Diagnostic.Param
---@param callee integer
---@return boolean
---@return string?
local function requirement(param, callee)
    local value = param.getCallable(callee)
    if ls.vm.isSignature(value) then
        return value.nodiscard == true, value.nodiscardReason
    end
    if not ls.vm.isOverloadSet(value) then return false end
    local signatures = value.signatures
    local required, reason, varies = commonRequirement(signatures)
    if not varies then return required, reason end
    local vm, uri, ast = param.scope.vm, param.uri, param.ast
    return vm:withEvaluation(function (context) ---@async
        local call = ls.vm.evaluateCallArguments(context, uri, ast, callee)
        if not call then return required end
        call.requireMatch = true
        local selected = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, signatures, call)
        if not selected or not selected[1] then return required end
        local marked, detail = commonRequirement(selected)
        return marked, detail
    end)
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function discardReturnsProvider(param, callback)
    local ast = param.ast
    local blocks = blockScope.get(param)
    local checkpoint = ls.await.step(500)
    for _, info in ipairs(blocks.list) do
        checkpoint()
        local statement = ast.first[info.node]
        while statement do
            checkpoint()
            local kind = ast.kind[statement]
            if kind == 'call' or kind == 'safe-call' then
                local callee = ast.first[statement]
                local required, reason
                if callee then required, reason = requirement(param, callee) end
                if required then
                    local message = ~'The return values of this function are discarded, did you forget to use them?'
                    if reason then message = message .. ' ' .. reason end
                    local start, finish = guide.getRange(ast, statement)
                    callback {
                        code    = 'discard-returns',
                        level   = 0,
                        start   = start,
                        finish  = finish,
                        message = message,
                    }
                end
            end
            statement = ast.next[statement]
        end
    end
end

ls.feature.provider.diagnostic(discardReturnsProvider)
