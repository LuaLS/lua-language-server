local assignment = require 'feature.diagnostic.assignment'
local info = require 'feature.diagnostic.signature-info'
local returnVisitor = require 'feature.diagnostic.return-visitor'

--- 判断签名是否接受该返回槽的值。
---@async
---@param signature VM.Signature
---@param index integer
---@param actual VM.Value?
---@return boolean accepted
---@return string? expectedView
---@return VM.FieldMismatch?
---@param vm VM
---@param uri Uri
---@param node integer
---@param comparisons? table
local function accepts(signature, index, actual, vm, uri, node, comparisons)
    if signature.canInferReturns then
        return true
    end
    local entries = signature.returns
    local entry = entries[index]
    if not entry then
        local tail = entries[#entries]
        if not tail?.variadic and not tail?.spread then return true end
        entry = tail
    end
    local expect, view, hasExpected = info.expectedSlot(vm, uri, signature, entry)
    if not hasExpected then
        return true
    end
    local ok, mismatch = ls.vm.canAssign(vm, uri, node, actual, expect, comparisons)
    if ok == false then
        return false, view and assignment.typeView(expect, view), mismatch
    end
    return true
end

---@alias Diagnostic.ReturnSlot { node: integer, value: VM.Value?, complete: boolean, forwarded?: boolean }

--- 收集 `return` 语句贡献的槽位；末位调用按返回值展开。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param statement integer
---@param checkpoint async fun()
---@return Diagnostic.ReturnSlot[]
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
                    slots[#slots+1] = { node = expression, value = value, complete = exists, forwarded = true }
                end
            else
                slots[#slots+1] = { node = expression, complete = false }
            end
        elseif kind == 'varargs' then
            slots[#slots+1] = { node = expression, complete = false }
        else
            local value, complete = vm:withEvaluation(function (context) ---@async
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
---@param vm VM
---@param uri Uri
---@param slot Diagnostic.ReturnSlot
---@param expected VM.Value?
---@param comparisons table
---@return boolean
local function excludes(vm, uri, slot, expected, comparisons)
    local actual = slot.value
    if ls.vm.isSpeculative(actual) or ls.vm.isSpeculative(expected) then return false end
    local kind = ls.vm.asType(actual)?.type
    if kind == 'any' or kind == 'unknown' or kind == 'never' then return false end
    if ls.vm.canAssign(vm, uri, slot.node, actual, expected, comparisons) ~= false then return false end
    local overlap, complete = ls.vm.intersectTypes(actual, expected)
    return complete and ls.vm.asType(overlap)?.type == 'never'
end

---@alias Diagnostic.ReturnGroup { first: integer, branches: VM.ValuePack[] }

---@param signature VM.Signature
---@return table<integer, Diagnostic.ReturnGroup>?
local function returnGroups(signature)
    if signature.canInferReturns then return end
    local groups
    local first = 1
    for index, entry in ipairs(signature.returns) do
        if entry.variadic then break end
        if entry.spread then
            local pack = entry.pack
            if not pack or pack.variadic then break end
            local branches = pack.alternatives
            if branches and #branches > 1 then
                if index < #signature.returns then
                    for _, branch in ipairs(branches) do
                        if branch.n ~= pack.n then return groups end
                    end
                end
                groups = groups or {}
                local group = { first = first, branches = branches }
                for i = first, first + pack.n - 1 do groups[i] = group end
            end
            first = first + pack.n
        else
            first = first + 1
        end
    end
    return groups
end

---@async
---@param vm VM
---@param uri Uri
---@param slot Diagnostic.ReturnSlot
---@param position integer
---@param remaining VM.ValuePack[]
---@param comparisons table
---@param checkpoint async fun()
---@return VM.ValuePack[]? kept
---@return string? expectedView
local function filterBranches(vm, uri, slot, position, remaining, comparisons, checkpoint)
    local kept = {}
    for _, branch in ipairs(remaining) do
        checkpoint()
        if not excludes(vm, uri, slot, branch[position], comparisons) then
            kept[#kept+1] = branch
        end
    end
    if #kept > 0 then return kept end
    local expected = ls.vm.createUnion()
    for _, branch in ipairs(remaining) do
        expected:add(branch[position])
    end
    return nil, assignment.typeView(expected:result())
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function returnTypeMismatchProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    local comparisons = ls.util.tableMerge({ returnSlot = true }, param.comparisons or {})
    local checkpoint = ls.await.step(500)
    local beforeQuery = ls.await.step(1)
    for _, node in ipairs(param.nodes['function'] or {}) do
        checkpoint()
        beforeQuery()
        local value = vm:evaluate(uri, node)
        local signatures = {}
        local singleResult = true
        local groups
        info.each(value, function (signature)
            local first = signature.returns[1]
            if not first or signature.returns[2] or first.variadic or first.spread then
                singleResult = false
            end
            local entries = ls.vm.returnEntries(signature)
            if entries ~= signature.returns then
                if ls.vm.isSignature(value) then groups = returnGroups(signature) end
                signature = ls.util.tableMerge({}, signature)
                signature.returns = entries
            end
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
                    local remaining
                    for index, slot in ipairs(slots) do
                        checkpoint()
                        local group = groups?[index]
                        if group and group.first == index then remaining = group.branches end
                        if slot.complete then
                            local rejected = true
                            local expectedView, detail, fieldView
                            for _, signature in ipairs(signatures) do
                                checkpoint()
                                local accepted, view, mismatch = accepts(signature, index, slot.value, vm, uri, slot.node, comparisons)
                                if accepted then
                                    rejected = false
                                    break
                                end
                                expectedView = expectedView or view
                                if mismatch then
                                    detail = ls.vm.mergeFieldMismatch(detail, mismatch)
                                    fieldView = fieldView or view
                                end
                            end
                            if rejected and (group or singleResult and #signatures > 1 and #slots == 1) then
                                local covered = info.acceptsEach(slot.value, function (member) ---@async
                                    for _, signature in ipairs(signatures) do
                                        checkpoint()
                                        if accepts(signature, index, member, vm, uri, slot.node, comparisons) then
                                            return true
                                        end
                                    end
                                    return false
                                end)
                                if covered then rejected = false end
                            end
                            if detail then expectedView = fieldView end
                            if rejected or slot.forwarded then
                                remaining = nil
                            elseif group and remaining then
                                remaining, expectedView = filterBranches(
                                    vm, uri, slot, index - group.first + 1, remaining, comparisons, checkpoint
                                )
                                rejected = remaining == nil
                                detail = nil
                            end
                            if rejected and expectedView then
                                local message = ~'Annotations specify that return value #{} has a type of `{}`, returning value of type `{}` here instead.'
                                    % { index, expectedView, assignment.sourceView(vm, uri, slot.node, slot.value) }
                                callback(assignment.mismatch(ast, 'return-type-mismatch', slot.node, message, detail or nil))
                            end
                        else
                            remaining = nil
                        end
                    end
                end
                returnVisitor.each(ast, body, checkReturn)
            end
        end
    end
end

ls.feature.provider.diagnostic(returnTypeMismatchProvider, 'return-type-mismatch')
