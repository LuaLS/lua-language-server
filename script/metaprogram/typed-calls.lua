local time = require 'bee.time'
local prepareGraph = require 'feature.diagnostic.prepare-graph'
local info = require 'feature.diagnostic.signature-info'
local newCheckpoint = require 'feature.diagnostic.checkpoint'
local M = {}

---@param vm VM
---@param types table<Uri, table<integer, boolean>>
---@param signature VM.Signature
---@param slot VM.SignatureEntry
---@return boolean
local function matches(vm, types, signature, slot)
    local value = slot.value
    if slot.generic then
        local constraint = signature.generics[slot.type]
        if type(constraint) ~= 'number' or not signature.uri then return false end
        value = ls.vm.evaluateType(vm, signature.uri, constraint)
    end
    local bound = ls.vm.asType(value)
    for _, declaration in ipairs(bound?.aliases or bound?.classes or {}) do
        if types[declaration.uri]?[declaration.node] then return true end
    end
    return false
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param overloads VM.OverloadSet
---@return VM.Signature[]?
local function selectOverloads(vm, uri, ast, callee, overloads)
    return vm:withEvaluation(function (context)
        local args = ls.vm.evaluateCallArguments(context, uri, ast, callee)
        if args then
            return ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, overloads.signatures, args)
        end
    end)
end

--- 按类型声明身份查询当前文件中的调用，保留泛型约束与实参位置。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param types table<Uri, table<integer, boolean>>
---@param callback fun(id: integer, position: integer, argument: integer?, signature: VM.Signature)
---@param getCallable? async fun(node: integer): VM.Value?
function M.each(vm, uri, ast, types, callback, getCallable)
    local checkpoint = newCheckpoint()
    local task = ls.task.getCurrentTask()
    local deadline = time.monotonic() + 8
    local prepared = false
    ---@async
    local function beforeQuery()
        if task and time.monotonic() >= deadline then
            task:delay()
            deadline = time.monotonic() + 8
        end
    end
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if ls.vm.isCall(kind) then
            local callee = ast.first[node]
            if not callee or not ast.next[callee] then goto CONTINUE end
            local callable
            if getCallable then
                callable = getCallable(callee)
            else
                if not prepared then
                    if not prepareGraph(vm, uri, ast, beforeQuery) then return end
                    prepared = true
                end
                beforeQuery()
                callable = ls.vm.resolveCallable(vm, vm:evaluate(uri, callee))
            end
            if not callable then goto CONTINUE end
            local method = info.isMethodCall(ast, node)
            local selected
            ---@async
            ---@param signature VM.Signature
            local function inspect(signature)
                for position, slot in ipairs(signature.parameters) do
                    if matches(vm, types, signature, slot) then
                        if ls.vm.isOverloadSet(callable) then
                            ---@cast callable VM.OverloadSet
                            selected = selected or ls.util.arrayToHash(selectOverloads(vm, uri, ast, callee, callable) or {})
                            if not selected[signature] then return end
                        end
                        local offset = info.parameterOffset(vm, signature, method)
                        local index = position - offset
                        local argument = info.arguments(ast, node)[index]
                        if method and index == 0 then argument = ast.first[callee] end
                        callback(node, index + (method and 1 or 0), argument, signature)
                    end
                end
            end
            info.each(callable, inspect)
        end
        ::CONTINUE::
    end
end

return M
