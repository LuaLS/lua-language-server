local guide = require 'parser.guide'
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

---@param callback fun(param: Feature.Implementation.Param, action: Feature.ProviderActions<Location>)
---@param priority integer?
---@return fun() disposable
function ls.feature.provider.implementation(callback, priority)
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

local symbolKinds = {
    'read', 'name', 'param', 'vararg-param', 'field', 'safe-field', 'method', 'safe-method',
    'table-name', 'cat-entry-name', 'cat-name',
}

--- 查找光标处最内层的符号节点。
---@param param Feature.Implementation.Param
---@return integer?
findSymbolNode = function (param)
    for _, kind in ipairs(symbolKinds) do
        local nodeId = param.document:findSnapshotNode(param.offset, kind)
        if nodeId then
            return nodeId
        end
    end
end

--- 收集赋值目标与函数声明名节点。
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
            if target then
                targets[target] = true
            end
        end
    end
    return targets
end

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

--- 查找声明指定字段名的类。
---@param ast LuaParser.Ast
---@param nodeId integer
---@return integer?
local function classFieldOwner(ast, nodeId)
    for node, kind in ipairs(ast.kind) do
        if kind == 'class' then
            local group = ast.annotationGroups[node]
            local current = ast.next[node]
            while group and current and ast.annotationGroups[current] == group and ast.kind[current] ~= 'class' do
                if ast.kind[current] == 'cat-field' then
                    local entry = ast.first[current]
                    if ast.kind[entry] == 'cat-visibility' then
                        entry = ast.next[entry]
                    end
                    if ast.first[entry] == nodeId then
                        return node
                    end
                end
                current = ast.next[current]
            end
        end
    end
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

--- 内置实现位置：变量的声明与写入、同接收者字段/方法的写入。
---@param param Feature.Implementation.Param
---@param nodeId integer
---@param action Feature.ProviderActions<Location>
---@return fun(start: integer, finish: integer)
---@return integer start
---@return integer finish
local function localLocations(param, nodeId, action)
    local ast = param.snapshot
    local originStart, originFinish = guide.getRange(ast, nodeId)
    local originRange = { originStart, originFinish }
    return function (start, finish)
        action.push {
            uri = param.uri,
            range = { start, finish },
            originRange = originRange,
        }
    end, originStart, originFinish
end

---@param param Feature.Implementation.Param
---@param push fun(start: integer, finish: integer)
---@return fun(key: VM.Value, receiverDeclaration?: integer, receiverName?: string, withValue?: boolean, receiverPath?: (string|number|boolean)[])
---@return fun(receiver: integer): integer?, (string|number|boolean)[]?
local function fieldCollector(param, push)
    local ast = param.snapshot
    local graph = param.vm:getGraph(param.uri)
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
        local declaration = graph?.definitions?[root]
        if not declaration then
            local start = guide.getRange(ast, root)
            declaration = param.vm:getVisibleLocals(param.uri, start)[ast.data[root]]
        end
        local seen = {}
        while declaration and not seen[declaration] do
            seen[declaration] = true
            local initializer = graph?.initializers?[declaration]
            if type(initializer) ~= 'number' then
                break
            end
            local nextRoot, nextPath = ls.vm.fieldPathRoot(ast, initializer)
            if type(nextRoot) == 'number' then
                local nextDeclaration = graph?.definitions?[nextRoot]
                if not nextDeclaration then
                    local start = guide.getRange(ast, nextRoot)
                    nextDeclaration = param.vm:getVisibleLocals(param.uri, start)[ast.data[nextRoot]]
                end
                declaration = nextDeclaration
                local combined = {}
                for _, field in ipairs(nextPath or {}) do combined[#combined+1] = field end
                for _, field in ipairs(path or {}) do combined[#combined+1] = field end
                path = combined
            else
                break
            end
        end
        return declaration, path
    end

    ---@param key VM.Value
    ---@param receiverDeclaration? integer
    ---@param receiverName? string
    ---@param withValue? boolean 表项同时报告函数初值
    ---@param receiverPath? (string|number|boolean)[]
    local function collectFields(key, receiverDeclaration, receiverName, withValue, receiverPath)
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
                    if sameReceiver and targets[node] then
                        push(guide.getRange(ast, otherName))
                    end
                end
            elseif nodeKind == 'table-name' and ast.data[node] == key then
                if receiverDeclaration and type(key) == 'string' then
                    local tableNode = enclosingTable(ast, guide.getRange(ast, node))
                    local owner = tableNode and tableOwner(ast, tableNode)
                    if owner ~= nil and owner == receiverDeclaration then
                        local start = guide.getRange(ast, node)
                        push(start, start + #key)
                        local value = ast.first[node]
                        if withValue and value and ast.kind[value] == 'function' then
                            push(guide.getRange(ast, value))
                        end
                    end
                end
            end
        end
    end

    return collectFields, resolveDeclaration
end

---@param ast LuaParser.Ast
---@param nodeId integer
---@return integer?
local function findAnnotationSymbol(ast, nodeId)
    if ast.kind[nodeId] == 'cat-entry-name' then
        return classFieldOwner(ast, nodeId)
    elseif ast.kind[nodeId] == 'cat-name' then
        return enclosingClass(ast, nodeId)
    end
end

ls.feature.provider.implementation(function (param, action)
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
                            collectFields(key, declaration, ast.data[declaration], false)
                        end
                    end
                end
            end
        end
        return
    end
end)

ls.feature.provider.implementation(function (param, action)
    local nodeId = param.implementationNode
    if not nodeId then
        return
    end
    local ast = param.snapshot
    local kind = ast.kind[nodeId]
    if kind ~= 'table-name' and not fieldKinds[kind] then
        return
    end
    local graph = param.vm:getGraph(param.uri)
    local push, originStart, originFinish = localLocations(param, nodeId, action)
    local originRange = { originStart, originFinish }
    local collectFields, resolveDeclaration = fieldCollector(param, push)
    if kind == 'table-name' then
        local key = ast.data[nodeId]
        local tableNode = enclosingTable(ast, originStart)
        local owner = tableNode and tableOwner(ast, tableNode)
        if key ~= nil and owner then
            collectFields(key, owner, nil, true)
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
        local _, implementations = param.vm:getClassFieldNavigation(param.uri, nodeId)
        ls.feature.helper.pushNavigationSources(param.vm, param.uri, nodeId, implementations, action.push)
        local receiverDeclaration, receiverPath = resolveDeclaration(receiver)
        local receiverName = receiver and ast.kind[receiver] == 'read' and ast.data[receiver] or nil
        collectFields(key, receiverDeclaration, receiverName, true, receiverPath)
        local root, path = ls.vm.fieldPathRoot(ast, receiver)
        if root then
            local sharedName = ast.data[root]
            local sharedBase = false
            local declaration = graph?.definitions?[root]
            if not declaration then
                local start = guide.getRange(ast, root)
                declaration = param.vm:getVisibleLocals(param.uri, start)[ast.data[root]]
            end
            if declaration then
                local initializer = graph?.initializers?[declaration]
                if type(initializer) == 'number' and ast.kind[initializer] == 'read' then
                    sharedName = ast.data[initializer]
                    sharedBase = true
                end
            end
            if not sharedBase and type(sharedName) == 'string' then
                for source, nodes in pairs(param.vm:getDeclarations('global:' .. sharedName) or {}) do
                    local sourceGraph = param.vm:getGraph(source)
                    for _, target in ipairs(nodes) do
                        if sourceGraph?.globalWrites?[target] then
                            sharedBase = true
                            break
                        end
                    end
                    if sharedBase then
                        break
                    end
                end
            end
            if type(sharedName) == 'string' and sharedBase then
                for source, targetAst in pairs(param.vm.files) do
                    local targetGraph = param.vm:getGraph(source)
                    for target, targetKind in ipairs(targetAst.kind) do
                        if targetKind == 'field' or targetKind == 'safe-field'
                        or targetKind == 'method' or targetKind == 'safe-method' then
                            local targetReceiver = targetAst.first[target]
                            local targetName = targetReceiver and targetAst.next[targetReceiver]
                            if targetName and targetAst.data[targetName] == key then
                                local targetRoot, targetPath
                                if type(targetReceiver) == 'number' then
                                    targetRoot, targetPath = ls.vm.fieldPathRoot(targetAst, targetReceiver)
                                end
                                if targetRoot then
                                    local targetSharedName = targetAst.data[targetRoot]
                                    local targetDeclaration = targetGraph?.definitions?[targetRoot]
                                    if not targetDeclaration then
                                        local start = guide.getRange(targetAst, targetRoot)
                                        targetDeclaration = param.vm:getVisibleLocals(source, start)[targetAst.data[targetRoot]]
                                    end
                                    if targetDeclaration then
                                        local targetInitializer = targetGraph?.initializers?[targetDeclaration]
                                        if type(targetInitializer) == 'number'
                                        and targetAst.kind[targetInitializer] == 'read' then
                                            targetSharedName = targetAst.data[targetInitializer]
                                        end
                                    end
                                    local targetSharedBase = false
                                    if targetDeclaration then
                                        local targetInitializer = targetGraph?.initializers?[targetDeclaration]
                                        targetSharedBase = type(targetInitializer) == 'number'
                                            and targetAst.kind[targetInitializer] == 'read'
                                    end
                                    if not targetSharedBase then
                                        local declarations = param.vm:getDeclarations('global:' .. targetSharedName)
                                        for _, target in ipairs(declarations and declarations[source] or {}) do
                                            if targetGraph?.globalWrites?[target] then
                                                targetSharedBase = true
                                                break
                                            end
                                        end
                                    end
                                    if targetSharedName == sharedName
                                    and targetSharedBase
                                    and ls.vm.fieldPathsEqual(targetPath or {}, path or {}) then
                                        local start, finish = guide.getRange(targetAst, targetName)
                                        action.push {
                                            uri = source,
                                            range = { start, finish },
                                            originRange = originRange,
                                        }
                                    end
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

ls.feature.provider.implementation(function (param, action)
    local nodeId = param.implementationNode
    if not nodeId then
        return
    end
    local ast = param.snapshot
    local kind = ast.kind[nodeId]
    if kind == 'table-name' or fieldKinds[kind] or findAnnotationSymbol(ast, nodeId) then
        return
    end
    local graph = param.vm:getGraph(param.uri)
    local targets = writeTargets(ast)
    local push = localLocations(param, nodeId, action)
    local declaration = declarationKinds[kind] and nodeId or graph?.definitions?[nodeId]
    if declaration then
        local alias = graph?.receiverAliases?[declaration]
        if alias then
            declaration = alias
        end
        if graph?.initializers[declaration] ~= nil then
            push(guide.getRange(ast, declaration))
        end
        for node, nodeKind in ipairs(ast.kind) do
            if nodeKind == 'read'
            and graph?.definitions?[node] == declaration
            and targets[node]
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
        and targets[node]
        then
            push(guide.getRange(ast, node))
        end
    end
end)
