local guide = require 'parser.guide'

---@class Feature.References.Param
---@field uri Uri
---@field offset integer
---@field scope Scope
---@field vm VM
---@field snapshot LuaParser.Ast
---@field document Document
---@field sources integer[] # 覆盖位置的快照节点，内层在前
---@field includeDeclaration boolean
---@field referenceNode? integer

---@type Feature.Provider<Feature.References.Param>
local providers = ls.feature.helper.providers()

---@type fun(param: Feature.References.Param): integer?
local findReferenceNode

---@async
---@param uri Uri
---@param offset integer
---@param includeDeclaration boolean?
---@return Location[]
function ls.feature.references(uri, offset, includeDeclaration)
    local snapshot, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not snapshot or not document or not scope then
        return {}
    end
    ---@type Feature.References.Param
    local param = {
        uri = uri,
        offset = offset,
        scope = scope,
        vm = scope.vm,
        snapshot = snapshot,
        document = document,
        sources = ls.feature.helper.collectSources(snapshot, offset),
        includeDeclaration = includeDeclaration ~= false,
    }
    param.referenceNode = findReferenceNode(param)
    local results = providers.runner(param)
    return ls.feature.helper.organizeResultsByRange(results)
end

---@param callback fun(param: Feature.References.Param, action: Feature.ProviderActions<Location>)
---@param priority integer?
---@return fun() disposable
function ls.feature.provider.references(callback, priority)
    providers.queue:insert(callback, priority)
    return function ()
        providers.queue:remove(callback)
    end
end

local declarationKinds = {
    ['name']         = true,
    ['param']        = true,
    ['vararg-param'] = true,
}

local fieldKinds = {
    ['field']       = true,
    ['safe-field']  = true,
    ['method']      = true,
    ['safe-method'] = true,
}

local symbolKinds = { 'read', 'name', 'param', 'vararg-param', 'field', 'safe-field', 'method', 'safe-method', 'table-name' }

--- 查找包含指定位置的最内层表构造。
---@param ast LuaParser.Ast
---@param offset integer
---@return integer?
local function enclosingTable(ast, offset)
    local found, foundSize
    for node, kind in ipairs(ast.kind) do
        if kind == 'table' then
            local start, finish = guide.getRange(ast, node)
            if start <= offset and offset <= finish then
                local size = finish - start
                if not foundSize or size < foundSize then
                    found, foundSize = node, size
                end
            end
        end
    end
    return found
end

--- 查找以指定表构造为初值的局部声明。
---@param ast LuaParser.Ast
---@param tableNode integer
---@return integer?
local function tableOwner(ast, tableNode)
    for node, kind in ipairs(ast.kind) do
        if kind == 'local' then
            local name = ast.first[node]
            if ast.kind[name] == 'cat-attributes' then
                name = ast.next[name]
            end
            local first = name
            local value = name
            while ast.kind[value] == 'name' do
                value = ast.next[value]
            end
            while value do
                if value == tableNode then
                    return first
                end
                value = ast.next[value]
            end
        end
    end
end

--- 查找光标处最内层的符号节点。
---@param param Feature.References.Param
---@return integer?
local function findSymbolNode(param)
    for _, kind in ipairs(symbolKinds) do
        local nodeId = param.document:findSnapshotNode(param.offset, kind)
        if nodeId then
            return nodeId
        end
    end
end

--- 收集赋值目标与函数声明名节点，用于区分声明性出现。
---@param ast LuaParser.Ast
---@return table<integer, true>
local function writeTargets(ast)
    local targets = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'assign' then
            local target = ast.first[node]
            for _ = 1, ast.data[node] do
                if not target then
                    break
                end
                targets[target] = true
                target = ast.next[target]
            end
        elseif kind == 'function-declaration' or kind == 'global-function' or kind == 'local-function' then
            local target = ast.first[node]
            if target and not fieldKinds[ast.kind[target]] then
                targets[target] = true
            end
        end
    end
    return targets
end

---@param prefix (string|number|boolean)[]
---@param suffix (string|number|boolean)[]
---@return (string|number|boolean)[]
local function appendFieldPath(prefix, suffix)
    local combined = {}
    for _, key in ipairs(prefix) do
        combined[#combined+1] = key
    end
    for _, key in ipairs(suffix) do
        combined[#combined+1] = key
    end
    return combined
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph?
---@param receiver integer
---@return string? name
---@return (string|number|boolean)[]? path
local function sharedGlobalFieldPath(vm, uri, ast, graph, receiver)
    if not graph then
        return nil
    end
    local root, path = ls.vm.fieldPathRoot(ast, receiver)
    if type(root) ~= 'number' then
        return nil
    end

    local function declarationOf(node)
        local declaration = graph.definitions[node]
        if declaration then
            return declaration
        end
        local start = guide.getRange(ast, node)
        return vm:getVisibleLocals(uri, start)[ast.data[node]]
    end

    ---@type { node?: integer, path?: (string|number|boolean)[], declaration?: integer, exit?: true }[]
    local pending = { { node = root, path = path or {} } }
    local seen = {}
    local resolvedName
    local resolvedPath
    while #pending > 0 do
        local task = pending[#pending]
        pending[#pending] = nil
        if task.exit then
            seen[assert(task.declaration)] = nil
        else
            local currentNode = assert(task.node)
            local currentPath = assert(task.path)
            local declaration = declarationOf(currentNode)
            if not declaration then
                local name = ast.data[currentNode]
                if type(name) ~= 'string' then
                    return nil
                end
                local isShared
                for source, nodes in pairs(vm:getDeclarations('global:' .. name) or {}) do
                    local sourceGraph = vm:getGraph(source)
                    for _, target in ipairs(nodes) do
                        if sourceGraph?.globalWrites?[target] then
                            isShared = true
                            break
                        end
                    end
                    if isShared then
                        break
                    end
                end
                if not isShared
                or resolvedName and resolvedName ~= name
                or resolvedPath and not ls.vm.fieldPathsEqual(resolvedPath, currentPath) then
                    return nil
                end
                resolvedName = name
                resolvedPath = currentPath
            else
                if seen[declaration] then
                    return nil
                end
                seen[declaration] = true
                pending[#pending+1] = { exit = true, declaration = declaration }
                local sources = graph.valueReads[currentNode]
                local branches = {}
                if sources ~= nil then
                    if sources == false or #sources == 0 then
                        return nil
                    end
                    for _, source in ipairs(sources) do
                        local initializer = graph.declaredInitializers[source]
                        local nextRoot, nextPath
                        if type(initializer) == 'number' then
                            nextRoot, nextPath = ls.vm.fieldPathRoot(ast, initializer)
                        end
                        if type(nextRoot) ~= 'number' then
                            return nil
                        end
                        branches[#branches+1] = {
                            node = nextRoot,
                            path = appendFieldPath(nextPath or {}, currentPath),
                        }
                    end
                else
                    if graph.reassignedLocals[declaration] or graph.capturedWrites[declaration] then
                        return nil
                    end
                    local initializer = graph.initializers[declaration]
                        or graph.declaredInitializers[declaration]
                    local nextRoot, nextPath
                    if type(initializer) == 'number' then
                        nextRoot, nextPath = ls.vm.fieldPathRoot(ast, initializer)
                    end
                    if type(nextRoot) ~= 'number' then
                        return nil
                    end
                    branches[#branches+1] = {
                        node = nextRoot,
                        path = appendFieldPath(nextPath or {}, currentPath),
                    }
                end
                for index = #branches, 1, -1 do
                    pending[#pending+1] = branches[index]
                end
            end
        end
    end

    return resolvedName, resolvedPath
end

--- 内置词法引用：局部、形参、全局与同接收者的字段/方法。
findReferenceNode = function (param)
    local nodeId = findSymbolNode(param)
    local ast = param.snapshot
    if not nodeId then
        if param.document.text:sub(param.offset + 1, param.offset + 8) == 'function' then
            for node, nodeKind in ipairs(ast.kind) do
                if  (nodeKind == 'function-declaration' or nodeKind == 'global-function'
                    or nodeKind == 'local-function')
                then
                    local start = guide.getRange(ast, node)
                    if start <= param.offset and param.offset <= start + 15 then
                        local target = ast.first[node]
                        if target and ast.kind[target] ~= 'function' then
                            nodeId = target
                        end
                        break
                    end
                end
            end
            if not nodeId then
                for node, nodeKind in ipairs(ast.kind) do
                    if nodeKind == 'function' then
                        local start = guide.getRange(ast, node)
                        if start >= param.offset and start - param.offset <= 10 then
                            nodeId = node
                            break
                        end
                    end
                end
            end
        end
    end
    return nodeId
end

---@param param Feature.References.Param
---@param nodeId integer
---@param action Feature.ProviderActions<Location>
---@return fun(start: integer, finish: integer)
---@return integer start
---@return integer finish
local function localLocations(param, nodeId, action)
    local start, finish = guide.getRange(param.snapshot, nodeId)
    local originRange = { start, finish }
    return function (targetStart, targetFinish)
        action.push {
            uri = param.uri,
            range = { targetStart, targetFinish },
            originRange = originRange,
        }
    end, start, finish
end

ls.feature.provider.references(function (param, action)
    local nodeId = param.referenceNode
    if not nodeId then
        return
    end
    local ast = param.snapshot
    local graph = param.vm:getGraph(param.uri)
    local originStart, originFinish = guide.getRange(ast, nodeId)
    local originRange = { originStart, originFinish }
    local globalName = graph and ls.vm.sharedGlobalName(graph, ast, nodeId)
    if globalName then
        for uri, nodes in pairs(param.vm:getSharedGlobalReferences(globalName, param.includeDeclaration)) do
            local snapshot = param.vm:getCurrentSnapshot(uri)
            if snapshot then
                for _, node in ipairs(nodes) do
                    local start, finish = guide.getRange(snapshot, node)
                    action.push {
                        uri = uri,
                        range = { start, finish },
                        originRange = originRange,
                    }
                end
            end
        end
    end
end)

ls.feature.provider.references(function (param, action)
    local nodeId = param.referenceNode
    local ast = param.snapshot
    local kind = nodeId and ast.kind[nodeId]
    if not nodeId or kind ~= 'table-name' and not fieldKinds[kind] then
        return
    end
    local graph = param.vm:getGraph(param.uri)
    local push, originStart, originFinish = localLocations(param, nodeId, action)
    local targets = writeTargets(ast)

    ---@param receiver integer
    ---@return integer? declaration
    ---@return (string|number|boolean)[]? path
    local function resolveDeclaration(receiver)
        if not receiver then
            return nil, nil
        end
        local root, path = ls.vm.fieldPathRoot(ast, receiver)
        if type(root) ~= 'number' then
            return nil, nil
        end
        local function declarationOf(node)
            local declaration = graph?.definitions?[node]
            if not declaration then
                local start = guide.getRange(ast, node)
                declaration = param.vm:getVisibleLocals(param.uri, start)[ast.data[node]]
            end
            return declaration
        end

        local declaration = declarationOf(root)
        local currentPath = path or {}
        local seen = {}
        while declaration do
            if seen[declaration] then
                return nil, currentPath
            end
            seen[declaration] = true
            local sources = graph?.valueReads?[root]
            local source
            local initializer
            if sources ~= nil then
                if sources == false or #sources ~= 1 then
                    return nil, currentPath
                end
                source = sources[1]
                initializer = graph?.declaredInitializers?[source]
            else
                if graph?.reassignedLocals?[declaration] or graph?.capturedWrites?[declaration] then
                    return nil, currentPath
                end
                initializer = graph?.initializers?[declaration]
                    or graph?.declaredInitializers?[declaration]
            end
            if type(initializer) ~= 'number' then
                return source or declaration, currentPath
            end
            local nextRoot, nextPath = ls.vm.fieldPathRoot(ast, initializer)
            if type(nextRoot) ~= 'number' then
                return source or declaration, currentPath
            end
            currentPath = appendFieldPath(nextPath or {}, currentPath)
            root = nextRoot
            declaration = declarationOf(root)
        end
        return nil, currentPath
    end

    ---@param key VM.Value
    ---@param receiverDeclaration? integer
    ---@param receiverName? string
    ---@param receiverPath? (string|number|boolean)[]
    local function collectFields(key, receiverDeclaration, receiverName, receiverPath)
        for node, nodeKind in ipairs(ast.kind) do
            if fieldKinds[nodeKind] then
                local otherReceiver = ast.first[node]
                local otherName = otherReceiver and ast.next[otherReceiver]
                if otherName and ast.data[otherName] == key then
                    local sameReceiver
                    if receiverDeclaration then
                        local otherDeclaration, otherPath
                        if type(otherReceiver) == 'number' then
                            otherDeclaration, otherPath = resolveDeclaration(otherReceiver)
                        end
                        sameReceiver = otherDeclaration == receiverDeclaration
                            and ls.vm.fieldPathsEqual(otherPath or {}, receiverPath or {})
                        if not sameReceiver and ast.kind[otherReceiver] == 'read' then
                            local resolvedDeclaration
                            if type(otherReceiver) == 'number' then
                                resolvedDeclaration = resolveDeclaration(otherReceiver)
                            end
                            sameReceiver = resolvedDeclaration ~= nil
                                and receiverName ~= nil
                                and ast.data[resolvedDeclaration] == receiverName
                        end
                        if  not sameReceiver
                        and ast.kind[otherReceiver] == 'read'
                        and not graph?.definitions?[otherReceiver]
                        then
                            local tableNode = enclosingTable(ast, guide.getRange(ast, node))
                            local owner = tableNode and tableOwner(ast, tableNode)
                            sameReceiver = owner ~= nil and owner == receiverDeclaration
                        end
                    elseif otherReceiver and ast.kind[otherReceiver] == 'read' then
                        sameReceiver = not graph?.definitions?[otherReceiver]
                            and ast.data[otherReceiver] == receiverName
                    else
                        sameReceiver = false
                    end
                    if sameReceiver and (param.includeDeclaration or not targets[node]) then
                        push(guide.getRange(ast, otherName))
                    end
                end
            elseif nodeKind == 'table-name' and ast.data[node] == key then
                if receiverDeclaration
                and type(key) == 'string'
                and (param.includeDeclaration or not targets[node])
                then
                    local tableNode = enclosingTable(ast, guide.getRange(ast, node))
                    local owner = tableNode and tableOwner(ast, tableNode)
                    if owner ~= nil and owner == receiverDeclaration then
                        local start = guide.getRange(ast, node)
                        push(start, start + #key)
                    end
                end
            end
        end
    end

    if kind == 'table-name' then
        local key = ast.data[nodeId]
        local tableNode = enclosingTable(ast, originStart)
        local owner = tableNode and tableOwner(ast, tableNode)
        if key ~= nil and owner then
            collectFields(key, owner, nil)
        end
        return
    end

    if fieldKinds[kind] then
        local receiver = ast.first[nodeId]
        local nameNode = receiver and ast.next[receiver]
        if not nameNode then
            return
        end
        local key = ast.data[nameNode]
        if key == nil then
            return
        end
        if type(receiver) ~= 'number' then
            return
        end
        local receiverDeclaration, receiverPath = resolveDeclaration(receiver)
        local receiverName = receiver and ast.kind[receiver] == 'read' and ast.data[receiver] or nil
        collectFields(key, receiverDeclaration, receiverName, receiverPath)
        if receiver and (kind == 'field' or kind == 'safe-field'
        or kind == 'method' or kind == 'safe-method') then
            local sharedName, path = sharedGlobalFieldPath(param.vm, param.uri, ast, graph, receiver)
            if sharedName then
                local fields = param.vm:getSharedEnvironmentFieldDefinitions(
                    param.uri,
                    nodeId,
                    sharedName,
                    appendFieldPath(path or {}, { key })
                )
                for uri, locations in pairs(fields or {}) do
                    local targetAst = param.vm.files[uri]
                    if targetAst then
                        for _, location in ipairs(locations) do
                            local start, finish = guide.getRange(targetAst, location)
                            action.push {
                                uri = uri,
                                range = { start, finish },
                                originRange = { originStart, originFinish },
                            }
                        end
                    end
                end
                for source, targetAst in pairs(param.vm.files) do
                    local targetGraph = param.vm:getGraph(source)
                    for target, targetKind in ipairs(targetAst.kind) do
                        if targetKind == 'field' or targetKind == 'safe-field'
                        or targetKind == 'method' or targetKind == 'safe-method' then
                            local targetReceiver = targetAst.first[target]
                            local targetName = targetReceiver and targetAst.next[targetReceiver]
                            if targetName and targetAst.data[targetName] == key then
                                local targetSharedName, targetPath
                                if type(targetReceiver) == 'number' then
                                    targetSharedName, targetPath = sharedGlobalFieldPath(
                                        param.vm,
                                        source,
                                        targetAst,
                                        targetGraph,
                                        targetReceiver
                                    )
                                end
                                if targetSharedName == sharedName
                                and ls.vm.fieldPathsEqual(targetPath or {}, path or {}) then
                                    local start, finish = guide.getRange(targetAst, targetName)
                                    action.push {
                                        uri = source,
                                        range = { start, finish },
                                        originRange = { originStart, originFinish },
                                    }
                                end
                            end
                        end
                    end
                end
            end
        end
        return
    end

end)

ls.feature.provider.references(function (param, action)
    local nodeId = param.referenceNode
    local ast = param.snapshot
    if not nodeId or ast.kind[nodeId] ~= 'function' then
        return
    end
    local push = localLocations(param, nodeId, action)
    do
        ---@param value? VM.Value
        ---@return boolean
        local function matches(value)
            local expanded = ls.vm.expandAliases(value)
            local union = ls.vm.asUnion(expanded)
            if union then
                for _, member in union:each() do
                    if matches(member) then
                        return true
                    end
                end
                return false
            end
            if ls.vm.isSignature(expanded) then
                ---@cast expanded VM.Signature
                return expanded.node == nodeId
            end
            if ls.vm.isOverloadSet(expanded) then
                ---@cast expanded VM.OverloadSet
                for _, signature in ipairs(expanded.signatures) do
                    if signature.node == nodeId then
                        return true
                    end
                end
            end
            return false
        end
        for node, nodeKind in ipairs(ast.kind) do
            if ls.vm.isCall(nodeKind) then
                local callee = ast.first[node]
                if callee then
                    local value = param.vm:evaluate(param.uri, callee)
                    if matches(value) then
                        push(guide.getRange(ast, node))
                    end
                end
            end
        end
    end
end)

ls.feature.provider.references(function (param, action)
    local nodeId = param.referenceNode
    if not nodeId then
        return
    end
    local ast = param.snapshot
    local kind = ast.kind[nodeId]
    if kind == 'table-name' or fieldKinds[kind] or kind == 'function' then
        return
    end
    local graph = param.vm:getGraph(param.uri)
    if graph and ls.vm.sharedGlobalName(graph, ast, nodeId) then
        return
    end
    local push = localLocations(param, nodeId, action)
    local declaration = declarationKinds[kind] and nodeId or graph?.definitions?[nodeId]
    if declaration then
        local selfDeclaration = declaration
        local alias = graph?.receiverAliases?[declaration]
        if alias then
            declaration = alias
        end
        if param.includeDeclaration then
            push(guide.getRange(ast, declaration))
            for _, statement in ipairs(graph?.functionDeclarations?[declaration] or {}) do
                local target = ast.first[statement]
                if target and target ~= declaration then
                    push(guide.getRange(ast, target))
                end
            end
        end
        for node, nodeKind in ipairs(ast.kind) do
            if nodeKind == 'read' then
                local target = graph?.definitions?[node]
                if target == declaration or target == selfDeclaration then
                    push(guide.getRange(ast, node))
                end
            end
        end
        return
    end

    local name = ast.data[nodeId]
    if type(name) ~= 'string' then
        return
    end
    local environment = graph?.environments?[nodeId]
    local targets = writeTargets(ast)
    for node, nodeKind in ipairs(ast.kind) do
        if nodeKind == 'read'
        and ast.data[node] == name
        and not graph?.definitions?[node]
        and graph?.environments?[node] == environment
        and (param.includeDeclaration or not targets[node])
        then
            push(guide.getRange(ast, node))
        end
    end
end)
