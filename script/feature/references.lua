local class = require 'class'
local time = require 'bee.time'
local guide = require 'parser.guide'
local navigation = require 'feature.navigation'
local assignment = require 'feature.diagnostic.assignment'
local typeReferences = require 'vm.type-references'
local methodReferences = require 'vm.method-references'
local globalAlias = require 'vm.global-alias'
local writeTargets = require 'feature.write-targets'
local declarationKinds = navigation.declarationKinds
local fieldKinds = navigation.fieldKinds
local localLocations = navigation.localLocations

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
---@field indexed Location[]
---@field method? boolean
---@field checkpoint? async fun(): boolean
---@field interrupted? boolean

---@type Feature.Provider<Feature.References.Param>
local providers = ls.feature.helper.providers()

---@type fun(param: Feature.References.Param): integer?
local findReferenceNode

---@async
---@param param Feature.References.Param
---@param checkpoint? async fun(): boolean
---@return boolean complete
local function collectTypeReferences(param, checkpoint)
    local ast = param.snapshot
    for _, id in ipairs(param.sources) do
        local kind = ast.kind[id]
        if kind == 'cat-name' or kind == 'cat-see-name' or kind == 'class' or kind == 'cat-entry-name'
        or kind == 'cat-import-name' or kind == 'cat-import-as' then
            local name = ast.data[id]
            local start = guide.getRange(ast, id)
            if type(name) ~= 'string' or param.offset > start + #name then return true end
            local results = param.indexed
            return typeReferences(param.vm, param.uri, id, param.includeDeclaration, function (uri, view, node, prefix)
                local at = guide.getRange(view, node)
                results[#results+1] = { uri = uri, range = { at + (prefix or 0), at + #view.data[node] } }
            end, checkpoint)
        end
    end
    return true
end

---@async
---@param param Feature.References.Param
---@param checkpoint? async fun(): boolean
---@return boolean complete
local function collectGlobalReferences(param, checkpoint)
    local nodeId = param.referenceNode
    if not nodeId then return true end
    local ast = param.snapshot
    local graph = param.vm:getBindings(param.uri)
    local name = graph and ls.vm.sharedGlobalName(graph, ast, nodeId)
    if not name then return true end

    ---@type Range
    local origin = { guide.getRange(ast, nodeId) }
    local results = param.indexed
    return param.vm:visitSharedGlobalReferences(name, param.includeDeclaration, function (uri, snapshot, nodes) ---@async
        if param.vm:getCurrentSnapshot(uri) then
            for _, node in ipairs(nodes) do
                results[#results+1] = {
                    uri = uri,
                    range = { guide.getRange(snapshot, node) },
                    originRange = origin,
                }
            end
        end
        return not checkpoint or checkpoint()
    end)
end

---@param ast LuaParser.Ast
---@param node integer
---@return boolean
local function isFieldWrite(ast, node)
    local kind = ast.kind[node]
    if kind == 'table-name' or kind == 'table-index' then return true end
    local targets = writeTargets.get(ast)
    return targets.assignments[node] == true or targets.functions[node] == true
end

---@param ast LuaParser.Ast
---@param node integer
---@return string? key
---@return integer? owner
local function methodKey(ast, node)
    local kind = ast.kind[node]
    if kind == 'cat-entry-name' then
        local owner = navigation.classFieldOwner(ast, node)
        local name = ast.data[node]
        if owner and type(name) == 'string' then return name, owner end
    elseif kind == 'table-name' or kind == 'table-index' then
        local name = ast.data[kind == 'table-name' and node or ast.first[node]]
        if type(name) == 'string' then return name end
    elseif fieldKinds[kind] or kind == 'index' then
        local key = ls.vm.getFixedFieldKey(ast, ast.first[node])
        if type(key) == 'string' then return key end
    end
    return nil
end

---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return VM.MethodReference?
---@return string?
---@return VM.Declarations? writes
local function methodReference(vm, uri, node)
    local key, owner = methodKey(assert(vm.files[uri]), node)
    if not key then return nil end
    local writes = vm:getDeclarations('field-write:' .. key)
    if not writes then
        if not vm:getDeclarations('method-initializer:' .. key) then return nil end
        writes = {}
    end
    if owner then
        return methodReferences.fromDeclaration(vm, uri, owner, node, key), key, writes
    end
    return methodReferences.resolve(vm, uri, node, key), key, writes
end

--- 核对同一共享字段在不同工作区实际绑定的方法实现。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return VM.Declarations?
function ls.feature.helper.methodImplementations(vm, uri, node)
    local selected = methodReference(vm, uri, node)
    if selected and not selected.ambiguous then return selected.methods end
end

---@async
---@param param Feature.References.Param
---@param renaming? boolean
---@return boolean complete
local function collectMethodReferences(param, renaming)
    local ast, vm = param.snapshot, param.vm
    local node = param.referenceNode
    if not node then return true end
    local selected, key, writes = methodReference(vm, param.uri, node)
    if not selected or not key or not writes then return true end
    if selected.ambiguous or ast.kind[node] ~= 'cat-entry-name'
    and navigation.conflictingFieldWrite(vm, param.uri, node, writes[param.uri], selected.methods[param.uri]) then
        return not renaming
    end
    param.method = true
    local results = param.indexed
    ---@type Range
    local origin = { guide.getRange(ast, node) }
    local unsafe = false
    if param.includeDeclaration then
        if renaming and not methodReferences.verify(vm, key, selected.methods, writes, param.checkpoint) then return false end
        ls.feature.helper.pushNavigationSources(vm, param.uri, node, selected.methods, function (location)
            results[#results+1] = location
        end)
    end
    local complete = methodReferences.eachField(vm, key, function (uri, snapshot, field, owner) ---@async
        local other
        if uri == param.uri and field == node then
            other = selected
        elseif owner then
            other = methodReferences.fromDeclaration(vm, uri, owner, field, key)
        else
            other = methodReferences.resolve(vm, uri, field, key)
        end
        if not other then return end
        local same, overlap = methodReferences.compare(selected.methods, other.methods)
        if not overlap then return end
        if other.ambiguous or not same
        or not owner and navigation.conflictingFieldWrite(vm, uri, field, writes[uri], selected.methods[uri]) then
            unsafe = true
            return
        end
        local name = owner and field or snapshot.next[snapshot.first[field]]
        if not name then return end
        results[#results+1] = {
            uri = uri,
            range = { guide.getRange(snapshot, name) },
            originRange = origin,
        }
    end, param.checkpoint, writes, param.includeDeclaration)
    return complete and not (renaming and unsafe)
end

---@async
---@param scope Scope
---@param uri Uri
---@param offset integer
---@param includeDeclaration? boolean
---@param checkpoint? async fun(): boolean
---@param renaming? boolean
---@return Location[]
local function collect(scope, uri, offset, includeDeclaration, checkpoint, renaming)
    local snapshot, document = scope.vm:getCurrentSnapshot(uri), scope.documents[uri]
    if not snapshot or not document then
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
        indexed = {},
        checkpoint = checkpoint,
    }
    param.referenceNode = findReferenceNode(param)
    if not collectTypeReferences(param, checkpoint) then return {} end
    if not collectGlobalReferences(param, checkpoint) then return {} end
    if not collectMethodReferences(param, renaming) then return {} end
    local results = providers.runner(param)
    if param.interrupted then return {} end
    return ls.feature.helper.organizeResultsByRange(results)
end

---@async
---@param scope Scope
---@param uri Uri
---@param offset integer
---@param includeDeclaration? boolean
---@param renaming? boolean
---@return Location[]
local function collectCurrent(scope, uri, offset, includeDeclaration, renaming)
    local vm = scope.vm
    local revision, generation = vm.inputRevision, vm.generation
    local task = ls.task.getCurrentTask()
    local deadline = time.monotonic() + 8
    return collect(scope, uri, offset, includeDeclaration, function () ---@async
        if task and time.monotonic() >= deadline then
            task:delay()
            deadline = time.monotonic() + 8
            return class.isValid(scope) and scope.vm == vm
               and vm.inputRevision == revision and vm.generation == generation
        end
        return true
    end, renaming)
end

--- 在当前快照中收集引用，长查询按文件让出调度。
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
    return collectCurrent(scope, uri, offset, includeDeclaration)
end

--- 在同一代快照内收集完整改名范围，遇到方法歧义时拒绝部分编辑。
---@async
---@param scope Scope
---@param uri Uri
---@param offset integer
---@return Location[]
function ls.feature.helper.renameReferences(scope, uri, offset)
    return collectCurrent(scope, uri, offset, true, true)
end

--- 在指定项目的语义上下文中收集引用。
---@async
---@param scope Scope
---@param uri Uri
---@param offset integer
---@param includeDeclaration? boolean
---@return Location[]
function ls.feature.referencesInScope(scope, uri, offset, includeDeclaration)
    return collect(scope, uri, offset, includeDeclaration)
end

---@param callback async fun(param: Feature.References.Param, action: Feature.ProviderActions<Location>)
---@param priority integer?
---@return fun() disposable
function ls.feature.provider.references(callback, priority)
    providers.queue:insert(callback, priority)
    return function ()
        providers.queue:remove(callback)
    end
end

local symbolKinds = { 'read', 'name', 'param', 'vararg-param', 'field', 'safe-field', 'method', 'safe-method', 'index', 'table-name', 'cat-entry-name' }

--- 查找光标处最内层的符号节点。
---@param param Feature.References.Param
---@return integer?
local function findSymbolNode(param)
    return navigation.symbolNode(param, symbolKinds)
end

local appendFieldPath = navigation.appendFieldPath
local sharedGlobalFieldPath = navigation.sharedGlobalFieldPath

---@async
---@param param Feature.References.Param
---@param graph VM.Graph
---@return integer? declaration
---@return string? global
---@return VM.FlowKey[]? path
local function constructorOwner(param, graph)
    local ast = param.snapshot
    local current
    local path = {}
    for _, node in ipairs(param.sources) do
        local kind = ast.kind[node]
        if kind == 'table' then
            if current then
                local key = ls.feature.helper.constructorKey(ast, node, current)
                if key == nil then return nil end
                table.insert(path, 1, key)
            end
            current = node
        elseif current and kind == 'paren' and ast.first[node] == current then
            current = node
        elseif current and (kind == 'local' or kind == 'assign' or kind == 'global') then
            local targets, values = assignment.split(ast, node)
            for i, value in ipairs(values) do
                local target = targets[i]
                if value == current and target then
                    if graph.declaredInitializers[target] == current then return target, nil, path end
                    if graph.globalWrites[target]?.initializer == current then
                        return nil, ls.vm.sharedGlobalName(graph, ast, target), path
                    end
                end
            end
            return nil
        elseif current and ls.vm.isCall(kind) then
            if path[1] == nil then return navigation.fieldTableOwner(param, graph, param.offset) end
            return nil
        elseif current and kind == 'function' then
            return nil
        end
    end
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
ls.feature.provider.references(function (param, action)
    for _, reference in ipairs(param.indexed) do
        action.push(reference)
    end
end)

ls.feature.provider.references(function (param, action) ---@async
    local nodeId = param.referenceNode
    local ast = param.snapshot
    local kind = nodeId and ast.kind[nodeId]
    if param.method or not nodeId or kind ~= 'table-name' and kind ~= 'table-index'
    and kind ~= 'index' and not fieldKinds[kind] then
        return
    end
    local graph = param.vm:getGraph(param.uri)
    local push, originStart, originFinish = localLocations(param, nodeId, action)

    ---@async
    ---@param key string
    ---@param declaration? integer
    ---@param root? integer
    ---@param path? VM.FlowKey[]
    local function collectFields(key, declaration, root, path)
        navigation.eachLocalField(param, graph, key, declaration, root, path, function (node, name)
            if not param.includeDeclaration and isFieldWrite(ast, node) then return end
            if ast.kind[node] == 'table-name' then
                local start = guide.getRange(ast, node)
                push(start, start + #key)
            else
                push(guide.getRange(ast, name))
            end
        end)
    end

    local key, sharedName, path, selected
    if kind == 'table-name' or kind == 'table-index' then
        if not graph then return end
        local name = kind == 'table-name' and nodeId or ast.first[nodeId]
        if not name then return end
        key = ast.data[name]
        if type(key) ~= 'string' then return end
        local owner
        owner, sharedName, path = constructorOwner(param, graph)
        if not owner and not sharedName then return end
        if param.includeDeclaration then
            if kind == 'table-name' then
                push(originStart, originStart + #key)
            else
                push(guide.getRange(ast, name))
            end
        end
        if owner then collectFields(key, owner, nil, path) end
    else
        local receiver = ast.first[nodeId]
        if not receiver then return end
        key = ls.vm.getFixedFieldKey(ast, receiver)
        if type(key) ~= 'string' then return end
        local declaration, keys, root = navigation.fieldBinding(param, graph, nodeId, key)
        collectFields(key, declaration, root, keys)
        if param.includeDeclaration then navigation.pushTableFields(param, nodeId, action.push, false) end
        sharedName, path = sharedGlobalFieldPath(param.vm, param.uri, ast, graph, receiver)
        if sharedName then selected = globalAlias.metaMethod(param.vm, param.uri, ast, nodeId) end
    end
    if not sharedName then return end
    local fields = param.includeDeclaration and param.vm:getSharedEnvironmentFieldDefinitions(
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
    param.interrupted = not methodReferences.eachField(param.vm, key, function (source, targetAst, target) ---@async
        local targetReceiver = targetAst.first[target]
        local targetName = targetReceiver and targetAst.next[targetReceiver]
        if not targetReceiver or not targetName then return end
        local targetGraph = param.vm:getBindings(source)
        local targetSharedName, targetPath = sharedGlobalFieldPath(param.vm, source, targetAst, targetGraph, targetReceiver)
        if targetSharedName == sharedName
        and ls.vm.fieldPathsEqual(targetPath or {}, path or {})
        and (not selected or globalAlias.metaMethod(param.vm, source, targetAst, target) == selected)
        and (param.includeDeclaration or not isFieldWrite(targetAst, target)) then
            action.push {
                uri = source,
                range = { guide.getRange(targetAst, targetName) },
                originRange = { originStart, originFinish },
            }
        end
    end, param.checkpoint)
end)

ls.feature.provider.references(function (param, action) ---@async
    local nodeId = param.referenceNode
    local ast = param.snapshot
    if not nodeId or ast.kind[nodeId] ~= 'function' then
        return
    end
    local push = localLocations(param, nodeId, action)
    do
        ---@async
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
                return expanded.node == nodeId
            end
            if ls.vm.isOverloadSet(expanded) then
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
    if kind == 'table-name' or kind == 'table-index' or kind == 'index' or fieldKinds[kind]
    or kind == 'function' or kind == 'cat-entry-name' then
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
        if param.includeDeclaration and declaration ~= ast.environment then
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
    local targets = writeTargets.get(ast)
    for node, nodeKind in ipairs(ast.kind) do
        if nodeKind == 'read'
        and ast.data[node] == name
        and not graph?.definitions?[node]
        and graph?.environments?[node] == environment
        and (param.includeDeclaration or not targets.assignments[node] and not targets.functions[node])
        then
            push(guide.getRange(ast, node))
        end
    end
end)
