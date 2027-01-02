local guide = require 'parser.guide'
local navigation = require 'feature.navigation'
local globalAlias = require 'vm.global-alias'
local writeTargets = require 'feature.write-targets'
local declarationKinds = navigation.declarationKinds
local fieldKinds = navigation.fieldKinds
local localLocations = navigation.localLocations
---@type VM.AnnotationHelpers
local annotation = require 'vm.annotation'

---@class Feature.Implementation.Param
---@field uri Uri
---@field offset integer
---@field scope Scope
---@field vm VM
---@field snapshot LuaParser.Ast
---@field document Document
---@field sources integer[] # 覆盖位置的快照节点，内层在前
---@field implementationNode? integer

---@type Feature.Provider<Feature.Implementation.Param>
local providers = ls.feature.helper.providers()

---@type fun(param: Feature.Implementation.Param): integer?
local findSymbolNode

---@async
---@param uri Uri
---@param offset integer
---@return Location[]
function ls.feature.implementation(uri, offset)
    local snapshot, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not snapshot or not document or not scope then
        return {}
    end
    ---@type Feature.Implementation.Param
    local param = {
        uri = uri,
        offset = offset,
        scope = scope,
        vm = scope.vm,
        snapshot = snapshot,
        document = document,
        sources = ls.feature.helper.collectSources(snapshot, offset),
    }
    param.implementationNode = findSymbolNode(param)
    local results = providers.runner(param)
    return ls.feature.helper.organizeResultsByRange(results)
end

---@param callback async fun(param: Feature.Implementation.Param, action: Feature.ProviderActions<Location>)
---@param priority integer?
---@return fun() disposable
function ls.feature.provider.implementation(callback, priority)
    providers.queue:insert(callback, priority)
    return function ()
        providers.queue:remove(callback)
    end
end

local symbolKinds = {
    'read', 'name', 'param', 'vararg-param', 'field', 'safe-field', 'method', 'safe-method',
    'index', 'table-name', 'cat-entry-name', 'cat-name',
}

--- 查找光标处最内层的符号节点。
---@param param Feature.Implementation.Param
---@return integer?
findSymbolNode = function (param)
    return navigation.symbolNode(param, symbolKinds)
end

--- 取得类的基类型名列表。
---@param ast LuaParser.Ast
---@param classNode integer
---@return table<string, true>
local function classBases(ast, classNode)
    local bases = {}
    local base = annotation.declarationBody(ast, classNode)
    while base do
        if ast.kind[base] == 'cat-name' then
            bases[ast.data[base]] = true
        end
        base = ast.next[base]
    end
    return bases
end

--- 查找包含指定基类型名的类声明。
---@param ast LuaParser.Ast
---@param nodeId integer
---@return integer?
local function enclosingClass(ast, nodeId)
    for node, kind in ipairs(ast.kind) do
        if kind == 'class' then
            local base = annotation.declarationBody(ast, node)
            while base do
                if base == nodeId then
                    return node
                end
                base = ast.next[base]
            end
        end
    end
end

---@param param Feature.Implementation.Param
---@param push fun(start: integer, finish: integer)
---@return async fun(key: string, declaration?: integer, root?: integer, withValue?: boolean, path?: VM.FlowKey[])
local function fieldCollector(param, push)
    local ast = param.snapshot
    local graph = param.vm:getGraph(param.uri)
    local targets = writeTargets.get(ast)
    return function (key, declaration, root, withValue, path) ---@async
        navigation.eachLocalField(param, graph, key, declaration, root, path, function (node, name)
            if ast.kind[node] == 'table-name' or ast.kind[node] == 'table-index' then
                local start, finish = guide.getRange(ast, name)
                push(start, node == name and start + #key or finish)
                local value = node == name and ast.first[node] or ast.next[name]
                if withValue and value and ast.kind[value] == 'function' then
                    push(guide.getRange(ast, value))
                end
            elseif targets.assignments[node] or targets.functions[node] or targets.localFunctions[node] then
                push(guide.getRange(ast, name))
            end
        end)
    end
end

---@param ast LuaParser.Ast
---@param nodeId integer
---@return integer?
local function findAnnotationSymbol(ast, nodeId)
    if ast.kind[nodeId] == 'cat-entry-name' then
        return navigation.classFieldOwner(ast, nodeId)
    elseif ast.kind[nodeId] == 'cat-name' then
        return enclosingClass(ast, nodeId)
    end
end

ls.feature.provider.implementation(function (param, action) ---@async
    local nodeId = param.implementationNode
    local ast = param.snapshot
    local annotationSymbol = nodeId and findAnnotationSymbol(ast, nodeId)
    if not nodeId or not annotationSymbol then
        return
    end
    local kind = ast.kind[nodeId]
    local push = localLocations(param, nodeId, action)
    do
        local classesByName = {}
        for node, nodeKind in ipairs(ast.kind) do
            if nodeKind == 'class' then
                local name = ast.data[node]
                if name then
                    local list = classesByName[name]
                    if not list then
                        list = {}
                        classesByName[name] = list
                    end
                    list[#list+1] = node
                end
            end
        end
        ---@param classNode integer
        ---@param result table<string, true>
        ---@param visited table<string, true>
        local function collectAncestors(classNode, result, visited)
            for base in pairs(classBases(ast, classNode)) do
                result[base] = true
                if not visited[base] then
                    visited[base] = true
                    for _, parent in ipairs(classesByName[base] or {}) do
                        collectAncestors(parent, result, visited)
                    end
                end
            end
        end
        local targetName = kind == 'cat-name' and ast.data[nodeId] or ast.data[annotationSymbol]
        if kind == 'cat-name' then
            for name, nodes in pairs(classesByName) do
                if name ~= targetName then
                    for _, node in ipairs(nodes) do
                        local ancestors = {}
                        collectAncestors(node, ancestors, {})
                        if ancestors[targetName] then
                            local start = guide.getRange(ast, node)
                            push(start, start + #name)
                        end
                    end
                end
            end
            return
        end
        local collectFields = fieldCollector(param, push)
        local graph = param.vm:getGraph(param.uri)
        local classValues = {}
        if graph then
            for declaration, classNode in pairs(graph.classTypes or {}) do
                classValues[classNode] = declaration
            end
            for declaration, classNode in pairs(graph.declaredTypes or {}) do
                if ast.kind[classNode] == 'class' then
                    classValues[classNode] = declaration
                end
            end
        end
        local key = ast.data[nodeId]
        if type(key) ~= 'string' then
            return
        end
        for name, nodes in pairs(classesByName) do
            if name ~= targetName then
                for _, node in ipairs(nodes) do
                    local ancestors = {}
                    collectAncestors(node, ancestors, {})
                    if ancestors[targetName] then
                        local declaration = classValues[node]
                        if declaration then
                            collectFields(key, declaration, nil, false)
                        end
                    end
                end
            end
        end
        return
    end
end)

---@param vm VM
---@param key string
---@param name string
---@param path VM.FlowKey[]
---@return VM.Declarations
local function sharedFieldWrites(vm, key, name, path)
    local locations = {}
    for source, targets in pairs(vm:getDeclarations('field-write:' .. key) or {}) do
        local ast = assert(vm.files[source])
        local graph = vm:getBindings(source)
        for _, target in ipairs(targets) do
            local receiver = ast.first[target]
            local field = receiver and ast.next[receiver]
            if receiver and field then
                local root, keys = navigation.sharedGlobalFieldPath(vm, source, ast, graph, receiver)
                if root == name and keys and ls.vm.fieldPathsEqual(keys, path) then
                    local nodes = locations[source] or {}
                    nodes[#nodes+1] = field
                    locations[source] = nodes
                end
            end
        end
    end
    return locations
end

ls.feature.provider.implementation(function (param, action) ---@async
    local nodeId = param.implementationNode
    if not nodeId then return end
    local ast = param.snapshot
    local kind = ast.kind[nodeId]
    if kind ~= 'table-name' and kind ~= 'table-index' and kind ~= 'index' and not fieldKinds[kind] then return end
    local graph = param.vm:getGraph(param.uri)
    local push, originStart = localLocations(param, nodeId, action)
    if kind == 'table-name' or kind == 'table-index' then
        local key = ast.data[kind == 'table-name' and nodeId or ast.first[nodeId]]
        local owner = navigation.fieldTableOwner(param, graph, originStart)
        if type(key) == 'string' and owner then
            local collectFields = fieldCollector(param, push)
            collectFields(key, owner, nil, true)
        end
        return
    end
    local receiver = ast.first[nodeId]
    if not receiver then return end
    local key = ls.vm.getFixedFieldKey(ast, receiver)
    if type(key) ~= 'string' then return end
    local selected = globalAlias.metaMethod(param.vm, param.uri, ast, nodeId)
    if selected then
        ls.feature.helper.pushNavigationSources(param.vm, param.uri, nodeId, selected.sources, action.push)
        navigation.pushTableFields(param, nodeId, action.push, true, selected.sources)
        return
    end
    local _, implementations = param.vm:getClassFieldNavigation(param.uri, nodeId)
    ls.feature.helper.pushNavigationSources(param.vm, param.uri, nodeId, implementations, action.push)
    navigation.pushTableFields(param, nodeId, action.push, true, implementations)
    local name, path = navigation.sharedGlobalFieldPath(param.vm, param.uri, ast, graph, receiver)
    if name and path then
        local writes = sharedFieldWrites(param.vm, key, name, path)
        ls.feature.helper.pushNavigationSources(param.vm, param.uri, nodeId, writes, action.push)
        return
    end
    local collectFields = fieldCollector(param, push)
    local declaration, keys, root = navigation.fieldBinding(param, graph, nodeId, key)
    collectFields(key, declaration, root, true, keys)
end)

ls.feature.provider.implementation(function (param, action)
    local nodeId = param.implementationNode
    if not nodeId then
        return
    end
    local ast = param.snapshot
    local kind = ast.kind[nodeId]
    if kind == 'table-name' or kind == 'table-index' or kind == 'index' or fieldKinds[kind]
    or findAnnotationSymbol(ast, nodeId) then
        return
    end
    local graph = param.vm:getGraph(param.uri)
    local targets = writeTargets.get(ast)
    local push = localLocations(param, nodeId, action)
    local declaration = declarationKinds[kind] and nodeId or graph?.definitions?[nodeId]
    if declaration then
        if graph?.declaredInitializers[declaration] or graph?.declaredReturnSlots[declaration] then
            push(guide.getRange(ast, declaration))
        end
        for node, nodeKind in ipairs(ast.kind) do
            if nodeKind == 'read'
            and graph?.definitions?[node] == declaration
            and (targets.assignments[node] or targets.functions[node] or targets.localFunctions[node])
            then
                push(guide.getRange(ast, node))
            end
        end
        return
    end

    local name = ast.data[nodeId]
    if type(name) ~= 'string' then
        return
    end
    local environment = graph?.environments?[nodeId]
    for node, nodeKind in ipairs(ast.kind) do
        if nodeKind == 'read'
        and ast.data[node] == name
        and not graph?.definitions?[node]
        and graph?.environments?[node] == environment
        and (targets.assignments[node] or targets.functions[node] or targets.localFunctions[node])
        then
            push(guide.getRange(ast, node))
        end
    end
end)
