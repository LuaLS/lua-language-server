local guide = require 'parser.guide'
local info = require 'feature.diagnostic.signature-info'
local returnVisitor = require 'feature.diagnostic.return-visitor'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

--- 判断签名是否接受该返回槽的值。
---@param signature VM.Signature
---@param index integer
---@param actual VM.Value?
---@return boolean accepted
---@return string? expectedView
---@param vm VM
---@param uri Uri
---@param node integer
local function accepts(signature, index, actual, vm, uri, node)
    if signature.canInferReturns then
        return true
    end
    local entry = signature.returns[index]
    if not entry then
        return true
    end
    local expect, view = info.expectedOf(entry)
    if not expect then
        return true
    end
    if ls.vm.canAssign(vm, uri, node, actual, expect) == false then
        return false, view
    end
    return true
end

--- 收集 `return` 语句贡献的槽位；末位调用按返回值展开。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param statement integer
---@param checkpoint async fun()
---@return { node: integer, value: VM.Value?, complete: boolean }[]
local function returnSlots(vm, uri, ast, statement, checkpoint)
    local values = info.returnValues(ast, statement)
    local slots = {}
    for index, expression in ipairs(values) do
        checkpoint()
        local kind = ast.kind[expression]
        if index == #values and ls.vm.isCall(kind) then
            local pack = info.returnPack(vm, uri, expression)
            if pack then
                for slotIndex = 1, pack.n do
                    checkpoint()
                    local value, exists = info.packSlot(pack, slotIndex)
                    slots[#slots+1] = { node = expression, value = value, complete = exists }
                end
            else
                slots[#slots+1] = { node = expression, complete = false }
            end
        elseif kind == 'varargs' then
            slots[#slots+1] = { node = expression, complete = false }
        else
            local value, complete = vm:withEvaluation(function (context)
                local value, complete = ls.vm.evaluateNode(context, uri, expression)
                if not complete then
                    return nil, false
                end
                local readPoint = expression
                while ast.kind[readPoint] == 'paren' do
                    readPoint = ast.first[readPoint]
                end
                if  ast.kind[readPoint] == 'table'
                or not ls.vm.asUnion(value)
                and (type(value) ~= 'table' or getmetatable(value) ~= nil or ls.vm.asType(value))
                then
                    return value, true
                end
                return ls.vm.evaluateTableValue(context, uri, ast, value, nil, nil, readPoint, true)
            end)
            slots[#slots+1] = { node = expression, value = value, complete = complete }
        end
    end
    return slots
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function returnTypeMismatchProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    local checkpoint = newCheckpoint(500)
    local beforeQuery = newCheckpoint(1)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'function' then
            beforeQuery()
            local value = vm:evaluate(uri, node)
            local signatures = {}
            info.each(value, function (signature)
                signatures[#signatures+1] = signature
            end)
            if #signatures > 0 then
                local parameters = ast.first[node]
                local body = parameters and ast.next[parameters]
                if body then
                    ---@async
                    ---@param statement integer
                    local function checkReturn(statement)
                        local slots = returnSlots(vm, uri, ast, statement, checkpoint)
                        for index, slot in ipairs(slots) do
                            checkpoint()
                            if slot.complete then
                                local rejected = true
                                local expectedView
                                for _, signature in ipairs(signatures) do
                                    checkpoint()
                                    local accepted, view = accepts(signature, index, slot.value, vm, uri, slot.node)
                                    if accepted then
                                        rejected = false
                                        break
                                    end
                                    expectedView = expectedView or view
                                end
                                if rejected and expectedView then
                                    local start, finish = guide.getRange(ast, slot.node)
                                    callback {
                                        code    = 'return-type-mismatch',
                                        level   = 0,
                                        start   = start,
                                        finish  = finish,
                                        message = 'Annotations specify that return value #{} has a type of `{}`, returning value of type `{}` here instead.'
                                            % { index, expectedView, ls.vm.viewValue(slot.value) },
                                    }
                                end
                            end
                        end
                    end
                    returnVisitor.each(ast, body, checkReturn)
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(returnTypeMismatchProvider)
