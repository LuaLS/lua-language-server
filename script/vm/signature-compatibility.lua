--- 取得已确定的签名槽位值。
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

---@alias VM.CheckExpression async fun(signature: VM.Signature, parameter: VM.SignatureEntry, actual?: VM.Value): boolean?
---@alias VM.ArgumentMatch table<integer, true>
---@alias VM.SignaturePack { n: integer, [integer]: VM.Value?, variadic?: boolean, speculative?: true }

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
            if entry.pack.variadic then pack.variadic = true end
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

local maxGuardOverloads = 64

---@param callee? VM.Value
---@param visit fun(parameter: VM.Value?, result: VM.Value?, basic?: string)
---@param allowClasses? boolean
---@param booleanTest? boolean
---@return boolean
local function eachLiteralOverload(callee, visit, allowClasses, booleanTest)
    if not ls.vm.isOverloadSet(callee) then
        return false
    end
    local count = #callee.signatures
    if count < 2 or booleanTest and count > maxGuardOverloads then
        return false
    end
    for _, signature in ipairs(callee.signatures) do
        local parameters = signaturePack(signature, 'parameters')
        local returns = signaturePack(signature, 'returns')
        if  not parameters or parameters.n ~= 1 or parameters.variadic
        or  not returns or returns.n ~= 1 or returns.variadic then
            return false
        end
        local parameter = parameters[1]
        local name = ls.vm.valueType(parameter)
        local basic = ls.vm.isBasicType(name) and ls.vm.sameTypeMember(parameter, ls.vm.typeValue(name))
        if not basic and (not allowClasses or count > maxGuardOverloads or not ls.vm.asType(parameter)?.classes) then
            return false
        end
        local result = returns[1]
        if type(result) == 'table' or booleanTest and type(result) ~= 'boolean' then
            return false
        end
        visit(parameter, result, basic and name or nil)
    end
    return true
end

--- 只有一个重载能返回目标字面量时，取其形参类型。
---@param callee? VM.Value
---@param tag string
---@return VM.Value?
function ls.vm.uniqueLiteralParameter(callee, tag)
    local result, count = nil, 0
    local complete = eachLiteralOverload(callee, function (parameter, literal)
        if literal == tag then
            result = parameter
            count = count + 1
        end
    end)
    if complete and count == 1 then
        return result
    end
    return nil
end

local truthyKinds = { 'number', 'string', 'table', 'function', 'thread', 'userdata' }

---@param input? VM.Value
---@param jit? boolean
---@return VM.Value? domain
---@return boolean truthy
local function guardDomain(input, jit)
    local members = ls.vm.asUnion(input)
    local truthy = ls.vm.asType(input)?.type == 'truly'
    if members then
        for _, member in members:each() do
            if ls.vm.asType(member)?.type == 'truly' then
                truthy = true
                break
            end
        end
    end
    if not truthy then return input, false end
    local domain = ls.vm.createUnion()
    domain:add(true)
    for _, name in ipairs(truthyKinds) do
        domain:add(ls.vm.typeValue(name))
    end
    if jit then domain:add(ls.vm.typeValue('cdata')) end
    if members then
        for _, member in members:each() do
            if ls.vm.asType(member)?.type ~= 'truly' then domain:add(member) end
        end
    end
    return domain:result(), true
end

--- 从单实参的字面量返回重载中取得比较允许的参数类型。
---@async
---@param callee? VM.Value
---@param argument? VM.Value
---@param literal VM.FlowKey
---@param equal boolean
---@param booleanTest? boolean
---@param jit? boolean
---@return VM.Value? constraint
---@return boolean complete
---@return boolean? filtered 已按原实参排除不匹配的成员
function ls.vm.comparedCallParameter(callee, argument, literal, equal, booleanTest, jit)
    local input, resolved = ls.vm.expandAliases(argument)
    if not resolved then return nil, false end
    local domain, truthy = guardDomain(input, jit)
    local allowed, matched = ls.vm.createUnion(), ls.vm.createUnion()
    local excluded
    if not equal and not booleanTest then
        local kind = ls.vm.asType(input)?.type
        if kind == 'any' or kind == 'unknown' or truthy then
            excluded = ls.vm.createUnion()
        end
    end
    local integer, float = false, false
    local complete = eachLiteralOverload(callee, function (parameter, result, basic)
        if basic == 'integer' then integer = true end
        if basic == 'float' then float = true end
        allowed:add(parameter)
        if (result == literal) == equal then
            matched:add(parameter)
        elseif excluded then
            excluded:add(parameter)
        end
    end, true, booleanTest)
    if integer and float then allowed:add(ls.vm.typeValue('number')) end
    if not complete or matched.n == 0 or ls.vm.isSubtype(domain, allowed:result()) ~= true then
        return nil, false
    end
    if excluded then
        if excluded.n == 0 then return nil, false end
        return ls.vm.subtractTypes(input, excluded:result()), true, truthy
    end
    return matched:result(), true
end

--- 获取比较补全所需的完整字面量返回集合，不受当前实参限制。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.comparedCallResults(vm, uri, node)
    local ast = vm.files[uri]
    if not ast then
        return nil, false
    end
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    if ast.kind[node] == 'read' then
        local graph = vm:getNodeGraph(uri, node)
        local declaration = graph?.definitions[node]
        if not graph or not declaration or graph.reassignedLocals[declaration]
        or graph.castTargets[declaration] or graph.declaredTypes[declaration] then
            return nil, false
        end
        local slot = graph.declaredReturnSlots[declaration]
        if not slot or slot.index ~= 1 then
            return nil, false
        end
        node = slot.call
    end
    if ast.kind[node] ~= 'call' or ls.vm.hasSafeChain(ast, node) then
        return nil, false
    end
    local callee, complete = vm:evaluate(uri, assert(ast.first[node]))
    if not complete then
        return nil, false
    end
    local members = ls.vm.createUnion()
    if not eachLiteralOverload(callee, function (_, result)
        members:add(result)
    end, true) then
        return nil, false
    end
    return members:result(), true
end

--- 取得返回序列指定位置的值，包括可变尾部。
---@param pack VM.SignaturePack
---@param index integer
---@return VM.Value?
local function packValue(pack, index)
    if pack.variadic and index >= pack.n then
        return pack[pack.n]
    end
    if pack.speculative and index > pack.n then return ls.vm.speculate(nil) end
    return pack[index]
end

--- 读取值包的指定槽，并合并各条候选序列的对应值。
---@param pack VM.ValuePack
---@param index integer
---@return VM.Value?
function ls.vm.selectPackValue(pack, index)
    local alternatives = pack.alternatives
    if not alternatives then
        return packValue(pack, index)
    end
    local values = ls.vm.createUnion()
    for _, alternative in ipairs(alternatives) do
        values:add(packValue(alternative, index))
    end
    return values:result()
end

---@async
---@param source VM.SignaturePack
---@param target VM.SignaturePack
---@param strict boolean
---@param seen? table<any, any>
---@param depth? integer
---@return boolean?
local function packCanCast(source, target, strict, seen, depth)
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
            compatible = ls.vm.isSubtype(
                packValue(source, index),
                packValue(target, index),
                seen,
                (depth or 0) + 1
            )
        else
            compatible = ls.vm.canCast(
                packValue(source, index),
                packValue(target, index),
                seen,
                (depth or 0) + 1
            )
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

--- 按目标签名的返回契约检查调用点已求出的返回序列。
---@async
---@param signature VM.Signature
---@param results VM.ValuePack
---@param comparisons table<any, any>
---@return boolean?
function ls.vm.acceptsReturnPack(signature, results, comparisons)
    local target = signaturePack(signature, 'returns')
    if not target then return nil end
    return packCanCast(results, target, false, comparisons)
end

---@async
---@param source VM.Signature
---@param target VM.Signature
---@param strict boolean
---@param seen? table<any, any>
---@param depth? integer
---@return boolean?
local function signatureCanCast(source, target, strict, seen, depth)
    local sourceParameters = signaturePack(source, 'parameters')
    local sourceReturns = signaturePack(source, 'returns')
    if not sourceParameters or not sourceReturns then return nil end
    local targetParameters = source == target and sourceParameters or signaturePack(target, 'parameters')
    local targetReturns = source == target and sourceReturns or signaturePack(target, 'returns')
    if not targetParameters or not targetReturns then return nil end
    local parameters = packCanCast(targetParameters, sourceParameters, strict, seen, depth)
    if parameters == false then
        return false
    end
    local returns = packCanCast(sourceReturns, targetReturns, strict, seen, depth)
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
        return value.signatures
    end
    return { value }
end

--- 判断源签名集合能否覆盖目标的每个签名，可选择按类型包含关系判断。
---@async
---@param source VM.Signature|VM.OverloadSet
---@param target VM.Signature|VM.OverloadSet
---@param strict? boolean
---@param seen? table<any, any>
---@param depth? integer
---@return boolean?
function ls.vm.signatureCanCast(source, target, strict, seen, depth)
    local sources = signatureList(source)
    local targets = signatureList(target)
    ---@type table<Uri, table<integer, VM.Signature>>?
    local byUri
    if sources ~= targets and #sources > 1 and #targets > 1 then
        byUri = {}
        for _, signature in ipairs(sources) do
            if signature.uri and signature.node then
                local nodes = byUri[signature.uri] or {}
                nodes[signature.node] = signature
                byUri[signature.uri] = nodes
            end
        end
    end
    local complete = true
    for index, targetSignature in ipairs(targets) do
        local candidate = sources[index] == targetSignature and targetSignature
                       or byUri?[targetSignature.uri]?[targetSignature.node]
        if candidate and candidate ~= sources[1]
        and signatureCanCast(candidate, targetSignature, strict == true, seen, depth) then
            goto covered
        end
        local matched = false
        local uncertain = false
        for _, sourceSignature in ipairs(sources) do
            local compatible = signatureCanCast(
                sourceSignature,
                targetSignature,
                strict == true,
                seen,
                depth
            )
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
        ::covered::
    end
    return complete or nil
end

return {
    entryValue = entryValue,
    packValue = packValue,
}
