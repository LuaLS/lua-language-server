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
    ['cat-array'] = true,
    ['cat-index'] = true,
    ['cat-tuple'] = true,
    ['cat-optional'] = true,
    ['cat-function'] = true,
}

local MAX_ACTIVE_LOCALS = 200

---@alias VM.GlobalFieldWrite { target: integer, name: string, path: (string|number|boolean)[], finish: integer, initializer: integer|boolean, returnIndex?: integer }
---@alias VM.NarrowArgument { truthy?: true, types?: integer[] }
---@alias VM.FieldWrite { target: integer, finish: integer, initializer: integer|boolean, returnIndex?: integer, scope: integer, conditional?: boolean, loop?: integer }

---@class VM.Graph
---@field initializers table<integer, integer|false|nil>
---@field definitions table<integer, integer?>
---@field declaredTypes table<integer, integer?>
---@field parameters table<integer, { functionNode: integer, index: integer }>
---@field loopVariables table<integer, { index: integer, iterator?: integer }>
---@field inferring table<integer, true>
---@field declaredInitializers table<integer, integer|false|nil>
---@field flowReads table<integer, VM.FlowRead?>
---@field valueReads table<integer, integer[]|false?>
---@field typeReads table<integer, integer[]?>
---@field castReads table<integer, VM.FlowCastSequence[]?>
---@field castTargets table<integer, true?>
---@field capturedWrites table<integer, true?>
---@field reassignedLocals table<integer, true?>
---@field outerLocals? table<string, integer|false>
---@field localTypes? table<string, integer[]?>
---@field environments table<integer, integer|boolean|nil>
---@field signatures table<integer, integer>
---@field noReturnSignatures table<integer, true?>
---@field narrowSignatures table<integer, table<integer, VM.NarrowArgument>?>
---@field returnSlots table<integer, { call: integer, index: integer }>
---@field declaredReturnSlots table<integer, { call: integer, index: integer }>
---@field fieldWrites? VM.FieldWrite[]
---@field fieldWritesByNode table<integer, VM.FieldWrite>
---@field fieldReadWrites table<integer, { write: VM.FieldWrite, conditional?: true, rank?: integer }[]>
---@field functionFlows table<integer, { returns: integer[], fallsThrough: boolean }?>
---@field functionNames table<integer, string?>
---@field varargs table<integer, integer?>
---@field varargParameters table<integer, integer?>
---@field implicitEnvironment? integer|false
---@field globalWrites? table<integer, { initializer: integer|boolean, finish: integer, returnIndex?: integer }>
---@field globalFieldWrites? VM.GlobalFieldWrite[]
---@field globalFieldWritesByNode? table<integer, VM.GlobalFieldWrite>
---@field bindingDiagnostics { code: string, node: integer, relatedNode?: integer }[]
---@field collectBindingDiagnostics fun(self: VM.Graph, ast: LuaParser.AstSnapshot)
local Graph = Class 'VM.Graph'

---@class VM
---@field graphs table<Uri, VM.Graph?>
local VM = Class 'VM'

---@param ast LuaParser.AstSnapshot
---@param statement integer
---@return integer?
local function firstLocalName(ast, statement)
    local first = ast.first[statement]
    return ast.kind[first] == 'prefix-attribute' and ast.next[first] or first
end

---@param ast LuaParser.AstSnapshot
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

---@param ast LuaParser.AstSnapshot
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

---@param ast LuaParser.AstSnapshot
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

---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@return integer? root
---@return (string|number|boolean)[]? path
local function environmentRoot(ast, nodeId)
    local path = {}
    local node = nodeId
    while ast.kind[node] == 'field' or ast.kind[node] == 'index' do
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

--- 收集快照对跨文件声明索引的贡献。
---@param ast LuaParser.AstSnapshot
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
                target = ast.next[target]
            end
        elseif kind == 'global' then
            local name = firstLocalName(ast, nodeId)
            while name and ast.kind[name] == 'name' do
                add('global:' .. ast.data[name], name)
                name = ast.next[name]
            end
        elseif kind == 'function-declaration' or kind == 'global-function' then
            local target = ast.first[nodeId]
            if target then
                local name = environmentName(ast, target)
                if name then
                    add('global:' .. name, target)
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

---@param ast LuaParser.AstSnapshot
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

---@param ast LuaParser.AstSnapshot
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
    if localCount > MAX_ACTIVE_LOCALS and not localCounter.reported then
        localCounter.reported = true
        graph.bindingDiagnostics[#graph.bindingDiagnostics+1] = {
            code = 'LOCAL_LIMIT',
            node = nodeId,
        }
    end
    return localCount
end

---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@param locals table<string, integer|false>
---@param graph VM.Graph
local function bindFunction(ast, nodeId, locals, graph)
    local parameters = ast.first[nodeId]
    local body = parameters and ast.next[parameters]
    if not body then
        return
    end

    local functionLocals = extendLocals(locals)
    local localCounter = {}
    local localCount = 0
    local bindings = New 'VM.Graph' (ast, graph)
    local parameter = ast.first[parameters]
    local parameterIndex = 0
    while parameter do
        local name = ast.kind[parameter] == 'param' and parameter or ast.first[parameter]
        if ast.kind[parameter] == 'vararg-param' then
            bindings.varargParameters[parameter] = nodeId
        end
        if name then
            functionLocals[ast.data[name]] = name
            localCount = addLocalBinding(graph, localCounter, name, localCount)
            if ast.kind[parameter] == 'param' then
                parameterIndex = parameterIndex + 1
                bindings.parameters[name] = { functionNode = nodeId, index = parameterIndex }
            end
        end
        parameter = ast.next[parameter]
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

---@param ast LuaParser.AstSnapshot
---@param nodeId? integer
---@param locals table<string, integer|false>
---@param graph VM.Graph
local function bindExpression(ast, nodeId, locals, graph)
    while ast.kind[nodeId] == 'paren' or ast.kind[nodeId] == 'unary' do
        nodeId = ast.first[nodeId]
    end
    if not nodeId then
        return
    end
    if ast.kind[nodeId] == 'function' then
        bindFunction(ast, nodeId, locals, graph)
        return
    end
    if ast.kind[nodeId] == 'read' then
        local name = ast.data[nodeId]
        local declaration = locals[name]
        if declaration then
            graph.definitions[nodeId] = declaration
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
        end
        return
    end
    if ast.kind[nodeId] == 'varargs' then
        graph.varargs[nodeId] = graph.fieldWriteScope
        return
    end
    if ast.kind[nodeId] == 'field' or ast.kind[nodeId] == 'method'
    or ast.kind[nodeId] == 'safe-field' or ast.kind[nodeId] == 'safe-method' then
        graph.fieldReadScopes[nodeId] = graph.fieldWriteScope
    end
    local child = ast.first[nodeId]
    while child do
        bindExpression(ast, child, locals, graph)
        child = ast.next[child]
    end
end

---@param ast LuaParser.AstSnapshot
---@param statement integer
---@param locals table<string, integer|false>
---@param graph VM.Graph
local function bindAssignment(ast, statement, locals, graph)
    local first = ast.first[statement]
    local count = ast.data[statement]
    local value = first
    for _ = 1, count do
        bindExpression(ast, value, locals, graph)
        value = ast.next[value]
    end
    local current = value
    while current do
        bindExpression(ast, current, locals, graph)
        current = ast.next[current]
    end
    local target = first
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
                ls.vm.recordLocalWrite(graph, declaration, ast.data[target])
            elseif ast.data[target] == '_ENV' then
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
            }
        elseif graph.fieldWrites and ast.kind[target] == 'field' then
            local write = {
                target = target,
                finish = finish,
                initializer = slot and slot.call or initializer,
                returnIndex = slot?.index,
                scope = graph.fieldWriteScope,
                conditional = graph.fieldWriteConditional,
                loop = graph.fieldWriteLoop,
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
    end
end

---@param ast LuaParser.AstSnapshot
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

---@param ast LuaParser.AstSnapshot
---@param kind string
---@param child? integer
---@param locals table<string, integer|false>
---@param graph VM.Graph
---@param localCount integer
---@param localCounter { reported?: true }
local function bindFor(ast, kind, child, locals, graph, localCount, localCounter)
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
    end
    if child then
        bindBlock(ast, child, loopLocals, graph, localCount, localCounter)
    end
end

---@param ast LuaParser.AstSnapshot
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
    ---@type table<string, VM.NarrowArgument>?
    local narrowNames
    while statement do
        local child = ast.first[statement]
        local kind = ast.kind[statement]
        if kind == 'goto' then
            graph.fieldScopeHasJumps[graph.fieldWriteScope] = true
        end
        if kind == 'local' or kind == 'global' then
            child = firstLocalName(ast, statement)
            if kind == 'local' and declaredType and child then
                local name = child
                local typeNode = declaredType
                while name and ast.kind[name] == 'name' and typeNode do
                    graph.declaredTypes[name] = typeNode
                    name = ast.next[name]
                    typeNode = ast.next[typeNode]
                end
            end
            local value = child
            while ast.kind[value] == 'name' do
                value = ast.next[value]
            end
            local initializer = value
            if value and ast.kind[value] == 'function' then
                if kind == 'local' and signature then
                    graph.signatures[value] = signature
                end
                bindSignatureBehavior(ast, graph, value, noReturn, narrowNames)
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
                if value and not ast.next[value] and ls.vm.isCall(ast.kind[value]) then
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
                    bindExpression(ast, functionNode, locals, graph)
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
                    ls.vm.recordLocalWrite(graph, declaration, ast.data[child])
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
                    }
                    graph.fieldWrites[#graph.fieldWrites+1] = write
                    graph.fieldWritesByNode[child] = write
                end
                graph.signatures[functionNode] = signature or (ast.kind[child] == 'read' and signatureGroup or nil)
                if kind == 'global-function' and ast.kind[child] == 'read' then
                    locals[ast.data[child]] = false
                end
                bindSignatureBehavior(ast, graph, functionNode, noReturn, narrowNames)
                bindExpression(ast, functionNode, locals, graph)
            end
        elseif ast.kind[statement] == 'return' then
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
            bindFor(ast, kind, child, locals, loopBindings, localCount, localCounter)
        elseif kind == 'cat-cast' then
            local target = child
            while child do
                bindExpression(ast, child, locals, graph)
                child = ast.next[child]
            end
            local declaration = graph.definitions[target]
            if declaration then
                graph.castTargets[declaration] = true
            end
        elseif ls.vm.isCall(ast.kind[statement]) then
            bindExpression(ast, statement, locals, graph)
        elseif ast.kind[statement] == 'assign' then
            if declaredType then
                local target = ast.first[statement]
                local typeNode = declaredType
                for _ = 1, ast.data[statement] do
                    if  not target
                    or  not typeNode
                    or  ast.kind[target] ~= 'read'
                    or  graph.definitions[target] then
                        break
                    end
                    graph.declaredTypes[target] = typeNode
                    target = ast.next[target]
                    typeNode = ast.next[typeNode]
                end
            end
            bindAssignment(ast, statement, locals, graph)
        end
        if kind:sub(1, 4) == 'cat-' then
            local node = ast.first[statement]
            while node do
                bindExpression(ast, node, locals, graph)
                node = ast.next[node]
            end
        end
        local annotation = kind == 'cat-type' and firstLocalName(ast, statement) or nil
        signature = ast.kind[annotation] == 'cat-function' and annotation or nil
        declaredType = (
            declaredTypeKinds[ast.kind[annotation]]
            or ls.vm.indexTableFieldNodes(ast, annotation)
            or ls.vm.recordFieldNodes(ast, annotation)
        ) and annotation or nil
        local group = ast.annotationGroups[statement]
        if group ~= behaviorGroup then
            behaviorGroup = group
            noReturn = nil
            narrowNames = nil
        end
        if group and not ast.trailingAnnotations[statement] then
            if kind == 'cat-noreturn' then
                noReturn = true
            elseif kind == 'cat-narrow' then
                narrowNames = narrowNames or {}
                bindNarrowAnnotation(ast, narrowNames, statement)
            end
        end
        if not group or group ~= ast.annotationGroups[signatureGroup] then
            signatureGroup = nil
        end
        if  not signatureGroup
        and (kind == 'cat-param' or kind == 'cat-return' or kind == 'cat-overload' or kind == 'cat-vararg')
        and not ast.trailingAnnotations[statement] then
            signatureGroup = statement
        end
        statement = ast.next[statement]
    end
end

--- 构建文件绑定图，或从父图初始化隔离的绑定状态。
---@param ast LuaParser.AstSnapshot
---@param parent? VM.Graph
function Graph:__init(ast, parent)
    self.initializers = {}
    if parent then
        self.definitions          = parent.definitions
        self.declaredTypes        = parent.declaredTypes
        self.parameters           = parent.parameters
        self.loopVariables        = parent.loopVariables
        self.inferring            = parent.inferring
        self.flowReads            = parent.flowReads
        self.capturedWrites       = parent.capturedWrites
        self.reassignedLocals     = parent.reassignedLocals
        self.outerLocals          = parent.outerLocals
        self.environments         = parent.environments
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
        self.functionFlows        = parent.functionFlows
        self.functionNames        = parent.functionNames
        self.varargs              = parent.varargs
        self.varargParameters     = parent.varargParameters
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
    self.environments         = {}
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
    self.functionFlows        = {}
    self.functionNames        = {}
    self.varargs              = {}
    self.varargParameters     = {}
    self.fieldReadScopes      = {}
    self.fieldScopeParents    = {}
    self.fieldScopeHasJumps   = {}
    self.fieldWriteScope      = ast.root
    self.declaredInitializers = {}
    self.declaredReturnSlots  = {}
    self.declaredTypes        = {}
    self.parameters           = {}
    self.loopVariables        = {}
    self.inferring            = {}
    self.valueReads           = {}
    self.flowReads            = {}
    self.capturedWrites       = {}
    self.reassignedLocals     = {}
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

--- 查询各文件在读取点可见的最近共享环境写入。
---@param uri Uri
---@param nodeId integer
---@param name string
---@return table<Uri, integer?>?
function VM:getSharedEnvironmentWrites(uri, nodeId, name)
    local candidates = self:getDeclarations('global:' .. name)
    if not candidates then
        return nil
    end
    local offset = guide.getRange(self.files[uri], nodeId)
    local writes = {}
    for source, nodes in pairs(candidates) do
        local graph = self:getGraph(source)
        local lastFinish = -1
        for _, target in ipairs(nodes) do
            local write = graph?.globalWrites?[target]
            local fieldWrite = graph?.globalFieldWritesByNode?[target]
            local finish = write and write.finish or fieldWrite and fieldWrite.finish
            if  finish
            and finish >= lastFinish
            and (source ~= uri or finish <= offset) then
                writes[source] = target
                lastFinish = finish
            end
        end
    end
    return writes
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
    local declaration = graph.definitions[nodeId]
    if declaration then
        return { [uri] = { declaration } }
    end
    local name, receiver = environmentName(ast, nodeId)
    if not name or graph.environments[receiver or nodeId] ~= true then
        return nil
    end
    local writes = self:getSharedEnvironmentWrites(uri, nodeId, name)
    if not writes or next(writes) == nil then
        return nil
    end
    local locations = {}
    for source, target in pairs(writes) do
        locations[source] = { target }
    end
    return locations
end

---@param ast LuaParser.AstSnapshot
---@param parent integer
---@param offset integer
---@param visible table<string, integer>
local function collectVisibleLocals(ast, parent, offset, visible)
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
                declaration = ast.next[declaration]
            end
        elseif kind == 'do' and offset < finish then
            collectVisibleLocals(ast, statement, offset, visible)
            return
        end
        statement = ast.next[statement]
    end
end

--- 查询指定位置可见的局部变量，返回名称到声明节点的映射。
---@param uri Uri
---@param offset integer # 零基字节偏移
---@return table<string, integer>
function VM:getVisibleLocals(uri, offset)
    local ast = self.files[uri]
    local visible = {}
    if ast then
        collectVisibleLocals(ast, ast.root, offset, visible)
    end
    return visible
end
