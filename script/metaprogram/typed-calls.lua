local guide = require 'parser.guide'
local time = require 'bee.time'
local info = require 'feature.diagnostic.signature-info'
local M = {}

---@async
---@param vm VM
---@param types table<Uri, table<integer, boolean>>
---@param signature VM.Signature
---@param position integer
---@return boolean
local function matches(vm, types, signature, position)
    local owner, slot = ls.vm.parameterOrigin(signature, position)
    if not slot then return false end
    local value = slot.value
    if slot.generic then
        local constraint = owner.generics[slot.type]
        if type(constraint) ~= 'number' or not owner.uri then return false end
        value = ls.vm.evaluateType(vm, owner.uri, constraint)
    end
    local bound = ls.vm.asType(value)
    for _, declaration in ipairs(bound?.aliases or bound?.classes or {}) do
        if types[declaration.uri]?[declaration.node] then return true end
    end
    return false
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param overloads VM.OverloadSet
---@return VM.Signature[]?
local function selectOverloads(vm, uri, ast, callee, overloads)
    return vm:withEvaluation(function (context) ---@async
        local args = ls.vm.evaluateCallArguments(context, uri, ast, callee)
        if args then
            return ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, overloads.signatures, args)
        end
    end)
end

--- 收集至少有一个书写实参的调用，保持快照中的节点顺序。
---@async
---@param ast LuaParser.Ast
---@return integer[]
function M.collect(ast)
    local calls = {}
    local checkpoint = ls.await.step(500)
    local previous = 0
    for node in guide.eachKind(ast, 'call', 'safe-call') do
        checkpoint(node - previous)
        previous = node
        if ast.next[ast.first[node]] then
            calls[#calls+1] = node
        end
    end
    checkpoint(#ast.kind - previous)
    return calls
end

--- 按类型声明身份查询当前文件中的调用，保留泛型约束与实参位置。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param types table<Uri, table<integer, boolean>>
---@param callback async fun(id: integer, position: integer, argument: integer?, signature: VM.Signature)
---@param getCallable? async fun(node: integer): VM.Value?
---@param calls? integer[]
function M.each(vm, uri, ast, types, callback, getCallable, calls)
    local checkpoint = ls.await.step(500)
    local task = ls.task.getCurrentTask()
    local deadline = time.monotonic() + 8
    for _, node in ipairs(calls or M.collect(ast)) do
        checkpoint()
        local callee = ast.first[node]
        if not callee or not ast.next[callee] then goto CONTINUE end
        local callable
        if getCallable then
            callable = getCallable(callee)
        else
            if task and time.monotonic() >= deadline then
                task:delay()
                deadline = time.monotonic() + 8
            end
            callable = ls.vm.resolveCallable(vm, vm:evaluate(uri, callee))
            callable = ls.vm.callSiteParameters(vm, uri, ast, callee, callable)
        end
        if not callable then goto CONTINUE end
        local method = info.isMethodCall(ast, node)
        local selected
        ---@async
        ---@param signature VM.Signature
        local function inspect(signature)
            for position = 1, #signature.parameters do
                if matches(vm, types, signature, position) then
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
        ::CONTINUE::
    end
end

return M
