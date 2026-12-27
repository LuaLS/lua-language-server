local info = require 'feature.diagnostic.signature-info'

local M = {}

--- 仅在有重载时按实参选择，保留普通调用使用的未命中回退。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param value VM.OverloadSet
---@return VM.Signature[]
local function candidates(vm, uri, ast, callee, value)
    return vm:withEvaluation(function (context) ---@async
        local args = ls.vm.evaluateCallArguments(context, uri, ast, callee)
        if args then
            return ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, value.signatures, args) or value.signatures
        end
        return value.signatures
    end)
end

---@async
---@param slot VM.SignatureEntry
---@param argument integer
---@param getCallable async fun(node: integer): VM.Value?
---@return boolean
local function asyncArgument(slot, argument, getCallable)
    if slot.callbackAsync ~= nil then return slot.callbackAsync end
    return ls.vm.isAsyncCallback(getCallable(argument))
end

--- 回调可以让出和本次调用可能让出分开判断。只有所有候选都要求同步时才拒绝异步实参。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param call integer
---@param getCallable async fun(node: integer): VM.Value?
---@param visit? fun(argument: integer, allowed: boolean)
---@param follow? async fun(signature: VM.Signature): boolean
---@return boolean
function M.inspect(vm, uri, ast, call, getCallable, visit, follow)
    local callee = ast.first[call]
    if not callee then
        return false
    end
    local value = getCallable(callee)
    local signatures
    if ls.vm.isSignature(value) then
        if not visit and not value.asyncParameters and not follow then
            return value.async == true
        end
        signatures = { value }
    elseif ls.vm.isOverloadSet(value) then
        signatures = candidates(vm, uri, ast, callee, value)
    else
        return false
    end
    local method = info.isMethodCall(ast, call)
    local yielding = false
    local accepted, checked
    for _, signature in ipairs(signatures) do
        if signature.async or follow and not signature.asyncParameters and follow(signature) then
            yielding = true
        end
        if not visit and yielding then
            return true
        end
        if visit or signature.asyncParameters then
            local index = info.parameterOffset(vm, signature, method)
            local arg = ast.next[callee]
            while arg do
                index = index + 1
                local slot = ls.vm.signatureParameterAt(signature, index)
                local propagates = slot and ls.vm.asyncParameter(signature, index)
                if slot and propagates and not yielding and asyncArgument(slot, arg, getCallable) then
                    yielding = true
                end
                if visit and slot then
                    local allowed = propagates ~= nil or ls.vm.acceptsAsyncCallback(vm, signature, slot)
                    if allowed then
                        accepted = accepted or {}
                        accepted[arg] = true
                    elseif allowed == false and asyncArgument(slot, arg, getCallable) then
                        checked = checked or {}
                        checked[arg] = (checked[arg] or 0) + 1
                    end
                end
                arg = ast.next[arg]
            end
        end
    end
    if visit then
        if accepted then
            for arg in pairs(accepted) do
                visit(arg, true)
            end
        end
        if checked then
            for arg, count in pairs(checked) do
                if count == #signatures then
                    visit(arg, false)
                end
            end
        end
    end
    return yielding
end

--- 只在请求了普通调用链提示时遍历函数体。队列按源码位置去重，避免递归环和深栈。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param task Task
---@param propagate boolean
---@return async fun(call: integer): boolean
function M.hintQuery(vm, uri, ast, task, propagate)
    ---@type table<LuaParser.Ast, table<integer, boolean>>
    local known = {}

    ---@param source Uri
    ---@param tree LuaParser.Ast
    ---@return async fun(node: integer): VM.Value?
    local function lookup(source, tree)
        ---@async
        ---@param node integer
        ---@return VM.Value?
        local function get(node)
            local value = vm:evaluate(source, node)
            local callable = ls.vm.resolveCallSite(vm, source, node, value)
            return ls.vm.callSiteParameters(vm, source, tree, node, callable)
        end
        return get
    end
    local get = lookup(uri, ast)

    ---@async
    ---@param call integer
    ---@return boolean
    local function query(call)
        if not propagate then
            return M.inspect(vm, uri, ast, call, get)
        end
        ---@type { ast: LuaParser.Ast, uri: Uri, node: integer }[]
        local pending = {}
        ---@type table<LuaParser.Ast, table<integer, true>>
        local seen = {}
        ---@param signature VM.Signature
        ---@return boolean
        local function enqueue(signature)
            local source, node = signature.uri, signature.node
            local tree = source and vm.files[source]
            if not source or not tree or not node or tree.kind[node] ~= 'function' then
                return false
            end
            if known[tree]?[node] ~= nil then
                return known[tree][node]
            end
            if not seen[tree]?[node] then
                seen[tree] = seen[tree] or {}
                seen[tree][node] = true
                pending[#pending+1] = { ast = tree, uri = source, node = node }
            end
            return false
        end
        if M.inspect(vm, uri, ast, call, get, nil, enqueue) then
            return true
        end
        local steps = 0
        for _, target in ipairs(pending) do
            local tree = target.ast
            local resolve = lookup(target.uri, tree)
            ---@async
            ---@param parent integer
            ---@return boolean
            local function search(parent)
                local node = tree.first[parent]
                while node do
                    steps = steps + 1
                    if steps % 128 == 0 then
                        task:delay()
                    end
                    local kind = tree.kind[node]
                    if ls.vm.isCall(kind) and M.inspect(vm, target.uri, tree, node, resolve, nil, enqueue) then
                        return true
                    end
                    if kind ~= 'function' and search(node) then
                        return true
                    end
                    node = tree.next[node]
                end
                return false
            end
            known[tree] = known[tree] or {}
            if search(target.node) then
                known[tree][target.node] = true
                return true
            end
        end
        -- 所有可达分支都已查完才记为同步，避免环中的早退污染后续查询。
        for _, target in ipairs(pending) do
            known[target.ast][target.node] = false
        end
        return false
    end
    return query
end

return M
