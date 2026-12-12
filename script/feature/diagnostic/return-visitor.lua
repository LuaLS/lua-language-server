local info = require 'feature.diagnostic.signature-info'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

local M = {}

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param flow VM.ReturnFlow
---@return boolean
local function hasValueReturn(vm, uri, ast, flow)
    local checkpoint = newCheckpoint(500)
    for _, statement in ipairs(flow.returns) do
        checkpoint()
        local value = ast.first[statement]
        if value then
            local kind = ast.kind[value]
            if ast.next[value] or not ls.vm.isCall(kind) and kind ~= 'varargs' then
                return true
            end
            if ls.vm.isCall(kind) then
                local pack = info.returnPack(vm, uri, value)
                if pack then
                    for _, alternative in ipairs(pack.alternatives or { pack }) do
                        checkpoint()
                        local signature = alternative.signature
                        if not signature?.noReturn
                        and not (signature?.canInferReturns and not signature?.returnsInferred)
                        and alternative.n > (alternative.variadic and 1 or 0) then
                            return true
                        end
                    end
                end
            end
        end
    end
    return false
end

--- 区分显式签名缺值与未注解函数缺少显式出口。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param flow VM.ReturnFlow
---@return ('missing-return'|'implicit-return')?
function M.missingExitCode(vm, uri, ast, node, flow)
    local beforeQuery = newCheckpoint(1)
    beforeQuery()
    local declared = false
    local allRequireValues = true
    local found = info.each(vm:evaluate(uri, node), function (signature)
        if signature.canInferReturns then
            return
        end
        declared = true
        local count = info.requiredReturns(signature)
        if not count or count == 0 then
            allRequireValues = false
        end
    end)
    if not found then
        return nil
    end
    if declared then
        return allRequireValues and 'missing-return' or nil
    end
    if hasValueReturn(vm, uri, ast, flow) then
        return 'implicit-return'
    end
    return nil
end

--- 遍历函数体中的返回语句，但不进入内层函数。
---@async
---@param ast LuaParser.Ast
---@param body integer
---@param callback async fun(statement: integer)
function M.each(ast, body, callback)
    local first = ast.first[body]
    if not first then
        return
    end
    local pending = { first }
    local checkpoint = newCheckpoint(500)
    while #pending > 0 do
        checkpoint()
        local node = pending[#pending]
        pending[#pending] = nil
        local sibling = ast.next[node]
        if sibling then
            pending[#pending+1] = sibling
        end
        local kind = ast.kind[node]
        if kind == 'return' then
            callback(node)
        elseif kind ~= 'function' then
            local child = ast.first[node]
            if child then
                pending[#pending+1] = child
            end
        end
    end
end

return M
