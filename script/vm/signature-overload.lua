---@class VM.OverloadSet
---@field [table] boolean?
---@field signatures VM.Signature[]

---@class VM.CallArguments
---@field arguments VM.ValuePack
---@field tableLiterals table<integer, true?>
---@field tableValueNodes table<table, integer>

local overloadSetKind = {}

--- 判断注解组是否含有 LuaCats 重载。
---@param ast LuaParser.Ast
---@param annotation integer
---@return boolean
function ls.vm.hasOverloads(ast, annotation)
    local group = ast.annotationGroups[annotation]
    while annotation and ast.annotationGroups[annotation] == group do
        if ast.kind[annotation] == 'cat-overload' then
            return true
        end
        annotation = ast.next[annotation]
    end
    return false
end

--- 判断值是否为 LuaCats 重载集合。
---@param value? VM.Value
---@return boolean
function ls.vm.isOverloadSet(value)
    return type(value) == 'table' and value[overloadSetKind] == true
end

--- 判断值是否为函数签名或重载集合。
---@param value? VM.Value
---@return boolean
function ls.vm.isFunctionSignature(value)
    return ls.vm.isSignature(value) or ls.vm.isOverloadSet(value)
end

--- 从 LuaCats 注解组构造独立的重载签名集合。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param nodeId integer
---@param annotation integer
---@return VM.OverloadSet? signatures
---@return boolean complete
function ls.vm.evaluateOverloadFunction(vm, uri, ast, graph, nodeId, annotation)
    local group = ast.annotationGroups[annotation]
    local generics = ls.vm.collectSignatureGenerics(ast, annotation)
    local signatures = {}
    local hasBaseSignature = false
    local current = annotation
    while current and ast.annotationGroups[current] == group do
        local kind = ast.kind[current]
        if kind == 'cat-overload' then
            local signature, complete = ls.vm.evaluateFunctionType(vm, uri, ast.first[current], nil, nil, generics)
            if not complete or not signature then
                return nil, false
            end
            signatures[#signatures+1] = signature
        elseif kind == 'cat-param' or kind == 'cat-return' then
            hasBaseSignature = true
        end
        current = ast.next[current]
    end
    if hasBaseSignature then
        local signature, complete = ls.vm.evaluateDeclaredSignature(vm, uri, ast, nodeId, annotation)
        if not complete or not signature then
            return nil, false
        end
        table.insert(signatures, 1, signature)
    end
    for _, signature in ipairs(signatures) do
        signature.name = graph.functionNames?[nodeId]
        signature.noReturn = graph.noReturnSignatures[nodeId]
        signature.narrowArguments = graph.narrowSignatures[nodeId]
    end
    return { [overloadSetKind] = true, signatures = signatures }, true
end

---@param entry VM.SignatureEntry?
---@return VM.Value?
local function entryValue(entry)
    if not entry or entry.generic then
        return ls.vm.typeValue('any')
    end
    if entry.value ~= nil then
        return entry.value
    end
    if entry.type == 'nil' then
        return nil
    end
    return ls.vm.typeValue(entry.type)
end

---@alias VM.SignaturePack { n: integer, [integer]: VM.Value?, variadic?: boolean }

---@param signature VM.Signature
---@param side 'parameters'|'returns'
---@return VM.SignaturePack?
local function signaturePack(signature, side)
    if next(signature.generics) then
        return nil
    end
    local pack = { n = 0 }
    for _, entry in ipairs(signature[side]) do
        if entry.expression or entry.generic then
            return nil
        end
        if entry.spread and entry.pack then
            for index = 1, entry.pack.n do
                pack.n = pack.n + 1
                pack[pack.n] = entry.pack[index]
            end
        else
            local value = entryValue(entry)
            if entry.optional then
                local members = ls.vm.createUnion()
                members:add(value)
                members:add(nil)
                value = members:result()
            end
            pack.n = pack.n + 1
            pack[pack.n] = value
            pack.variadic = entry.variadic or entry.spread or nil
        end
    end
    if side == 'parameters' and signature.variadic then
        pack.n = pack.n + 1
        local variadicValue = signature.variadicValue
        if variadicValue == nil then
            variadicValue = signature.variadicType
                and ls.vm.typeValue(signature.variadicType)
                or ls.vm.typeValue('any')
        end
        pack[pack.n] = variadicValue
        pack.variadic = true
    end
    return pack
end

---@param pack VM.SignaturePack
---@param index integer
---@return VM.Value?
local function packValue(pack, index)
    if pack.variadic and index >= pack.n then
        return pack[pack.n]
    end
    return pack[index]
end

---@param source VM.SignaturePack
---@param target VM.SignaturePack
---@param strict boolean
---@return boolean?
local function packCanCast(source, target, strict)
    local complete = true
    for index = 1, math.max(source.n, target.n) do
        if not target.variadic and index > target.n then
            break
        end
        if  index > source.n
        and not source.variadic
        and target.variadic
        and index >= target.n then
            break
        end
        local compatible
        if strict then
            compatible = ls.vm.isSubtype(packValue(source, index), packValue(target, index))
        else
            compatible = ls.vm.canCast(packValue(source, index), packValue(target, index))
        end
        if compatible == false then
            return false
        end
        if compatible == nil then
            complete = false
        end
    end
    return complete or nil
end

---@param source VM.Signature
---@param target VM.Signature
---@param strict boolean
---@return boolean?
local function signatureCanCast(source, target, strict)
    local sourceParameters = signaturePack(source, 'parameters')
    local targetParameters = signaturePack(target, 'parameters')
    local sourceReturns = signaturePack(source, 'returns')
    local targetReturns = signaturePack(target, 'returns')
    if not sourceParameters
    or not targetParameters
    or not sourceReturns
    or not targetReturns then
        return nil
    end
    local parameters = packCanCast(targetParameters, sourceParameters, strict)
    if parameters == false then
        return false
    end
    local returns = packCanCast(sourceReturns, targetReturns, strict)
    if returns == false then
        return false
    end
    if parameters == true and returns == true then
        return true
    end
    return nil
end

---@param value VM.Signature|VM.OverloadSet
---@return VM.Signature[]
local function signatureList(value)
    if ls.vm.isOverloadSet(value) then
        ---@cast value VM.OverloadSet
        return value.signatures
    end
    ---@cast value VM.Signature
    return { value }
end

--- 判断源签名集合能否覆盖目标的每个签名，可选择按类型包含关系判断。
---@param source VM.Signature|VM.OverloadSet
---@param target VM.Signature|VM.OverloadSet
---@param strict? boolean
---@return boolean?
function ls.vm.signatureCanCast(source, target, strict)
    local sources = signatureList(source)
    local targets = signatureList(target)
    local complete = true
    for _, targetSignature in ipairs(targets) do
        local matched = false
        local uncertain = false
        for _, sourceSignature in ipairs(sources) do
            local compatible = signatureCanCast(sourceSignature, targetSignature, strict == true)
            if compatible then
                matched = true
                break
            end
            if compatible == nil then
                uncertain = true
            end
        end
        if not matched then
            if not uncertain then
                return false
            end
            complete = false
        end
    end
    return complete or nil
end

---@param ast LuaParser.Ast
---@param nodeId? integer
---@return true?
local function isTableLiteral(ast, nodeId)
    while ast.kind[nodeId] == 'paren' do
        nodeId = ast.first[nodeId]
    end
    return ast.kind[nodeId] == 'table' or nil
end

---@param ast LuaParser.Ast
---@param tableValueNodes table<table, integer>
---@param value? VM.Value
---@param node integer
local function recordTableValue(ast, tableValueNodes, value, node)
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    if  type(value) == 'table'
    and getmetatable(value) == nil
    and not ls.vm.asType(value)
    and not ls.vm.asUnion(value)
    and not ls.vm.isSignature(value) then
        tableValueNodes[value] = node
    end
end

--- 将末位调用的各条返回路径追加到已有实参。
---@param arguments VM.ValuePack
---@param tail VM.ValuePack
---@return VM.ValuePack
function ls.vm.appendCallTail(arguments, tail)
    if not tail.alternatives then
        for index = 1, tail.n do
            arguments.n = arguments.n + 1
            arguments[arguments.n] = tail[index]
        end
        return arguments
    end
    local alternatives = {}
    for _, values in ipairs(tail.alternatives) do
        local combined = { n = arguments.n }
        for index = 1, arguments.n do
            combined[index] = arguments[index]
        end
        for index = 1, values.n do
            combined.n = combined.n + 1
            combined[combined.n] = values[index]
        end
        alternatives[#alternatives+1] = combined
    end
    return ls.vm.mergeReturnPacks(alternatives)
end

--- 形成调用的规范化实参，并登记每个表值的来源节点。
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@return VM.CallArguments? call
---@return boolean complete
function ls.vm.evaluateCallArguments(context, uri, ast, callee)
    local tableValueNodes = {}
    local arguments = { n = 0 }
    local tableLiterals = {}
    if ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method' then
        local receiverNode = assert(ast.first[callee])
        local receiver, complete = ls.vm.evaluateNode(context, uri, receiverNode)
        if not complete then
            return nil, false
        end
        if ast.kind[callee] == 'safe-method' or ls.vm.hasSafeChain(ast, receiverNode) then
            local hasValue, ignored
            receiver, hasValue, ignored, complete = ls.vm.splitNil(receiver)
            if not complete or not hasValue then
                return nil, false
            end
        end
        arguments.n = 1
        arguments[1] = receiver
        tableLiterals[1] = isTableLiteral(ast, receiverNode)
        recordTableValue(ast, tableValueNodes, receiver, receiverNode)
    end
    local argument = ast.next[callee]
    while argument do
        local following = ast.next[argument]
        local expand = not following and ls.vm.isCall(ast.kind[argument])
        local value, complete = ls.vm.evaluateNode(context, uri, argument, expand and 0 or nil)
        if not complete then
            return nil, false
        end
        if expand then
            if type(value) ~= 'table' then
                return nil, false
            end
            for index = 1, value.n do
                recordTableValue(ast, tableValueNodes, value[index], argument)
            end
            arguments = ls.vm.appendCallTail(arguments, value)
        else
            arguments.n = arguments.n + 1
            arguments[arguments.n] = value
            tableLiterals[arguments.n] = isTableLiteral(ast, argument)
            recordTableValue(ast, tableValueNodes, value, argument)
        end
        argument = following
    end
    return {
        arguments = arguments,
        tableLiterals = tableLiterals,
        tableValueNodes = tableValueNodes,
    }, true
end

---@param signature VM.Signature
---@param arguments VM.ValuePack
---@return boolean
---@return table<integer, boolean> special
local function matchesArguments(signature, arguments)
    local special = {}
    for index = 1, arguments.n do
        local actual = arguments[index]
        local parameter = signature.parameters[index]
        if not parameter and signature.parameters[#signature.parameters]?.variadic then
            parameter = signature.parameters[#signature.parameters]
        elseif not parameter and signature.variadic then
            parameter = { type = 'any' }
        end
        if not parameter then
            return false, special
        end
        local expected = entryValue(parameter)
        local members = ls.vm.asUnion(actual)
        local matched = false
        local count = members and members.n or 1
        for memberIndex = 1, count do
            local member = actual
            if members then
                member = members[memberIndex]
            end
            local forward = ls.vm.canCast(member, expected)
            if forward == true then
                matched = true
                if type(member) == 'table' and ls.vm.isSubtype(member, expected) == false then
                    special[index] = true
                end
            elseif type(member) == 'table' and ls.vm.canCast(expected, member) == true then
                matched = true
                special[index] = true
            end
        end
        if not matched then
            return false, special
        end
    end
    for index = arguments.n + 1, #signature.parameters do
        local parameter = signature.parameters[index]
        if not parameter.optional and not parameter.variadic then
            return false, special
        end
    end
    return true, special
end

---@param left VM.SignatureEntry?
---@param right VM.SignatureEntry?
---@return boolean?
local function isMoreExact(left, right)
    if not left or not right then
        return nil
    end
    return ls.vm.isMoreSpecific(entryValue(left), entryValue(right))
end

---@param signature VM.Signature
---@param index integer
---@return VM.SignatureEntry?
local function parameterAt(signature, index)
    local parameter = signature.parameters[index]
    if parameter then
        return parameter
    end
    local last = signature.parameters[#signature.parameters]
    if last?.variadic then
        return last
    end
    if signature.variadic then
        return { type = 'any' }
    end
end

---@param signature VM.Signature
---@param argumentCount integer
---@return integer
local function arityDistance(signature, argumentCount)
    local count = #signature.parameters
    local variadic = signature.variadic or signature.parameters[count]?.variadic
    if signature.parameters[count]?.variadic then
        count = count - 1
    end
    if variadic and argumentCount >= count then
        return 0
    end
    return math.abs(count - argumentCount)
end

---@param left VM.Signature
---@param right VM.Signature
---@param arguments VM.ValuePack
---@param leftSpecial table<integer, boolean>
---@param rightSpecial table<integer, boolean>
---@return boolean?
local function compareSignatures(left, right, arguments, leftSpecial, rightSpecial)
    for index = 1, arguments.n do
        if leftSpecial[index] ~= rightSpecial[index] then
            return nil
        end
    end
    for index = 1, arguments.n do
        if type(arguments[index]) ~= 'table' then
            local moreExact = isMoreExact(parameterAt(left, index), parameterAt(right, index))
            if moreExact ~= nil then
                return moreExact
            end
        end
    end
end

--- 按实参与原型宽窄筛选签名。
---@param signatures VM.Signature[]
---@param arguments VM.ValuePack
---@return VM.Signature[]?
function ls.vm.selectOverloadSignatures(signatures, arguments)
    local candidates = {}
    local specialBySignature = {}
    for _, signature in ipairs(signatures) do
        local matched, special = matchesArguments(signature, arguments)
        if matched then
            candidates[#candidates+1] = signature
            specialBySignature[signature] = special
        end
    end
    if #candidates == 0 then
        return signatures
    end
    local distance = math.huge
    for _, signature in ipairs(candidates) do
        distance = math.min(distance, arityDistance(signature, arguments.n))
    end
    local nearest = {}
    for _, signature in ipairs(candidates) do
        if arityDistance(signature, arguments.n) == distance then
            nearest[#nearest+1] = signature
        end
    end
    local best = {}
    for _, candidate in ipairs(nearest) do
        local dominated = false
        for _, other in ipairs(nearest) do
            if  other ~= candidate
            and compareSignatures(other, candidate, arguments, specialBySignature[other], specialBySignature[candidate]) == true then
                dominated = true
                break
            end
        end
        if not dominated then
            best[#best+1] = candidate
        end
    end
    if #best > 0 then
        return best
    end
end

--- 查询调用实参对应的签名参数值。
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callNode integer
---@param argumentIndex integer
---@return VM.ValuePack? values
---@return boolean complete
local function evaluateCallParameterValues(context, uri, ast, callNode, argumentIndex)
    local callee = ast.first[callNode]
    if not callee then
        return nil, false
    end
    local callable, complete = ls.vm.evaluateNode(context, uri, callee)
    if not complete then
        return nil, false
    end
    local expanded, aliasesComplete = ls.vm.expandAliases(callable)
    if not aliasesComplete then
        return nil, false
    end
    ---@type VM.Signature[][]
    local groups = {}
    ---@param value? VM.Value
    local function collect(value)
        if not value then
            return
        end
        local union = ls.vm.asUnion(value)
        if union then
            for index = 1, union.n do
                collect(union[index])
            end
        elseif ls.vm.isOverloadSet(value) then
            ---@cast value VM.OverloadSet
            groups[#groups+1] = value.signatures
        elseif ls.vm.isSignature(value) then
            ---@cast value VM.Signature
            groups[#groups+1] = { value }
        end
    end
    collect(expanded)
    if #groups == 0 then
        return { n = 0 }, true
    end
    local call
    call, complete = ls.vm.evaluateCallArguments(context, uri, ast, callee)
    if not complete or not call then
        return nil, false
    end
    local values = { n = 0 }
    for _, alternative in ipairs(call.arguments.alternatives or { call.arguments }) do
        for _, group in ipairs(groups) do
            local signatures = ls.vm.selectOverloadSignatures(group, alternative)
            if not signatures then
                return nil, false
            end
            for _, signature in ipairs(signatures) do
                local entry = parameterAt(signature, argumentIndex)
                if entry then
                    values.n = values.n + 1
                    values[values.n] = entryValue(entry)
                end
            end
        end
    end
    return values, true
end

--- 合并返回槽并保留各条返回路径。
---@param packs VM.ValuePack[]
---@return VM.ValuePack
function ls.vm.mergeReturnPacks(packs)
    local alternatives = {}
    ---@param pack VM.ValuePack
    local function append(pack)
        if pack.alternatives then
            for _, alternative in ipairs(pack.alternatives) do
                append(alternative)
            end
        else
            alternatives[#alternatives+1] = pack
        end
    end
    for _, pack in ipairs(packs) do
        append(pack)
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
            members:add(pack[index])
        end
        merged[index] = members:result()
    end
    return merged
end

--- 根据可选调用目标合并正常返回与短路路径。
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param signature? VM.Value
---@return VM.ValuePack? results
---@return boolean complete
function ls.vm.evaluateOptionalCall(context, uri, ast, nodeId, signature)
    local hasValue, hasNil, complete
    signature, hasValue, hasNil, complete = ls.vm.splitNil(signature)
    if not complete then
        return nil, false
    end
    if not hasValue then
        return { n = 1 }, true
    end
    local callee = ast.first[nodeId]
    local signatures = ls.vm.asUnion(signature) or { signature, n = 1 }
    local packs = {}
    for index = 1, signatures.n do
        local member = signatures[index]
        local results
        if ls.vm.isOverloadSet(member) then
            ---@cast member VM.OverloadSet
            results, complete = ls.vm.evaluateOverloadCall(context, uri, ast, nodeId, member)
        elseif ls.vm.isSignature(member) then
            ---@cast member VM.Signature
            results, complete = ls.vm.evaluateSignatureCall(context, uri, ast, callee, member)
        else
            return nil, false
        end
        if not complete or not results then
            return nil, false
        end
        packs[#packs+1] = results
    end
    if hasNil then
        packs[#packs+1] = { n = 1 }
    end
    if #packs == 1 then
        return packs[1], true
    end
    return ls.vm.mergeReturnPacks(packs), true
end

---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param callable? VM.Value
---@param call VM.CallArguments
---@return VM.ValuePack? results
---@return boolean complete
local function evaluateCallableValue(context, uri, ast, callee, callable, call)
    local overloads
    if ls.vm.isOverloadSet(callable) then
        ---@cast callable VM.OverloadSet
        overloads = callable.signatures
    elseif not ls.vm.isSignature(callable) then
        return nil, false
    end
    local packs = {}
    for _, alternative in ipairs(call.arguments.alternatives or { call.arguments }) do
        ---@type VM.Signature[]
        local signatures
        if overloads then
            local selected = ls.vm.selectOverloadSignatures(overloads, alternative)
            if not selected then
                return nil, false
            end
            signatures = selected
        else
            ---@cast callable VM.Signature
            signatures = { callable }
        end
        for _, signature in ipairs(signatures) do
            local results, resolved = ls.vm.evaluateSignatureCall(
                context,
                uri,
                ast,
                callee,
                signature,
                {
                    arguments = alternative,
                    tableLiterals = call.tableLiterals,
                    tableValueNodes = call.tableValueNodes,
                }
            )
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

---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param overloads VM.OverloadSet
---@return VM.ValuePack? results
---@return boolean complete
function ls.vm.evaluateOverloadCall(context, uri, ast, nodeId, overloads)
    local callee = assert(ast.first[nodeId])
    local call, complete = ls.vm.evaluateCallArguments(context, uri, ast, callee)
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

---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param controls integer
---@return VM.Value
local function evaluateNumericLoopVariable(context, uri, ast, controls)
    local control = controls
    while control and ast.kind[control] ~= 'block' do
        local value, complete = ls.vm.evaluateNode(context, uri, control)
        if not complete or not isIntegerLoopControl(value) then
            return assert(ls.vm.typeValue('number'))
        end
        control = ast.next[control]
    end
    return assert(ls.vm.typeValue('integer'))
end

--- 按循环控制表达式或迭代器签名求循环变量值，不执行函数体。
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
    for _, alternative in ipairs(values.alternatives or { values }) do
        local iterator = alternative[1]
        if not ls.vm.isFunctionSignature(iterator) then
            return nil, true
        end
        local call = {
            arguments = {
                n = 2,
                [1] = alternative[2],
                [2] = alternative[3],
            },
            tableLiterals = {
                [1] = tableLiterals[2],
                [2] = tableLiterals[3],
            },
            tableValueNodes = tableValueNodes,
        }
        local results, complete = evaluateCallableValue(context, uri, ast, nil, iterator, call)
        if not complete or not results then
            return nil, false
        end
        packs[#packs+1] = results
    end
    if #packs == 0 then
        return nil, false
    end
    local results = #packs == 1 and packs[1] or ls.vm.mergeReturnPacks(packs)
    return results[slot.index], true
end

--- 按同一重载调用的兄弟返回槽收窄当前读值。
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param nodeId integer
---@param value? VM.Value
---@return VM.Value? narrowed
function ls.vm.narrowOverloadReturn(vm, uri, graph, nodeId, value)
    local flow = graph.flowReads[nodeId]
    local declaration = graph.definitions[nodeId]
    if not declaration
    or graph.reassignedLocals[declaration]
    or graph.capturedWrites[declaration]
    or graph.castReads[nodeId] then
        return value
    end
    local slot = graph.returnSlots[nodeId]
        or graph.returnSlots[declaration]
        or graph.declaredReturnSlots[declaration]
    local returnFacts = flow?.returnFacts
    if not slot or not returnFacts then
        return value
    end
    local pack = vm.values[uri]?[slot.call]
    local alternatives = pack?.alternatives
    if not alternatives then
        return value
    end
    local members = ls.vm.createUnion()
    local matched
    for _, alternative in ipairs(alternatives) do
        local allowed = true
        for related, wantTruthy in pairs(returnFacts) do
            local relatedSlot = graph.returnSlots[related] or graph.declaredReturnSlots[related]
            if relatedSlot?.call == slot.call then
                local _, matches = ls.vm.filterTruth(alternative[relatedSlot.index], wantTruthy)
                if matches == false then
                    allowed = false
                    break
                end
            end
        end
        if allowed then
            matched = true
            members:add(alternative[slot.index])
        end
    end
    if matched then
        return members:result()
    end
    return value
end

---@class VM.SignatureOverloadAPI
---@field evaluateCallParameterValues fun(context: VM.Evaluation, uri: Uri, ast: LuaParser.Ast, callNode: integer, argumentIndex: integer): VM.ValuePack?, boolean
return {
    evaluateCallParameterValues = evaluateCallParameterValues,
}
