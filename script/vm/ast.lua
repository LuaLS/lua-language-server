local guide = require 'parser.guide'

local declaredTypeKinds = {
    ['cat-name'] = true,
    ['cat-generic'] = true,
    ['cat-integer'] = true,
    ['cat-string'] = true,
    ['cat-boolean'] = true,
    ['cat-paren'] = true,
    ['cat-described'] = true,
    ['cat-union'] = true,
    ['cat-intersection'] = true,
    ['cat-subtract'] = true,
    ['cat-array'] = true,
    ['cat-index'] = true,
    ['cat-tuple'] = true,
    ['cat-optional'] = true,
    ['cat-function'] = true,
}

local MAX_ACTIVE_LOCALS = 200

---@alias VM.GlobalFieldWrite { target: integer, name: string, path: (string|number|boolean)[], finish: integer, initializer: integer|boolean, returnIndex?: integer }
---@alias VM.GlobalWrite { initializer: integer|boolean, finish: integer, returnIndex?: integer, conditional?: boolean }
---@alias VM.NarrowArgument { truthy?: true, types?: integer[] }
---@alias VM.FieldWrite { target: integer, finish: integer, initializer: integer|boolean, returnIndex?: integer, scope: integer, conditional?: boolean, loop?: integer, castActions?: VM.FlowCastAction[], methodVisibility?: 'public'|'private'|'protected', declaredType?: integer, opaqueTable?: true }

---@class VM.Graph
---@field initializers table<integer, integer|false|nil>
---@field definitions table<integer, integer?>
---@field receiverAliases table<integer, integer>
---@field implicitMethodReceiver? integer
---@field implicitMethodReads table<integer, true>
---@field declaredTypes table<integer, integer?>
---@field classTypes table<integer, integer>
---@field parameters table<integer, { functionNode: integer, index: integer, typeNode?: integer }>
---@field loopVariables table<integer, { index: integer, iterator?: integer, numericControls?: integer }>
---@field inferring table<integer, true>
---@field declaredInitializers table<integer, integer|false|nil>
---@field flowReads table<integer, VM.FlowRead?>
---@field valueReads table<integer, integer[]|false?>
---@field typeReads table<integer, integer[]?>
---@field castReads table<integer, VM.FlowCastSequence[]?>
---@field castTargets table<integer, true?>
---@field capturedWrites table<integer, true?>
---@field reassignedLocals table<integer, true?>
---@field localWriteTargets table<integer, true>
---@field outerLocals? table<string, integer|false>
---@field localOwners table<integer, integer>
---@field readOwners table<integer, integer>
---@field functionParents table<integer, integer>
---@field functionOwner integer
---@field crossFunctionWriteSources? table<integer, integer[]>
---@field localTypes? table<string, integer[]?>
---@field environments table<integer, integer|boolean|nil>
---@field environmentBindings table<integer, integer?>
---@field signatures table<integer, integer>
---@field noReturnSignatures table<integer, true?>
---@field narrowSignatures table<integer, table<integer, VM.NarrowArgument>?>
---@field returnSlots table<integer, { call: integer, index: integer }>
---@field declaredReturnSlots table<integer, { call: integer, index: integer }>
---@field fieldWrites? VM.FieldWrite[]
---@field fieldWritesByNode table<integer, VM.FieldWrite>
---@field fieldReadWrites table<integer, VM.FlowReadWrite[]>
---@field rootFieldCallWrites? VM.FieldWrite[]
---@field deferredRootFieldWrites? table<integer, VM.FieldWrite>
---@field returnFlows table<integer, VM.ReturnFlow?>
---@field functionNames table<integer, string?>
---@field functionDeclarations table<integer, integer[]>
---@field varargs table<integer, integer?>
---@field varargParameters table<integer, integer?>
---@field namedVarargParameters table<integer, integer?>
---@field varargTypeSources table<integer, integer?>
---@field implicitEnvironment? integer|false
---@field implicitEnvironmentReads table<integer, integer[]|false?>
---@field implicitEnvironmentWrites table<integer, true?>
---@field globalWrites? table<integer, VM.GlobalWrite>
---@field globalFieldWrites? VM.GlobalFieldWrite[]
---@field globalFieldWritesByNode? table<integer, VM.GlobalFieldWrite>
---@field bindingDiagnostics { code: string, node: integer, relatedNode?: integer }[]
---@field collectBindingDiagnostics fun(self: VM.Graph, ast: LuaParser.Ast)
local Graph = Class 'VM.Graph'

---@class VM
---@field graphs table<Uri, VM.Graph?>
local VM = Class 'VM'

---@param ast LuaParser.Ast
---@param statement integer
---@return integer?
local function firstLocalName(ast, statement)
    local first = ast.first[statement]
    return ast.kind[first] == 'prefix-attribute' and ast.next[first] or first
end

---@param ast LuaParser.Ast
---@param nodeId integer
---@param nameNode? integer
---@return string? name
---@return boolean fileLocal
local function annotationName(ast, nodeId, nameNode)
    local attributes = ast.first[nodeId]
    local fileLocal = false
    if ast.kind[attributes] == 'cat-attributes' then
        local attribute = ast.first[attributes]
        while attribute do
            if ast.data[attribute] == 'local' then
                fileLocal = true
            end
            attribute = ast.next[attribute]
        end
        if not nameNode then
            nameNode = ast.next[attributes]
        end
    end
    return ast.data[nameNode or attributes], fileLocal
end

---@param ast LuaParser.Ast
---@param nodeId integer
---@return string? name
---@return integer? receiver
local function environmentName(ast, nodeId)
    local kind = ast.kind[nodeId]
    if kind == 'read' then
        return ast.data[nodeId]
    end
    if kind == 'field' then
        local receiver = ast.first[nodeId]
        local field = ast.next[receiver]
        if  ast.kind[receiver] == 'read'
        and ast.data[receiver] == '_ENV'
        and ast.kind[field] == 'field-name' then
            return ast.data[field], receiver
        end
    end
end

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

--- 拆出静态字段路径的裸名根与字面量键。
---@param ast LuaParser.Ast
---@param nodeId integer
---@return integer? root
---@return (string|number|boolean)[]? path
local function environmentRoot(ast, nodeId)
    local path = {}
    local node = nodeId
    while ast.kind[node] == 'field' or ast.kind[node] == 'safe-field'
    or ast.kind[node] == 'method' or ast.kind[node] == 'safe-method'
    or ast.kind[node] == 'index' do
        local receiver = ast.first[node]
        local keyNode = receiver and ast.next[receiver]
        local kind = ast.kind[keyNode]
        local key
        if kind == 'field-name' or kind == 'string' or kind == 'integer'
        or kind == 'float' or kind == 'boolean' then
            key = ast.data[keyNode]
        end
        if key == nil then
            return
        end
        table.insert(path, 1, key)
        node = assert(receiver)
    end
    if ast.kind[node] == 'read' then
        return node, path
    end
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
---@return integer? nodeId
local function findTableField(ast, tableNode, path)
    local target
    for pathIndex, key in ipairs(path) do
        local field = ast.first[tableNode]
        local itemIndex = 0
        local value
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
                    target = keyNode
                end
                fieldValue = keyNode and ast.next[keyNode]
            elseif kind == 'table-item' then
                itemIndex = itemIndex + 1
                fieldKey = itemIndex
                fieldValue = ast.first[field]
            end
            if fieldKey == key then
                target = kind == 'table-name' and field or target
                value = fieldValue
                break
            end
            field = ast.next[field]
        end
        if not value then
            if pathIndex == #path then
                return nil
            end
            return nil
        end
        if pathIndex < #path then
            if ast.kind[value] ~= 'table' then
                return nil
            end
            tableNode = value
        end
    end
    return target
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
---@return table<string, integer[]>
function VM:collectDeclarations(ast)
    local declarations = {}
    ---@param name string
    ---@param nodeId integer
    local function add(name, nodeId)
        local nodes = declarations[name] or {}
        nodes[#nodes+1] = nodeId
        declarations[name] = nodes
    end
    for nodeId, kind in ipairs(ast.kind) do
        if kind == 'class' then
            local name, fileLocal = annotationName(ast, nodeId, nodeId)
            if name and not fileLocal then
                add('class:' .. name, nodeId)
            end
        elseif kind == 'cat-alias' then
            local name, fileLocal = annotationName(ast, nodeId)
            if name and not fileLocal then
                add('alias:' .. name, nodeId)
            end
        elseif kind == 'assign' then
            local target = ast.first[nodeId]
            for _ = 1, ast.data[nodeId] do
                if not target then
                    break
                end
                local name = environmentName(ast, target)
                if not name then
                    local root = environmentRoot(ast, target)
                    name = root and ast.data[root]
                end
                if name then
                    add('global:' .. name, target)
                end
                local receiver = ast.first[target]
                local key = receiver and ast.next[receiver]
                if (ast.kind[target] == 'field' or ast.kind[target] == 'index')
                and (ast.kind[key] == 'field-name' or ast.kind[key] == 'string')
                and type(ast.data[key]) == 'string' then
                    add('field-write:' .. ast.data[key], target)
                end
                target = ast.next[target]
            end
        elseif kind == 'read' then
            local name = ast.data[nodeId]
            if type(name) == 'string' then
                add('name-use:' .. name, nodeId)
            end
        elseif kind == 'global' then
            local name = firstLocalName(ast, nodeId)
            while name and ast.kind[name] == 'name' do
                add('global:' .. ast.data[name], name)
                add('name-use:' .. ast.data[name], name)
                name = ast.next[name]
            end
        elseif kind == 'function-declaration' or kind == 'global-function' then
            local target = ast.first[nodeId]
            if target then
                local name = environmentName(ast, target)
                if name then
                    add('global:' .. name, target)
                end
                local receiver = ast.first[target]
                local key = receiver and ast.next[receiver]
                if (ast.kind[target] == 'field' or ast.kind[target] == 'method')
                and type(ast.data[key]) == 'string' then
                    add('field-write:' .. ast.data[key], target)
                end
            end
        end
    end
    local statement = ast.first[ast.root]
    while statement do
        local kind = ast.kind[statement]
        if kind == 'local' then
            local name = firstLocalName(ast, statement)
            while name and ast.kind[name] == 'name' do
                add(ast.data[name], name)
                name = ast.next[name]
            end
        end
        statement = ast.next[statement]
    end
    return declarations
end

local bindBlock

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param noReturn? true
---@param narrowNames? table<string, VM.NarrowArgument>
local function bindSignatureBehavior(ast, graph, node, noReturn, narrowNames)
    graph.noReturnSignatures[node] = noReturn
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
        return graph.initializers[environment] or false
    end
    if graph.implicitEnvironment ~= nil then
        return graph.implicitEnvironment
    end
    return true
end

---@type fun(ast: LuaParser.Ast, nodeId: integer, locals: table<string, integer|false>, graph: VM.Graph, conditional?: boolean)
local bindCast

---@param ast LuaParser.Ast
---@param nodeId? integer
---@return integer?
local function functionLiteral(ast, nodeId)
    while nodeId do
        local kind = ast.kind[nodeId]
        if kind == 'function' then
            return nodeId
        end
        if kind ~= 'paren' then
            return nil
        end
        nodeId = ast.first[nodeId]
    end
end

---@param ast LuaParser.Ast
---@param nodeId? integer
---@param locals table<string, integer|false>
---@param graph VM.Graph
---@param implicitSelf integer?
local function bindExpression(ast, nodeId, locals, graph, implicitSelf)
    while ast.kind[nodeId] == 'paren' or ast.kind[nodeId] == 'unary' do
        nodeId = ast.first[nodeId]
    end
    if not nodeId then
        return
    end
    if ast.kind[nodeId] == 'function' then
        graph.signatures[nodeId] = graph.signatures[nodeId] or ast.argumentReturns[nodeId]
        bindFunction(ast, nodeId, locals, graph, implicitSelf)
        return
    end
    if ast.kind[nodeId] == 'read' then
        graph.readOwners[nodeId] = graph.functionOwner
        graph.fieldReadScopes[nodeId] = graph.fieldWriteScope
        local name = ast.data[nodeId]
        local declaration = locals[name]
        if declaration then
            graph.definitions[nodeId] = declaration
            if name == 'self' and graph.implicitMethodReceiver == declaration then
                graph.implicitMethodReads[nodeId] = true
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
        end
        return
    end
    if ast.kind[nodeId] == 'varargs' then
        graph.varargs[nodeId] = graph.fieldWriteScope
        return
    end
    for _, annotation in ipairs(ast.tableFieldAnnotations[nodeId] or {}) do
        if ast.kind[annotation] == 'class' then
            graph.classTypes[nodeId] = annotation
        end
    end
    if ast.kind[nodeId] == 'field' or ast.kind[nodeId] == 'method'
    or ast.kind[nodeId] == 'safe-field' or ast.kind[nodeId] == 'safe-method' then
        graph.fieldReadScopes[nodeId] = graph.fieldWriteScope
    end
    local child = ast.first[nodeId]
    while child do
        if ast.kind[child] == 'cat-cast' then
            bindCast(ast, child, locals, graph, true)
        else
            bindExpression(ast, child, locals, graph)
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
---@param statement integer
---@param locals table<string, integer|false>
---@param graph VM.Graph
---@param declaredType? integer
local function bindAssignment(ast, statement, locals, graph, declaredType)
    local first = ast.first[statement]
    local count = ast.data[statement]
    local target = first
    for _ = 1, count do
        bindExpression(ast, target, locals, graph)
        target = ast.next[target]
    end
    local value = target
    local current = value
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
        if value and not ast.next[value] and (ls.vm.isCall(valueKind) or valueKind == 'varargs') then
            slot = { call = value, index = position - valueCount + 1 }
        elseif not value and tailCall then
            slot = { call = tailCall, index = tailIndex }
        end
        if ast.kind[target] == 'read' then
            local declaration = graph.definitions[target]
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
        if graph.globalFieldWrites and (ast.kind[target] == 'field' or ast.kind[target] == 'index') then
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
                local write = {
                    target = target,
                    finish = finish,
                    initializer = slot and slot.call or initializer,
                    returnIndex = slot?.index,
                    scope = assert(graph.fieldWriteScope),
                    conditional = graph.fieldWriteConditional,
                    loop = graph.fieldWriteLoop,
                }
                graph.fieldWrites[#graph.fieldWrites+1] = write
                graph.fieldWritesByNode[target] = write
            end
        elseif graph.fieldWrites and ((ast.kind[target] == 'read'
            and not graph.definitions[target]
            and ast.data[target] ~= '_ENV')
            or ast.kind[target] == 'field' or ast.kind[target] == 'index') then
            local write = {
                target = target,
                finish = finish,
                initializer = slot and slot.call or initializer,
                returnIndex = slot?.index,
                scope = graph.fieldWriteScope,
                conditional = graph.fieldWriteConditional,
                loop = graph.fieldWriteLoop,
                declaredType = declaredType,
            }
            graph.fieldWrites[#graph.fieldWrites+1] = write
            graph.fieldWritesByNode[target] = write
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
        bindExpression(ast, child, locals, graph)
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
    local noReturn
    ---@type 'public'|'private'|'protected'?
    local methodVisibility
    ---@type table<string, VM.NarrowArgument>?
    local narrowNames
    ---@type table<string, integer>?
    local pendingParams
    local pendingParamsGroup
    local classDeclared
    while statement do
        local child = ast.first[statement]
        local kind = ast.kind[statement]
        if kind == 'goto' then
            graph.fieldScopeHasJumps[graph.fieldWriteScope] = true
        end
        if kind == 'local' or kind == 'global' then
            child = firstLocalName(ast, statement)
            local value = child
            while ast.kind[value] == 'name' do
                value = ast.next[value]
            end
            if kind == 'local' and child then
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
            local functionNode = functionLiteral(ast, value)
            if functionNode then
                local attached = signature or signatureGroup
                if kind == 'local' and attached then
                    graph.signatures[functionNode] = attached
                end
                bindSignatureBehavior(ast, graph, functionNode, noReturn, narrowNames)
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
                if kind == 'local' then
                    if valueNode ~= true then
                        graph.initializers[child] = valueNode
                    end
                    graph.declaredInitializers[child] = value
                    locals[name] = child
                    localCount = addLocalBinding(graph, localCounter, child, localCount)
                    graph.returnSlots[child] = slot
                    if slot then
                        graph.declaredReturnSlots[child] = slot
                    else
                        graph.declaredReturnSlots[child] = nil
                    end
                elseif graph.globalWrites and bindEnvironment(locals, graph) == true then
                    graph.globalWrites[child] = {
                        initializer = slot and slot.call or valueNode,
                        finish = finish,
                        returnIndex = slot?.index,
                    }
                end
                if kind == 'global' then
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
                    graph.signatures[functionNode] = signature or signatureGroup
                    graph.functionNames[functionNode] = ast.data[child]
                    bindSignatureBehavior(ast, graph, functionNode, noReturn, narrowNames)
                    local implicitSelf
                    if ast.kind[child] == 'method' then
                        local receiver = ast.first[child]
                        implicitSelf = graph.definitions[receiver]
                    end
                    bindExpression(ast, functionNode, locals, graph, implicitSelf)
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
                graph.functionNames[functionNode] = declarationName(ast, child)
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
                    graph.globalWrites[child] = { initializer = functionNode, finish = finish }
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
                graph.signatures[functionNode] = signature or signatureGroup
                if kind == 'global-function' and ast.kind[child] == 'read' then
                    locals[ast.data[child]] = false
                end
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
            local functionNode = child and not ast.next[child] and functionLiteral(ast, child)
            if functionNode then
                graph.signatures[functionNode] = signature or signatureGroup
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
            bindExpression(ast, ast.next[child], loopLocals, loopBindings)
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
            if attached then
                local value = ast.first[statement]
                for _ = 1, ast.data[statement] do
                    value = ast.next[value]
                end
                while value do
                    local functionNode = functionLiteral(ast, value)
                    if functionNode then
                        graph.signatures[functionNode] = attached
                        break
                    end
                    value = ast.next[value]
                end
            end
            bindAssignment(ast, statement, locals, graph, declaredType)
            local target = ast.first[statement]
            if classDeclared and target
            and not graph.definitions[target]
            and (graph.globalWrites?[target] or graph.implicitEnvironmentWrites[target]) then
                graph.classTypes[target] = classDeclared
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
        local annotation = kind == 'cat-type' and not trailingTarget and firstLocalName(ast, statement) or nil
        signature = ast.kind[annotation] == 'cat-function' and annotation or nil
        declaredType = (
            declaredTypeKinds[ast.kind[annotation]]
            or ls.vm.indexTableFieldNodes(ast, annotation)
            or ls.vm.recordFieldNodes(ast, annotation)
        ) and annotation or nil
        if kind == 'cat-type' and trailingTarget then
            local target = firstLocalName(ast, trailingTarget)
            if target then
                graph.declaredTypes[target] = ast.first[statement] or statement
            end
        end
        local group = ast.annotationGroups[statement]
        if group ~= behaviorGroup then
            behaviorGroup = group
            noReturn = nil
            narrowNames = nil
            classDeclared = nil
            methodVisibility = nil
        end
        if group and not ast.trailingAnnotations[statement] then
            if kind == 'class' then
                classDeclared = statement
            elseif kind == 'cat-noreturn' then
                noReturn = true
            elseif kind == 'cat-private' then
                methodVisibility = 'private'
            elseif kind == 'cat-protected' then
                methodVisibility = 'protected'
            elseif kind == 'cat-public' then
                methodVisibility = 'public'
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
        if  not signatureGroup
        and (kind == 'cat-param' or kind == 'cat-return' or kind == 'cat-overload'
          or kind == 'cat-vararg' or kind == 'cat-async' or kind == 'cat-nodiscard')
        and not ast.trailingAnnotations[statement] then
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
        self.implicitMethodReads  = parent.implicitMethodReads
        self.declaredTypes        = parent.declaredTypes
        self.classTypes           = parent.classTypes
        self.parameters           = parent.parameters
        self.loopVariables        = parent.loopVariables
        self.inferring            = parent.inferring
        self.flowReads            = parent.flowReads
        self.capturedWrites       = parent.capturedWrites
        self.reassignedLocals     = parent.reassignedLocals
        self.localWriteTargets    = parent.localWriteTargets
        self.outerLocals          = parent.outerLocals
        self.localOwners          = parent.localOwners
        self.readOwners           = parent.readOwners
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
        self.noReturnSignatures   = parent.noReturnSignatures
        self.narrowSignatures     = parent.narrowSignatures
        self.typeReads            = parent.typeReads
        self.castReads            = parent.castReads
        self.castTargets          = parent.castTargets
        self.returnSlots          = parent.returnSlots
        self.declaredInitializers = parent.declaredInitializers
        self.declaredReturnSlots  = parent.declaredReturnSlots
        self.fieldWrites          = parent.fieldWrites
        self.fieldWritesByNode    = parent.fieldWritesByNode
        self.fieldReadWrites      = parent.fieldReadWrites
        self.returnFlows        = parent.returnFlows
        self.functionNames        = parent.functionNames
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
    self.environments         = {}
    self.environmentBindings  = {}
    self.implicitEnvironmentReads = {}
    self.implicitEnvironmentWrites = {}
    self.localOwners          = { [0] = ast.root }
    self.signatures           = {}
    self.noReturnSignatures   = {}
    self.narrowSignatures     = {}
    self.typeReads            = {}
    self.castReads            = {}
    self.castTargets          = {}
    self.returnSlots          = {}
    self.globalWrites         = {}
    self.globalFieldWrites    = {}
    self.globalFieldWritesByNode = {}
    self.fieldWrites          = {}
    self.fieldWritesByNode    = {}
    self.fieldReadWrites      = {}
    self.returnFlows        = {}
    self.functionNames        = {}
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
    self.declaredReturnSlots  = {}
    self.declaredTypes        = {}
    self.classTypes           = {}
    self.parameters           = {}
    self.loopVariables        = {}
    self.inferring            = {}
    self.valueReads           = {}
    self.flowReads            = {}
    self.capturedWrites       = {}
    self.reassignedLocals     = {}
    self.localWriteTargets    = {}
    self.readOwners           = {}
    self.functionParents      = {}
    self.functionOwner        = ast.root
    self.localTypes           = localTypes
    self.bindingDiagnostics  = {}
    for nodeId, kind in ipairs(ast.kind) do
        if kind == 'class' or kind == 'cat-alias' then
            local name, fileLocal = annotationName(ast, nodeId, kind == 'class' and nodeId or nil)
            if name and fileLocal then
                local nodes = localTypes[name] or {}
                nodes[#nodes+1] = nodeId
                localTypes[name] = nodes
            end
        end
    end
    bindBlock(ast, ast.root, {}, self, 0, {})
    ls.vm.analyzeFlow(ast, self)
    self:collectBindingDiagnostics(ast)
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

--- 获取文件快照的绑定图，首次访问时构建。
---@param uri Uri
---@return VM.Graph?
function VM:getGraph(uri)
    local graph = self.graphs[uri]
    if not graph and self.files[uri] then
        graph = New 'VM.Graph' (self.files[uri])
        self.graphs[uri] = graph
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

--- 查询已发布快照中绑定到共享环境的裸名称位置。
---@param name string
---@param includeDeclaration boolean
---@return VM.Declarations
function VM:getSharedGlobalReferences(name, includeDeclaration)
    local results = {}
    for uri, candidates in pairs(self:getDeclarations('name-use:' .. name) or {}) do
        local ast = assert(self.files[uri])
        local graph = assert(self:getGraph(uri))
        for _, nodeId in ipairs(candidates) do
            if  ls.vm.sharedGlobalName(graph, ast, nodeId) == name
            and (includeDeclaration or not graph.globalWrites?[nodeId]) then
                local nodes = results[uri] or {}
                nodes[#nodes+1] = nodeId
                results[uri] = nodes
            end
        end
    end
    return results
end

---@param vm VM
---@param uri Uri
---@param nodeId integer
---@param name string
---@return Uri? source
---@return integer? target
local function getDirectGlobalBinding(vm, uri, nodeId, name)
    local ast = assert(vm.files[uri])
    local offset = guide.getRange(ast, nodeId)
    local selectedUri, selectedTarget
    local ambiguous = false
    for source, candidates in pairs(vm:getDeclarations('global:' .. name) or {}) do
        local sourceGraph = assert(vm:getGraph(source))
        local latest, latestTarget
        for _, target in ipairs(candidates) do
            local write = sourceGraph.globalWrites?[target]
            if  write
            and (source ~= uri or write.finish <= offset)
            and (not latest or latest.finish <= write.finish) then
                latest, latestTarget = write, target
            end
        end
        if latest then
            if source == uri then
                return source, latestTarget
            elseif selectedTarget then
                ambiguous = true
            else
                selectedUri, selectedTarget = source, latestTarget
            end
        end
    end
    if not ambiguous then
        return selectedUri, selectedTarget
    end
end

---@type fun(vm: VM, uri: Uri, nodeId: integer, visited: table<Uri, table<integer, true>>): boolean
local isSharedEnvironment

--- 查询读点或共享全局绑定上的类注解声明。
---@param uri Uri
---@param nodeId integer
---@return Uri? source
---@return integer? classNode
function VM:getClassTypeDeclaration(uri, nodeId)
    local graph = self:getGraph(uri)
    if not graph then
        return nil
    end
    local declaration = graph.definitions[nodeId] or nodeId
    local classNode = graph.classTypes[declaration]
    if classNode then
        return uri, classNode
    end
    local ast = self.files[uri]
    if ast and ast.kind[nodeId] == 'read' and graph.environments[nodeId] == true then
        local name = ast.data[nodeId]
        if type(name) == 'string' then
            local source, target = getDirectGlobalBinding(self, uri, nodeId, name)
            if source and target then
                classNode = self:getGraph(source)?.classTypes[target]
                if classNode then
                    return source, classNode
                end
            end
        end
    end
    if ast and (ast.kind[nodeId] == 'field' or ast.kind[nodeId] == 'index') then
        local receiver = ast.first[nodeId]
        local key = receiver and ast.next[receiver]
        if receiver and key
        and (ast.kind[key] == 'field-name' or ast.kind[key] == 'string')
        and isSharedEnvironment(self, uri, receiver, {}) then
            local source, target = getDirectGlobalBinding(self, uri, nodeId, ast.data[key])
            if source and target then
                classNode = self:getGraph(source)?.classTypes[target]
                if classNode then
                    return source, classNode
                end
            end
        end
    end
    return nil
end

--- 求隐式词法环境在指定读点的值。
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

---@param vm VM
---@param uri Uri
---@param nodeId integer
---@param visited table<Uri, table<integer, true>>
---@return boolean
function isSharedEnvironment(vm, uri, nodeId, visited)
    local ast = assert(vm.files[uri])
    local graph = assert(vm:getGraph(uri))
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
        local declaration = graph.definitions[nodeId]
        local environment = graph.environments[nodeId]
        local name = ast.data[nodeId]
        if declaration then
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

--- 查询由指定类绑定贡献的具名写入位置，不把类型标注当作贡献入口。
---@param class VM.TypeDeclaration
---@param name string
---@return VM.Declarations?
function VM:getClassFieldWrites(class, name)
    local classAst = assert(self.files[class.uri])
    local _, fileLocal = annotationName(classAst, class.node, class.node)
    local results = {}
    for source, nodes in pairs(self:getDeclarations('field-write:' .. name) or {}) do
        if not fileLocal or source == class.uri then
            local ast = assert(self.files[source])
            local graph = assert(self:getGraph(source))
            for _, target in ipairs(nodes) do
                if graph.fieldWritesByNode[target] then
                    local receiver = ast.first[target]
                    if receiver and ast.kind[receiver] == 'read' then
                        local bindingSource, binding = source, graph.definitions[receiver]
                        if not binding and graph.environments[receiver] == true then
                            local globalSource, globalBinding = getDirectGlobalBinding(self, source, receiver, ast.data[receiver])
                            if globalSource then
                                bindingSource, binding = globalSource, globalBinding
                            end
                        end
                        local annotation = binding and self:getGraph(bindingSource)?.classTypes[binding]
                        if bindingSource == class.uri and annotation == class.node then
                            results[source] = results[source] or {}
                            results[source][#results[source]+1] = target
                        end
                    end
                end
            end
        end
    end
    if next(results) then
        return results
    end
end

--- 查询已归入共享环境的直接字段写入。
---@param uri Uri
---@param nodeId integer
---@return VM.FieldWrite?
function VM:getSharedEnvironmentDirectWrite(uri, nodeId)
    local graph = self:getGraph(uri)
    local write = graph?.fieldWritesByNode[nodeId]
    local receiver = self.files[uri]?.first[nodeId]
    if write and receiver and isSharedEnvironment(self, uri, receiver, {}) then
        return write
    end
end

---@param vm VM
---@param uri Uri
---@param offset? integer
---@param name string
---@return table<Uri, integer[]>?
local function collectSharedEnvironmentWritesAt(vm, uri, offset, name)
    local candidates = vm:getDeclarations('global:' .. name) or {}
    local fields = vm:getDeclarations('field-write:' .. name) or {}
    if not next(candidates) and not next(fields) then
        return nil
    end
    local writes = {}
    for source, nodes in pairs(candidates) do
        local sourceAst = assert(vm.files[source])
        local graph = assert(vm:getGraph(source))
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
    return writes
end

--- 判断全局名是否有共享环境中的声明来源，不受当前读点限制。
---@param uri Uri
---@param name string
---@return boolean
function VM:hasSharedEnvironmentDeclaration(uri, name)
    local writes = collectSharedEnvironmentWritesAt(self, uri, nil, name)
    return writes ~= nil and next(writes) ~= nil
end

---@param vm VM
---@param uri Uri
---@param nodeId integer
---@param name string
---@return table<Uri, integer[]>?
local function collectSharedEnvironmentWrites(vm, uri, nodeId, name)
    local ast = vm.files[uri]
    if ast then
        local offset = guide.getRange(ast, nodeId)
        return collectSharedEnvironmentWritesAt(vm, uri, offset, name)
    end
end

--- 查询各文件在读取点可见的最近共享环境写入。
---@param uri Uri
---@param nodeId integer
---@param name string
---@param offset? integer
---@return table<Uri, integer?>?
function VM:getSharedEnvironmentWrites(uri, nodeId, name, offset)
    local candidates
    if offset then
        candidates = collectSharedEnvironmentWritesAt(self, uri, offset, name)
    else
        candidates = collectSharedEnvironmentWrites(self, uri, nodeId, name)
    end
    if not candidates then
        return nil
    end
    local writes = {}
    for source, targets in pairs(candidates) do
        local graph = self:getGraph(source)
        local lastFinish = -1
        for _, target in ipairs(targets) do
            local write = graph?.globalWrites?[target] or graph?.fieldWritesByNode[target]
            local fieldWrite = graph?.globalFieldWritesByNode?[target]
            local finish = write and write.finish or fieldWrite and fieldWrite.finish
            if finish and finish >= lastFinish then
                writes[source] = target
                lastFinish = finish
            end
        end
    end
    return writes
end

--- 查询指定读取点可见的共享环境字段名。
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
---@param uri Uri
---@param nodeId integer
---@param name string
---@param path (string|number|boolean)[]
---@return table<Uri, integer[]>?
function VM:getSharedEnvironmentFieldDefinitions(uri, nodeId, name, path)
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

---@param ast LuaParser.Ast
---@param nodeId integer
---@return integer? functionNode
local function enclosingFunction(ast, nodeId)
    local start, finish = guide.getRange(ast, nodeId)
    local selected
    local selectedWidth
    for candidate, kind in ipairs(ast.kind) do
        if kind == 'function' then
            local functionStart, functionFinish = guide.getRange(ast, candidate)
            local width = functionFinish - functionStart
            if  functionStart <= start
            and finish <= functionFinish
            and (not selectedWidth or width < selectedWidth) then
                selected = candidate
                selectedWidth = width
            end
        end
    end
    return selected
end

--- 查询读取节点的词法声明或共享环境写入位置。
---@param uri Uri
---@param nodeId integer
---@return VM.Declarations?
function VM:getDefinitions(uri, nodeId)
    local ast = self.files[uri]
    local graph = self:getGraph(uri)
    if not ast or not graph then
        return nil
    end
    local kind = ast.kind[nodeId]
    if kind == 'label-name' then
        local offset = guide.getRange(ast, nodeId)
        local name = ast.data[nodeId]
        local functionScope = enclosingFunction(ast, nodeId)
        local following
        local previous
        local followingStart
        local previousStart
        for statement, statementKind in ipairs(ast.kind) do
            if statementKind == 'label' then
                local label = ast.first[statement]
                if  label
                and ast.data[label] == name
                and enclosingFunction(ast, label) == functionScope then
                    local labelStart = guide.getRange(ast, label)
                    if labelStart >= offset
                    and (not followingStart or labelStart < followingStart) then
                        following = label
                        followingStart = labelStart
                    elseif labelStart < offset
                    and (not previousStart or labelStart > previousStart) then
                        previous = label
                        previousStart = labelStart
                    end
                end
            end
        end
        local target = following or previous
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
        local definitions = self:getFieldDefinitions(uri, nodeId)
        local root, path = environmentRoot(ast, nodeId)
        if root and path then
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
    local declaration = graph.definitions[nodeId]
    if declaration then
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
    local locations = {}
    for source, targets in pairs(writes) do
        locations[source] = {}
        local seen = {}
        table.sort(targets, function (left, right)
            local leftGraph = self:getGraph(source)
            local rightGraph = self:getGraph(source)
            local leftWrite = leftGraph?.globalWrites?[left] or leftGraph?.fieldWritesByNode[left]
            local leftField = leftGraph?.globalFieldWritesByNode?[left]
            local rightWrite = rightGraph?.globalWrites?[right] or rightGraph?.fieldWritesByNode[right]
            local rightField = rightGraph?.globalFieldWritesByNode?[right]
            local leftFinish = leftWrite and leftWrite.finish or leftField and leftField.finish or -1
            local rightFinish = rightWrite and rightWrite.finish or rightField and rightField.finish or -1
            return leftFinish < rightFinish
        end)
        for _, target in ipairs(targets) do
            if not seen[target] then
                seen[target] = true
                local sourceGraph = self:getGraph(source)
                local sourceAst = assert(self.files[source])
                locations[source][#locations[source]+1] = sourceGraph?.fieldWritesByNode[target]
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
                    if ast.kind[node] == 'function' then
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

--- 获取指定位置可见的全局声明值与来源。
---@param uri Uri
---@param offset integer
---@param name string
---@return { uri: Uri, node: integer, value?: VM.Value }[]
function VM:getGlobalCompletionInfo(uri, offset, name)
    return self:withEvaluation(function (context)
        local candidates = {}
        for source, nodes in pairs(self:getDeclarations('global:' .. name) or {}) do
            local ast = self.files[source]
            local graph = self:getGraph(source)
            if ast and graph then
                for _, target in ipairs(nodes) do
                    local write = graph.globalWrites?[target]
                    if write and (source ~= uri or write.finish <= offset) then
                        local value, complete = ls.vm.evaluateDeclaration(context, source, target)
                        local node = target
                        local initializer = write.initializer
                        if type(initializer) == 'number'
                        and ast.kind[initializer] == 'function'
                        and graph.functionNames[initializer] == name then
                            node = initializer
                        end
                        local candidate = { uri = source, node = node }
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
            ---@cast value VM.OverloadSet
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
