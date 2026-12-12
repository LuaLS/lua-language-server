local guide = require 'parser.guide'
local blockScope = require 'feature.diagnostic.block-scope'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

--- 判断值是否为标记了 `nodiscard` 的函数签名。
---@param value? VM.Value
---@return boolean
local function isNoDiscard(value)
    if ls.vm.isSignature(value) then
        ---@cast value VM.Signature
        return value.nodiscard == true
    end
    if ls.vm.isOverloadSet(value) then
        ---@cast value VM.OverloadSet
        for _, signature in ipairs(value.signatures) do
            if signature.nodiscard then
                return true
            end
        end
    end
    return false
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function discardReturnsProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    local blocks = blockScope.build(ast)
    local checkpoint = newCheckpoint(500)
    local beforeQuery = newCheckpoint(1)
    for _, info in ipairs(blocks.list) do
        checkpoint()
        local statement = ast.first[info.node]
        while statement do
            checkpoint()
            local kind = ast.kind[statement]
            if kind == 'call' or kind == 'safe-call' then
                local callee = ast.first[statement]
                if callee then
                    beforeQuery()
                    local value = vm:evaluate(uri, callee)
                    if isNoDiscard(value) then
                        local start, finish = guide.getRange(ast, statement)
                        callback {
                            code    = 'discard-returns',
                            level   = 0,
                            start   = start,
                            finish  = finish,
                            message = 'The return values of this function are discarded, did you forget to use them?',
                        }
                    end
                end
            end
            statement = ast.next[statement]
        end
    end
end

ls.feature.provider.diagnostic(discardReturnsProvider)
