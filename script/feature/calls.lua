local guide = require 'parser.guide'
local docs = require 'feature.documentation'
local async = require 'feature.async'

---@class Feature.Calls
local M = {}
ls.feature.calls = M

---@param scope Scope
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param allowCandidate? boolean
---@return VM.Signature[]
---@return integer
---@return boolean? candidate
local function signatures(scope, uri, ast, callee, allowCandidate)
    return scope.vm:withEvaluation(function (context)
        local value, complete = ls.vm.evaluateNode(context, uri, callee)
        local fallback = allowCandidate and not complete
        if fallback then
            value = scope.vm:getCandidateSignature(uri, callee)
            if not value then
                local signature = ls.vm.unresolvedTupleSignature(scope.vm, uri, callee, function (owner, node)
                    local document = scope:getDocument(owner)
                    local snapshot = scope.vm.files[owner]
                    if not document or not snapshot or document.ast ~= snapshot then
                        return nil
                    end
                    local start, finish = guide.getRange(snapshot, node)
                    return document.text:sub(start + 1, finish)
                end)
                if signature then
                    return { signature }, 1, true
                end
            end
        else
            value = ls.vm.resolveCallable(scope.vm, value)
        end
        local candidates
        if ls.vm.isSignature(value) then
            ---@cast value VM.Signature
            candidates = { value }
        elseif ls.vm.isOverloadSet(value) then
            ---@cast value VM.OverloadSet
            candidates = value.signatures
        else
            return {}, 1
        end
        local args = ls.vm.evaluateCallArguments(context, uri, ast, callee)
        if not args then
            return candidates, 1, fallback
        end
        local matches = #candidates > 1 and ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, candidates, args)
        local active = 1
        local result = {}
        for i, candidate in ipairs(candidates) do
            if matches and candidate == matches[1] then
                active = i
            end
            local instance
            if next(candidate.generics) then
                local pack = ls.vm.evaluateSignatureCall(context, uri, ast, callee, candidate, args)
                instance = pack?.signature
            end
            result[i] = instance or candidate
        end
        return result, active, fallback
    end)
end

---@param vm VM
---@param ast LuaParser.Ast
---@param callee integer
---@param signature VM.Signature
---@return VM.Signature
local function displaySignature(vm, ast, callee, signature)
    local kind = ast.kind[callee]
    return ls.vm.signatureForCall(vm, signature, kind == 'method' or kind == 'safe-method')
end

--- 按最内层调用及实参范围定位活动参数，末尾未闭合的调用也参与查询。
---@param scope Scope
---@param uri Uri
---@param ast LuaParser.Ast
---@param text string
---@param offset integer
---@return table?
function M.help(scope, uri, ast, text, offset)
    local cursor = #text:sub(1, offset):gsub('%s+$', '')
    for _, node in ipairs(ls.feature.helper.collectSources(ast, cursor)) do
        if not ls.vm.isCall(ast.kind[node]) then
            goto continue
        end
        local callee = ast.first[node]
        if not callee then
            goto continue
        end
        local _, start = guide.getRange(ast, callee)
        local _, finish = guide.getRange(ast, node)
        if cursor <= start or cursor == finish and text:sub(finish, finish) == ')' then
            goto continue
        end
        local index = 0
        local arg = ast.next[callee]
        while arg do
            local first, last = guide.getRange(ast, arg)
            if first >= cursor or last >= cursor then
                break
            end
            if text:sub(last + 1, cursor):find(',', 1, true) then
                index = index + 1
            end
            arg = ast.next[arg]
        end
        local candidates, active, fallback = signatures(scope, uri, ast, callee, true)
        if #candidates == 0 then
            return nil
        end
        local items = {}
        for i, candidate in ipairs(candidates) do
            local signature = displaySignature(scope.vm, ast, callee, ls.vm.signatureForDisplay(scope.vm, candidate))
            local parameters = {}
            local description, comments = docs.signature(scope, candidate, true)
            local label = ls.vm.viewSignature(signature, true, true)
            for _, entry in ipairs(signature.parameters) do
                parameters[#parameters+1] = { label = entry.name or entry.type, documentation = comments?[entry.name] }
            end
            if signature.variadic then
                parameters[#parameters+1] = { label = '...', documentation = comments?['...'] }
            end
            items[i] = {
                documentation = description,
                label = fallback and ls.feature.helper.unresolvedSignature(label) or label, parameters = parameters,
                activeParameter = math.max(0, math.min(index, #parameters - 1)),
            }
        end
        do
            return { signatures = items, activeSignature = active - 1, activeParameter = items[active].activeParameter }
        end
        ::continue::
    end
end

---@alias Feature.Hint { offset: integer, text: string, kind?: integer, tooltip: string, uri?: Uri, source?: integer }

--- 仅对可见范围内的声明和调用求值。
---@async
---@param scope Scope
---@param uri Uri
---@param ast LuaParser.Ast
---@param first integer
---@param last integer
---@param task Task
---@return Feature.Hint[]
function M.hints(scope, uri, ast, first, last, task)
    local config = scope.config
    local mode = config:get(uri, 'Lua.hint.paramName')
    local showLocal = config:get(uri, 'Lua.hint.setType')
    local showParam = config:get(uri, 'Lua.hint.paramType')
    local awaitHint = config:get(uri, 'Lua.hint.await')
        and async.hintQuery(scope.vm, uri, ast, task, config:get(uri, 'Lua.hint.awaitPropagate'))
    local hints = {}
    for node, kind in ipairs(ast.kind) do
        if node % 256 == 0 then
            task:delay()
        end
        local start, finish = guide.getRange(ast, node)
        if start > last or finish < first then
            goto continue
        end
        if awaitHint and start >= first and start < last and ls.vm.isCall(kind) and awaitHint(node) then
            hints[#hints+1] = { offset = start, text = 'await', tooltip = 'This call may yield.' }
        end
        if mode ~= 'Disable' and ls.vm.isCall(kind) then
            local callee = ast.first[node]
            local arg = ast.next[callee]
            if not callee or not arg then
                goto continue
            end
            local candidates, active = signatures(scope, uri, ast, callee)
            local signature = candidates[active]
            if not signature then
                goto continue
            end
            signature = displaySignature(scope.vm, ast, callee, signature)
            local index = 1
            while arg do
                local entry = signature.parameters[index]
                local at = guide.getRange(ast, arg)
                if entry and entry.name and at >= first and at < last
                and (mode == 'All' or ast.kind[arg] ~= 'read')
                and not (ast.kind[arg] == 'read' and ast.data[arg] == entry.name) then
                    hints[#hints+1] = {
                        offset = at, text = entry.name .. ':', kind = 2,
                        tooltip = ls.vm.viewSignature(signature, true, true),
                        uri = signature.uri, source = signature.node,
                    }
                end
                arg = ast.next[arg]
                index = index + 1
            end
        elseif finish < last and (showLocal and kind == 'name' or showParam and kind == 'param') then
            local value = scope.vm:evaluateDeclaration(uri, node)
            if value ~= nil then
                local label = ls.vm.viewValue(ls.vm.displayValue(value), true)
                if label ~= 'any' and label ~= 'unknown' then
                    hints[#hints+1] = { offset = finish, text = ': ' .. label, kind = 1, tooltip = label }
                end
            end
        end
        ::continue::
    end
    table.sort(hints, function (a, b) return a.offset < b.offset end)
    return hints
end
