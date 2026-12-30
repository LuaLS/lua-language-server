local declarationIndex = require 'vm.declarations'
local valueCache = require 'vm.value-cache'
local indexMetaOverloads = require 'vm.meta-overload'
local mergeVisibility = require 'parser.visibility'
local guide = require 'parser.guide'
local snapshots = require 'parser.shared-snapshot'
local classInitializer = require 'vm.class-initializer'
local globalPreference = require 'vm.global-preference'
local fieldKeys = require 'vm.field-key'
local globalAlias = require 'vm.global-alias'
local metaMember = require 'vm.meta-member'
local returnedTable = require 'vm.returned-table'

local declaredTypeKinds = {
    ['cat-name'] = true,
    ['cat-generic'] = true,
    ['cat-call'] = true,
    ['cat-integer'] = true,
    ['cat-string'] = true,
    ['cat-boolean'] = true,
    ['cat-paren'] = true,
    ['cat-reference'] = true,
    ['cat-described'] = true,
    ['cat-union'] = true,
    ['cat-intersection'] = true,
    ['cat-subtract'] = true,
    ['cat-array'] = true,
    ['cat-index'] = true,
    ['cat-tuple'] = true,
    ['cat-optional'] = true,
    ['cat-maybe'] = true,
    ['cat-function'] = true,
}

local MAX_ACTIVE_LOCALS = 200

---@alias VM.GlobalFieldWrite { target: integer, name: string, aliases?: table<string, VM.GlobalAlias>, path: (string|number|boolean)[], finish: integer, initializer: integer|boolean, returnIndex?: integer }
---@alias VM.GlobalWrite { initializer: integer|boolean, finish: integer, returnIndex?: integer, conditional?: boolean, flowWrite?: VM.FieldWrite }
---@alias VM.NarrowArgument { truthy?: true, types?: integer[] }
---@alias VM.FieldWrite { confirmedAt?: integer, receiver?: integer, receiverSite?: integer, effect?: VM.WriteEffect, keyNode?: integer, target: integer, finish: integer, initializer: integer|boolean, returnIndex?: integer, scope: integer, conditional?: boolean, loop?: integer, castActions?: VM.FlowCastAction[], methodVisibility?: LuaParser.Visibility, declaredType?: integer, opaqueTable?: true }

---@class VM.Graph
---@field fieldWriteRoots table<string, true>
---@field flowReady boolean
---@field inheritedFlows? table<integer, true>
---@field sharedClasses? table<integer, integer>
---@field classInitializerFields? table<integer, table<VM.FlowKey, integer>?>
---@field initializers table<integer, integer|false|nil>
---@field definitions table<integer, integer?>
---@field receiverAliases table<integer, integer>
---@field implicitMethodReceiver? integer
---@field implicitMethodOwner? integer
---@field implicitMethodReads table<integer, integer> 隐式接收者读点所属的冒号方法
---@field indexReceivers table<integer, true>
---@field declaredTypes table<integer, integer?>
---@field classTypes table<integer, integer>
---@field forwardClassWrites? table<integer, integer>
---@field tableClassBindings table<integer, integer>
---@field parameters table<integer, { functionNode: integer, index: integer, typeNode?: integer, invoked?: true, grouped?: true }>
---@field loopVariables table<integer, { index: integer, iterator?: integer, numericControls?: integer }>
---@field declaredInitializers table<integer, integer|false|nil>
---@field constantLocals table<integer, true>
---@field flowReads table<integer, VM.FlowRead?>
---@field assumedInitializations? table<integer, true>
---@field assumedReads? table<integer, true>
---@field valueReads table<integer, integer[]|false?>
---@field typeReads table<integer, integer[]?>
---@field castReads table<integer, VM.FlowCastSequence[]?>
---@field castTargets table<integer, true?>
---@field environmentCastNames table<string, true?>
---@field globalGuardNames table<string, true?>
---@field capturedWrites table<integer, true?>
---@field capturedWriters? table<integer, VM.CapturedWrites>
---@field reassignedLocals table<integer, true?>
---@field localWriteTargets table<integer, true>
---@field outerLocals? table<string, integer|false>
---@field localOwners table<integer, integer>
---@field readOwners table<integer, integer>
---@field methodOwners table<integer, integer>
---@field functionParents table<integer, integer>
---@field functionOwner integer
---@field crossFunctionWriteSources? table<integer, integer[]>
---@field localTypes? table<string, integer[]?>
---@field environments table<integer, integer|boolean|nil>
---@field environmentBindings table<integer, integer?>
---@field signatures table<integer, integer>
---@field safeCallTargets? table<integer, integer> # 连续可选链中被调表达式对应的调用节点
---@field callbackContexts table<integer, VM.CallbackContext>
---@field functionTags table<integer, integer[]?>
---@field noReturnSignatures table<integer, true?>
---@field narrowSignatures table<integer, table<integer, VM.NarrowArgument>?>
---@field returnSlots table<integer, { call: integer, index: integer }>
---@field declaredReturnSlots table<integer, { call: integer, index: integer }>
---@field fieldWrites VM.FieldWrite[]
---@field fieldWritesByNode table<integer, VM.FieldWrite>
---@field fieldReadWrites table<integer, VM.FlowReadWrite[]>
---@field rootFieldCallWrites? VM.FieldWrite[]
---@field deferredRootFieldWrites? table<integer, VM.FieldWrite>
---@field returnFlows table<integer, VM.ReturnFlow?>
---@field functionNames table<integer, string?>
---@field methodSignatures table<integer|string, integer> # 方法声明节点及名称到接收者表达式
---@field functionDeclarations table<integer, integer[]>
---@field varargs table<integer, integer?>
---@field varargParameters table<integer, integer?>
---@field namedVarargParameters table<integer, integer?>
---@field varargTypeSources table<integer, integer?>
---@field implicitEnvironment? integer|false
---@field implicitEnvironmentReads table<integer, integer[]|false?>
---@field implicitEnvironmentWrites table<integer, true?>
---@field globalWrites table<integer, VM.GlobalWrite>
---@field globalFieldWrites VM.GlobalFieldWrite[]
---@field globalFieldWritesByNode table<integer, VM.GlobalFieldWrite>
---@field flowCheckpoint? fun()
---@field bindingDiagnostics { code: string, node: integer, relatedNode?: integer }[]
---@field labelTargets? table<integer, integer>
---@field collectBindingDiagnostics fun(self: VM.Graph, ast: LuaParser.Ast)
local Graph = Class 'VM.Graph'

---@class VM
---@field graphs table<Uri, VM.Graph?>
local VM = Class 'VM'

local firstLocalName = declarationIndex.firstLocalName
local annotationName = declarationIndex.annotationName
local isFieldTarget = declarationIndex.isFieldTarget
local environmentName = declarationIndex.environmentName
local environmentRoot = declarationIndex.environmentRoot

---@param ast LuaParser.Ast
---@param nodeId integer
---@return string?
local function declarationName(ast, nodeId)
    local kind = ast.kind[nodeId]
    if kind == 'read' or kind == 'name' then
        return ast.data[nodeId]
    end
    if kind == 'field' or kind == 'method' or kind == 'safe-field' or kind == 'safe-method' then
        local receiver = ast.first[nodeId]
        local nameNode = receiver and ast.next[receiver]
        local prefix = receiver and declarationName(ast, receiver)
        if not prefix or not nameNode then
            return nil
        end
        local separator = (kind == 'method' or kind == 'safe-method') and ':' or '.'
        return prefix .. separator .. tostring(ast.data[nameNode])
    end
    return nil
end

--- 判断两条静态字段路径的键是否逐项相同。
---@param left (string|number|boolean)[]
---@param right (string|number|boolean)[]
---@return boolean
local function fieldPathsEqual(left, right)
    if #left ~= #right then
        return false
    end
    for index = 1, #left do
        if left[index] ~= right[index] then
            return false
        end
    end
    return true
end

ls.vm.fieldPathRoot = environmentRoot
ls.vm.fieldPathsEqual = fieldPathsEqual

---@param ast LuaParser.Ast
---@param nodeId integer
---@return integer
local function fieldNameNode(ast, nodeId)
    local kind = ast.kind[nodeId]
    if kind == 'field' or kind == 'safe-field'
    or kind == 'method' or kind == 'safe-method' or kind == 'index' then
        local receiver = ast.first[nodeId]
        local name = receiver and ast.next[receiver]
        if name then
            return name
        end
    end
    return nodeId
end

---@param ast LuaParser.Ast
---@param tableNode integer
---@param path (string|number|boolean)[]
---@param unique? boolean
---@return integer? nodeId
---@return integer? value
local function findTableField(ast, tableNode, path, unique)
    local target, value
    for pathIndex, key in ipairs(path) do
        local field = ast.first[tableNode]
        local itemIndex = 0
        value = nil
        while field do
            local kind = ast.kind[field]
            local fieldKey
            local fieldValue
            if kind == 'table-name' then
                fieldKey = ast.data[field]
                fieldValue = ast.first[field]
            elseif kind == 'table-index' then
                local keyNode = ast.first[field]
                local keyKind = ast.kind[keyNode]
                if keyKind == 'string' or keyKind == 'integer'
                or keyKind == 'float' or keyKind == 'boolean' then
                    fieldKey = ast.data[keyNode]
                end
                fieldValue = keyNode and ast.next[keyNode]
            elseif kind == 'table-item' then
                itemIndex = itemIndex + 1
                fieldKey = itemIndex
                fieldValue = ast.first[field]
            end
            if fieldKey == key then
                if unique and value then
                    return nil
                end
                target = kind == 'table-index' and ast.first[field] or field
                value = fieldValue
                if not unique then
                    break
                end
            end
            field = ast.next[field]
        end
        if not value then
            return nil
        end
        if pathIndex < #path then
            if ast.kind[value] ~= 'table' then
                return nil
            end
            tableNode = value
        end
    end
    return target, value
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param nodeId integer?
---@param slotIndex integer?
---@param seen table<integer, true>
---@param results integer[]
---@param fieldRoots integer[]
local function collectTableInitializers(ast, graph, nodeId, slotIndex, seen, results, fieldRoots)
    if not nodeId or seen[nodeId] then
        return
    end
    seen[nodeId] = true
    local kind = ast.kind[nodeId]
    if kind == 'table' then
        results[#results+1] = nodeId
        return
    end
    if kind == 'paren' then
        collectTableInitializers(ast, graph, ast.first[nodeId], slotIndex, seen, results, fieldRoots)
        return
    end
    if kind == 'read' then
        fieldRoots[#fieldRoots+1] = nodeId
        local declaration = graph.definitions[nodeId]
        local slot = graph.returnSlots[nodeId]
            or graph.declaredReturnSlots[nodeId]
            or declaration and graph.declaredReturnSlots[declaration]
        if slot then
            collectTableInitializers(ast, graph, slot.call, slot.index, seen, results, fieldRoots)
            return
        end
        local sources = graph.valueReads[nodeId]
        if sources == false then
            return
        end
        if sources then
            for _, source in ipairs(sources) do
                local sourceSlot = graph.returnSlots[source] or graph.declaredReturnSlots[source]
                local initializer = graph.declaredInitializers[source]
                    or graph.initializers[source]
                if sourceSlot then
                    collectTableInitializers(ast, graph, sourceSlot.call, sourceSlot.index, seen, results, fieldRoots)
                elseif type(initializer) == 'number' then
                    collectTableInitializers(ast, graph, initializer, nil, seen, results, fieldRoots)
                end
            end
            return
        end
        local initializer = graph.initializers[nodeId]
            or declaration and (graph.initializers[declaration] or graph.declaredInitializers[declaration])
        if type(initializer) == 'number' then
            collectTableInitializers(ast, graph, initializer, nil, seen, results, fieldRoots)
        end
        return
    end
    if not ls.vm.isCall(kind) then
        return
    end
    local callee = ast.first[nodeId]
    while ast.kind[callee] == 'paren' do
        callee = ast.first[callee]
    end
    local functionNode
    if ast.kind[callee] == 'function' then
        functionNode = callee
    elseif ast.kind[callee] == 'read' then
        local declaration = graph.definitions[callee]
        functionNode = graph.initializers[callee]
            or declaration and (graph.initializers[declaration] or graph.declaredInitializers[declaration])
    end
    local flow = functionNode and graph.returnFlows[functionNode]
    if not flow then
        return
    end
    for _, statement in ipairs(flow.returns) do
        local child = ast.first[statement]
        local index = 1
        while child do
            local following = ast.next[child]
            if child == following then
                break
            end
            if following == nil and (ls.vm.isCall(ast.kind[child]) or ast.kind[child] == 'varargs') then
                collectTableInitializers(ast, graph, child, math.max(1, (slotIndex or 1) - index + 1), seen, results, fieldRoots)
                break
            end
            if index == (slotIndex or 1) then
                collectTableInitializers(ast, graph, child, nil, seen, results, fieldRoots)
                break
            end
            index = index + 1
            child = following
        end
    end
end

--- 收集快照对跨文件声明索引的贡献。
---@param ast LuaParser.Ast
---@param matchName? VM.MemberMatcher
---@return table<string, integer[]>
---@return VM.MemberPermissions?
function VM:collectDeclarations(ast, matchName)
    return declarationIndex.collect(ast, matchName)
end

local bindBlock

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param noReturn? true
---@param narrowNames? table<string, VM.NarrowArgument>
local function bindSignatureBehavior(ast, graph, node, noReturn, narrowNames)
    local annotation = graph.signatures[node]
    if noReturn and annotation and not ls.vm.hasOverloads(ast, annotation) then
        graph.noReturnSignatures[node] = true
    end
    if not narrowNames then
        return
    end
    local positions = {}
    local parameter = ast.first[ast.first[node]]
    local index = 1
    while ast.kind[parameter] == 'param' do
        local name = ast.data[parameter]
        if narrowNames[name] then
            positions[name] = index
        end
        parameter = ast.next[parameter]
        index = index + 1
    end
    local arguments = {}
    for name, position in pairs(positions) do
        arguments[position] = narrowNames[name]
    end
    if next(arguments) then
        graph.narrowSignatures[node] = arguments
    end
end

---@param ast LuaParser.Ast
---@param names table<string, VM.NarrowArgument>
---@param annotation integer
local function bindNarrowAnnotation(ast, names, annotation)
    local nameNode = ast.first[annotation]
    if ast.kind[nameNode] ~= 'cat-entry-name' then
        return
    end
    local name = ast.data[nameNode]
    local typeNode = ast.next[nameNode]
    local kind = ast.kind[typeNode]
    local entry = names[name] or {}
    if not kind or kind == 'cat-tail' then
        entry.truthy = true
    elseif kind == 'cat-name' then
        local types = entry.types or {}
        types[#types+1] = typeNode
        entry.types = types
    else
        return
    end
    names[name] = entry
end

---@param parent table<string, integer|false>
---@return table<string, integer|false>
local function extendLocals(parent)
    return setmetatable({}, { __index = parent })
end

---@param graph VM.Graph
---@param localCounter { reported?: true }
---@param nodeId integer
---@param localCount integer
---@return integer
local function addLocalBinding(graph, localCounter, nodeId, localCount)
    localCount = localCount + 1
    graph.localOwners[nodeId] = graph.functionOwner
    if localCount > MAX_ACTIVE_LOCALS and not localCounter.reported then
        localCounter.reported = true
        graph.bindingDiagnostics[#graph.bindingDiagnostics+1] = {
            code = 'LOCAL_LIMIT',
            node = nodeId,
        }
    end
    return localCount
end

---@param ast LuaParser.Ast
---@param nodeId integer
---@param locals table<string, integer|false>
---@param graph VM.Graph
---@param implicitSelf integer?
local function bindFunction(ast, nodeId, locals, graph, implicitSelf)
    local parameters = ast.first[nodeId]
    local body = parameters and ast.next[parameters]
    if not body then
        return
    end

    local functionLocals = extendLocals(locals)
    local localCounter = {}
    local localCount = 0
    local bindings = New 'VM.Graph' (ast, graph)
    graph.functionParents[nodeId] = graph.functionOwner
    bindings.functionOwner = nodeId
    if implicitSelf then
        functionLocals.self = implicitSelf
        bindings.implicitMethodReceiver = implicitSelf
        bindings.implicitMethodOwner = nodeId
    end
    local parameterTypes = {}
    local receiverName
    local varargType
    local signature = graph.signatures[nodeId]
    local signatureGroup = signature and ast.annotationGroups[signature]
    local annotation = signature
    while signatureGroup and annotation
    and ast.annotationGroups[annotation] == signatureGroup do
        if ast.kind[annotation] == 'cat-param' then
            local entry = ast.first[annotation]
            while entry do
                local nameNode = ast.first[entry]
                local typeNode = nameNode and ast.next[nameNode]
                if  nameNode
                and ast.kind[nameNode] == 'cat-entry-name'
                and typeNode then
                    local name = ast.data[nameNode]
                    if name == '...' then
                        varargType = typeNode
                    else
                        parameterTypes[name] = typeNode
                        if name == 'self' then
                            receiverName = nameNode
                        end
                    end
                end
                entry = ast.next[entry]
            end
        elseif ast.kind[annotation] == 'cat-vararg' then
            varargType = ast.first[annotation]
        end
        annotation = ast.next[annotation]
    end
    if ast.argumentSignatures then
        local entries, rest = ls.vm.argumentParameterEntries(ast, nodeId, signature)
        if entries then
            for name, entry in pairs(entries) do
                parameterTypes[name] = ast.next[ast.first[entry]]
            end
            varargType = rest or parameterTypes['...'] or varargType
        end
    end
    bindings.varargTypeSources[nodeId] = varargType
    local parameter = ast.first[parameters]
    local parameterIndex = 0
    while parameter do
        local name = ast.kind[parameter] == 'param' and parameter or ast.first[parameter]
        if ast.kind[parameter] == 'vararg-param' then
            bindings.varargParameters[parameter] = nodeId
            if name then
                bindings.namedVarargParameters[name] = nodeId
            end
        end
        if name then
            functionLocals[ast.data[name]] = name
            localCount = addLocalBinding(bindings, localCounter, name, localCount)
            if ast.kind[parameter] == 'param' then
                if implicitSelf and parameterIndex == 0 and ast.data[name] == 'self' then
                    bindings.receiverAliases[name] = implicitSelf
                end
                parameterIndex = parameterIndex + 1
                bindings.parameters[name] = {
                    functionNode = nodeId,
                    grouped = ast.kind[signature] == 'cat-function' or nil,
                    index = parameterIndex,
                    typeNode = parameterTypes[ast.data[name]],
                }
            end
        end
        parameter = ast.next[parameter]
    end
    if implicitSelf and functionLocals.self == implicitSelf and receiverName then
        functionLocals.self = receiverName
        bindings.localOwners[receiverName] = nodeId
        bindings.declaredTypes[receiverName] = parameterTypes.self
    end
    bindings.outerLocals = locals
    bindings.fieldScopeParents[nodeId] = graph.fieldWriteScope
    bindings.fieldWriteScope = nodeId
    bindings.fieldWriteConditional = nil
    bindings.fieldWriteLoop = nil
    bindBlock(ast, body, functionLocals, bindings, localCount, localCounter)
end

---@param locals table<string, integer|false>
---@param graph VM.Graph
---@return integer|boolean
local function bindEnvironment(locals, graph)
    local environment = locals._ENV
    if environment then
        if graph.localOwners[environment] ~= graph.functionOwner and graph.declaredTypes[environment] then
            return graph.declaredInitializers[environment] or false
        end
        return graph.initializers[environment] or false
    end
    if graph.implicitEnvironment ~= nil then
        return graph.implicitEnvironment
    end
    return true
end

---@type fun(ast: LuaParser.Ast, nodeId: integer, locals: table<string, integer|false>, graph: VM.Graph, conditional?: boolean)
local bindCast

local function isSignatureAnnotation(kind)
    return kind == 'cat-param' or kind == 'cat-return' or kind == 'cat-overload' or kind == 'cat-generic'
        or kind == 'cat-vararg' or kind == 'cat-async' or kind == 'cat-nodiscard'
        or kind == 'cat-declareclass' or kind == 'cat-reads' or kind == 'cat-writes'
end

---@param ast LuaParser.Ast
---@param nodeId? integer
---@param graph? VM.Graph
---@param locals? table<string, integer|false>
---@return integer?
local function functionLiteral(ast, nodeId, graph, locals)
    local wrapped = false
    while nodeId do
        local kind = ast.kind[nodeId]
        if kind == 'function' then
            if wrapped and ast.argumentReturns[nodeId] then return nil end
            return nodeId
        elseif kind == 'paren' then
            nodeId = ast.first[nodeId]
        elseif kind == 'call' and graph and locals then
            wrapped = true
            nodeId = ls.vm.wrappedFunctionArgument(ast, graph, locals, nodeId)
        else
            return nil
        end
    end
end

---@param ast LuaParser.Ast
---@param annotation? integer
---@return integer?
local function signatureReference(ast, annotation)
    while ast.kind[annotation] == 'cat-paren' or ast.kind[annotation] == 'cat-described' do
        annotation = ast.first[annotation]
    end
    if ast.kind[annotation] == 'cat-reference' then
        return annotation
    end
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param value? integer
---@param annotation? integer
local function bindSignatureReferences(ast, graph, value, annotation)
    while value and annotation do
        local reference = signatureReference(ast, annotation)
        local fn = reference and functionLiteral(ast, value)
        if fn then
            graph.signatures[fn] = reference
        end
        value = ast.next[value]
        annotation = ast.next[annotation]
    end
end

---@param ast LuaParser.Ast
---@param nodeId? integer
---@param locals table<string, integer|false>
---@param graph VM.Graph
---@param implicitSelf integer?
---@param guard? boolean
local function bindExpression(ast, nodeId, locals, graph, implicitSelf, guard)
    while ast.kind[nodeId] == 'paren' or ast.kind[nodeId] == 'unary' do
        nodeId = ast.first[nodeId]
    end
    if not nodeId then
        return
    end
    if ast.kind[nodeId] == 'function' then
        graph.signatures[nodeId] = graph.signatures[nodeId] or ast.argumentSignatures?[nodeId] or ast.argumentReturns[nodeId]
        bindFunction(ast, nodeId, locals, graph, implicitSelf)
        return
    end
    if ast.kind[nodeId] == 'read' then
        graph.readOwners[nodeId] = graph.functionOwner
        local name = ast.data[nodeId]
        local declaration = locals[name]
        if declaration then
            graph.definitions[nodeId] = declaration
            if name == 'self' and graph.implicitMethodReceiver == declaration then
                graph.implicitMethodReads[nodeId] = graph.implicitMethodOwner
            end
            local declaredInitializer = name ~= '_ENV' and graph.declaredInitializers[declaration]
            local declaredSlot = name ~= '_ENV' and graph.declaredReturnSlots[declaration]
            if declaredInitializer or declaredSlot then
                graph.initializers[nodeId] = declaredInitializer or nil
                graph.returnSlots[nodeId] = declaredSlot or nil
            else
                graph.initializers[nodeId] = graph.initializers[declaration]
                graph.returnSlots[nodeId] = graph.returnSlots[declaration]
            end
        else
            graph.definitions[nodeId] = nil
            graph.environments[nodeId] = bindEnvironment(locals, graph)
            graph.environmentBindings[nodeId] = locals._ENV or nil
            if guard and graph.environments[nodeId] == true and name ~= '_ENV' then
                graph.globalGuardNames[name] = true
            end
        end
        return
    end
    if ast.kind[nodeId] == 'varargs' then
        graph.varargs[nodeId] = graph.fieldWriteScope
        return
    end
    if ls.vm.isCall(ast.kind[nodeId]) then
        local callee = ast.first[nodeId]
        if ls.vm.hasSafeChain(ast, nodeId) then
            graph.safeCallTargets = graph.safeCallTargets or {}
            graph.safeCallTargets[callee] = nodeId
        end
        while ast.kind[callee] == 'paren' do
            callee = ast.first[callee]
        end
        if ast.kind[callee] == 'read' then
            local parameter = graph.parameters[locals[ast.data[callee]]]
            if parameter and parameter.functionNode == graph.functionOwner then
                parameter.invoked = true
            end
        end
    end
    local kind = ast.kind[nodeId]
    if kind == 'table-name' or kind == 'table-index' then
        local key = kind == 'table-name' and nodeId or ast.first[nodeId]
        if ast.data[key] == '__index' and (kind == 'table-name' or ast.kind[key] == 'string') then
            local value = kind == 'table-name' and ast.first[nodeId] or ast.next[key]
            while ast.kind[value] == 'paren' do value = ast.first[value] end
            local declaration = ast.kind[value] == 'read' and locals[ast.data[value]]
            if declaration then graph.indexReceivers[declaration] = true end
        end
    end
    local annotations = ast.tableFieldAnnotations[nodeId]
    if annotations then
        local value = ast.first[nodeId]
        if ast.kind[nodeId] == 'table-index' then value = ast.next[value] end
        local fn = functionLiteral(ast, value, graph, locals)
        for _, annotation in ipairs(annotations) do
            if fn and ast.kind[annotation] == 'cat-type' then
                local declared = ast.first[annotation]
                if ast.kind[declared] == 'cat-function' or signatureReference(ast, declared) then
                    graph.signatures[fn] = declared
                end
            elseif fn and isSignatureAnnotation(ast.kind[annotation]) then
                graph.signatures[fn] = annotations[1]
            elseif fn and ast.kind[annotation] == 'cat-tag' and ast.data[annotation] then
                local list = graph.functionTags[fn] or {}
                list[#list+1] = annotation
                graph.functionTags[fn] = list
            elseif ast.kind[annotation] == 'class' then
                graph.classTypes[nodeId] = annotation
            end
        end
    end
    if kind == 'field' or kind == 'method' or kind == 'safe-field' or kind == 'safe-method'
    or kind == 'table' and graph.fieldWriteScope ~= ast.root then
        graph.fieldReadScopes[nodeId] = graph.fieldWriteScope
    end
    local child = ast.first[nodeId]
    while child do
        if ast.kind[child] == 'cat-cast' then
            bindCast(ast, child, locals, graph, true)
        else
            bindExpression(ast, child, locals, graph, nil, kind == 'binary' or kind == 'ternary'
                or kind == 'safe-field' or kind == 'safe-method' or kind == 'safe-call')
        end
        child = ast.next[child]
    end
end

function bindCast(ast, nodeId, locals, graph, conditional)
    local target = ast.first[nodeId]
    local child = target
    while child do
        bindExpression(ast, child, locals, graph)
        child = ast.next[child]
    end
    local declaration = graph.definitions[target]
    if declaration then
        graph.castTargets[declaration] = true
    elseif target and (ast.kind[target] == 'field'
        or ast.kind[target] == 'read' and ast.data[target] ~= '_ENV') then
        -- 字段的接收者可能是 _ENV 的别名，按末级名称保守记录。
        local key = ast.kind[target] == 'field' and ast.next[ast.first[target]] or target
        local name = ast.data[key]
        if type(name) == 'string' then
            graph.environmentCastNames[name] = true
        end
        local write = {
            target = target,
            finish = select(2, guide.getRange(ast, nodeId)),
            initializer = true,
            scope = assert(graph.fieldWriteScope),
            conditional = conditional or graph.fieldWriteConditional,
            loop = graph.fieldWriteLoop,
        }
        graph.fieldWrites[#graph.fieldWrites+1] = write
        graph.fieldWritesByNode[target] = write
    end
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
local function bindWrittenReceivers(ast, graph)
    if not next(graph.implicitMethodReads) then return end
    local written
    for target in pairs(graph.localWriteTargets) do
        if graph.implicitMethodReads[target] then
            written = true
            break
        end
    end
    if not written then return end
    for read, owner in pairs(graph.implicitMethodReads) do
        local receiver = graph.methodSignatures[owner]
        local binding = receiver and ast.next[receiver]
        if binding and graph.reassignedLocals[binding] and not graph.localWriteTargets[read] then
            graph.definitions[read] = binding
            graph.initializers[read] = receiver
            graph.returnSlots[read] = nil
        end
    end
end

---@param graph VM.Graph
---@param target integer
---@param finish integer
---@param initializer integer|boolean
---@param returnIndex? integer
---@param declaredType? integer
local function recordFieldWrite(graph, target, finish, initializer, returnIndex, declaredType)
    local write = {
        target = target,
        finish = finish,
        initializer = initializer,
        returnIndex = returnIndex,
        scope = assert(graph.fieldWriteScope),
        conditional = graph.fieldWriteConditional,
        loop = graph.fieldWriteLoop,
        declaredType = declaredType,
    }
    graph.fieldWrites[#graph.fieldWrites+1] = write
    graph.fieldWritesByNode[target] = write
end

---@param ast LuaParser.Ast
---@param statement integer
---@param locals table<string, integer|false>
---@param graph VM.Graph
---@param declaredType? integer
local function bindAssignment(ast, statement, locals, graph, declaredType)
    local first = ast.first[statement]
    local operator = ast.kind[first] == 'assignment-operator' and first or nil
    if operator then first = ast.next[operator] end
    local count = ast.data[statement]
    local target = first
    for _ = 1, count do
        bindExpression(ast, target, locals, graph)
        target = ast.next[target]
    end
    local value = target
    local current = value
    if declaredType then
        bindSignatureReferences(ast, graph, value, declaredType)
    end
    target = first
    for _ = 1, count do
        local implicitSelf
        if  current
        and ast.kind[current] == 'function'
        and ast.kind[target] == 'field' then
            local parameters = ast.first[current]
            local firstParameter = parameters and ast.first[parameters]
            if  firstParameter
            and ast.kind[firstParameter] == 'param'
            and ast.data[firstParameter] == 'self' then
                implicitSelf = ast.first[target]
            end
        end
        bindExpression(ast, current, locals, graph, implicitSelf)
        current = current and ast.next[current]
        target = ast.next[target]
    end
    while current do
        bindExpression(ast, current, locals, graph)
        current = ast.next[current]
    end
    target = first
    local tailCall, tailIndex
    local position = 0
    local valueCount = 0
    local item = value
    while item do
        valueCount = valueCount + 1
        item = ast.next[item]
    end
    local _, finish = guide.getRange(ast, statement)
    for _ = 1, count do
        if not target then
            break
        end
        position = position + 1
        local initializer = value
        if initializer == nil then
            initializer = not tailCall
        end
        local slot
        local valueKind = ast.kind[value]
        if operator then
            initializer = count == 1 and value and operator or false
        elseif value and not ast.next[value] and (ls.vm.isCall(valueKind) or valueKind == 'varargs') then
            slot = { call = value, index = position - valueCount + 1 }
        elseif not value and tailCall then
            slot = { call = tailCall, index = tailIndex }
        end
        if ast.kind[target] == 'read' then
            local declaration = graph.definitions[target]
            local owner = graph.implicitMethodReads[target]
            local receiver = owner and graph.methodSignatures[owner]
            local binding = receiver and ast.next[receiver]
            if binding and owner and receiver then
                declaration = binding
                graph.definitions[target] = binding
                graph.localOwners[binding] = owner
                graph.declaredInitializers[binding] = receiver
                graph.receiverAliases[binding] = receiver
                if owner ~= graph.functionOwner then graph.capturedWrites[binding] = true end
            end
            if declaration then
                local localInitializer = initializer
                if localInitializer == true then
                    localInitializer = nil
                end
                graph.initializers[declaration] = localInitializer
                graph.initializers[target] = localInitializer
                graph.returnSlots[declaration] = slot
                graph.returnSlots[target] = slot
                graph.declaredInitializers[target] = localInitializer
                graph.declaredReturnSlots[target] = slot
                ls.vm.recordLocalWrite(graph, declaration, target, ast.data[target])
            elseif ast.data[target] == '_ENV' then
                graph.implicitEnvironmentWrites[target] = true
                graph.declaredInitializers[target] = initializer ~= true and initializer or nil
                graph.declaredReturnSlots[target] = slot
                graph.reassignedLocals[0] = true
                if graph.functionOwner ~= ast.root then
                    graph.capturedWrites[0] = true
                end
                if initializer == true then
                    initializer = false
                end
                graph.implicitEnvironment = initializer
            end
        end
        if graph.globalFieldWrites and isFieldTarget(ast.kind[target]) then
            local root, path = environmentRoot(ast, target)
            if root and path and ast.data[root] and graph.environments[root] == true then
                local entry = {
                    target = target,
                    name = ast.data[root],
                    path = path,
                    finish = finish,
                    initializer = slot and slot.call or initializer,
                    returnIndex = slot and slot.index,
                }
                graph.globalFieldWrites[#graph.globalFieldWrites+1] = entry
                graph.globalFieldWritesByNode[target] = entry
            end
        end
        local name, receiver = environmentName(ast, target)
        if  graph.globalWrites
        and name
        and (receiver or name ~= '_ENV')
        and graph.environments[receiver or target] == true then
            graph.globalWrites[target] = {
                initializer = slot and slot.call or initializer,
                finish = finish,
                returnIndex = slot?.index,
                conditional = graph.fieldWriteConditional or graph.fieldWriteScope ~= ast.root,
            }
            if ast.kind[target] == 'read' then
                recordFieldWrite(graph, target, finish, slot and slot.call or initializer, slot?.index)
            end
        elseif graph.fieldWrites and ((ast.kind[target] == 'read'
            and not graph.definitions[target]
            and ast.data[target] ~= '_ENV')
            or isFieldTarget(ast.kind[target])) then
            recordFieldWrite(graph, target, finish, slot and slot.call or initializer, slot?.index, declaredType)
        end
        if value then
            local following = ast.next[value]
            if not following and ls.vm.isCall(ast.kind[value]) then
                tailCall, tailIndex = value, 1
            end
            value = following
        end
        if tailIndex then
            tailIndex = tailIndex + 1
        end
        target = ast.next[target]
        declaredType = declaredType and ast.next[declaredType]
    end
end

---@param ast LuaParser.Ast
---@param child? integer
---@param locals table<string, integer|false>
---@param graph VM.Graph
---@param localCount integer
---@param localCounter { reported?: true }
local function bindConditionAndBody(ast, child, locals, graph, localCount, localCounter)
    if child and ast.kind[child] ~= 'block' then
        bindExpression(ast, child, locals, graph, nil, true)
        child = ast.next[child]
    end
    if child then
        bindBlock(ast, child, extendLocals(locals), graph, localCount, localCounter)
    end
end

---@param ast LuaParser.Ast
---@param kind string
---@param child? integer
---@param locals table<string, integer|false>
---@param graph VM.Graph
---@param localCount integer
---@param localCounter { reported?: true }
---@param params? table<string, integer>
local function bindFor(ast, kind, child, locals, graph, localCount, localCounter, params)
    local loopLocals = extendLocals(locals)
    local versionMinor = tonumber(ast.version:match('^Lua 5%.(%d+)$')) or 4
    local hiddenLocals = 3
    if kind == 'for-in' and versionMinor >= 4 then
        hiddenLocals = 4
    end
    localCount = localCount + hiddenLocals
    local names = {}
    while child and ast.kind[child] == 'name' do
        localCount = addLocalBinding(graph, localCounter, child, localCount)
        loopLocals[ast.data[child]] = child
        local typeNode = params?[ast.data[child]]
        if typeNode then
            graph.declaredTypes[child] = typeNode
        end
        names[#names+1] = child
        child = ast.next[child]
    end
    local iterator = child
    while child and ast.kind[child] ~= 'block' do
        if kind == 'for-in' and graph.fieldWriteScope ~= ast.root then
            graph.fieldReadScopes[child] = graph.fieldWriteScope
        end
        bindExpression(ast, child, locals, graph)
        child = ast.next[child]
    end
    if kind == 'for-in' then
        for index, name in ipairs(names) do
            graph.loopVariables[name] = { index = index, iterator = iterator }
        end
    else
        for index, name in ipairs(names) do
            graph.loopVariables[name] = { index = index, numericControls = iterator }
        end
    end
    if child then
        bindBlock(ast, child, loopLocals, graph, localCount, localCounter)
    end
end

---@param ast LuaParser.Ast
---@param parent integer
---@param locals table<string, integer|false>
---@param graph VM.Graph
---@param localCount integer
---@param localCounter { reported?: true }
function bindBlock(ast, parent, locals, graph, localCount, localCounter)
    local statement = ast.first[parent]
    local declaredType
    local signature
    local signatureGroup
    local behaviorGroup
    ---@type integer[]?
    local tags
    local noReturn
    ---@type LuaParser.Visibility?
    local methodVisibility
    ---@type table<string, VM.NarrowArgument>?
    local narrowNames
    ---@type table<string, integer>?
    local pendingParams
    local pendingParamsGroup
    local classDeclared
    while statement do
        if classDeclared and ast.detachedStatements?[statement] then
            classDeclared = nil
        end
        local child = ast.first[statement]
        local kind = ast.kind[statement]
        if kind == 'return' and graph.fieldWriteScope ~= ast.root
        and returnedTable.readPoint(ast, statement) == statement then
            graph.fieldReadScopes[statement] = graph.fieldWriteScope
        end
        if kind == 'goto' then
            graph.fieldScopeHasJumps[graph.fieldWriteScope] = true
        elseif kind == 'cat-meta' and parent == ast.root then
            graph.metaOverloads = {}
        end
        if kind == 'local' or kind == 'global' then
            local prefixConst = ast.kind[child] == 'prefix-attribute' and ast.data[child] == 'const'
            child = firstLocalName(ast, statement)
            local value = child
            while ast.kind[value] == 'name' do
                value = ast.next[value]
            end
            if ast.kind[child] == 'name' then
                if declaredType then
                    local name = child
                    local typeNode = declaredType
                    while name and ast.kind[name] == 'name' and typeNode do
                        graph.declaredTypes[name] = typeNode
                        name = ast.next[name]
                        typeNode = ast.next[typeNode]
                    end
                elseif classDeclared then
                    graph.classTypes[child] = classDeclared
                    if not value then
                        graph.declaredTypes[child] = classDeclared
                    end
                end
            end
            local initializer = value
            local functionNode = functionLiteral(ast, value, graph, signatureGroup and locals)
            if functionNode then
                local attached = signature or signatureGroup
                if attached then
                    graph.signatures[functionNode] = attached
                end
                graph.functionTags[functionNode] = tags
                bindSignatureBehavior(ast, graph, functionNode, noReturn, narrowNames)
            end
            if declaredType then
                bindSignatureReferences(ast, graph, initializer, declaredType)
            end
            while initializer do
                bindExpression(ast, initializer, locals, graph)
                initializer = ast.next[initializer]
            end
            local tailCall, tailIndex
            local _, finish = guide.getRange(ast, statement)
            while child and ast.kind[child] == 'name' do
                local name = ast.data[child]
                local valueNode = value or not tailCall
                local slot
                local valueKind = ast.kind[value]
                if value and not ast.next[value] and (ls.vm.isCall(valueKind) or valueKind == 'varargs') then
                    slot = { call = value, index = 1 }
                elseif not value and tailCall then
                    slot = { call = tailCall, index = tailIndex }
                end
                graph.declaredInitializers[child] = value
                if kind == 'local' then
                    if valueNode ~= true then
                        graph.initializers[child] = valueNode
                    end
                    local attribute = ast.first[child]
                    if prefixConst or ast.kind[attribute] == 'attribute' and ast.data[attribute] == 'const' then
                        graph.constantLocals[child] = true
                    end
                    if value and graph.classTypes[child] and valueKind == 'table' then
                        graph.tableClassBindings[value] = child
                    end
                    locals[name] = child
                    localCount = addLocalBinding(graph, localCounter, child, localCount)
                    graph.returnSlots[child] = slot
                    if slot then
                        graph.declaredReturnSlots[child] = slot
                    else
                        graph.declaredReturnSlots[child] = nil
                    end
                else
                    local environment = bindEnvironment(locals, graph)
                    graph.environments[child] = environment
                    graph.environmentBindings[child] = locals._ENV or nil
                    if graph.globalWrites and environment == true then
                        graph.globalWrites[child] = {
                            initializer = slot and slot.call or valueNode,
                            finish = finish,
                            returnIndex = slot?.index,
                        }
                    elseif graph.fieldWrites and name ~= '_ENV' then
                        recordFieldWrite(graph, child, finish, slot and slot.call or valueNode, slot?.index,
                            graph.declaredTypes[child])
                        graph.declaredReturnSlots[child] = slot
                    end
                    locals[name] = false
                end
                if value then
                    local following = ast.next[value]
                    local valueKind = ast.kind[value]
                    if not following and (ls.vm.isCall(valueKind) or valueKind == 'varargs') then
                        tailCall, tailIndex = value, 1
                    end
                    value = following
                end
                if tailIndex then
                    tailIndex = tailIndex + 1
                end
                child = ast.next[child]
            end
        elseif ast.kind[statement] == 'local-function' then
            if child and ast.kind[child] == 'name' then
                local functionNode = ast.next[child]
                locals[ast.data[child]] = child
                localCount = addLocalBinding(graph, localCounter, child, localCount)
                graph.initializers[child] = functionNode
                graph.declaredInitializers[child] = functionNode
                if functionNode then
                    graph.signatures[functionNode] = signature or signatureReference(ast, declaredType) or signatureGroup
                    if declaredType and not graph.signatures[functionNode] then
                        graph.callbackContexts[functionNode] = { source = 'type', node = declaredType }
                    end
                    graph.functionNames[functionNode] = ast.data[child]
                    graph.functionTags[functionNode] = tags
                    bindSignatureBehavior(ast, graph, functionNode, noReturn, narrowNames)
                    local implicitSelf
                    if ast.kind[child] == 'method' then
                        local receiver = ast.first[child]
                        implicitSelf = graph.definitions[receiver]
                    end
                    bindExpression(ast, functionNode, locals, graph, implicitSelf)
                    ls.vm.bindBodySignature(ast, graph, functionNode)
                end
            else
                bindExpression(ast, child, locals, graph)
            end
        elseif kind == 'function-declaration' or kind == 'global-function' then
            local functionNode = child and ast.next[child]
            if not child or not functionNode then
                bindExpression(ast, child, locals, graph)
            else
                if kind == 'function-declaration' or ast.kind[child] ~= 'read' then
                    bindExpression(ast, child, locals, graph)
                else
                    graph.environments[child] = bindEnvironment(locals, graph)
                end
                local declaration = graph.definitions[child]
                local name, receiver = environmentName(ast, child)
                local functionName = declarationName(ast, child)
                graph.functionNames[functionNode] = functionName
                if ast.kind[child] == 'method' or ast.kind[child] == 'field' then
                    graph.methodOwners[functionNode] = ast.first[child]
                end
                if ast.kind[child] == 'method' then
                    graph.methodSignatures[functionNode] = ast.first[child]
                    if functionName then
                        graph.methodSignatures[functionName] = ast.first[child]
                    end
                end
                if declaration then
                    graph.initializers[declaration] = functionNode
                    graph.returnSlots[declaration] = nil
                    graph.declaredInitializers[child] = functionNode
                    local declarations = graph.functionDeclarations[declaration]
                    if declarations then
                        declarations[#declarations+1] = statement
                    else
                        graph.functionDeclarations[declaration] = { statement }
                    end
                    ls.vm.recordLocalWrite(graph, declaration, child, ast.data[child])
                elseif graph.globalWrites
                and    name
                and    name ~= '_ENV'
                and    graph.environments[receiver or child] == true then
                    local _, finish = guide.getRange(ast, statement)
                    graph.globalWrites[child] = {
                        initializer = functionNode,
                        finish = finish,
                        conditional = graph.fieldWriteConditional or graph.fieldWriteScope ~= ast.root,
                    }
                elseif graph.fieldWrites and (ast.kind[child] == 'field' or ast.kind[child] == 'method') then
                    local _, finish = guide.getRange(ast, statement)
                    local write = {
                        target = child, finish = finish, initializer = functionNode,
                        scope = graph.fieldWriteScope, conditional = graph.fieldWriteConditional,
                        loop = graph.fieldWriteLoop,
                        methodVisibility = methodVisibility or 'public',
                    }
                    graph.fieldWrites[#graph.fieldWrites+1] = write
                    graph.fieldWritesByNode[child] = write
                    local root, path = environmentRoot(ast, child)
                    if root and path and #path > 0
                    and graph.globalFieldWrites and graph.environments[root] == true then
                        local entry = {
                            target = child,
                            name = ast.data[root],
                            path = path,
                            finish = finish,
                            initializer = functionNode,
                        }
                        graph.globalFieldWrites[#graph.globalFieldWrites+1] = entry
                        graph.globalFieldWritesByNode[child] = entry
                    end
                end
                graph.signatures[functionNode] = signature or signatureReference(ast, declaredType) or signatureGroup
                if declaredType and not graph.signatures[functionNode] then
                    graph.callbackContexts[functionNode] = { source = 'type', node = declaredType }
                end
                if kind == 'global-function' and ast.kind[child] == 'read' then
                    locals[ast.data[child]] = false
                end
                graph.functionTags[functionNode] = tags
                bindSignatureBehavior(ast, graph, functionNode, noReturn, narrowNames)
                local implicitSelf
                if ast.kind[child] == 'method' then
                    local receiver = ast.first[child]
                    implicitSelf = graph.definitions[receiver]
                        or receiver
                end
                bindExpression(ast, functionNode, locals, graph, implicitSelf)
            end
        elseif ast.kind[statement] == 'return' then
            local functionNode = child and not ast.next[child] and functionLiteral(ast, child, graph, signatureGroup and locals)
            if functionNode then
                graph.signatures[functionNode] = signature or signatureGroup
                graph.functionTags[functionNode] = tags
                bindSignatureBehavior(ast, graph, functionNode, noReturn, narrowNames)
            end
            while child do
                bindExpression(ast, child, locals, graph)
                child = ast.next[child]
            end
        elseif ast.kind[statement] == 'do' then
            bindBlock(ast, statement, extendLocals(locals), graph, localCount, localCounter)
        elseif kind == 'if' then
            while child do
                bindConditionAndBody(
                    ast,
                    ast.first[child],
                    locals,
                    New 'VM.Graph' (ast, graph),
                    localCount,
                    localCounter
                )
                child = ast.next[child]
            end
        elseif kind == 'while' then
            local loopBindings = New 'VM.Graph' (ast, graph)
            loopBindings.fieldWriteLoop = loopBindings.fieldWriteLoop or statement
            bindConditionAndBody(ast, child, locals, loopBindings, localCount, localCounter)
        elseif kind == 'repeat' and child then
            local loopLocals = extendLocals(locals)
            local loopBindings = New 'VM.Graph' (ast, graph)
            loopBindings.fieldWriteLoop = loopBindings.fieldWriteLoop or statement
            bindBlock(ast, child, loopLocals, loopBindings, localCount, localCounter)
            bindExpression(ast, ast.next[child], loopLocals, loopBindings, nil, true)
        elseif kind == 'for-numeric' or kind == 'for-in' then
            local loopBindings = New 'VM.Graph' (ast, graph)
            loopBindings.fieldWriteLoop = loopBindings.fieldWriteLoop or statement
            bindFor(
                ast, kind, child, locals, loopBindings,
                localCount, localCounter, pendingParams
            )
        elseif kind == 'cat-cast' then
            bindCast(ast, statement, locals, graph)
        elseif kind == 'read' or kind == 'field' or kind == 'safe-field' or kind == 'index'
        or kind == 'method' or kind == 'safe-method' then
            bindExpression(ast, statement, locals, graph)
        elseif ls.vm.isCall(ast.kind[statement]) then
            bindExpression(ast, statement, locals, graph)
        elseif kind == 'compound-assign' then
            bindAssignment(ast, statement, locals, graph)
        elseif ast.kind[statement] == 'assign' then
            if declaredType then
                local target = ast.first[statement]
                local typeNode = declaredType
                for _ = 1, ast.data[statement] do
                    if  not target
                    or  not typeNode
                    or  ast.kind[target] ~= 'read' then
                        break
                    end
                    graph.declaredTypes[target] = typeNode
                    target = ast.next[target]
                    typeNode = ast.next[typeNode]
                end
            end
            local attached = signature or signatureGroup
            if attached or tags then
                local value = ast.first[statement]
                for _ = 1, ast.data[statement] do
                    value = ast.next[value]
                end
                while value do
                    local functionNode = functionLiteral(ast, value, graph, signatureGroup and locals)
                    if functionNode then
                        graph.functionTags[functionNode] = tags
                        graph.signatures[functionNode] = attached
                        break
                    end
                    value = ast.next[value]
                end
            end
            bindAssignment(ast, statement, locals, graph, declaredType)
            local target = ast.first[statement]
            if classDeclared and target and graph.definitions[target] and parent == ast.root then
                local binding = graph.definitions[target]
                local value = graph.declaredInitializers[target]
                local declared = graph.declaredTypes[binding]
                if ast.kind[declared] == 'cat-optional' then declared = ast.first[declared] end
                if not graph.declaredInitializers[binding] and not graph.declaredReturnSlots[binding]
                and not graph.classTypes[binding] and not graph.forwardClassWrites?[binding]
                and (not declared or ast.kind[declared] == 'cat-name' and ast.data[declared] == ast.data[classDeclared])
                and type(value) == 'number' and (ast.kind[value] == 'table' or ls.vm.isCall(ast.kind[value])) then
                    graph.forwardClassWrites = graph.forwardClassWrites or {}
                    graph.forwardClassWrites[binding] = target
                    graph.classTypes[target] = classDeclared
                    if ast.kind[value] == 'table' then
                        graph.tableClassBindings[value] = target
                    end
                end
            elseif classDeclared and target and not graph.definitions[target] then
                local global = graph.globalWrites?[target]
                local write = global or graph.fieldWritesByNode[target]
                local initializer = write?.initializer
                if global or graph.globalFieldWritesByNode?[target] or graph.implicitEnvironmentWrites[target]
                or ast.kind[target] == 'field' and type(initializer) == 'number'
                and (ast.kind[initializer] == 'table' or ls.vm.isCall(ast.kind[initializer])) then
                    graph.classTypes[target] = classDeclared
                    if type(initializer) == 'number' and ast.kind[initializer] == 'table'
                    and (not global or not global.conditional) then
                        graph.tableClassBindings[initializer] = target
                    end
                end
            end
        end
        if kind:sub(1, 4) == 'cat-' then
            local node = ast.first[statement]
            while node do
                bindExpression(ast, node, locals, graph)
                node = ast.next[node]
            end
        end
        local trailingTarget = ast.trailingAnnotations[statement]
        local group = ast.annotationGroups[statement]
        -- 同组诊断指令只控制报告范围，不中断前面的类型声明。
        if (kind ~= 'cat-diagnostic' and kind ~= 'cat-tag') or not group or group ~= behaviorGroup or trailingTarget then
            local annotation = kind == 'cat-type' and not trailingTarget and firstLocalName(ast, statement) or nil
            signature = ast.kind[annotation] == 'cat-function' and annotation or nil
            declaredType = (
                declaredTypeKinds[ast.kind[annotation]]
                or ls.vm.indexTableFieldNodes(ast, annotation)
                or ls.vm.recordFieldNodes(ast, annotation)
            ) and annotation or nil
        end
        if kind == 'cat-type' and trailingTarget then
            local target = firstLocalName(ast, trailingTarget)
            if target then
                graph.declaredTypes[target] = ast.first[statement] or statement
                local write = graph.fieldWritesByNode[target]
                if write then
                    write.declaredType = graph.declaredTypes[target]
                end
            end
        end
        if group ~= behaviorGroup then
            behaviorGroup = group
            tags = nil
            noReturn = nil
            narrowNames = nil
            classDeclared = nil
            methodVisibility = nil
        end
        if group and not ast.trailingAnnotations[statement] then
            if kind == 'class' then
                classDeclared = statement
            elseif kind == 'cat-tag' and ast.data[statement] then
                tags = tags or {}
                tags[#tags+1] = statement
            elseif kind == 'cat-return' and not noReturn then
                noReturn = ls.vm.declaresNeverReturn(ast, statement)
            elseif kind == 'cat-type' and signature then
                noReturn = ls.vm.declaresNeverReturn(ast, signature)
            elseif kind == 'cat-private' or kind == 'cat-protected' or kind == 'cat-package' or kind == 'cat-public' then
                methodVisibility = mergeVisibility(methodVisibility, kind:sub(5))
            elseif kind == 'cat-narrow' then
                ---@type table<string, VM.NarrowArgument>
                local names = narrowNames or {}
                bindNarrowAnnotation(ast, names, statement)
                narrowNames = names
            elseif kind == 'cat-param' then
                local nameNode = ast.first[ast.first[statement]]
                if nameNode and ast.kind[nameNode] == 'cat-entry-name' then
                    local name = ast.data[nameNode]
                    local typeNode = ast.next[nameNode]
                    if name ~= '...' and typeNode then
                        if pendingParamsGroup ~= group then
                            pendingParams = nil
                            pendingParamsGroup = group
                        end
                        ---@type table<string, integer>
                        local params = pendingParams or {}
                        params[name] = typeNode
                        pendingParams = params
                    end
                end
            end
        end
        if not group then
            pendingParams = nil
            pendingParamsGroup = nil
        end
        if not group or group ~= ast.annotationGroups[signatureGroup] then
            signatureGroup = nil
        end
        if not signatureGroup and isSignatureAnnotation(kind) and not ast.trailingAnnotations[statement] then
            signatureGroup = statement
        end
        statement = ast.next[statement]
    end
end

--- 构建文件绑定图，或从父图初始化隔离的绑定状态。
---@param ast LuaParser.Ast
---@param parent? VM.Graph
function Graph:__init(ast, parent)
    self.initializers = {}
    if parent then
        self.definitions          = parent.definitions
        self.receiverAliases      = parent.receiverAliases
        self.implicitMethodReceiver = parent.implicitMethodReceiver
        self.implicitMethodOwner    = parent.implicitMethodOwner
        self.implicitMethodReads  = parent.implicitMethodReads
        self.indexReceivers       = parent.indexReceivers
        self.declaredTypes        = parent.declaredTypes
        self.classTypes           = parent.classTypes
        self.forwardClassWrites   = parent.forwardClassWrites
        self.tableClassBindings   = parent.tableClassBindings
        self.parameters           = parent.parameters
        self.loopVariables        = parent.loopVariables
        self.flowReads            = parent.flowReads
        self.capturedWrites       = parent.capturedWrites
        self.reassignedLocals     = parent.reassignedLocals
        self.localWriteTargets    = parent.localWriteTargets
        self.outerLocals          = parent.outerLocals
        self.localOwners          = parent.localOwners
        self.readOwners           = parent.readOwners
        self.methodOwners        = parent.methodOwners
        self.functionParents      = parent.functionParents
        self.functionOwner        = parent.functionOwner
        self.environments         = parent.environments
        self.environmentBindings  = parent.environmentBindings
        self.implicitEnvironmentReads = parent.implicitEnvironmentReads
        self.implicitEnvironmentWrites = parent.implicitEnvironmentWrites
        self.globalWrites         = parent.globalWrites
        self.globalFieldWrites    = parent.globalFieldWrites
        self.globalFieldWritesByNode = parent.globalFieldWritesByNode
        self.signatures           = parent.signatures
        self.callbackContexts     = parent.callbackContexts
        self.functionTags         = parent.functionTags
        self.noReturnSignatures   = parent.noReturnSignatures
        self.narrowSignatures     = parent.narrowSignatures
        self.bodySignatures       = parent.bodySignatures
        self.typeReads            = parent.typeReads
        self.castReads            = parent.castReads
        self.castTargets          = parent.castTargets
        self.environmentCastNames = parent.environmentCastNames
        self.globalGuardNames     = parent.globalGuardNames
        self.returnSlots          = parent.returnSlots
        self.declaredInitializers = parent.declaredInitializers
        self.constantLocals       = parent.constantLocals
        self.declaredReturnSlots  = parent.declaredReturnSlots
        self.fieldWrites          = parent.fieldWrites
        self.fieldWritesByNode    = parent.fieldWritesByNode
        self.fieldReadWrites      = parent.fieldReadWrites
        self.returnFlows        = parent.returnFlows
        self.functionNames        = parent.functionNames
        self.methodSignatures     = parent.methodSignatures
        self.functionDeclarations = parent.functionDeclarations
        self.varargs              = parent.varargs
        self.varargParameters     = parent.varargParameters
        self.namedVarargParameters = parent.namedVarargParameters
        self.varargTypeSources   = parent.varargTypeSources
        self.fieldReadScopes      = parent.fieldReadScopes
        self.fieldScopeParents    = parent.fieldScopeParents
        self.fieldScopeHasJumps   = parent.fieldScopeHasJumps
        self.fieldWriteScope      = parent.fieldWriteScope
        self.fieldWriteConditional = true
        self.fieldWriteLoop       = parent.fieldWriteLoop
        self.implicitEnvironment  = parent.implicitEnvironment
        self.bindingDiagnostics  = parent.bindingDiagnostics
        return
    end

    local localTypes = {}
    self.definitions          = {}
    self.receiverAliases      = {}
    self.implicitMethodReads  = {}
    self.indexReceivers       = {}
    self.environments         = {}
    self.environmentBindings  = {}
    self.implicitEnvironmentReads = {}
    self.implicitEnvironmentWrites = {}
    self.localOwners          = { [0] = ast.root }
    self.signatures           = {}
    self.callbackContexts     = {}
    self.functionTags         = {}
    self.noReturnSignatures   = {}
    self.narrowSignatures     = {}
    self.bodySignatures       = {}
    self.typeReads            = {}
    self.castReads            = {}
    self.castTargets          = {}
    self.environmentCastNames = {}
    self.globalGuardNames     = {}
    self.returnSlots          = {}
    self.globalWrites         = {}
    self.globalFieldWrites    = {}
    self.globalFieldWritesByNode = {}
    self.fieldWrites          = {}
    self.fieldWritesByNode    = {}
    self.fieldReadWrites      = {}
    self.returnFlows        = {}
    self.functionNames        = {}
    self.methodSignatures     = {}
    self.functionDeclarations = {}
    self.varargs              = {}
    self.varargParameters     = {}
    self.namedVarargParameters = {}
    self.varargTypeSources   = {}
    self.fieldReadScopes      = {}
    self.fieldScopeParents    = {}
    self.fieldScopeHasJumps   = {}
    self.fieldWriteScope      = ast.root
    self.declaredInitializers = {}
    self.constantLocals       = {}
    self.declaredReturnSlots  = {}
    self.declaredTypes        = {}
    self.classTypes           = {}
    self.tableClassBindings   = {}
    self.parameters           = {}
    self.loopVariables        = {}
    self.valueReads           = {}
    self.flowReads            = {}
    self.capturedWrites       = {}
    self.reassignedLocals     = {}
    self.localWriteTargets    = {}
    self.readOwners           = self.fieldReadScopes
    self.methodOwners        = {}
    self.functionParents      = {}
    self.functionOwner        = ast.root
    self.localTypes           = localTypes
    self.bindingDiagnostics  = {}
    for nodeId, kind in guide.eachKind(ast, 'class', 'cat-alias') do
        local name, fileLocal = annotationName(ast, nodeId, kind == 'class' and nodeId or nil)
        if name and fileLocal then
            local nodes = localTypes[name] or {}
            nodes[#nodes+1] = nodeId
            localTypes[name] = nodes
        end
    end
    local locals = {}
    local environment = ast.environment
    if environment then
        local annotation = assert(ast.first[environment])
        locals._ENV = environment
        self.localOwners[environment] = ast.root
        self.declaredTypes[environment] = annotation
        self.declaredInitializers[environment] = annotation
        self.initializers[environment] = annotation
    end
    bindBlock(ast, ast.root, locals, self, 0, {})
    bindWrittenReceivers(ast, self)
    globalAlias.bind(ast, self)
    local forwards = self.forwardClassWrites
    if forwards then
        for target in pairs(self.localWriteTargets) do
            local binding = self.definitions[target]
            local first = forwards[binding]
            if first and first ~= target then
                self.classTypes[first] = nil
                forwards[binding] = nil
            end
        end
    end
    if self.metaOverloads then
        indexMetaOverloads(ast, self, self.metaOverloads)
    end
    self.flowReady = false
    self.fieldWriteRoots = {}
    for target in pairs(self.fieldWritesByNode) do
        local receiver = ast.first[target]
        if receiver and ast.kind[receiver] == 'read' then
            local binding = self.definitions[receiver]
            local global
            if self.implicitMethodReads[receiver] and binding and self.environments[binding] == true then
                global = ast.data[binding]
            elseif not binding and self.environments[receiver] == true then
                global = ast.data[receiver]
            end
            if global then
                self.fieldWriteRoots['global:' .. global] = true
            end
        end
    end
end

--- 查询注解组绑定的函数形参名。
---@param uri Uri
---@param annotation integer
---@return string[] names
---@return boolean hasSelf
function VM:getAnnotationParameterNames(uri, annotation)
    local ast = assert(self.files[uri])
    local graph = assert(self:getGraph(uri))
    local group = ast.annotationGroups[annotation]
    local names = {}
    if not group then
        return names, false
    end
    local hasSelf = false
    for node, signature in pairs(graph.signatures) do
        if ast.annotationGroups[signature] == group and ast.kind[node] == 'function' then
            for statement, kind in ipairs(ast.kind) do
                if kind == 'function-declaration' or kind == 'global-function' then
                    local target = ast.first[statement]
                    if ast.kind[target] == 'method' and ast.next[target] == node then
                        hasSelf = true
                        break
                    end
                end
            end
            local parameters = ast.first[node]
            local parameter = parameters and ast.first[parameters]
            while parameter do
                if ast.kind[parameter] == 'param' then
                    names[#names+1] = ast.data[parameter]
                elseif ast.kind[parameter] == 'vararg-param' then
                    names[#names+1] = '...'
                end
                parameter = ast.next[parameter]
            end
        end
    end
    return names, hasSelf
end

--- 查询函数绑定注解中声明的参数名。
---@param uri Uri
---@param functionNode integer
---@return string[]
function VM:getFunctionAnnotationParameterNames(uri, functionNode)
    local ast = assert(self.files[uri])
    local graph = assert(self:getGraph(uri))
    local annotation = graph.signatures[functionNode]
    local group = ast.annotationGroups[annotation]
    local names, seen = {}, {}
    while annotation and group and ast.annotationGroups[annotation] == group do
        if ast.kind[annotation] == 'cat-param' then
            local entry = ast.first[annotation]
            local name = entry and ast.first[entry]
            if ast.kind[name] == 'cat-entry-name' and not seen[ast.data[name]] then
                seen[ast.data[name]] = true
                names[#names+1] = ast.data[name]
            end
        end
        annotation = ast.next[annotation]
    end
    return names
end

--- 声明索引只需词法绑定。枚举跨文件候选时不分析每个候选文件的控制流。
---@param uri Uri
---@return VM.Graph?
function VM:getBindings(uri)
    local graph = self.graphs[uri]
    if not graph then
        local ast = self.files[uri]
        if not ast then
            return nil
        end
        local zone <close> = ls.tracy and ls.tracy.zone('vm.bind')
        graph = New 'VM.Graph' (ast)
        self.graphs[uri] = graph
    end
    return graph
end

--- 仅为当前语法版本提供词法绑定，不切换连续补全持有的语义版本。
---@param uri Uri
---@param ast LuaParser.Ast
---@return VM.Graph?
function VM:getSyntaxBindings(uri, ast)
    local request = self.parseRequests[uri]
    if request and request.ast == ast then
        if not request.bindings then
            request.bindings = New 'VM.Graph' (ast)
        end
        return request.bindings
    end
    if self:getCurrentSnapshot(uri) == ast then
        return self:getBindings(uri)
    end
    return nil
end

--- 后台分段计算，直到图完整才发布。前台请求可独立完成当前快照的分析。
---@async
---@param uri Uri
---@param checkpoint async fun()
---@return VM.Graph?
function VM:prepareGraph(uri, checkpoint)
    local ast = self.files[uri]
    if not ast or self.graphs[uri]?.flowReady then
        return self.graphs[uri]
    end
    local previous = self.previousFlows[uri]
    local graph = New 'VM.Graph' (ast)
    graph.flowCheckpoint = checkpoint
    checkpoint()
    local generation = self.generation
    ls.vm.prepareSignatureWrites(self, ast, graph)
    ls.vm.analyzeFlow(ast, graph, previous)
    graph.flowCheckpoint = nil
    graph:collectBindingDiagnostics(ast)
    graph.flowReady = true
    if self.files[uri] ~= ast or self.generation ~= generation then
        return nil
    end
    if self.graphs[uri]?.flowReady then
        return self.graphs[uri]
    end
    self.previousFlows[uri] = nil
    self.graphs[uri] = graph
    return graph
end

--- 语义查询按需补全同一快照的流分析和绑定诊断。
---@param uri Uri
---@return VM.Graph?
function VM:getGraph(uri)
    local graph = self:getBindings(uri)
    if graph and not graph.flowReady then
        local ast = assert(self.files[uri])
        local zone <close> = ls.tracy and ls.tracy.zone('vm.flow')
        local previous = self.previousFlows[uri]
        self.previousFlows[uri] = nil
        ls.vm.prepareSignatureWrites(self, ast, graph)
        ls.vm.analyzeFlow(ast, graph, previous)
        graph:collectBindingDiagnostics(ast)
        graph.flowReady = true
    end
    return graph
end

--- 识别绑定到默认共享环境的裸名称。
---@param graph VM.Graph
---@param ast LuaParser.Ast
---@param nodeId integer
---@return string?
function ls.vm.sharedGlobalName(graph, ast, nodeId)
    local kind = ast.kind[nodeId]
    if  (kind == 'read' and graph.environments[nodeId] == true
    or   kind == 'name' and graph.globalWrites?[nodeId]) then
        local name = ast.data[nodeId]
        if type(name) == 'string' and name ~= '_ENV' then
            return name
        end
    end
end

---@param ast LuaParser.Ast
---@param name string
---@return boolean
local function needsGlobalBinding(ast, name)
    if name == 'self' or name == '_ENV' or #ast.errors > 0 then return true end
    for node, value in pairs(ast.data) do
        if value == '_ENV' or value == name and ast.kind[node] ~= 'read' then return true end
    end
    return false
end

--- 按文件访问共享全局名。快照只在本次回调内有效，输入或语义变化时终止扫描。
---@param name string
---@param includeDeclaration boolean
---@async
---@param visit async fun(uri: Uri, ast: LuaParser.Ast, nodes: integer[]): boolean?
---@return boolean complete
function VM:visitSharedGlobalReferences(name, includeDeclaration, visit)
    local revision, generation = self.inputRevision, self.generation
    ---@async
    local function emit(uri, ast, nodes)
        return visit(uri, ast, nodes) ~= false
           and revision == self.inputRevision and generation == self.generation
    end
    if includeDeclaration then
        for uri, nodes in pairs(ls.vm.signatureGlobals(self, name, '') or {}) do
            if not emit(uri, assert(self.files[uri]), nodes) then return false end
        end
    end
    local writes = self:getDeclarations('global:' .. name)
    for uri, candidates in pairs(self:getDeclarations('name-use:' .. name) or {}) do
        local ast = assert(self.files[uri])
        if not self.graphs[uri] and not writes?[uri] then
            local view = snapshots.inspect(ast)
            if not needsGlobalBinding(view, name) then
                if not emit(uri, view, candidates) then return false end
                goto continue
            end
        end
        local graph = assert(self:getBindings(uri))
        local nodes = {}
        for _, nodeId in ipairs(candidates) do
            if  ls.vm.sharedGlobalName(graph, ast, nodeId) == name
            and (includeDeclaration or not graph.globalWrites?[nodeId]) then
                nodes[#nodes+1] = nodeId
            end
        end
        if not emit(uri, ast, nodes) then return false end
        ::continue::
    end
    return true
end

--- 查询已发布快照中绑定到共享环境的裸名称位置。
---@async
---@param name string
---@param includeDeclaration boolean
---@return VM.Declarations
function VM:getSharedGlobalReferences(name, includeDeclaration)
    local results = {}
    self:visitSharedGlobalReferences(name, includeDeclaration, function (uri, _, matches)
        if #matches > 0 then
            local nodes = results[uri] or {}
            results[uri] = table.move(matches, 1, #matches, #nodes + 1, nodes)
        end
    end)
    return results
end

---@param vm VM
---@param name string
---@return VM.Declarations?
local function directGlobalWrites(vm, name)
    local indexed = vm.directGlobalWrites[name]
    if indexed then return indexed end
    local candidates = vm:getDeclarations('global:' .. name)
    if not candidates then return nil end
    indexed = {}
    for source, nodes in pairs(candidates) do
        local ast = assert(vm.files[source])
        local writes
        for _, node in ipairs(nodes) do
            if ast.kind[node] == 'name' or environmentName(ast, node) == name then
                writes = writes or assert(vm:getBindings(source)).globalWrites
            end
            if writes?[node] then
                local direct = indexed[source] or {}
                direct[#direct+1] = node
                indexed[source] = direct
            end
        end
    end
    vm.directGlobalWrites[name] = indexed
    return indexed
end

--- 查询当前文件是否拥有共享名称唯一的直接赋值，排除成员写入。
---@param uri Uri
---@param name string
---@return integer?
function VM:getSoleGlobalWrite(uri, name)
    if not self:getDeclarations('global:' .. name)?[uri] then return nil end
    local writes = directGlobalWrites(self, name)
    if not writes then return nil end
    local targets = writes[uri]
    if targets and #targets == 1 and next(writes) == uri and not next(writes, uri) then
        return targets[1]
    end
end

---@param vm VM
---@param source Uri
---@param target integer
---@return string?
local function sharedClassName(vm, source, target)
    local graph = assert(vm:getBindings(source))
    local class = classInitializer.globalTableClass(vm.files[source], graph, target)
    if class then
        local name = vm.files[source].data[class]
        if name and not graph.localTypes?[name] then
            return name
        end
    end
end

---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@param name string
---@param forClass? boolean
---@return Uri? source
---@return integer? target
---@return boolean? multiple
local function getDirectGlobalBinding(vm, uri, nodeId, name, forClass)
    local writes = directGlobalWrites(vm, name)
    if not writes then
        return nil
    end
    local shared = forClass and globalPreference.get(vm, uri, name)
    if shared and shared.class then
        return shared.source, shared.target, true
    end
    local ast = assert(vm.files[uri])
    local offset = guide.getRange(ast, nodeId)
    local selectedUri, selectedTarget
    local ambiguous = false
    local multiple
    for source, candidates in pairs(writes) do
        local sourceGraph = assert(vm:getBindings(source))
        local latest, latestTarget
        for _, target in ipairs(candidates) do
            local write = sourceGraph.globalWrites?[target]
            if  write
            and (source ~= uri or write.finish <= offset)
            and (not latest or latest.finish <= write.finish) then
                latest, latestTarget = write, target
            end
        end
        if not latest and source == uri then
            local target = vm:getLaterGlobalWrite(uri, nodeId, name, offset)
            if target then return uri, target end
        end
        if latest then
            if source == uri then
                return source, latestTarget
            elseif selectedUri and selectedTarget and latestTarget then
                local class = forClass and sharedClassName(vm, selectedUri, selectedTarget)
                if not class or class ~= sharedClassName(vm, source, latestTarget) then
                    ambiguous = true
                else
                    multiple = true
                    if source < selectedUri then
                        selectedUri, selectedTarget = source, latestTarget
                    end
                end
            else
                selectedUri, selectedTarget = source, latestTarget
            end
        end
    end
    if not ambiguous then
        return selectedUri, selectedTarget, multiple
    end
end

---@type fun(vm: VM, uri: Uri, nodeId: integer, visited: table<Uri, table<integer, true>>): boolean
local isSharedEnvironment

---@param write? VM.GlobalFieldWrite
---@param name string
---@param path (string|number|boolean)[]
---@param depth integer
---@param offset? integer
---@return boolean
local function matchesPath(write, name, path, depth, offset)
    if not write or #write.path ~= depth or not globalAlias.matches(write, name, offset) then
        return false
    end
    for index = 1, depth do
        if write.path[index] ~= path[index] then
            return false
        end
    end
    return true
end

---@param self VM
---@param uri Uri
---@param name string
---@param path (string|number|boolean)[]
---@param offset integer
---@param later? VM.GlobalFieldWrite
---@return Uri? owner
---@return integer? initializer
local function staticFunction(self, uri, name, path, offset, later)
    local owner, initializer
    for depth = 0, #path do
        local candidates
        if depth == 0 then
            candidates = directGlobalWrites(self, name)
        else
            candidates = self:getDeclarations('field-write:' .. tostring(path[depth]))
        end
        local found = false
        for source, nodes in pairs(candidates or {}) do
            local graph = assert(self:getBindings(source))
            local sourceAst = assert(self.files[source])
            for _, target in ipairs(nodes) do
                local write
                if depth == 0 then
                    write = graph.globalWrites?[target]
                else
                    local field = graph.globalFieldWritesByNode?[target]
                    if not matchesPath(field, name, path, depth, source == uri and offset or nil) then
                        goto continue
                    end
                    write = graph.fieldWritesByNode[target]
                end
                if write and (source ~= uri or write.finish <= offset) then
                    if found or write.conditional or write.scope and write.scope ~= sourceAst.root then
                        return nil
                    end
                    found = true
                    local value = write.initializer
                    if type(value) ~= 'number' then
                        return nil
                    end
                    if depth < #path then
                        local tableNode = value
                        if later then
                            if source == uri and write.finish > later.finish then return nil end
                            tableNode = fieldKeys.defaultInitializer(sourceAst, graph, target, value)
                        end
                        if sourceAst.kind[tableNode] ~= 'table' then
                            return nil
                        end
                        local _, member = findTableField(sourceAst, tableNode, { table.unpack(path, depth + 1) }, true)
                        value = member
                    end
                    if value then
                        if initializer or sourceAst.kind[value] ~= 'function' then
                            return nil
                        end
                        owner, initializer = source, value
                    end
                end
                ::continue::
            end
        end
    end
    if owner and type(initializer) == 'number' then
        return owner, initializer
    end
    return nil
end

--- 查找全局静态路径上唯一的函数字面量，路径上有条件写入或别名时放弃。
---@param uri Uri
---@param nodeId integer
---@return Uri? owner
---@return integer? initializer
function VM:findStaticFunction(uri, nodeId)
    local ast = assert(self.files[uri])
    local root, path = environmentRoot(ast, nodeId)
    local name = root and ls.vm.sharedGlobalName(assert(self:getBindings(uri)), ast, root)
    if not name or not path or #path == 0 then
        return nil
    end
    local offset = guide.getRange(ast, nodeId)
    return staticFunction(self, uri, name, path, offset)
end

--- 查询函数体中静态路径的后续顶层写入，仅返回无冲突的无条件方法。
---@param uri Uri
---@param node integer
---@return boolean later
---@return integer? initializer
function VM:getLaterGlobalField(uri, node)
    local ast = assert(self.files[uri])
    local key = ls.vm.getFixedFieldKey(ast, ast.first[node])
    if type(key) ~= 'string' then return false end
    local candidates = self.fileDeclarations[uri]?['field-write:' .. key]
    if not candidates then return false end
    local graph = assert(self:getBindings(uri))
    local scope = graph.fieldReadScopes[node]
    if not scope or scope == ast.root or not graph.globalFieldWritesByNode then return false end
    local root, path = environmentRoot(ast, node)
    local name = root and ls.vm.sharedGlobalName(graph, ast, root)
    if not name or not path then return false end
    local offset = guide.getRange(ast, node)
    for _, target in ipairs(candidates) do
        local field = graph.globalFieldWritesByNode[target]
        if  field and field.name == name and field.finish > offset
        and graph.fieldWritesByNode[target]?.scope == ast.root
        and fieldPathsEqual(field.path, path) then
            local value = field.initializer
            if  type(value) ~= 'number' or ast.kind[value] ~= 'function'
            or  graph.fieldWritesByNode[target].loop or guide.getRange(ast, target) <= offset then
                return true
            end
            local owner, initializer = staticFunction(self, uri, name, path, math.maxinteger, field)
            if owner == uri and initializer == value then return true, value end
            return true
        end
    end
    return false
end

--- 交互查询只接受静态路径上唯一的函数声明，不把导航来源用作调用值。
---@async
---@param uri Uri
---@param nodeId integer
---@return VM.Signature|VM.OverloadSet|nil
function VM:getCandidateSignature(uri, nodeId)
    local owner, initializer = self:findStaticFunction(uri, nodeId)
    if owner and initializer then
        local value, complete = self:evaluate(owner, initializer)
        if complete and ls.vm.isFunctionSignature(value) then
            return value
        end
    end
    return nil
end

--- 只查静态路径的写入。根名和每一级键都必须相同，局部表和重绑环境不参与。
---@param uri Uri
---@param nodeId integer
---@return Uri? source
---@return integer? target
---@return integer? field 表构造中的键节点
---@return integer? value 表构造中的值节点
function VM:getGlobalFieldSource(uri, nodeId)
    local ast = assert(self.files[uri])
    local root, path = environmentRoot(ast, nodeId)
    local name = root and ls.vm.sharedGlobalName(assert(self:getBindings(uri)), ast, root)
    if not name or not path or #path == 0 then
        return nil
    end
    local offset = guide.getRange(ast, nodeId)
    ---@type table<Uri, VM.GlobalFieldWrite>
    local latest = {}
    -- 同一文件重写父表时，旧表的后缀写入失效。
    for depth, key in ipairs(path) do
        if type(key) == 'string' then
            local candidates = self:getDeclarations('field-write:' .. key)
            for source, nodes in pairs(candidates or {}) do
                local graph = assert(self:getBindings(source))
                for _, target in ipairs(nodes) do
                    local write = graph.globalFieldWritesByNode?[target]
                    if write and (source ~= uri or write.finish <= offset)
                    and (not latest[source] or write.finish > latest[source].finish)
                    and matchesPath(write, name, path, depth, source == uri and offset or nil) then
                        latest[source] = write
                    end
                end
            end
        end
    end
    -- 跨文件只比较匹配深度。同深度优先当前文件，无法区分外部写入时不猜。
    local selectedUri, selectedWrite
    local bestDepth = 0
    for source, write in pairs(latest) do
        local depth = #write.path
        if depth > bestDepth or depth == bestDepth and source == uri then
            selectedUri, selectedWrite, bestDepth = source, write, depth
        elseif depth == bestDepth and selectedUri ~= uri then
            selectedUri, selectedWrite = nil, nil
        end
    end
    if not selectedUri or not selectedWrite then
        return nil
    end
    if #selectedWrite.path == #path then
        return selectedUri, selectedWrite.target
    end
    local initializer = selectedWrite.initializer
    local sourceAst = assert(self.files[selectedUri])
    if type(initializer) == 'number' and sourceAst.kind[initializer] == 'table' then
        local field, value = findTableField(sourceAst, initializer, { table.unpack(path, #selectedWrite.path + 1) })
        if field then
            return selectedUri, selectedWrite.target, field, value
        end
    end
    return nil
end

local function forwardClassBinding(ast, graph, binding, node)
    local target = graph.forwardClassWrites?[binding]
    if not target then return nil end
    local _, finish = guide.getRange(ast, graph.declaredInitializers[target])
    if node == target or guide.getRange(ast, node) >= finish then
        return target
    end
    return nil
end

---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@param name string
---@return Uri? source
---@return integer? classNode
---@return integer? binding
local function globalClassDeclaration(vm, uri, nodeId, name)
    local source, target, multiple = getDirectGlobalBinding(vm, uri, nodeId, name, true)
    if not source or not target then return nil end
    local graph = assert(vm:getBindings(source))
    local class, binding = classInitializer.globalTableClass(vm.files[source], graph, target)
    class = class or graph.classTypes[target]
    if class then
        local instance = not multiple and classInitializer.globalInstance(vm, source, graph, target)
        if instance and instance.type ~= vm.files[source].data[class] then return nil end
        return source, class, not multiple and (binding or target) or nil
    end
end

--- 查询读点或共享全局绑定上的类注解声明。
---@async
---@param uri Uri
---@param nodeId integer
---@return Uri? source
---@return integer? classNode
---@return integer? binding
function VM:getClassTypeDeclaration(uri, nodeId)
    local graph = self:getBindings(uri)
    if not graph then
        return nil
    end
    local declaration = graph.definitions[nodeId] or nodeId
    declaration = forwardClassBinding(self.files[uri], graph, declaration, nodeId) or declaration
    local classNode = graph.classTypes[declaration]
    if classNode then
        return uri, classNode, declaration
    end
    local ast = self.files[uri]
    if graph.globalWrites?[nodeId] then
        local class, binding = classInitializer.globalTableClass(ast, graph, nodeId)
        if class then return uri, class, binding end
        return nil
    end
    if ast and ast.kind[nodeId] == 'read' and graph.environments[nodeId] == true then
        local name = ast.data[nodeId]
        if type(name) == 'string' then
            return globalClassDeclaration(self, uri, nodeId, name)
        end
    end
    if ast and (ast.kind[nodeId] == 'field' or ast.kind[nodeId] == 'index') then
        local receiver = ast.first[nodeId]
        local key = receiver and ast.next[receiver]
        if receiver and key
        and (ast.kind[key] == 'field-name' or ast.kind[key] == 'string')
        and isSharedEnvironment(self, uri, receiver, {}) then
            return globalClassDeclaration(self, uri, nodeId, ast.data[key])
        else
            local binding = classInitializer.sameFileFieldBinding(ast, graph, nodeId)
            if binding then return uri, graph.classTypes[binding], binding end
            local source, target, field = self:getGlobalFieldSource(uri, nodeId)
            if source and target and not field then
                local class = self:getBindings(source)?.classTypes[target]
                if class then
                    return source, class, target
                end
            end
        end
    end
    return nil
end

--- 求隐式词法环境在指定读点的值。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateImplicitEnvironment(context, uri, nodeId)
    local vm = context.vm
    local graph = assert(vm:getGraph(uri))
    local sources = graph.implicitEnvironmentReads[nodeId]
    if sources == false then
        return nil, false
    end
    local members = ls.vm.createUnion()
    for _, source in ipairs(sources or { 0 }) do
        local value, complete
        if source == 0 then
            value, complete = vm.environment, true
        else
            local slot = graph.declaredReturnSlots[source]
            local initializer = graph.declaredInitializers[source]
            if slot then
                value, complete = ls.vm.evaluateNode(context, uri, slot.call, slot.index)
            elseif initializer then
                value, complete = ls.vm.evaluateNode(context, uri, initializer)
            else
                value, complete = nil, true
            end
        end
        if not complete then
            return nil, false
        end
        members:add(value)
    end
    return members:result(), true
end

--- 查询读取点的实际词法环境。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateReadEnvironment(context, uri, nodeId)
    local vm = context.vm
    local graph = assert(vm:getGraph(uri))
    local binding = graph.environmentBindings[nodeId]
    if not binding then
        return ls.vm.evaluateImplicitEnvironment(context, uri, nodeId)
    end
    local sources = graph.valueReads[nodeId]
    if sources == false then
        return nil, false
    end
    if sources then
        local members = ls.vm.createUnion()
        for _, source in ipairs(sources) do
            local slot = graph.declaredReturnSlots[source]
            local initializer = graph.declaredInitializers[source]
            local value, complete
            if slot then
                value, complete = ls.vm.evaluateNode(context, uri, slot.call, slot.index)
            elseif initializer then
                value, complete = ls.vm.evaluateNode(context, uri, initializer)
            else
                value, complete = nil, true
            end
            if not complete then
                return nil, false
            end
            members:add(value)
        end
        return members:result(), true
    end
    local environment = graph.environments[nodeId]
    if type(environment) == 'number' then
        return ls.vm.evaluateNode(context, uri, environment)
    end
    return nil, false
end

--- 共享环境只能沿名称或括号传递。所有可能来源都不符合时，无需计算读点可达性。
---@param graph VM.Graph
---@param ast LuaParser.Ast
---@param declaration integer
---@return boolean
function ls.vm.mayAliasEnvironment(graph, ast, declaration)
    local function possible(target)
        local node = graph.declaredInitializers[target]
        while ast.kind[node] == 'paren' do
            node = ast.first[node]
        end
        if ast.kind[node] ~= 'read' then
            return false
        end
        local source = graph.definitions[node]
        if not source or graph.reassignedLocals[source] or graph.capturedWrites[source] then
            return true
        end
        local kind = ast.kind[graph.declaredInitializers[source]]
        return kind == 'read' or kind == 'paren'
    end
    if possible(declaration) then
        return true
    end
    if graph.reassignedLocals[declaration] or graph.capturedWrites[declaration] then
        for target in pairs(graph.localWriteTargets) do
            if graph.definitions[target] == declaration and possible(target) then
                return true
            end
        end
    end
    return false
end

---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@param visited table<Uri, table<integer, true>>
---@return boolean
function isSharedEnvironment(vm, uri, nodeId, visited)
    local ast = assert(vm.files[uri])
    local nodes = visited[uri] or {}
    if nodes[nodeId] then
        return false
    end
    visited[uri] = nodes
    nodes[nodeId] = true
    local result = false
    local kind = ast.kind[nodeId]
    if kind == 'paren' then
        local inner = ast.first[nodeId]
        result = inner ~= nil and isSharedEnvironment(vm, uri, inner, visited)
    elseif kind == 'read' then
        local graph = assert(vm:getBindings(uri))
        local declaration = graph.definitions[nodeId]
        local environment = graph.environments[nodeId]
        local name = ast.data[nodeId]
        if declaration then
            if not ls.vm.mayAliasEnvironment(graph, ast, declaration) then
                nodes[nodeId] = nil
                return false
            end
            graph = assert(vm:getGraph(uri))
            local sources = graph.valueReads[nodeId]
            if sources then
                result = #sources > 0
                for _, source in ipairs(sources) do
                    local initializer = graph.declaredInitializers[source]
                    if  graph.declaredReturnSlots[source]
                    or  type(initializer) ~= 'number'
                    or  not isSharedEnvironment(vm, uri, initializer, visited) then
                        result = false
                        break
                    end
                end
            elseif sources == nil and not graph.reassignedLocals[declaration]
            and not graph.capturedWrites[declaration] and not graph.declaredReturnSlots[declaration] then
                local initializer = graph.declaredInitializers[declaration]
                result = type(initializer) == 'number' and isSharedEnvironment(vm, uri, initializer, visited)
            end
        elseif name == '_ENV' then
            graph = assert(vm:getGraph(uri))
            local sources = graph.implicitEnvironmentReads[nodeId]
            if sources == false then
                result = false
            elseif sources then
                result = #sources > 0
                for _, source in ipairs(sources) do
                    local initializer = graph.declaredInitializers[source]
                    if source ~= 0 and (graph.declaredReturnSlots[source]
                    or type(initializer) ~= 'number'
                    or not isSharedEnvironment(vm, uri, initializer, visited)) then
                        result = false
                        break
                    end
                end
            else
                result = environment == true
                    or type(environment) == 'number' and isSharedEnvironment(vm, uri, environment, visited)
            end
        elseif environment == true then
            local source, target = getDirectGlobalBinding(vm, uri, nodeId, name)
            if source and target then
                local write = vm:getGraph(source)?.globalWrites?[target]
                if write and not write.returnIndex and not write.conditional then
                    local initializer = write.initializer
                    result = type(initializer) == 'number'
                        and isSharedEnvironment(vm, source, initializer, visited)
                end
            end
        end
    end
    nodes[nodeId] = nil
    return result
end

--- 局部绑定只可能匹配同文件的写入。同名类在其他文件的声明各自查询再合并。
--- 全局名和全局字段允许跨文件扩充，仍使用工作区索引。
---@param class VM.TypeDeclaration
---@return table<string, integer[]>?
function VM:getLocalClassDeclarations(class)
    local graph = assert(self:getBindings(class.uri))
    local shared = graph.sharedClasses
    if not shared then
        shared = {}
        for binding, node in pairs(graph.classTypes) do
            if graph.globalWrites?[binding] or graph.globalFieldWritesByNode?[binding] then
                shared[node] = binding
            end
        end
        graph.sharedClasses = shared
    end
    if not shared[class.node] then
        return self.fileDeclarations[class.uri]
    end
    return nil
end

---@param vm VM
---@param owner Uri
---@return table<Uri, true>
local function classWriteSources(vm, owner)
    local index = vm.classWriteSources or {}
    local cached = index[owner]
    if cached then return cached end
    local graph = assert(vm:getBindings(owner))
    local ast = assert(vm.files[owner])
    local sources = { [owner] = true }
    local function include(name, direct)
        local key = 'global:' .. name
        local function add(declarations)
            for source in pairs(declarations or {}) do
                local roots = rawget(vm.graphs, source)?.fieldWriteRoots
                if not direct or not roots or roots[key] then sources[source] = true end
            end
        end
        add(vm:getDeclarations(key))
        add(vm:getDeclarations('global-member:' .. name))
    end
    for binding in pairs(graph.classTypes) do
        if graph.globalWrites[binding] then
            local name = environmentName(ast, binding) or ast.data[binding]
            if type(name) == 'string' then include(name, true) end
        end
        local field = graph.globalFieldWritesByNode?[binding]
        if field then include(field.name, false) end
    end
    index[owner] = sources
    vm.classWriteSources = index
    return sources
end

---@alias VM.ClassWriteBindings table<string, { uri: Uri, target: integer, finish?: integer }>

---@async
---@param self VM
---@param source Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param receiver integer?
---@param target integer
---@param includeGlobalPaths? boolean
---@param bindings? VM.ClassWriteBindings
---@return Uri?
---@return integer?
local function classWriteBinding(self, source, ast, graph, receiver, target, includeGlobalPaths, bindings)
    local bindingSource, binding
    if receiver and ast.kind[receiver] == 'read' then
        bindingSource, binding = source, graph.definitions[receiver]
        local forward = forwardClassBinding(ast, graph, binding, receiver)
        if binding and (forward or graph.classTypes[binding])
        and (graph.reassignedLocals[binding] or graph.capturedWrites[binding]) then
            local sources = self:getGraph(source)?.valueReads[receiver]
            if not sources or sources[1] ~= (forward or binding) or sources[2] then return nil end
        end
        if forward then
            return source, forward
        end
        if graph.implicitMethodReads[receiver] and binding and graph.environments[binding] == true then
            bindingSource, binding = getDirectGlobalBinding(self, source, binding, ast.data[binding], true)
        elseif not binding and graph.environments[receiver] == true then
            local name = ast.data[receiver]
            local previous = bindings?[name]
            if previous and (not previous.finish or guide.getRange(ast, receiver) >= previous.finish) then
                return previous.uri, previous.target
            end
            bindingSource, binding = getDirectGlobalBinding(self, source, receiver, name, true)
            if bindings and bindingSource and binding then
                local writes = directGlobalWrites(self, name)?[source]
                if not writes then
                    bindings[name] = { uri = bindingSource, target = binding }
                elseif not writes[2] and bindingSource == source and binding == writes[1] then
                    bindings[name] = { uri = source, target = binding, finish = graph.globalWrites[binding].finish }
                end
            end
        end
    elseif receiver then
        if ast.kind[receiver] == 'field' or ast.kind[receiver] == 'index' then
            local targetBinding = classInitializer.sameFileFieldBinding(ast, graph, receiver)
            if targetBinding then return source, targetBinding end
        end
        if not includeGlobalPaths or not graph.globalFieldWritesByNode?[target] then return nil end
        local pathSource, pathTarget, field = self:getGlobalFieldSource(source, receiver)
        if not field then
            bindingSource, binding = pathSource, pathTarget
        end
    end
    return bindingSource, binding
end

---@alias VM.ClassWriteIndex table<VM.TypeDeclaration, table<string, VM.Declarations>>

--- 在一次合并类补全中按实际绑定分发写入，保留各声明的全部同名来源。
---@async
---@param classes VM.TypeDeclaration[]
---@return VM.ClassWriteIndex
function VM:indexClassCompletionWrites(classes)
    local owners, sources = {}, {}
    ---@type VM.ClassWriteIndex
    local index = {}
    for _, class in ipairs(classes) do
        local uri = class.uri
        local ast = assert(self.files[uri])
        if class.binding or ast.kind[class.node] ~= 'class' or classInitializer.isExact(ast, class.node) then
            goto continue
        end
        local _, fileLocal = annotationName(ast, class.node, class.node)
        local shared = not fileLocal and not self:getLocalClassDeclarations(class) and classWriteSources(self, uri) or nil
        if shared then
            local graph = assert(self:getBindings(uri))
            if graph.globalFieldWritesByNode?[graph.sharedClasses?[class.node]] then goto continue end
        end
        sources[uri] = true
        for source in pairs(shared or {}) do sources[source] = true end
        owners[uri] = owners[uri] or {}
        owners[uri][class.node] = { class = class, shared = shared }
        index[class] = {}
        ::continue::
    end
    for source in pairs(sources) do
        local ast = assert(self.files[source])
        local graph
        ---@type VM.ClassWriteBindings
        local bindings = {}
        for key, nodes in pairs(self.fileDeclarations[source] or {}) do
            if key:sub(1, 12) ~= 'field-write:' then goto nextKey end
            for _, target in ipairs(nodes) do
                local receiver = ast.first[target]
                if  ast.kind[receiver] ~= 'read'
                and (not owners[source] or ast.kind[receiver] ~= 'field' and ast.kind[receiver] ~= 'index') then
                    goto nextTarget
                end
                graph = graph or assert(self:getBindings(source))
                if not graph.fieldWritesByNode[target] then goto nextTarget end
                local uri, binding = classWriteBinding(self, source, ast, graph, receiver, target, nil, bindings)
                local declarations = owners[uri]
                if not uri or not declarations or not binding then goto nextTarget end
                local owner = declarations[assert(self:getBindings(uri)).classTypes[binding]]
                if not owner then goto nextTarget end
                if source ~= uri then
                    local entry = graph.globalFieldWritesByNode?[target]
                    if entry and metaMember.separate(self, uri, entry) then goto nextTarget end
                    local name = ast.data[receiver]
                    if not owner.shared?[source] or not name
                    or name ~= 'self' and not self.fileDeclarations[uri]?['global:' .. name] then
                        goto nextTarget
                    end
                end
                local byKey = index[owner.class]
                local writes = byKey[key] or {}
                byKey[key] = writes
                local list = writes[source] or {}
                writes[source] = list
                list[#list+1] = target
                ::nextTarget::
            end
            ::nextKey::
        end
    end
    return index
end

---@async
---@param self VM
---@param class VM.TypeDeclaration
---@param name VM.FlowKey
---@param includeGlobalPaths? boolean
---@param prototype? boolean
---@param subset? VM.Declarations
---@return VM.Declarations?
local function classFieldWrites(self, class, name, includeGlobalPaths, prototype, subset)
    local key = fieldKeys.writeIndex(name)
    local localIndex = self:getLocalClassDeclarations(class)
    if localIndex and not localIndex[key] then
        return nil
    end
    local classAst = assert(self.files[class.uri])
    local _, fileLocal = annotationName(classAst, class.node, class.node)
    local exact = classInitializer.isExact(classAst, class.node)
    local results = {}
    local candidates = localIndex and { [class.uri] = localIndex[key] } or subset or self:getDeclarations(key)
    if not candidates then return nil end
    local declarations = self.fileDeclarations[class.uri]
    local owner = not localIndex and self:getBindings(class.uri) or nil
    local path = owner?.globalFieldWritesByNode?[owner?.sharedClasses?[class.node]]
    local sources = not localIndex and not subset and not class.binding
                and classWriteSources(self, class.uri)
    for source, nodes in pairs(candidates) do
        if source == class.uri or not fileLocal and (not sources or sources[source]) then
            local ast = assert(self.files[source])
            local graph
            for _, target in ipairs(nodes) do
                local receiver = ast.first[target]
                -- 跨文件直接写入只能经同名全局声明绑定。先排除无关文件，避免为同名字段建图。
                if source ~= class.uri then
                    if ast.kind[receiver] == 'read' then
                        local name = ast.data[receiver]
                        if not name or name ~= 'self' and not declarations?['global:' .. name] then
                            goto continue
                        end
                    elseif not includeGlobalPaths and not path then
                        goto continue
                    end
                end
                graph = graph or assert(self:getBindings(source))
                if graph.fieldWritesByNode[target]
                and (type(name) == 'string' or ls.vm.getFixedFieldKey(ast, receiver) == name)
                and not (prototype and graph.implicitMethodReads[receiver])
                and (not exact or ast.kind[target] == 'method' and not graph.implicitMethodReads[receiver]) then
                    local bindingSource, binding
                    if path and source ~= class.uri and ast.kind[receiver] ~= 'read' then
                        if not classInitializer.isSharedMember(self, class.uri, path, source, graph.globalFieldWritesByNode?[target]) then
                            goto continue
                        end
                        bindingSource, binding = class.uri, path.target
                    else
                        bindingSource, binding = classWriteBinding(self, source, ast, graph, receiver, target, includeGlobalPaths)
                    end
                    local entry = graph.globalFieldWritesByNode?[target]
                    if source ~= class.uri and entry and metaMember.separate(self, class.uri, entry) then goto continue end
                    if bindingSource == class.uri and binding
                    and (binding == class.binding or self:getBindings(class.uri)?.classTypes[binding] == class.node) then
                        results[source] = results[source] or {}
                        results[source][#results[source]+1] = target
                    end
                end
                ::continue::
            end
        end
    end
    if next(results) then
        return results
    end
end

--- 查询由指定类绑定贡献的固定键写入位置，不把类型标注当作贡献入口。
---@async
---@param class VM.TypeDeclaration
---@param name VM.FlowKey
---@param includeGlobalPaths? boolean
---@return VM.Declarations?
---@param prototype? boolean
function VM:getClassFieldWrites(class, name, includeGlobalPaths, prototype)
    return classFieldWrites(self, class, name, includeGlobalPaths, prototype)
end

--- 从类的声明文件及同名全局对象的扩展中收集补全和预览的写入。
---@async
---@param class VM.TypeDeclaration
---@param seen table<string, boolean>
---@param includeGlobalPaths? boolean
---@return table<string, VM.Declarations>
function VM:getClassCompletionWrites(class, seen, includeGlobalPaths)
    local candidates = {}
    for source in pairs(classWriteSources(self, class.uri)) do
        for key, nodes in pairs(self.fileDeclarations[source] or {}) do
            if key:sub(1, 12) == 'field-write:' and not seen[key:sub(13)] then
                local group = candidates[key] or {}
                group[source] = nodes
                candidates[key] = group
            end
        end
    end
    local results = {}
    for key, group in pairs(candidates) do
        results[key] = classFieldWrites(self, class, key:sub(13), includeGlobalPaths, nil, group)
    end
    return results
end

--- 查询已归入共享环境的直接字段写入。
---@param uri Uri
---@param nodeId integer
---@return VM.FieldWrite?
function VM:getSharedEnvironmentDirectWrite(uri, nodeId)
    local graph = self:getBindings(uri)
    local write = graph?.fieldWritesByNode[nodeId]
    local receiver = self.files[uri]?.first[nodeId]
    if write and receiver and isSharedEnvironment(self, uri, receiver, {}) then
        return write
    end
end

---@async
---@param vm VM
---@param uri Uri
---@param offset? integer
---@param name string
---@return table<Uri, integer[]>?
---@return boolean? reusable
local function collectSharedEnvironmentWritesAt(vm, uri, offset, name)
    local candidates = vm:getDeclarations('global:' .. name) or {}
    local fields = vm:getDeclarations('field-write:' .. name) or {}
    local effects = ls.vm.signatureGlobals(vm, name, uri, offset)
    if not next(candidates) and not next(fields) and not effects then
        return nil
    end
    local writes = effects or {}
    local reusable = not effects and not candidates[uri] and not next(fields)
    for source, nodes in pairs(candidates) do
        local sourceAst = assert(vm.files[source])
        local graph = assert(vm:getBindings(source))
        if next(graph.implicitEnvironmentWrites) then
            graph = assert(vm:getGraph(source))
        end
        for _, target in ipairs(nodes) do
            ---@type VM.GlobalWrite|VM.FieldWrite|nil
            local write = graph.globalWrites?[target]
            local fieldWrite = graph.globalFieldWritesByNode?[target]
            local environmentWrite = graph.fieldWritesByNode[target]
            if  not write
            and environmentWrite
            and (graph.environmentBindings[target] or graph.implicitEnvironmentReads[target])
            and not graph.definitions[target]
            and sourceAst.kind[target] == 'read' then
                reusable = false
                local environment, complete = vm:withEvaluation(ls.vm.evaluateReadEnvironment, source, target)
                if complete and environment == vm.environment then
                    write = environmentWrite
                end
            end
            local finish = write and write.finish or fieldWrite and fieldWrite.finish
            if  finish
            and (not offset or source ~= uri or finish <= offset) then
                writes[source] = writes[source] or {}
                writes[source][#writes[source]+1] = target
            end
        end
    end
    for source, nodes in pairs(fields) do
        for _, target in ipairs(nodes) do
            local write = vm:getSharedEnvironmentDirectWrite(source, target)
            if write and (not offset or source ~= uri or write.finish <= offset) then
                writes[source] = writes[source] or {}
                writes[source][#writes[source]+1] = target
            end
        end
    end
    if next(writes) then
        local members = vm:getDeclarations('global-member:' .. name)
        for source, nodes in pairs(members or {}) do
            if not writes[source] then
                local graph = assert(vm:getBindings(source))
                for _, node in ipairs(nodes) do
                    local entry = graph.globalFieldWritesByNode?[node]
                    if entry and (not offset or source ~= uri or entry.finish <= offset) then
                        writes[source] = { node }
                        break
                    end
                end
            end
        end
        reusable = reusable and not members?[uri]
    end
    return writes, reusable
end

--- 查询函数可沿用的唯一全局赋值，排除顶层读点和赋值自身。
---@async
---@param uri Uri
---@param nodeId integer
---@param name string
---@param offset integer
---@return integer?
function VM:getLaterGlobalWrite(uri, nodeId, name, offset)
    local target = self:getSoleGlobalWrite(uri, name)
    if not target then return nil end
    local ast = assert(self.files[uri])
    if guide.getRange(ast, target) <= offset then return nil end
    local graph = assert(self:getBindings(uri))
    local read = nodeId
    if ast.kind[read] == 'field' or ast.kind[read] == 'index' then
        read = ast.first[read]
        if ast.data[read] ~= '_ENV' then return nil end
    end
    local owner = graph.readOwners[read]
    if not owner or owner == ast.root or graph.environments[read] ~= true then return nil end
    local visible = collectSharedEnvironmentWritesAt(self, uri, offset, name)
    for source, nodes in pairs(visible or {}) do
        local bindings = assert(self:getBindings(source))
        for _, node in ipairs(nodes) do
            if bindings.globalFieldWritesByNode?[node]?.name ~= name then return nil end
        end
    end
    return target
end

--- 判断全局名是否有共享环境中的声明来源，不受当前读点限制。
---@async
---@param uri Uri
---@param name string
---@return boolean
function VM:hasSharedEnvironmentDeclaration(uri, name)
    local writes = collectSharedEnvironmentWritesAt(self, uri, nil, name)
    return writes ~= nil and next(writes) ~= nil
end

---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@param name string
---@param offset? integer
---@return table<Uri, integer[]>?
---@return boolean? reusable
local function collectSharedEnvironmentWrites(vm, uri, nodeId, name, offset)
    if not offset then
        local ast = vm.files[uri]
        if not ast then
            return nil
        end
        offset = guide.getRange(ast, nodeId)
    end
    local writes, reusable = collectSharedEnvironmentWritesAt(vm, uri, offset, name)
    if writes and not reusable and not writes[uri] then
        local target = vm:getLaterGlobalWrite(uri, nodeId, name, offset)
        if target then writes[uri] = { target } end
    end
    return writes, reusable
end

--- 核对环境别名的直接赋值，查声明时允许晚写，查值时遵守读点顺序。
---@async
---@param uri Uri
---@param receiver integer
---@param node integer
---@param name string
---@param queryStatus? boolean
---@return boolean
function VM:hasEnvironmentMemberValue(uri, receiver, node, name, queryStatus)
    if not isSharedEnvironment(self, uri, receiver, {}) then return false end
    local offset
    if not queryStatus then
        offset = guide.getRange(assert(self.files[uri]), node)
    end
    local writes = collectSharedEnvironmentWritesAt(self, uri, offset, name)
    for source, targets in pairs(writes or {}) do
        local graph = assert(self:getBindings(source))
        for _, target in ipairs(targets) do
            if graph.globalFieldWritesByNode?[target]?.name ~= name then
                return true
            end
        end
    end
    return false
end

--- 查询各文件在读取点可见的最近共享环境写入。结果只读，可能在同一代内共享。
---@async
---@param uri Uri
---@param nodeId integer
---@param name string
---@param offset? integer
---@return table<Uri, integer>?
function VM:getSharedEnvironmentWrites(uri, nodeId, name, offset)
    -- 仅静态写入可跨文件复用。来源文件自身还要按读点过滤后续写入。
    local store = valueCache.current(self)
    local cached = store.latestGlobalWrites[name]
    if cached and (offset or self.files[uri]) and not self:getDeclarations('global:' .. name)?[uri]
    and not self:getDeclarations('global-member:' .. name)?[uri] then
        return cached
    end
    local candidates, reusable = collectSharedEnvironmentWrites(self, uri, nodeId, name, offset)
    if not candidates then
        return nil
    end
    local writes = {}
    for source, targets in pairs(candidates) do
        local graph = self:getBindings(source)
        local lastFinish = -1
        for _, target in ipairs(targets) do
            local write = graph?.globalWrites?[target] or graph?.fieldWritesByNode[target] or graph?.confirmedGlobals?[target]
            local fieldWrite = graph?.globalFieldWritesByNode?[target]
            local finish = write and write.finish or fieldWrite and fieldWrite.finish
            if finish and finish >= lastFinish then
                writes[source] = target
                lastFinish = finish
            end
        end
    end
    if reusable then
        store.latestGlobalWrites[name] = writes
    end
    return writes
end

--- 查询指定读取点可见的共享环境字段名。
---@async
---@param uri Uri
---@param offset integer
---@param prefix string
---@param accept fun(name: string): boolean
---@return table<string, true>
function VM:getSharedEnvironmentFieldCompletionNames(uri, offset, prefix, accept)
    local names = {}
    local namespace = 'field-write:'
    local keyPrefix = namespace .. prefix
    for key, sources in pairs(self.declarations) do
        if key:sub(1, 10) == 'write-key:' then
            local name = key:sub(11)
            if name:sub(1, #prefix) == prefix and accept(name) and ls.vm.signatureGlobals(self, name, uri, offset) then
                names[name] = true
            end
        end
        if key:sub(1, #keyPrefix) == keyPrefix then
            local name = key:sub(#namespace + 1)
            if accept(name) then
                for source, targets in pairs(sources) do
                    for _, target in ipairs(targets) do
                        local write = self:getSharedEnvironmentDirectWrite(source, target)
                        if write and (source ~= uri or write.finish <= offset) then
                            names[name] = true
                            break
                        end
                    end
                    if names[name] then
                        break
                    end
                end
            end
        end
    end
    return names
end

--- 判断全局名是否由唯一可见写入绑定到共享环境。
---@async
---@param uri Uri
---@param offset integer
---@param name string
---@return boolean
function VM:isSharedEnvironmentGlobal(uri, offset, name)
    local writes = collectSharedEnvironmentWritesAt(self, uri, offset, name)
    local confirmed = false
    for source, targets in pairs(writes or {}) do
        local ast = assert(self.files[source])
        local graph = assert(self:getGraph(source))
        local seen = {}
        for _, target in ipairs(targets) do
            if not seen[target] then
                seen[target] = true
                ---@type VM.GlobalWrite|VM.FieldWrite|nil
                local write = graph.globalWrites?[target]
                local receiver = ast.first[target]
                if not write and receiver and ast.data[ast.next[receiver]] == name then
                    write = self:getSharedEnvironmentDirectWrite(source, target)
                end
                if write then
                    local initializer = write.initializer
                    if confirmed or write.conditional or write.returnIndex or type(initializer) ~= 'number'
                    or not isSharedEnvironment(self, source, initializer, {}) then
                        return false
                    end
                    confirmed = true
                end
            end
        end
    end
    return confirmed
end

---查询读取点可见的共享环境字段写入位置。
---@async
---@param uri Uri
---@param nodeId integer
---@param name string
---@param path (string|number|boolean)[]
---@return table<Uri, integer[]>?
function VM:getSharedEnvironmentFieldDefinitions(uri, nodeId, name, path)
    local selected = metaMember.path(self, uri, name, path)
    if selected then return selected.sources end
    local candidates = collectSharedEnvironmentWrites(self, uri, nodeId, name)
    if not candidates then
        return nil
    end
    local definitions = {}
    for source, targets in pairs(candidates) do
        local ast = self.files[source]
        local graph = self:getGraph(source)
        local seen = {}
        for _, target in ipairs(targets) do
            local write = graph?.globalFieldWritesByNode?[target]
            if  ast
            and write
            and fieldPathsEqual(write.path, path)
            and not seen[target] then
                seen[target] = true
                definitions[source] = definitions[source] or {}
                definitions[source][#definitions[source]+1] = fieldNameNode(ast, write.target)
            end
        end
    end
    if next(definitions) then
        return definitions
    end
end

--- 查询读取节点的词法声明或共享环境写入位置。
---@async
---@param uri Uri
---@param nodeId integer
---@return VM.Declarations?
function VM:getDefinitions(uri, nodeId)
    local ast = self.files[uri]
    local graph = self:getGraph(uri)
    if not ast or not graph then
        return nil
    end
    -- 声明自身在读点之前还不可见，不能退回其他文件的成员写入。
    if (graph.classTypes[nodeId] or graph.declaredTypes[nodeId])
    and (graph.globalWrites?[nodeId] or graph.globalFieldWritesByNode?[nodeId]) then
        return { [uri] = { fieldNameNode(ast, nodeId) } }
    end
    local kind = ast.kind[nodeId]
    if kind == 'label-name' then
        local target = graph.labelTargets?[nodeId]
        if target then
            return { [uri] = { target } }
        end
        return nil
    end
    local member = kind == 'field' or kind == 'safe-field'
        or kind == 'method' or kind == 'safe-method' or kind == 'index'
    local memberReceiver = member and ast.first[nodeId]
    local sharedReceiver = memberReceiver and isSharedEnvironment(self, uri, memberReceiver, {})
    if member and not sharedReceiver then
        local selected = globalAlias.metaMethod(self, uri, ast, nodeId)
        if selected then return selected.sources end
        local source, target, field = self:getGlobalFieldSource(uri, nodeId)
        if source and target and source ~= uri then
            return { [source] = { field or fieldNameNode(assert(self.files[source]), target) } }
        end
        local definitions = self:getFieldDefinitions(uri, nodeId, true)
        local root, path = environmentRoot(ast, nodeId)
        if root and path then
            if  not source and #path == 1
            and not graph.definitions[root] and graph.environments[root] == true
            and (not definitions or not next(definitions)) then
                local shared = self:getSharedEnvironmentFieldDefinitions(uri, nodeId, ast.data[root], path)
                if shared then return shared end
            end
            local offset = guide.getRange(ast, nodeId)
            local locations = {}
            local rootName = ast.data[root]
            local rootDeclaration = graph.definitions[root]
            local declaredType = rootDeclaration and graph.declaredTypes[rootDeclaration]
            local receiverValue, receiverComplete
            local receiverStatus = 'unknown'
            if #path > 1 and rootDeclaration then
                if declaredType then
                    receiverValue, receiverComplete = ls.vm.evaluateType(self, uri, declaredType)
                else
                    receiverValue, receiverComplete = self:evaluate(uri, root)
                end
                if receiverComplete then
                    receiverStatus = self:getDeclaredClassFieldStatus(receiverValue, path[1])
                end
            end
            if receiverComplete and #path > 1 and receiverStatus == 'missing' then
                local locations = self:getClassNestedFieldDefinitions(receiverValue, path)
                if locations then
                    return locations
                end
            end
            if definitions then
                return next(definitions) and definitions or nil
            end
            local rootIsEnvironment = graph.environments[root] == true
            local fieldRoots = {}
            local receiver = rootDeclaration and graph.receiverAliases[rootDeclaration]
            local receiverRoot, receiverPath
            if receiver then
                receiverRoot, receiverPath = environmentRoot(ast, receiver)
            end
            if receiverRoot and receiverPath then
                rootName = ast.data[receiverRoot]
                root = receiverRoot
                rootDeclaration = graph.definitions[receiverRoot]
                rootIsEnvironment = graph.environments[receiverRoot] == true
                local combinedPath = {}
                for _, key in ipairs(receiverPath) do
                    combinedPath[#combinedPath+1] = key
                end
                for _, key in ipairs(path) do
                    combinedPath[#combinedPath+1] = key
                end
                path = combinedPath
            end
            if rootDeclaration and ast.kind[rootDeclaration] ~= 'name' then
                local aliasRoot, aliasPath = environmentRoot(ast, rootDeclaration)
                local aliasDeclaration = aliasRoot and graph.definitions[aliasRoot]
                if  aliasRoot and aliasPath
                and (aliasDeclaration or graph.environments[aliasRoot] == true) then
                    rootName = ast.data[aliasRoot]
                    root = aliasRoot
                    rootDeclaration = aliasDeclaration
                    local combinedPath = {}
                    for _, key in ipairs(aliasPath) do
                        combinedPath[#combinedPath+1] = key
                    end
                    for _, key in ipairs(path) do
                        combinedPath[#combinedPath+1] = key
                    end
                    path = combinedPath
                    rootIsEnvironment = not aliasDeclaration and graph.environments[aliasRoot] == true
                end
            end
            if not rootDeclaration then
                rootDeclaration = self:getVisibleLocals(uri, offset)[rootName]
                rootIsEnvironment = not rootDeclaration
            end
            if rootDeclaration or rootIsEnvironment then
                local initializer = graph.initializers[root]
                    or graph.initializers[rootDeclaration]
                    or graph.declaredInitializers[rootDeclaration]
                if type(initializer) == 'number' then
                    local initialKind = ast.kind[initializer]
                    if initialKind == 'read' then
                        rootName = ast.data[initializer]
                        root = initializer
                        rootDeclaration = nil
                        rootIsEnvironment = graph.environments[root] == true
                    end
                end
                local tableInitializers = {}
                local seenTableInitializers = {}
                collectTableInitializers(ast, graph, initializer or root, nil, seenTableInitializers, tableInitializers, fieldRoots)
                if rootIsEnvironment and rootName then
                    for target, write in pairs(graph.globalWrites or {}) do
                        local writeInitializer = write.initializer
                        local returnIndex = write.returnIndex
                        if  environmentName(ast, target) == rootName
                        and write.finish <= offset
                        and type(writeInitializer) == 'number' then
                            if type(returnIndex) == 'number' then
                                collectTableInitializers(ast, graph, writeInitializer, returnIndex, seenTableInitializers, tableInitializers, fieldRoots)
                            else
                                collectTableInitializers(ast, graph, writeInitializer, nil, seenTableInitializers, tableInitializers, fieldRoots)
                            end
                        end
                    end
                end
                for _, tableNode in ipairs(tableInitializers) do
                    local target = findTableField(ast, tableNode, path)
                    if target then
                        locations[uri] = locations[uri] or {}
                        locations[uri][#locations[uri]+1] = target
                    end
                end
                if type(initializer) == 'number' then
                    local initialKind = ast.kind[initializer]
                    if initialKind == 'field' or initialKind == 'safe-field' or initialKind == 'index' then
                        local initialRoot, initialPath = environmentRoot(ast, initializer)
                        if initialRoot and initialPath then
                            rootName = ast.data[initialRoot]
                            root = initialRoot
                            rootDeclaration = graph.definitions[initialRoot]
                            rootIsEnvironment = graph.environments[initialRoot] == true
                            local suffix = path
                            path = {}
                            for _, key in ipairs(initialPath) do
                                path[#path+1] = key
                            end
                            for _, key in ipairs(suffix) do
                                path[#path+1] = key
                            end
                        end
                    end
                end
            end
            for _, write in ipairs(graph.fieldWrites or {}) do
                local writeRoot, writePath = environmentRoot(ast, write.target)
                local target
                local writeDeclaration = writeRoot and graph.definitions[writeRoot]
                local writeName = writeRoot and ast.data[writeRoot]
                local writeEnvironment = writeRoot and graph.environments[writeRoot] == true
                if writeDeclaration and ast.kind[writeDeclaration] ~= 'name' then
                    local aliasRoot, aliasPath = environmentRoot(ast, writeDeclaration)
                    local aliasDeclaration = aliasRoot and graph.definitions[aliasRoot]
                    if  aliasRoot and aliasPath
                    and (aliasDeclaration or graph.environments[aliasRoot] == true) then
                        writeName = ast.data[aliasRoot]
                        writeDeclaration = aliasDeclaration
                        writeEnvironment = not aliasDeclaration and graph.environments[aliasRoot] == true
                        local combinedPath = {}
                        for _, key in ipairs(aliasPath) do
                            combinedPath[#combinedPath+1] = key
                        end
                        for _, key in ipairs(writePath or {}) do
                            combinedPath[#combinedPath+1] = key
                        end
                        writePath = combinedPath
                        writeDeclaration = nil
                    end
                end
                local sameRoot = rootDeclaration and writeDeclaration == rootDeclaration
                if  not rootDeclaration
                and not writeDeclaration
                and rootName
                and writeRoot
                and writeName == rootName
                and rootIsEnvironment
                and writeEnvironment then
                    sameRoot = true
                end
                if not sameRoot then
                    for _, fieldRoot in ipairs(fieldRoots) do
                        local fieldRootDeclaration = graph.definitions[fieldRoot]
                        if fieldRootDeclaration and fieldRootDeclaration == writeDeclaration then
                            sameRoot = true
                            break
                        end
                        if  not fieldRootDeclaration
                        and ast.data[fieldRoot] == writeName
                        and graph.environments[fieldRoot] == true
                        and writeEnvironment then
                            sameRoot = true
                            break
                        end
                    end
                end
                if  writeRoot and writePath
                and sameRoot then
                    if fieldPathsEqual(path, writePath) then
                        target = fieldNameNode(ast, write.target)
                    elseif #writePath < #path then
                        local isPrefix = true
                        for index = 1, #writePath do
                            if writePath[index] ~= path[index] then
                                isPrefix = false
                                break
                            end
                        end
                        local initializer = write.initializer
                        if isPrefix and type(initializer) == 'number'
                        and ast.kind[initializer] == 'table' then
                            local suffix = {}
                            for index = #writePath + 1, #path do
                                suffix[#suffix+1] = path[index]
                            end
                            target = findTableField(ast, initializer, suffix)
                        end
                    end
                end
                if target and (write.finish <= offset or ast.kind[write.target] == 'method') then
                    locations[uri] = locations[uri] or {}
                    locations[uri][#locations[uri]+1] = target
                end
            end
            if rootName and rootIsEnvironment then
                for _, entry in ipairs(graph.globalFieldWrites or {}) do
                    if entry.name == rootName
                    and fieldPathsEqual(path, entry.path)
                    and entry.finish <= offset then
                        locations[uri] = locations[uri] or {}
                        locations[uri][#locations[uri]+1] = fieldNameNode(ast, entry.target)
                    end
                end
            end
            if next(locations) then
                return locations
            end
        end
        if definitions then
            return next(definitions) and definitions or nil
        end
    end
    if ast.environment and graph.environmentBindings[nodeId] == ast.environment then
        return self:getFieldDefinitions(uri, nodeId, true)
    end
    local declaration = graph.definitions[nodeId]
    if declaration then
        if declaration == ast.environment then return nil end
        local locations = { [uri] = { declaration } }
        local seen = { [declaration] = true }
        for _, target in ipairs(graph.functionDeclarations[declaration] or {}) do
            if not seen[target] then
                seen[target] = true
                locations[uri][#locations[uri]+1] = target
            end
        end
        local initializer = graph.initializers[nodeId]
            or graph.initializers[declaration]
            or graph.declaredInitializers[declaration]
        if type(initializer) == 'number'
        and ast.kind[initializer] == 'function'
        and not graph.functionNames[initializer]
        and not seen[initializer] then
            locations[uri][#locations[uri]+1] = initializer
        end
        return locations
    end
    local name, receiver = environmentName(ast, nodeId)
    if memberReceiver then
        receiver = memberReceiver
        local key = ast.next[receiver]
        local keyName = (ast.kind[key] == 'field-name' or ast.kind[key] == 'string') and ast.data[key]
        if type(keyName) == 'string' and sharedReceiver then
            name = keyName
        else
            receiver = nil
        end
    end
    if not name or (not receiver and graph.environments[nodeId] ~= true) then
        return nil
    end
    local writes = collectSharedEnvironmentWrites(self, uri, nodeId, name)
    if not writes or next(writes) == nil then
        return nil
    end
    -- 全局表的成员写入不能替代根变量自身的定义。没有直接赋值时保留隐式表来源。
    local direct = {}
    for source, targets in pairs(writes) do
        local graph = assert(self:getBindings(source))
        for _, target in ipairs(targets) do
            if graph.globalWrites?[target] or not graph.globalFieldWritesByNode?[target] then
                direct[source] = direct[source] or {}
                direct[source][#direct[source]+1] = target
            end
        end
    end
    if next(direct) then
        writes = direct
    end
    local locations = {}
    for source, targets in pairs(writes) do
        locations[source] = {}
        local seen = {}
        local sourceGraph = assert(self:getBindings(source))
        local sourceAst = assert(self.files[source])
        table.sort(targets, function (left, right)
            local leftWrite = sourceGraph.globalWrites?[left] or sourceGraph.fieldWritesByNode[left]
            local leftField = sourceGraph.globalFieldWritesByNode?[left]
            local rightWrite = sourceGraph.globalWrites?[right] or sourceGraph.fieldWritesByNode[right]
            local rightField = sourceGraph.globalFieldWritesByNode?[right]
            local leftFinish = leftWrite and leftWrite.finish or leftField and leftField.finish or -1
            local rightFinish = rightWrite and rightWrite.finish or rightField and rightField.finish or -1
            return leftFinish < rightFinish
        end)
        for _, target in ipairs(targets) do
            if not seen[target] then
                seen[target] = true
                locations[source][#locations[source]+1] = sourceGraph.fieldWritesByNode[target]
                    and fieldNameNode(sourceAst, target) or target
            end
        end
    end
    return locations
end

---@param ast LuaParser.Ast
---@param parent integer
---@param offset integer
---@param visible table<string, integer>
---@param declarations table<string, integer>
local function collectVisibleLocals(ast, parent, offset, visible, declarations)
    local statement = ast.first[parent]
    while statement do
        local start, finish = guide.getRange(ast, statement)
        if start >= offset then
            return
        end
        local kind = ast.kind[statement]
        if kind == 'local' and finish < offset then
            local declaration = firstLocalName(ast, statement)
            while ast.kind[declaration] == 'name' do
                visible[ast.data[declaration]] = declaration
                declarations[ast.data[declaration]] = statement
                declaration = ast.next[declaration]
            end
        elseif kind == 'local-function' or kind == 'function' then
            local target = ast.first[statement]
            if kind == 'local-function' and ast.kind[target] == 'name' then
                local parameters = ast.first[ast.next[target]]
                local body = parameters and ast.next[parameters]
                if finish < offset or body and guide.getRange(ast, body) <= offset then
                    visible[ast.data[target]] = target
                    declarations[ast.data[target]] = statement
                end
            end
            local functionNode = ast.kind[target] == 'function' and target or target and ast.next[target]
            if functionNode and ast.kind[functionNode] == 'function' and offset < finish then
                local parameters = ast.first[functionNode]
                local body = parameters and ast.next[parameters]
                if body then
                    local bodyStart = guide.getRange(ast, body)
                    if bodyStart <= offset then
                        local parameter = ast.first[parameters]
                        while parameter do
                            local name = ast.kind[parameter] == 'param' and parameter
                                or ast.kind[parameter] == 'vararg-param' and ast.first[parameter]
                            if name then
                                visible[ast.data[name]] = name
                                declarations[ast.data[name]] = statement
                            end
                            parameter = ast.next[parameter]
                        end
                        collectVisibleLocals(ast, body, offset, visible, declarations)
                    end
                end
                return
            end
        elseif kind == 'do' and offset < finish then
            collectVisibleLocals(ast, statement, offset, visible, declarations)
            return
        elseif kind == 'return' and offset < finish then
            local child = ast.first[statement]
            while child do
                if ast.kind[child] == 'function' then
                    local parameters = ast.first[child]
                    local body = parameters and ast.next[parameters]
                    if body then
                        local bodyStart = guide.getRange(ast, body)
                        if bodyStart <= offset then
                            local parameter = ast.first[parameters]
                            while parameter do
                                local name = ast.kind[parameter] == 'param' and parameter
                                    or ast.kind[parameter] == 'vararg-param' and ast.first[parameter]
                                if name then
                                    visible[ast.data[name]] = name
                                    declarations[ast.data[name]] = child
                                end
                                parameter = ast.next[parameter]
                            end
                            collectVisibleLocals(ast, body, offset, visible, declarations)
                        end
                    end
                end
                child = ast.next[child]
            end
            return
        end
        if offset < finish then
            local pending = { statement }
            while #pending > 0 do
                local node = table.remove(pending)
                local nodeStart, nodeFinish = guide.getRange(ast, node)
                if nodeStart <= offset and offset < nodeFinish then
                    if ast.kind[node] == 'block' then
                        collectVisibleLocals(ast, node, offset, visible, declarations)
                        return
                    elseif ast.kind[node] == 'function' then
                        local parameters = ast.first[node]
                        local body = parameters and ast.next[parameters]
                        if body and guide.getRange(ast, body) <= offset then
                            local parameter = ast.first[parameters]
                            while parameter do
                                local name = ast.kind[parameter] == 'param' and parameter
                                    or ast.kind[parameter] == 'vararg-param' and ast.first[parameter]
                                if name then
                                    visible[ast.data[name]] = name
                                    declarations[ast.data[name]] = statement
                                end
                                parameter = ast.next[parameter]
                            end
                            collectVisibleLocals(ast, body, offset, visible, declarations)
                            return
                        end
                    else
                        local child = ast.first[node]
                        while child do
                            pending[#pending+1] = child
                            child = ast.next[child]
                        end
                    end
                end
            end
            return
        end
        statement = ast.next[statement]
    end
end

--- 查询指定位置可见的局部变量及其来源语句。
---@param uri Uri
---@param offset integer # 零基字节偏移
---@return table<string, integer> declarations
---@return table<string, integer> sourceStatements
function VM:getVisibleLocals(uri, offset)
    local ast = self.files[uri]
    local visible = {}
    local declarations = {}
    if ast then
        collectVisibleLocals(ast, ast.root, offset, visible, declarations)
    end
    return visible, declarations
end

---@alias VM.CompletionClass { uri: Uri, node: integer, binding?: integer, global?: boolean }
---@alias VM.GlobalCompletionCandidate { uri: Uri, node: integer, value?: VM.Value, class?: VM.CompletionClass }

--- 获取指定位置可见的全局声明值与来源。
---@async
---@param uri Uri
---@param offset integer
---@param name string
---@return VM.GlobalCompletionCandidate[]
function VM:getGlobalCompletionInfo(uri, offset, name)
    return self:withEvaluation(function (context) ---@async
        local candidates = {}
        local preferred = globalPreference.get(self, uri, name)
        for source, nodes in pairs(self:getDeclarations('global:' .. name) or {}) do
            local ast = self.files[source]
            local graph = self:getGraph(source)
            if ast and graph then
                for _, target in ipairs(nodes) do
                    local write = graph.globalWrites?[target]
                    if  write and (source ~= uri or write.finish <= offset)
                    and (not preferred or source == preferred.source and target == preferred.target) then
                        local value, complete
                        local class, binding = classInitializer.globalTableClass(ast, graph, target)
                        class = class or graph.classTypes[target]
                        if class then
                            value, complete = ls.vm.evaluateType(self, source, class)
                        else
                            value, complete = ls.vm.evaluateDeclaration(context, source, target)
                        end
                        local node = target
                        local initializer = write.initializer
                        if type(initializer) == 'number'
                        and ast.kind[initializer] == 'function'
                        and graph.functionNames[initializer] == name then
                            node = initializer
                        end
                        ---@type VM.GlobalCompletionCandidate
                        local candidate = { uri = source, node = node }
                        if class then
                            candidate.class = {
                                uri = source,
                                node = class,
                                binding = not preferred and (binding or target) or nil,
                                global = true,
                            }
                        end
                        if complete then
                            candidate.value = value
                        end
                        candidates[#candidates+1] = candidate
                    end
                end
            end
        end
        return candidates
    end)
end

--- 获取指定位置可见的全局函数签名。
---@async
---@param uri Uri
---@param offset integer
---@param name string
---@return VM.Signature[]
function VM:getGlobalCompletionSignatures(uri, offset, name)
    local signatures = {}
    local seen = {}
    for _, candidate in ipairs(self:getGlobalCompletionInfo(uri, offset, name)) do
        local value = candidate.value
        if value and ls.vm.isOverloadSet(value) then
            for _, signature in ipairs(value.signatures) do
                if not seen[signature] then
                    seen[signature] = true
                    signatures[#signatures+1] = signature
                end
            end
        elseif value and ls.vm.isSignature(value) and not seen[value] then
            seen[value] = true
            signatures[#signatures+1] = value
        end
    end
    return signatures
end
