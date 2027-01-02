local guide = require 'parser.guide'
local valueCache = require 'vm.value-cache'
local filterPackGuards = require 'vm.semantic-narrow'.filterPackGuards

--- 限制独立序列相乘的规模，始终完整保留单个序列的候选。
---@param left? table[]
---@param right? table[]
---@return boolean
function ls.vm.canCombinePacks(left, right)
    return not left or not right or #left * #right <= 128
end

---@param value? VM.Value
---@return boolean
local function speculativeArgument(value)
    local arguments = ls.vm.asType(value)?.arguments
    if not arguments then return false end
    for i = 1, arguments.n do
        if ls.vm.isSpeculative(arguments[i]) then return true end
    end
    return false
end

--- 将元组联合按完整的值序列展开，数组只能提供最后一个变长项。
---@async
---@param value? VM.Value
---@param last boolean
---@param seen? table<Uri, table<integer, true?>>
---@return VM.ValuePack?
---@return boolean valid
function ls.vm.expandSequence(value, last, seen)
    local expanded, complete = ls.vm.expandSequenceAliases(value, seen)
    if not complete then return nil, false end
    local union = ls.vm.asUnion(expanded)
    if union then
        local packs = {}
        for _, member in union:each() do
            local pack, valid = ls.vm.expandSequence(member, last, seen)
            if not pack then return nil, valid end
            packs[#packs+1] = pack
        end
        return ls.vm.mergeReturnPacks(packs), true
    end
    local abstract = ls.vm.asType(expanded)
    if abstract?.tuple then
        if not last and abstract.tuple.variadic and abstract.tuple.parameters then return nil, false end
        if ls.vm.isSpeculative(abstract) then return ls.vm.speculatePack(abstract.tuple), true end
        return abstract.tuple, true
    end
    if abstract?.array then
        if not last then return nil, false end
        local element = abstract.array[1]
        if ls.vm.isSpeculative(abstract)
        or ls.vm.asType(element)?.type == 'any' and speculativeArgument(value) then
            element = ls.vm.speculate(element)
        end
        return { element, n = 1, variadic = true }, true
    end
    return nil, true
end

local function appendEntries(entries, pack, entry, branch)
    local first = #entries + 1
    local parameters = entry?.variadic and pack.parameters or nil
    for index = 1, pack.n do
        local value = pack[index]
        local param = parameters?[index]
        if param and not param.generic and not param.expression and not param.spread then
            local source = param.argumentSource
            if not source and param.sourceType and pack.parameterUri then
                source = { uri = pack.parameterUri, node = param.sourceType }
            end
            entries[#entries+1] = {
                argumentSource = source,
                name = param.name,
                type = param.type,
                value = param.value,
                bound = param.bound,
                optional = param.optional,
                defaultText = param.defaultText,
                inputValue = param.optional and value or nil,
                deferred = entry?.deferred or param.deferred,
                readonly = entry?.readonly or param.readonly,
                mutable = entry?.mutable or param.mutable,
                variadic = param.variadic,
                repeated = param.variadic or nil,
            }
        else
            local variadic = pack.variadic and index == pack.n or nil
            entries[#entries+1] = {
                name = param?.name or entry?.variadic and variadic and '...' or nil,
                type = ls.vm.valueType(value),
                value = value, bound = true,
                deferred = entry?.deferred,
                readonly = entry?.readonly,
                mutable = entry?.mutable,
                variadic = variadic,
                repeated = variadic,
            }
        end
    end
    if entry?.expression and entry?.pack and pack.n > 0 then
        entries[first].tupleInput = {
            expression = entry.expression,
            length = pack.n,
            branch = branch,
            alternatives = entry.pack.alternatives and #entry.pack.alternatives or nil,
        }
    end
end

--- 将方法作为回调传递时，把接收者及其声明类型放入首个形参。
---@async
---@param vm VM
---@param signature VM.Signature
---@return VM.Signature
function ls.vm.signatureWithReceiver(vm, signature)
    local uri = signature.methodOrigin?.uri or signature.uri
    if not uri then return signature end
    local full = ls.vm.signatureForCall(vm, signature, false)
    if full == signature or signature.receiver then return full end
    local graph = vm:getBindings(uri)
    if not graph then return full end
    local key = signature.methodOrigin?.node or graph.methodSignatures[signature.node] and signature.node or signature.name
    if not key then return full end
    return ls.vm.bindMethodReceiver(vm, uri, graph, key, full)
end

--- 读取回调的形参包，保留隐式接收者、参数名、可选性与变参属性。
---@async
---@param vm? VM
---@param signature VM.Signature
---@param first? integer
---@return VM.ValuePack
function ls.vm.signatureParameterPack(vm, signature, first)
    if vm then signature = ls.vm.signatureWithReceiver(vm, signature) end
    local parameters = signature.parameters
    local count = #parameters
    if signature.variadic then
        parameters = table.move(parameters, 1, count, 1, {})
        count = count + 1
        parameters[count] = {
            name = signature.variadicName and '...' .. signature.variadicName or '...',
            type = signature.variadicType or 'any',
            value = signature.variadicValue,
            argumentSource = signature.variadicSource,
            variadic = true,
            readonly = signature.variadicReadonly,
            mutable = signature.variadicMutable,
            deferred = signature.variadicDeferred,
        }
    end
    if first and first > 1 then
        if parameters[count]?.variadic then first = math.min(first, count) end
        parameters = table.move(parameters, first, count, 1, {})
        count = #parameters
    end
    local slots = {
        n = count,
        parameters = parameters,
        parameterUri = signature.uri,
        variadic = parameters[count]?.variadic or nil,
    }
    for i, entry in ipairs(parameters) do
        local value = entry.value
        if entry.generic or entry.expression or entry.spread then
            value = ls.vm.typeValue('any')
        elseif value == nil then
            value = ls.vm.typeValue(entry.type)
        end
        if entry.optional then
            local union = ls.vm.createUnion()
            union:add(value)
            union:add(nil)
            value = union:result()
        end
        slots[i] = value
    end
    return slots
end

--- 按位置展开签名中已知的返回序列，供展示和逐项检查使用。
---@param signature VM.Signature
---@param grouped? boolean # 展示时保留固定元组的联合
---@return VM.SignatureEntry[]
function ls.vm.returnEntries(signature, grouped)
    local returns = signature.returns
    if not returns[1] or not returns[2] and not returns[1].pack then
        return returns
    end
    local entries
    for index, entry in ipairs(returns) do
        local pack = entry.spread and entry.pack
        if pack and not (grouped and not pack.variadic and pack.alternatives and #pack.alternatives > 1) then
            entries = entries or table.move(returns, 1, index-1, 1, {})
            appendEntries(entries, pack)
            if pack.variadic and pack.n > 0 then
                entries[#entries].name = '...'
            end
        elseif entries then
            entries[#entries+1] = entry
        end
    end
    return entries or returns
end

--- 展开签名中的确定序列，保留联合形参的每一个完整分支。
---@async
---@param signature VM.Signature
---@param seen? table<Uri, table<integer, true?>>
---@return VM.Signature?
---@return boolean complete
function ls.vm.expandSignaturePacks(signature, seen)
    local entries, variants
    for index, entry in ipairs(signature.parameters) do
        local pack = entry.pack
        if not pack and entry.variadic and not entry.repeated and entry.value ~= nil then
            local valid
            pack, valid = ls.vm.expandSequence(entry.value, index == #signature.parameters, seen)
            if not valid then return nil, false end
        end
        if pack then
            entries = entries or table.move(signature.parameters, 1, index-1, 1, {})
            local alternatives = pack.alternatives
            if alternatives and ls.vm.canCombinePacks(variants, alternatives) then
                local nextVariants = {}
                for _, prefix in ipairs(variants or { entries }) do
                    for branch, alternative in ipairs(alternatives) do
                        local expanded = table.move(prefix, 1, #prefix, 1, {})
                        appendEntries(expanded, alternative, entry, branch)
                        nextVariants[#nextVariants+1] = expanded
                    end
                end
                variants = nextVariants
            elseif variants then
                for _, sequence in ipairs(variants) do
                    appendEntries(sequence, pack, entry)
                end
            end
            appendEntries(entries, pack, entry)
        elseif entries then
            entries[#entries+1] = entry
            for _, sequence in ipairs(variants or {}) do
                sequence[#sequence+1] = entry
            end
        end
    end
    if entries then
        signature.parameters = entries
        signature.parameterAlternatives = variants
    end
    for index, entry in ipairs(signature.returns) do
        if entry.spread and not entry.pack and entry.value ~= nil then
            local pack, valid = ls.vm.expandSequence(entry.value, index == #signature.returns, seen)
            if not valid then return nil, false end
            if pack then
                entry = ls.util.tableMerge({}, entry)
                signature.returns[index] = entry
                entry.pack = pack
            end
        end
        if entry.pack?.variadic and index < #signature.returns then return nil, false end
        if entry.pack and not entry.pack.variadic and signature.variadicReturnPrefix == index - 1 then
            signature.variadicReturns = nil
            signature.variadicReturnPrefix = nil
        end
    end
    return signature, true
end

--- 按形参组合构造可独立匹配的签名。
---@param signature VM.Signature
---@return VM.Signature[]
function ls.vm.parameterSignatures(signature)
    local variants = {}
    for index, parameters in ipairs(signature.parameterAlternatives or {}) do
        local variant = ls.util.tableMerge({}, signature)
        variant.parameterAlternatives = nil
        variant.parameters = parameters
        variants[index] = variant
    end
    return variants
end

--- 返回稳定绑定的调用结果位置或具有关联声明的形参位置。
---@param graph VM.Graph
---@param declaration integer
---@return integer? origin
---@return integer? index
---@return boolean? parameter
function ls.vm.packPosition(graph, declaration)
    local slot = graph.declaredReturnSlots[declaration] or graph.returnSlots[declaration]
    if slot then return slot.call, slot.index end
    local param = graph.parameters[declaration]
    if param?.grouped then
        return param.functionNode, param.index, true
    end
end

---@async
local function alternativesOf(vm, uri, graph, origin, parameter)
    if not parameter then
        local pack = valueCache.current(vm).values[uri]?[origin]
        if type(pack) ~= 'table' then return nil end
        return pack.alternatives
    end
    local ast = vm.files[uri]
    local annotation = graph.signatures[origin]
    if annotation and ls.vm.hasOverloads(ast, annotation) then
        local overloads, complete = vm:evaluate(uri, origin)
        if not complete or not ls.vm.isOverloadSet(overloads) then return nil end
        return ls.vm.overloadParameterPacks(vm, uri, graph, origin, overloads)
    end
    local signature = ls.vm.evaluateFunction(vm, uri, ast, graph, origin)
    local variants = signature?.parameterAlternatives
    if not variants then return nil end
    local alternatives = {}
    for index, parameters in ipairs(variants) do
        local pack = { n = #parameters }
        for i, entry in ipairs(parameters) do
            local value = entry.value
            if value == nil then value = ls.vm.typeValue(entry.type) end
            pack[i] = value
        end
        alternatives[index] = pack
    end
    return alternatives
end

---@async
local function allowed(vm, uri, pack, facts)
    if not facts then return true end
    for index, condition in pairs(facts) do
        local value = ls.vm.selectPackValue(pack, index)
        if not ls.vm.matchesPackCondition(value, condition) then
            return false
        end
        if condition.terminalFacts then
            for _, guard in ipairs(condition.terminalFacts) do
                if not ls.vm.matchesPackCondition(value, guard) and ls.vm.isTerminalCall(vm, uri, guard.call) then
                    return false
                end
            end
        end
    end
    return true
end

--- 查询当前读点可见且仍稳定的同组返回值或重载形参。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return VM.ValuePack[]? variants
---@return table<integer, string>? names
---@return integer? position
function ls.vm.previewRelatedSlots(vm, uri, node)
    local ast = vm.files[uri]
    local graph = vm:getNodeGraph(uri, node)
    if not ast or not graph or graph.castReads[node] then return nil end
    local decl = graph.definitions[node] or node
    local origin, index, parameter = ls.vm.packPosition(graph, decl)
    if not origin or not index then return nil end
    local function stable(binding)
        return not graph.reassignedLocals[binding] and not graph.capturedWrites[binding]
           and not graph.castTargets[binding]
    end
    if not stable(decl) then return nil end
    local variants = alternativesOf(vm, uri, graph, origin, parameter)
    if not variants or #variants < 2 or #variants > 16 then return nil end
    local facts = graph.flowReads[node]?.returnFacts
    if facts then
        local reachable = {}
        for _, pack in ipairs(filterPackGuards(vm, uri, graph, variants, facts)) do
            if allowed(vm, uri, pack, facts) then reachable[#reachable+1] = pack end
        end
        if #reachable < 2 then return nil end
        variants = reachable
    end
    local visible
    if ast.kind[node] == 'read' then
        local offset = guide.getRange(ast, node)
        visible = vm:getVisibleLocals(uri, offset)
    end
    local names = {}
    local function include(binding)
        local name = ast.data[binding]
        if not name or name == '_' or visible and visible[name] ~= binding or not stable(binding) then return end
        local source, slot, param = ls.vm.packPosition(graph, binding)
        if source == origin and slot and param == parameter then names[slot] = name end
    end
    if visible then
        for _, binding in pairs(visible) do include(binding) end
    elseif parameter then
        for binding in pairs(graph.parameters) do include(binding) end
    else
        for binding in pairs(graph.declaredReturnSlots) do include(binding) end
    end
    if not names[index] then return nil end
    return variants, names, index
end

--- 根据同组位置的条件选择可达路径，随后由当前读点继续收窄。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param nodeId integer
---@param value? VM.Value
---@return VM.Value?
function ls.vm.narrowOverloadReturn(vm, uri, graph, nodeId, value)
    local facts = graph.flowReads[nodeId]?.returnFacts
    if not facts or graph.castReads[nodeId] then return value end
    local declaration = graph.definitions[nodeId]
    if not declaration then return value end
    local origin, index, parameter = ls.vm.packPosition(graph, declaration)
    if not origin or not index then return value end
    local alternatives = alternativesOf(vm, uri, graph, origin, parameter)
    if not alternatives then return value end
    local members = ls.vm.createUnion()
    local count = 0
    for _, pack in ipairs(filterPackGuards(vm, uri, graph, alternatives, facts)) do
        if allowed(vm, uri, pack, facts) then
            count = count + 1
            members:add(ls.vm.selectPackValue(pack, index))
        end
    end
    if count == 0 or count == #alternatives then return value end
    return members:result()
end

---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param origin integer
---@param parameter boolean?
---@param positions { target: integer, source: integer, read: integer }[]
---@param values VM.ValuePack
---@return VM.ValuePack[]?
local function projectVariants(vm, uri, graph, origin, parameter, positions, values)
    local variants = alternativesOf(vm, uri, graph, origin, parameter)
    if not variants then return nil end
    for _, position in ipairs(positions) do
        variants = filterPackGuards(vm, uri, graph, variants, graph.flowReads[position.read]?.returnFacts)
    end
    local packs = {}
    for _, pack in ipairs(variants) do
        local projected
        for _, position in ipairs(positions) do
            local nodeId = position.read
            if not allowed(vm, uri, pack, graph.flowReads[nodeId]?.returnFacts) then
                projected = nil
                break
            end
            local value = ls.vm.selectPackValue(pack, position.source)
            local filtered, matches = ls.vm.narrowRead(graph, nodeId, value)
            if matches then
                filtered, matches = ls.vm.narrowComparisons(graph, nodeId, filtered)
            end
            if not matches or ls.vm.asType(filtered)?.type == 'never' then
                projected = nil
                break
            end
            projected = projected or table.move(values, 1, values.n, 1, { n = values.n, variadic = values.variadic })
            projected[position.target] = filtered
        end
        if projected then packs[#packs+1] = projected end
    end
    if #packs > 0 then return packs end
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return integer? declaration
---@return integer read
local function stableRead(ast, graph, node)
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    if ast.kind[node] == 'read' and not graph.castReads[node] then
        local decl = graph.definitions[node]
        if decl and not graph.reassignedLocals[decl] and not graph.capturedWrites[decl] then
            return decl, node
        end
    end
    return nil, node
end

--- 只为同一稳定变量或同次调用的两个返回位置配对。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param first integer
---@param second integer
---@param left VM.Union
---@return VM.ValuePack[]?
function ls.vm.projectOperandPairs(vm, uri, ast, first, second, left)
    local graph = vm:getNodeGraph(uri, first)
    if not graph then return nil end
    local x, a = stableRead(ast, graph, first)
    local y, b = stableRead(ast, graph, second)
    if not x or not y then return nil end
    if x == y then
        local pairs = {}
        for i, member in left:each() do
            pairs[i] = { n = 2, member, member }
        end
        return pairs
    end
    local source, other = graph.declaredReturnSlots[x], graph.declaredReturnSlots[y]
    if not source or not other or source.call ~= other.call then return nil end
    return projectVariants(vm, uri, graph, source.call, nil, {
        { target = 1, source = source.index, read = a },
        { target = 2, source = other.index, read = b },
    }, { n = 2 })
end

--- 将同源的稳定读点按表达式顺序投影到实参或返回值，独立来源不相乘。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param first? integer
---@param offset integer
---@param values VM.ValuePack
---@return VM.ValuePack
function ls.vm.projectPackReads(vm, uri, ast, first, offset, values)
    if not first or not ast.next[first] then return values end
    local reads, current = 0, first
    while current and reads < 2 do
        if ast.kind[current] == 'read' then reads = reads + 1 end
        current = ast.next[current]
    end
    if reads < 2 then return values end
    local graph = vm:getNodeGraph(uri, first)
    if not graph then return values end
    local origin, parameter, positions
    local node, index = first, offset + 1
    while node do
        local decl = ast.kind[node] == 'read' and graph.definitions[node]
        if decl and not graph.reassignedLocals[decl] and not graph.capturedWrites[decl] and not graph.castReads[node] then
            local source, slot, param = ls.vm.packPosition(graph, decl)
            if source and (not origin or source == origin) then
                origin, parameter = source, param
                positions = positions or {}
                positions[#positions+1] = { target = index, source = slot, read = node }
            end
        end
        index = index + 1
        node = ast.next[node]
    end
    if not origin or not positions or #positions < 2 then return values end
    local packs = projectVariants(vm, uri, graph, origin, parameter, positions, values)
    if not packs then return values end
    return ls.vm.mergeReturnPacks(packs)
end
