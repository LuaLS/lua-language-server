local guide = require 'parser.guide'
local blockScope = require 'feature.diagnostic.block-scope'

---@async
---@param param Feature.Diagnostic.Param
---@param callee integer
---@param signatures VM.Signature[]
---@return boolean
local function matchedNoDiscard(param, callee, signatures)
    local vm, uri, ast = param.scope.vm, param.uri, param.ast
    return vm:withEvaluation(function (context) ---@async
        local call = ls.vm.evaluateCallArguments(context, uri, ast, callee)
        if not call then return false end
        call.requireMatch = true
        local selected = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, signatures, call)
        if not selected or not selected[1] then return false end
        for _, signature in ipairs(selected) do
            if not signature.nodiscard then return false end
        end
        return true
    end)
end

---@async
---@param param Feature.Diagnostic.Param
---@param callee integer
---@return boolean
local function isNoDiscard(param, callee)
    local value = param.getCallable(callee)
    if ls.vm.isSignature(value) then
        return value.nodiscard == true
    end
    if not ls.vm.isOverloadSet(value) then return false end
    local signatures = value.signatures
    local required = signatures[1]?.nodiscard == true
    for i = 2, #signatures do
        if (signatures[i].nodiscard == true) ~= required then
            return matchedNoDiscard(param, callee, signatures)
        end
    end
    return required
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
                if callee and isNoDiscard(param, callee) then
                    local start, finish = guide.getRange(ast, statement)
                    callback {
                        code    = 'discard-returns',
                        level   = 0,
                        start   = start,
                        finish  = finish,
                        message = ~'The return values of this function are discarded, did you forget to use them?',
                    }
                end
            end
            statement = ast.next[statement]
        end
    end
end

ls.feature.provider.diagnostic(discardReturnsProvider)
