local constructor = require 'vm.constructor-check'
local integerCounter = require 'vm.integer-counter'
local accumulator = require 'vm.speculative-accumulator'
local narrowCallComparisons = require 'vm.semantic-narrow'.narrowCallComparisons

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param functionNode integer
---@return VM.Value? value
---@return boolean complete
local function evaluateNamedVariadicValue(context, uri, ast, graph, functionNode)
    local signature, complete = ls.vm.evaluateFunction(
        context.vm, uri, ast, graph, functionNode
    )
    if not complete then
        return nil, false
    end
    if not signature then
        return nil, false
    end
    local fixedCount = ls.vm.fixedParameterCount(ast, functionNode)
    ---@param member VM.Signature
    ---@return VM.Value
    local function makePack(member)
        local fixedParameters = fixedCount
        if ls.vm.hasExplicitReceiver(ast, member) and ls.vm.isMethodSignature(context.vm, member) then
            fixedParameters = fixedParameters + 1
        end
        local integer = assert(ls.vm.typeValue('integer'))
        local indexers = {}
        local variadic = member.variadic
        local variadicValue = member.variadicValue
        if variadicValue == nil then
            variadicValue = ls.vm.typeValue(member.variadicType or 'any')
        end
        for index = fixedParameters + 1, #member.parameters do
            local entry = member.parameters[index]
            if entry.variadic or entry.spread or entry.genericPack then
                variadic = true
            else
                local value = entry.value
                if value == nil and entry.type ~= 'nil' then
                    value = ls.vm.typeValue(entry.type)
                end
                if entry.optional then
                    local values = ls.vm.createUnion()
                    values:add(value)
                    values:add(nil)
                    value = values:result()
                end
                indexers[#indexers+1] = {
                    key = index - fixedParameters,
                    value = value,
                }
            end
        end
        if variadic then
            indexers[#indexers+1] = {
                key = integer,
                value = variadicValue,
            }
        end
        local pack = #indexers > 0
            and ls.vm.createMultiIndexTable(indexers)
            or ls.vm.createType('table')
        local count = math.max(0, #member.parameters - fixedParameters)
        local countValue = integer
        if not variadic then
            local minimum = count
            for index = #member.parameters, fixedParameters + 1, -1 do
                if not member.parameters[index].optional then
                    break
                end
                minimum = minimum - 1
            end
            if minimum == count then
                countValue = count
            else
                local counts = ls.vm.createUnion()
                for value = minimum, count do
                    counts:add(value)
                end
                countValue = assert(counts:result())
            end
        end
        pack.fields = {
            { name = 'n', value = countValue },
        }
        return pack
    end
    if ls.vm.isOverloadSet(signature) then
        local packs = ls.vm.createUnion()
        for _, member in ipairs(signature.signatures) do
            packs:add(makePack(member))
        end
        return packs:result(), true
    end
    return makePack(signature), true
end

--- 求值一条可达局部赋值来源。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param graph VM.Graph
---@param source integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateLocalSource(context, uri, graph, source)
    local slot = graph.declaredReturnSlots[source]
    if slot then
        return ls.vm.evaluateNode(context, uri, slot.call, slot.index)
    end
    local initializer = graph.declaredInitializers[source]
    if initializer ~= nil then
        return ls.vm.evaluateNode(context, uri, initializer or nil)
    end
    return nil, true
end

---@async
---@param vm VM
---@param uri Uri
---@param node? integer
---@param value? VM.Value
---@param declared? VM.Value
---@return boolean
---@return VM.Value?
local function matchAssignment(vm, uri, node, value, declared)
    if ls.vm.isSubtype(value, declared) then return true, value end
    if not node then return false end
    local class = constructor.assignmentClass(vm, uri, node, value)
    if class and ls.vm.isSubtype(class, declared) then return true, class end
    return false
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param graph VM.Graph
---@param sources integer[]
---@param declaration integer
---@param declared? VM.Value
---@return VM.Value?
local function narrowDefaultAssignment(context, uri, graph, sources, declaration, declared)
    if sources[1] == declaration or graph.castTargets[declaration] then
        return declared
    end
    local nonNil, hasValue, hasNil, complete = ls.vm.splitNil(declared)
    if not complete or not hasValue or not hasNil then
        return declared
    end
    local ast = assert(context.vm.files[uri])
    for _, source in ipairs(sources) do
        local assigned = graph.declaredInitializers[source]
        if source == declaration or type(assigned) ~= 'number' then
            return declared
        end
        while ast.kind[assigned] == 'paren' do
            assigned = ast.first[assigned]
        end
        if ast.kind[assigned] ~= 'binary' or ast.data[assigned] ~= 'or' then
            return declared
        end
        local left = ast.first[assigned]
        local fallback = ast.next[left]
        while ast.kind[left] == 'paren' do
            left = ast.first[left]
        end
        if graph.definitions[left] ~= declaration then
            return declared
        end
        local value, resolved = ls.vm.evaluateNode(context, uri, fallback)
        if not resolved then
            return declared
        end
        local _, valueExists, valueMayBeNil, valueComplete = ls.vm.splitNil(value)
        if not valueComplete or not valueExists or valueMayBeNil
        or not matchAssignment(context.vm, uri, fallback, value, nonNil) then
            return declared
        end
    end
    return nonNil
end

---@param value? VM.Value
---@return boolean
local function openAssignment(value)
    local kind = ls.vm.asType(value)?.type
    return kind == 'any' or kind == 'unknown'
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param graph VM.Graph
---@param sources integer[]
---@param declaration integer
---@param declared? VM.Value
---@param facts? table<integer, integer>
---@return VM.Value?
local function narrowReassignment(context, uri, graph, sources, declaration, declared, facts)
    if graph.castTargets[declaration] or graph.capturedWrites[declaration] then
        return declared
    end
    local kind = ls.vm.asType(declared)?.type
    local retained = sources[1] == declaration
    local initial
    if retained then
        local fact = facts?[declaration]
        if not fact then return declared end
        local value, matches = ls.vm.filterSourceValue(declared, fact)
        if not matches or rawequal(value, declared) then return declared end
        initial = value
    elseif not ls.vm.asUnion(declared) and kind ~= 'any' and kind ~= 'unknown' and kind ~= 'number' then
        return declared
    end
    local merged = #sources > 1 and ls.vm.createUnion() or nil
    if retained and merged then merged:add(initial) end
    for index = retained and 2 or 1, #sources do
        local source = sources[index]
        local value, complete = ls.vm.evaluateLocalSource(context, uri, graph, source)
        if not complete or value == nil and kind == 'any' then return declared end
        local union = ls.vm.asUnion(value)
        if union then
            for _, member in union:each() do
                if openAssignment(member) then return declared end
            end
        elseif openAssignment(value) then
            return declared
        end
        local node = graph.declaredInitializers[source] or graph.declaredReturnSlots[source]?.call
        local compatible
        compatible, value = matchAssignment(context.vm, uri, node, value, declared)
        if not compatible then return declared end
        local fact = facts?[source]
        if fact then
            local narrowed, matches = ls.vm.filterSourceValue(value, fact)
            if matches == nil then return declared end
            if not matches then goto continue end
            value = narrowed
        end
        if not merged then return value end
        local members = retained and ls.vm.asUnion(value)
        if members then
            for _, member in members:each() do
                if not ls.vm.isSubtype(member, initial) then merged:add(member) end
            end
        elseif not retained or not ls.vm.isSubtype(value, initial) then
            merged:add(value)
        end
        ::continue::
    end
    if not merged or merged.n == 0 then return declared end
    return merged:result()
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@param declared? VM.Value
---@return VM.Value?
local function nonNilInitializer(context, uri, node, declared)
    local ast = assert(context.vm.files[uri])
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    local kind = ast.kind[node]
    local length = kind == 'unary' and ast.data[node] == '#'
    if not length and kind ~= 'table' and kind ~= 'function' and kind ~= 'string'
    and kind ~= 'boolean' and kind ~= 'integer' and kind ~= 'float' then
        return nil
    end
    local nonNil, exists, nullable, complete = ls.vm.splitNil(declared)
    if not complete or not exists or not nullable then return nil end
    local value, ready = ls.vm.evaluateNode(context, uri, node)
    if not ready or value == nil then return nil end
    if length and ls.vm.asType(value)?.type ~= 'integer' then return nil end
    if kind == 'table' then
        if ls.vm.canAssign(context.vm, uri, node, value, nonNil) then return nonNil end
    elseif ls.vm.isSubtype(value, nonNil) then
        return nonNil
    end
    return nil
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param graph VM.Graph
---@param read integer
---@param declaration integer
---@param declared? VM.Value
---@return VM.Value?
local function narrowDeclaredLocalAtRead(context, uri, graph, read, declaration, declared)
    local comparisons = graph.flowReads[read]?.initialCallComparisons
    local sources = graph.valueReads[read]
    if ls.vm.asUnion(declared) and not graph.capturedWrites[declaration] and not graph.castTargets[declaration]
    and (not graph.reassignedLocals[declaration] or sources and #sources == 1 and sources[1] == declaration) then
        local initial = graph.declaredInitializers[declaration]
        if initial then
            local value = nonNilInitializer(context, uri, initial, declared)
            if value ~= nil then return value end
        end
    end
    if not sources or #sources == 0 then
        return declared
    end
    declared = ls.vm.confirmNilWrites(context, uri, graph, read, declaration, declared, sources)
    if not comparisons then
        local default = narrowDefaultAssignment(context, uri, graph, sources, declaration, declared)
        if graph.localWriteTargets[read] or not rawequal(default, declared) then return default end
        return narrowReassignment(context, uri, graph, sources, declaration, declared, graph.flowReads[read]?.sourceFacts)
    end
    local initial = narrowCallComparisons(context.vm, uri, graph, read, declared, comparisons)
    if rawequal(initial, declared) then
        return declared
    end
    local merged = ls.vm.createUnion()
    merged:add(initial)
    for _, source in ipairs(sources) do
        if source ~= declaration then
            local value, complete = ls.vm.evaluateLocalSource(context, uri, graph, source)
            if not complete or not ls.vm.isSubtype(value, declared) then
                return declared
            end
            merged:add(value)
        end
    end
    return merged:result()
end

--- 合并声明文件中同一函数的多个签名。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param group integer[]
---@param bindings? table<string, VM.ValuePack?>
---@return VM.OverloadSet?
---@return boolean
local function evaluateMetaOverloads(vm, uri, ast, graph, group, bindings)
    local signatures = {}
    for _, fn in ipairs(group) do
        local value, complete = ls.vm.evaluateFunction(vm, uri, ast, graph, fn, bindings)
        if not complete or not value then return nil, false end
        if ls.vm.isOverloadSet(value) then
            for _, member in ipairs(value.signatures) do
                signatures[#signatures+1] = member
            end
        else
            signatures[#signatures+1] = value
        end
    end
    return ls.vm.createOverloadSet(signatures), true
end

--- 按显式类型或形参位置取得绑定的类型。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param declared? integer
---@return VM.Value?
---@return boolean
local function bindingType(vm, uri, ast, graph, node, declared)
    if declared and ast.kind[node] ~= 'cat-entry-name' then
        return ls.vm.evaluateType(vm, uri, declared)
    end
    return ls.vm.evaluateParameter(vm, uri, ast, graph, node)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param receiver? integer
---@param expected VM.Value
---@return VM.Value
local function callbackSelf(context, uri, receiver, expected)
    if not receiver then return expected end
    local base = ls.vm.asType(ls.vm.expandAliases(expected))
    if not base?.classes then return expected end
    local value, complete = ls.vm.evaluateNode(context, uri, receiver)
    if not complete or value == nil then return expected end
    local child = ls.vm.asType(ls.vm.expandAliases(value))
    if child?.classes and ls.vm.classBase(child, base) and ls.vm.isSubtype(child, base) then
        return value
    end
    return expected
end

--- 根据绑定和读点来源求出初始值。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@param fieldKey? string
---@return VM.Value? value
---@return boolean complete
---@return boolean? skipNarrowing
local function evaluateInitializer(context, uri, nodeId, fieldKey)
    local vm = context.vm
    local ast = assert(vm.files[uri])
    local kind = ast.kind[nodeId]
    if kind == 'table' then
        return ls.vm.evaluateTable(context, uri, ast, nodeId)
    end
    if kind == 'function' then
        -- 声明签名只用词法绑定。只有缺少返回注解且可推断时才需要函数体的控制流。
        local graph = assert(vm:getBindings(uri))
        local group = graph.metaOverloads?[nodeId]
        if group then
            if group[1] ~= nodeId then return ls.vm.evaluateNode(context, uri, group[1]) end
            return evaluateMetaOverloads(vm, uri, ast, graph, group)
        end
        local signature, complete = ls.vm.evaluateFunction(vm, uri, ast, graph, nodeId)
        if complete and signature and not ls.vm.isOverloadSet(signature) then
            if signature.canInferReturns and ast.kind[graph.signatures[nodeId]] ~= 'cat-reference' then
                ls.vm.inferFunctionReturns(context, uri, ast, assert(vm:getNodeGraph(uri, nodeId)), nodeId, signature)
            end
        end
        return signature, complete
    end
    -- 调用节点本身没有词法声明，由被调函数和实参按需请求各自的流分析。
    if ls.vm.isCall(kind) then
        return ls.vm.evaluateCall(context, uri, ast, nodeId)
    end
    if kind == 'read' and not vm.graphs[uri]?.flowReady then
        local bindings = assert(vm:getBindings(uri))
        local name = ls.vm.sharedGlobalName(bindings, ast, nodeId)
        if name and not bindings.environmentBindings[nodeId] and not bindings.globalGuardNames[name]
        and not next(bindings.implicitEnvironmentWrites) and not bindings.environmentCastNames[name] then
            local value, complete = ls.vm.evaluateEnvironmentField(context, uri, nodeId, name, nil, fieldKey)
            return value, complete, true
        end
    end
    local graph = assert(vm:getNodeGraph(uri, nodeId))
    local declaration = graph.definitions[nodeId]
    local annotation = declaration and graph.declaredTypes[declaration]
    if declaration and declaration == ast.environment and graph.valueReads[nodeId] ~= nil then
        annotation = nil
    end
    local slot = declaration and graph.parameters[declaration]
    local assigned = slot and graph.valueReads[nodeId] and graph.reassignedLocals[declaration]
                 and not graph.signatures[slot.functionNode]
    local method = graph.implicitMethodReads[nodeId]
    if declaration and method then
        local receiver = graph.methodSignatures[method]
        if not graph.classTypes[declaration] and ls.vm.mayDeclareCallback(ast, graph, declaration) then
            local expected = ls.vm.contextParameter(vm, uri, ast, graph, method, 0)
            if expected ~= nil then
                expected = callbackSelf(context, uri, receiver, expected)
                return narrowDeclaredLocalAtRead(context, uri, graph, nodeId, declaration, expected), true
            end
        end
        if receiver and graph.definitions[receiver] == declaration
        and (graph.reassignedLocals[declaration] or graph.flowReads[receiver] or graph.castReads[receiver] or graph.typeReads[receiver]) then
            return ls.vm.evaluateNode(context, uri, receiver)
        end
    end
    if declaration and (annotation or slot and not assigned) then
        local declared, complete = bindingType(vm, uri, ast, graph, declaration, annotation)
        if not complete then
            return declared, complete
        end
        return narrowDeclaredLocalAtRead(context, uri, graph, nodeId, declaration, declared), true
    end
    if declaration and graph.loopVariables[declaration] then
        return ls.vm.evaluateLoopVariable(context, uri, ast, graph, declaration)
    end
    local variadicFunction = declaration and graph.namedVarargParameters[declaration]
    if variadicFunction then
        return evaluateNamedVariadicValue(context, uri, ast, graph, variadicFunction)
    end
    local sources = graph.definitions[nodeId] and graph.valueReads[nodeId]
    if sources == false then
        return ls.vm.typeValue('any'), true
    end
    if not sources and declaration and graph.implicitMethodReads[nodeId] then
        if ast.kind[declaration] == 'read' then
            local source, class = vm:getClassTypeDeclaration(uri, declaration)
            if source and class then
                return ls.vm.evaluateType(vm, source, class)
            end
            return ls.vm.evaluateNode(context, uri, declaration)
        end
        if ast.kind[declaration] == 'field' then
            return ls.vm.evaluateNode(context, uri, declaration)
        end
    end
    if sources then
        if sources[2] and declaration and not slot and not graph.assumedReads?[nodeId] then
            if integerCounter(ast, graph, declaration, sources) then
                return ls.vm.typeValue('integer'), true
            end
            if not context.diagnostic then
                local hint = accumulator(context, uri, ast, graph, declaration, sources)
                if hint then return hint, true end
            end
        end
        local members = ls.vm.createUnion()
        local sourceFacts = graph.flowReads[nodeId]?.sourceFacts
        for _, source in ipairs(sources) do
            local value, complete
            if slot and source == declaration then
                value, complete = ls.vm.evaluateParameter(vm, uri, ast, graph, source)
            else
                value, complete = ls.vm.evaluateLocalSource(context, uri, graph, source)
            end
            if not complete then
                return nil, false
            end
            local fact = sourceFacts?[source]
            if fact then
                local narrowed, matches = ls.vm.filterSourceValue(value, fact)
                if matches == nil then return nil, false end
                if not matches then goto continue end
                value = narrowed
            end
            members:add(value)
            ::continue::
        end
        if graph.assumedReads?[nodeId] then
            members:add(ls.vm.speculate(nil))
        end
        return members:result(), true
    end
    local slot = graph.returnSlots[nodeId]
    if not slot and declaration then
        slot = graph.declaredReturnSlots[declaration]
    end
    if slot then
        return ls.vm.evaluateNode(context, uri, slot.call, slot.index)
    end
    local initializer = graph.initializers[nodeId]
    if initializer == nil and declaration then
        initializer = graph.declaredInitializers[declaration]
    end
    local environment = graph.environments[nodeId]
    local implicitSources = graph.implicitEnvironmentReads[nodeId]
    if implicitSources == false then
        return nil, false
    end
    if implicitSources then
        local base, complete = ls.vm.evaluateImplicitEnvironment(context, uri, nodeId)
        if not complete then
            return nil, false
        end
        local name = ast.data[nodeId]
        if name == '_ENV' then
            return base, true
        end
        if #implicitSources == 1 and implicitSources[1] ~= 0 then
            local annotation = graph.declaredTypes[implicitSources[1]] or graph.classTypes[implicitSources[1]]
            if annotation then
                local declared, resolved = ls.vm.evaluateType(vm, uri, annotation)
                if resolved then
                    local value, fieldComplete, status = ls.vm.evaluateTypeField(vm, declared, name, uri)
                    if status == 'found' then
                        return value, fieldComplete
                    end
                end
            end
        end
        if ls.vm.asUnion(base) then
            local values = ls.vm.createUnion()
            for _, source in ipairs(implicitSources) do
                local member, complete
                if source == 0 then
                    member, complete = vm.environment, true
                else
                    local slot = graph.declaredReturnSlots[source]
                    local initializer = graph.declaredInitializers[source]
                    if slot then
                        member, complete = ls.vm.evaluateNode(context, uri, slot.call, slot.index)
                    elseif initializer then
                        member, complete = ls.vm.evaluateNode(context, uri, initializer)
                    else
                        member, complete = nil, true
                    end
                end
                if not complete or type(member) ~= 'table' then
                    return nil, false
                end
                local value, resolved
                local annotation = source ~= 0 and (graph.declaredTypes[source] or graph.classTypes[source])
                if annotation then
                    local declared
                    declared, resolved = ls.vm.evaluateType(vm, uri, annotation)
                    if resolved then
                        local status
                        value, resolved, status = ls.vm.evaluateTypeField(vm, declared, name, uri)
                        if status ~= 'found' then
                            resolved = nil
                        end
                    end
                end
                if resolved == nil then
                    if member == vm.environment then
                        value, resolved = ls.vm.evaluateEnvironmentField(context, uri, nodeId, name, nil, fieldKey)
                        if resolved then
                            value, resolved = ls.vm.applyEnvironmentCasts(context, uri, ast, nodeId, value)
                        end
                    elseif getmetatable(member) == nil then
                        value, resolved = ls.vm.evaluateEnvironmentMember(context, uri, ast, nodeId, member)
                    else
                        return nil, false
                    end
                end
                if not resolved then
                    return nil, false
                end
                values:add(value)
            end
            return values:result(), true
        end
        if base == vm.environment then
            local value, resolved = ls.vm.evaluateEnvironmentField(context, uri, nodeId, name, nil, fieldKey)
            if not resolved then
                return nil, false
            end
            return ls.vm.applyEnvironmentCasts(context, uri, ast, nodeId, value)
        end
        if type(base) == 'table' then
            local value, resolved = ls.vm.evaluateEnvironmentMember(context, uri, ast, nodeId, base)
            return value, resolved
        end
        return nil, false
    end
    if environment == true then
        local name = ast.data[nodeId]
        if name == '_ENV' then
            return vm.environment, true
        end
        local value, complete = ls.vm.evaluateEnvironmentField(context, uri, nodeId, name, nil, fieldKey)
        if not complete then
            return nil, false
        end
        return ls.vm.applyEnvironmentCasts(context, uri, ast, nodeId, value)
    end
    if environment == false then
        return nil, false
    end
    if type(environment) == 'number' then
        local base, complete
        local sources = graph.environmentBindings[nodeId] and graph.valueReads[nodeId]
        if sources == false then
            return nil, false
        elseif sources then
            local members = ls.vm.createUnion()
            for _, source in ipairs(sources) do
                local initializer = graph.declaredInitializers[source]
                if type(initializer) ~= 'number' then
                    return nil, false
                end
                local value, resolved = ls.vm.evaluateNode(context, uri, initializer)
                if not resolved then
                    return nil, false
                end
                members:add(value)
            end
            base, complete = members:result(), true
        else
            base, complete = ls.vm.evaluateNode(context, uri, environment)
        end
        local name = ast.data[nodeId]
        if name == '_ENV' then
            return base, complete
        end
        if not complete or type(base) ~= 'table' then
            return nil, false
        end
        local environments = ls.vm.asUnion(base)
        if environments then
            local values = ls.vm.createUnion()
            for _, member in environments:each() do
                if type(member) ~= 'table' then
                    return nil, false
                end
                if member == vm.environment then
                    local value, resolved = ls.vm.evaluateEnvironmentField(context, uri, nodeId, name, nil, fieldKey)
                    if not resolved then
                        return nil, false
                    end
                    values:add(value)
                elseif getmetatable(member) == nil then
                    local value, resolved = ls.vm.evaluateEnvironmentMember(context, uri, ast, nodeId, member)
                    if not resolved then
                        return nil, false
                    end
                    values:add(value)
                else
                    return nil, false
                end
            end
            return values:result(), true
        end
        if base == vm.environment then
            local value, resolved = ls.vm.evaluateEnvironmentField(context, uri, nodeId, name, nil, fieldKey)
            if not resolved then
                return nil, false
            end
            return ls.vm.applyEnvironmentCasts(context, uri, ast, nodeId, value)
        end
        local binding = graph.environmentBindings[nodeId]
        local annotation = binding and graph.declaredTypes[binding]
        if annotation then
            local declared, resolved
            if binding == ast.environment then
                declared, resolved = base, complete
            else
                declared, resolved = ls.vm.evaluateType(vm, uri, annotation)
            end
            if resolved then
                local value, fieldComplete, status = ls.vm.evaluateTypeField(vm, declared, name, uri)
                if status == 'found' then
                    return value, fieldComplete
                end
            end
        end
        local value, resolved = ls.vm.evaluateEnvironmentMember(context, uri, ast, nodeId, base)
        return value, resolved
    end
    if initializer == false then
        return nil, false
    end
    if not initializer then
        return nil, true
    end
    return ls.vm.evaluateNode(context, uri, initializer)
end

local function arrayBase(value)
    if getmetatable(value) == nil then return value end
    local union = ls.vm.asUnion(value)
    if not union then return nil end
    local base
    for _, member in union:each() do
        if type(member) ~= 'table' or getmetatable(member) ~= nil then return nil end
        if not base or not next(base) then
            base = member
        elseif next(member) and base ~= member then
            return nil
        end
    end
    return base
end

--- 求取已有写入的表记录及其元素类型。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@param fieldKey? string
---@return VM.Value?
---@return boolean
---@return boolean?
local function evaluateWrittenRecord(context, uri, nodeId, fieldKey)
    local value, complete, skip = evaluateInitializer(context, uri, nodeId, fieldKey)
    local vm = context.vm
    local graph = vm.graphs[uri]
    if complete and not skip and type(value) == 'table'
    and graph?.arrayPlans?[graph?.definitions[nodeId] or nodeId] then
        local base = arrayBase(value)
        if base then
            local array = ls.vm.arrayAtRead(context, uri, graph, nodeId, base)
            if array then return array, true end
        end
    end
    if complete and not skip and graph and type(value) == 'table' then
        local record = ls.vm.asType(value)
        if record and (graph.callWrites and graph.fieldReadWrites[nodeId]
        or graph.fieldWrites[1] and (record.aliases and record.arguments or record.original and record.fallback)) then
            return ls.vm.recordAfterCallWrites(context, uri, assert(vm.files[uri]), graph, nodeId, record)
        end
        local union = graph.fieldWrites[1] and ls.vm.asUnion(value)
        if union then
            local updated
            for i, member in union:each() do
                local branch = ls.vm.asType(member)
                if branch?.aliases and branch.arguments then
                    local current, ready = ls.vm.recordAfterCallWrites(context, uri, assert(vm.files[uri]), graph, nodeId, branch)
                    if not ready then return nil, false end
                    if current ~= branch and not updated then
                        updated = ls.vm.createUnion()
                        for j = 1, i - 1 do updated:add(union[j]) end
                    end
                    member = current
                end
                if updated then updated:add(member) end
            end
            if updated then return updated:result(), true end
        end
    end
    return value, complete, skip
end

return {
    evaluateMetaOverloads = evaluateMetaOverloads,
    bindingType = bindingType,
    evaluateInitializer = evaluateInitializer,
    evaluateWrittenRecord = evaluateWrittenRecord,
}
