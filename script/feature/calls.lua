local guide = require 'parser.guide'
local docs = require 'feature.documentation'
local async = require 'feature.async'

---@class Feature.Calls
local M = {}
ls.feature.calls = M

---@async
---@param scope Scope
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param allowCandidate? boolean
---@param cursor? { position: integer, pending?: boolean, recovery: integer }
---@return VM.Signature[]
---@return integer
---@return boolean? candidate
local function signatures(scope, uri, ast, callee, allowCandidate, cursor)
    return scope.vm:withEvaluation(function (context) ---@async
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
            value = ls.vm.resolveCallSite(scope.vm, uri, callee, value)
        end
        local candidates
        if ls.vm.isSignature(value) then
            candidates = { value }
        elseif ls.vm.isOverloadSet(value) then
            candidates = value.signatures
        else
            return {}, 1
        end
        local position = (#candidates > 1 or candidates[1]?.forwarding) and cursor?.position or nil
        local pending = cursor?.pending and position or nil
        local allowUnknown = position ~= nil
                          or #candidates == 1 and (next(candidates[1].generics) ~= nil or candidates[1].reader?.infer)
        local args = ls.vm.evaluateCallArguments(context, uri, ast, callee, pending, allowUnknown)
        if not args and position then
            args = ls.vm.evaluateCallArguments(context, uri, ast, callee, cursor?.recovery, true)
        end
        if not args then
            return candidates, 1, fallback
        end
        if pending then
            args.arguments[pending] = nil
            args.arguments.n = pending - 1
            args.incompleteTail = true
        end
        args.editingArgument = position
        args.signatureHelp = allowCandidate
        local matches = #candidates > 1 and ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, candidates, args)
        local selected = matches and matches[1] or candidates[1]
        local active = 1
        local result = {}
        for i, candidate in ipairs(candidates) do
            if candidate == selected then
                active = i
            end
            local instance
            if next(candidate.generics) or candidate.reader?.infer then
                local pack = ls.vm.evaluateSignatureCall(context, uri, ast, callee, candidate, args)
                instance = ls.feature.helper.callInstance(pack)
                if not instance and allowCandidate and candidate.forwarding and args.arguments.alternatives then
                    instance = ls.vm.forwardedSignature(context, uri, ast, callee, candidate, args)
                end
            end
            result[i] = instance or candidate
        end
        if active == 1 and #candidates > 1 then
            active = ls.vm.forwardedOverride(context, uri, ast, callee, candidates, result, args) or active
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

---@async
---@param scope Scope
---@param signature VM.Signature
---@param comments? table<string, string>
---@param runs? Feature.CommentRuns
---@return (fun(node: integer, owner?: VM.Signature): string?)?
---@return table<VM.SignatureEntry|string, string>?
local function helpView(scope, signature, comments, runs)
    local view = docs.signatureTypeView(scope, signature)
    if not signature.forwardedView then return view end
    local views = { [signature] = view }
    local notes = {}
    local source = signature
    while source do
        for _, entry in ipairs(source.parameters) do
            notes[entry] = comments?[entry.name]
        end
        notes['...'] = comments?['...']
        source = source.forwardedView
        if source then
            views[source] = docs.signatureTypeView(scope, source)
            local _, params = docs.signature(scope, source, true, runs)
            comments = params
        end
    end
    return function (node, owner)
        return views[owner or signature]?(node)
    end, notes
end

---@param items LSP.SignatureInformation[]
---@param byLabel? table<string, integer[]>
---@param item LSP.SignatureInformation
---@return integer
local function appendSignature(items, byLabel, item)
    if byLabel then
        local group = byLabel[item.label]
        if group then
            for _, position in ipairs(group) do
                if ls.util.equal(items[position], item) then return position end
            end
        else
            group = {}
            byLabel[item.label] = group
        end
        group[#group+1] = #items + 1
    end
    items[#items+1] = item
    return #items
end

---@alias(local) ParameterLabel string | integer[]

--- 用渲染后的签名前缀和完整形参生成客户端的参数标签。
---@async
---@param scope Scope
---@param uri Uri
---@param ast LuaParser.Ast
---@param text string
---@param offset integer
---@param parameterLabels? fun(prefix: string, parts: string[]): ParameterLabel[]
---@return table?
function M.helpWithLabels(scope, uri, ast, text, offset, parameterLabels)
    local api, base, body = require 'metaprogram.editor'.at(scope.vm, uri, offset)
    if api and base then
        scope, ast, text, offset = api, api.vm.files[uri], body or text, offset - base
    end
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
        local pending
        local arg = ast.next[callee]
        while arg do
            local first, last = guide.getRange(ast, arg)
            if last >= cursor then
                if index > 0 and first > cursor and last == finish
                and text:sub(cursor + 1, first):find('[\r\n]') then
                    pending = true
                end
                break
            end
            if text:sub(last + 1, cursor):find(',', 1, true) then
                index = index + 1
            end
            arg = ast.next[arg]
        end
        local argument
        if index > 0 or arg then
            local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
            local position = index + (method and 2 or 1)
            argument = { position = position, pending = pending, recovery = arg and position or position - 1 }
        end
        local candidates, active, fallback = signatures(scope, uri, ast, callee, true, argument)
        if #candidates == 0 then
            return nil
        end
        local items = {}
        local activeItem = 1
        local viewOverload = #candidates > 1 and docs.overloadLiteral or nil
        local byLabel = viewOverload and {} or nil
        local runs = viewOverload and {} or nil
        for i, candidate in ipairs(candidates) do
            local signature = displaySignature(scope.vm, ast, callee, ls.vm.signatureForDisplay(scope.vm, candidate))
            local parameters = {}
            local description, comments = docs.signature(scope, candidate, true, runs)
            local viewType, notes = helpView(scope, signature, comments, runs)
            local literals = viewOverload or signature.forwardedOverloads and docs.overloadLiteral or nil
            local label, prefix, parts = ls.vm.viewSignatureParts(signature, true, true, viewType, literals)
            local labels = parameterLabels?(prefix, parts)
            for index, entry in ipairs(signature.parameters) do
                parameters[index] = {
                    label = labels?[index] or entry.name or entry.type,
                    documentation = notes?[entry] or not notes and comments?[entry.name] or nil,
                }
            end
            if signature.variadic then
                parameters[#parameters+1] = { label = labels?[#parts] or '...', documentation = (notes or comments)?['...'] }
            end
            local position = appendSignature(items, byLabel, {
                documentation = description,
                label = fallback and ls.feature.helper.unresolvedSignature(label) or label, parameters = parameters,
                activeParameter = math.max(0, math.min(index, #parameters - 1)),
            })
            if i == active then activeItem = position end
        end
        do
            return { signatures = items, activeSignature = activeItem - 1, activeParameter = items[activeItem].activeParameter }
        end
        ::continue::
    end
end

--- 按最内层调用及实参范围定位活动参数，末尾未闭合的调用也参与查询。
---@async
---@param scope Scope
---@param uri Uri
---@param ast LuaParser.Ast
---@param text string
---@param offset integer
---@return table?
function M.help(scope, uri, ast, text, offset)
    return M.helpWithLabels(scope, uri, ast, text, offset)
end

---@alias Feature.Hint { offset: integer, text: string, kind?: integer, tooltip?: string, uri?: Uri, source?: integer, paddingRight?: boolean }

---@param ast LuaParser.Ast
---@param node integer
---@param mode string
---@param first integer
---@param last integer
---@param hints Feature.Hint[]
local function arrayHints(ast, node, mode, first, last, hints)
    local count = 0
    local mixed = false
    local field = ast.first[node]
    while field do
        if ast.kind[field] == 'table-item' then
            count = count + 1
        else
            mixed = true
        end
        field = ast.next[field]
    end
    if count == 0 or mode == 'Auto' and count <= 3 and not mixed then
        return
    end
    local width = #tostring(count)
    local index = 0
    field = ast.first[node]
    while field do
        local at = guide.getRange(ast, field)
        if at >= last then break end
        if ast.kind[field] == 'table-item' then
            index = index + 1
            if at >= first then
                local label = tostring(index)
                hints[#hints+1] = {
                    offset = at, text = '[' .. ('0'):rep(width - #label) .. label .. ']',
                }
            end
        end
        field = ast.next[field]
    end
end

local function hasSeparator(text, offset, comments)
    local at = text:find('%S', offset + 1)
    while at and comments[at] do
        at = text:find('%S', comments[at] + 1)
    end
    return at and text:find('^[;,]', at)
end

local function sameLine(ast, text, finish, following)
    if not following then return false end
    local start = guide.getRange(ast, following)
    return not text:sub(finish + 1, start):find('[\r\n]')
end

---@param ast LuaParser.Ast
---@param node integer
---@param text string
---@param comments table<integer, integer>
---@param mode string
---@param first integer
---@param last integer
---@param hints Feature.Hint[]
local function semicolonHints(ast, node, text, comments, mode, first, last, hints)
    local current = ast.first[node]
    while current do
        local following = ast.next[current]
        while following and ast.annotationComments[following] do
            following = ast.next[following]
        end
        local start, finish = guide.getRange(ast, current)
        if finish > last or finish == last and last < #text then break end
        local value = ast.kind[current] == 'return' and ast.first[current]
        local implicitReturn = value and guide.getRange(ast, value) == start
        if  finish >= first and not ast.annotationComments[current] and not implicitReturn
        and (mode == 'All' or sameLine(ast, text, finish, following))
        and not hasSeparator(text, finish, comments) then
            hints[#hints+1] = { offset = finish, text = ';', paddingRight = false }
        end
        current = following
    end
end

---@param ast LuaParser.Ast
---@param node integer
---@return boolean
local function isLiteralArgument(ast, node)
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    local kind = ast.kind[node]
    if kind == 'unary' and ast.data[node] == '-' then
        local operand = ast.kind[ast.first[node]]
        return operand == 'integer' or operand == 'float'
    end
    return kind == 'nil' or kind == 'boolean' or kind == 'string'
        or kind == 'integer' or kind == 'float' or kind == 'table'
end

---@param value string
---@param limit integer
---@return string
local function typeHintLabel(value, limit)
    local label = ': ' .. value
    if limit < 0 or #label <= limit then return label end
    local overflow = utf8.offset(label, limit + 1)
    if not overflow or overflow > #label then return label end
    local cut = assert(utf8.offset(label, -1, overflow))
    return label:sub(1, cut - 1) .. '…'
end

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
    if first >= last then return {} end
    local config = scope.config
    local mode = config:get(uri, 'Lua.hint.paramName')
    local limit = config:get(uri, 'Lua.hint.maxTypeLength')
    local showTypes = limit < 0 or limit >= 3
    local showLocal = showTypes and config:get(uri, 'Lua.hint.setType')
    local showParam = showTypes and config:get(uri, 'Lua.hint.paramType')
    local arrayMode = config:get(uri, 'Lua.hint.arrayIndex')
    local semicolonMode = config:get(uri, 'Lua.hint.semicolon')
    local text = semicolonMode ~= 'Disable' and scope:getDocument(uri)?.text
    local comments = {}
    if text then
        for _, comment in ipairs(ast.comments) do
            local start, finish = guide.getRange(ast, comment)
            comments[start + 1] = finish
        end
    end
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
        if kind == 'table' and arrayMode ~= 'Disable' then
            arrayHints(ast, node, arrayMode, first, last, hints)
        elseif text and (node == ast.root or kind == 'block' or kind == 'do') then
            semicolonHints(ast, node, text, comments, semicolonMode, first, last, hints)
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
                and (mode == 'All' or isLiteralArgument(ast, arg))
                and not (ast.kind[arg] == 'read' and ast.data[arg] == entry.name) then
                    hints[#hints+1] = {
                        offset = at, text = entry.name .. ':', kind = 2,
                        tooltip = ls.vm.viewSignature(signature, true, true, docs.signatureTypeView(scope, signature)),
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
                    hints[#hints+1] = {
                        offset = finish, text = typeHintLabel(label, limit), kind = 1, tooltip = label,
                    }
                end
            end
        end
        ::continue::
    end
    table.sort(hints, function (a, b) return a.offset < b.offset end)
    return hints
end
