local callArguments = require 'vm.call-arguments'
local isTableLiteral = callArguments.isTableLiteral
local recordTableValue = callArguments.recordTableValue
local packValue = require 'vm.signature-compatibility'.packValue

---@async
---@param value? VM.Value
---@return boolean
local function neverSlot(value)
    local abstract = ls.vm.asType(value)
    if not abstract then return false end
    if abstract.type == 'never' then return true end
    if not abstract.aliases or ls.vm.isSpeculative(abstract) then return false end
    local expanded, complete = ls.vm.expandSequenceAliases(abstract)
    return complete and ls.vm.asType(expanded)?.type == 'never'
end

--- 合并返回槽并保留各条返回路径。
---@async
---@param packs VM.ValuePack[]
---@return VM.ValuePack
function ls.vm.mergeReturnPacks(packs)
    local alternatives = {}
    local emptyAlternatives = {}
    ---@async
    ---@param pack VM.ValuePack
    local function append(pack)
        if pack.alternatives then
            for _, alternative in ipairs(pack.alternatives) do
                append(alternative)
            end
        else
            for index = 1, pack.variadic and pack.n - 1 or pack.n do
                if neverSlot(pack[index]) then
                    emptyAlternatives[#emptyAlternatives+1] = pack
                    return
                end
            end
            alternatives[#alternatives+1] = pack
        end
    end
    for _, pack in ipairs(packs) do
        append(pack)
    end
    if #alternatives == 0 then
        alternatives = emptyAlternatives
    end
    local merged = { n = 0, alternatives = alternatives }
    for _, pack in ipairs(alternatives) do
        merged.n = math.max(merged.n, pack.n)
        if pack.variadic then
            merged.variadic = true
        end
    end
    for index = 1, merged.n do
        local members = ls.vm.createUnion()
        for _, pack in ipairs(alternatives) do
            members:add(packValue(pack, index))
        end
        merged[index] = members:result()
    end
    return merged
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param callable? VM.Value
---@param call VM.CallArguments
---@return VM.ValuePack? results
---@return boolean complete
local function evaluateCallableValue(context, uri, ast, callee, callable, call)
    if not ls.vm.isFunctionSignature(callable) then return nil, false end
    local overloads
    ---@type VM.Signature[]
    local signatures
    if ls.vm.isOverloadSet(callable) then
        overloads = callable.signatures
    else
        signatures = { callable }
    end
    local packs = {}
    local ambiguous = ls.vm.ambiguousCallbacks(context, uri, ast, callee, callable, call)
    for _, alternative in ipairs(call.arguments.alternatives or { call.arguments }) do
        if overloads then
            local input = callArguments.branch(call, alternative, ambiguous)
            local selected = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, overloads, input)
            if not selected then
                return nil, false
            end
            signatures = selected
        end
        for _, signature in ipairs(signatures) do
            local input = callArguments.branch(call, alternative, ambiguous)
            local results, resolved = ls.vm.evaluateSignatureCall(context, uri, ast, callee, signature, input)
            if not resolved or not results then
                return nil, false
            end
            packs[#packs+1] = results
        end
    end
    if #packs == 1 then
        return packs[1], true
    end
    return ls.vm.mergeReturnPacks(packs), true
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param overloads VM.OverloadSet
---@return VM.ValuePack? results
---@return boolean complete
function ls.vm.evaluateOverloadCall(context, uri, ast, nodeId, overloads)
    local callee = assert(ast.first[nodeId])
    local signatures = overloads.signatures
    if #signatures == 1 and not next(signatures[1].generics) then
        return ls.vm.evaluateSignatureCall(context, uri, ast, callee, signatures[1])
    end
    local call, complete = ls.vm.evaluateCallArguments(context, uri, ast, callee, nil, #signatures == 1)
    if not complete or not call then
        return nil, false
    end
    return evaluateCallableValue(context, uri, ast, callee, overloads, call)
end

---@param value? VM.Value
---@return boolean
local function isIntegerLoopControl(value)
    local union = ls.vm.asUnion(value)
    if union then
        if union.n == 0 then
            return false
        end
        for _, member in union:each() do
            if not isIntegerLoopControl(member) then
                return false
            end
        end
        return true
    end
    local abstract = ls.vm.asType(value)
    if abstract then
        return abstract.type == 'integer'
    end
    return type(value) == 'number' and math.type(value) == 'integer'
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param controls integer
---@return VM.Value
local function evaluateNumericLoopVariable(context, uri, ast, controls)
    local version = ast.version
    local limit = (version == 'Lua 5.3' or version == 'Lua 5.4' or version == 'Lua 5.5') and ast.next[controls]
    local control = controls
    while control and ast.kind[control] ~= 'block' do
        if control ~= limit then
            local value, complete = ls.vm.evaluateNode(context, uri, control)
            if not complete or not isIntegerLoopControl(value) then
                return assert(ls.vm.typeValue('number'))
            end
        end
        control = ast.next[control]
    end
    return assert(ls.vm.typeValue('integer'))
end

--- 按循环控制表达式或迭代器签名求循环变量值，不执行函数体。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateLoopVariable(context, uri, ast, graph, nodeId)
    local slot = graph.loopVariables[nodeId]
    if not slot then
        return nil, false
    end
    if slot.numericControls then
        return evaluateNumericLoopVariable(context, uri, ast, slot.numericControls), true
    end
    if not slot.iterator then
        return nil, false
    end
    local store = context.cache
    local cached = store.values[uri]?[nodeId]
    if cached ~= nil then return cached, true end
    local values = { n = 0 }
    local tableLiterals = {}
    local tableValueNodes = {}
    local expression = slot.iterator
    while expression and ast.kind[expression] ~= 'block' do
        local following = ast.next[expression]
        local expand = (not following or ast.kind[following] == 'block')
            and ls.vm.isCall(ast.kind[expression])
        local value, complete = ls.vm.evaluateNode(context, uri, expression, expand and 0 or nil)
        if not complete then
            return nil, false
        end
        if expand then
            if type(value) ~= 'table' then
                return nil, false
            end
            for index = 1, value.n do
                recordTableValue(ast, tableValueNodes, value[index], expression)
            end
            values = ls.vm.appendCallTail(values, value)
        else
            values.n = values.n + 1
            values[values.n] = value
            tableLiterals[values.n] = isTableLiteral(ast, expression)
            recordTableValue(ast, tableValueNodes, value, expression)
        end
        expression = following
    end

    local packs = {}
    local inferred
    for _, alternative in ipairs(values.alternatives or { values }) do
        local target = alternative[1]
        if not ls.vm.isFunctionSignature(target) then
            local complete
            target, complete = ls.vm.expandAliases(target)
            if not complete then return nil, false end
        end
        local union = ls.vm.asUnion(target)
        if union?.n == 0 then return nil, false end
        for index = 1, union?.n or 1 do
            local member = target
            if union then member = union[index] end
            local iterator = ls.vm.resolveCallable(context.vm, member)
            if not iterator then return nil, false end
            local state = alternative[2]
            local input = ls.vm.iterationTable(context, uri, ast, tableValueNodes[state], state, iterator)
            local call = {
                arguments = {
                    n = 2,
                    [1] = input or state,
                    [2] = alternative[3],
                },
                tableLiterals = {
                    [1] = not input and tableLiterals[2] or nil,
                    [2] = tableLiterals[3],
                },
                tableValueNodes = tableValueNodes,
            }
            local results, complete = evaluateCallableValue(context, uri, ast, nil, iterator, call)
            if not complete or not results then return nil, false end
            if input and not union and not values.alternatives then inferred = input end
            for _, branch in ipairs(results.alternatives or { results }) do
                local first, known = ls.vm.expandAliases(ls.vm.selectPackValue(branch, 1))
                if not known then return nil, false end
                if not ls.vm.isNilMember(first) and ls.vm.asType(first)?.type ~= 'never' then
                    packs[#packs+1] = branch
                end
            end
        end
    end
    if #packs == 0 then
        return ls.vm.typeValue('never'), true
    end
    local results = #packs == 1 and packs[1] or ls.vm.mergeReturnPacks(packs)
    local value = ls.vm.selectPackValue(results, slot.index)
    if slot.index == 1 then
        local nonNil, hasValue, hasNil, complete = ls.vm.splitNil(value)
        if complete and hasNil then
            if hasValue then
                value = nonNil
            else
                value = ls.vm.typeValue('never')
            end
        end
    end
    if inferred and #packs == 1 then
        local cache = store.values[uri] or {}
        cache[nodeId] = value
        local following = ast.next[nodeId]
        while graph.loopVariables[following] do
            cache[following] = ls.vm.selectPackValue(results, graph.loopVariables[following].index)
            following = ast.next[following]
        end
        store.values[uri] = cache
    end
    return value, true
end
