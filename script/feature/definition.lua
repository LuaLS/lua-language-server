local guide = require 'parser.guide'
local constructorFields = require 'vm.constructor-fields'
local navigation = require 'feature.navigation'
local declarationKinds = navigation.declarationKinds
local classMemberKinds = navigation.fieldKinds

---@class Feature.Definition.Param
---@field uri Uri
---@field offset integer
---@field scope Scope
---@field vm VM
---@field snapshot LuaParser.Ast
---@field document Document
---@field sources integer[] # 覆盖位置的快照节点，内层在前
---@field customOrder table<Location, integer>
---@field lexicalNode? integer
---@field classMemberWithImplementation? integer
---@field declaredGlobalWrite? integer

---@type Feature.Provider<Feature.Definition.Param>
local providers = ls.feature.helper.providers()

---@type fun(param: Feature.Definition.Param): integer?
local findLexicalNode

---@param ast LuaParser.Ast
---@param nodeId integer
---@return integer start
---@return integer finish
local function definitionRange(ast, nodeId)
    local kind = ast.kind[nodeId]
    if kind == 'field' or kind == 'safe-field'
    or kind == 'method' or kind == 'safe-method' then
        local receiver = ast.first[nodeId]
        local name = receiver and ast.next[receiver]
        if name then
            return guide.getRange(ast, name)
        end
    end
    local start, finish = guide.getRange(ast, nodeId)
    if kind == 'table-name' or kind == 'class' then
        finish = start + #ast.data[nodeId]
    end
    return start, finish
end

---@param name string
---@return string? root
---@return string[]? path
local function seeFieldPath(name)
    local separator = name:find('.', 1, true)
    if not separator then
        return nil
    end
    local root = name:sub(1, separator - 1)
    local remaining = name:sub(separator + 1)
    if root == '' or remaining == '' then
        return nil
    end
    local path = {}
    local start = 1
    while true do
        local dot = remaining:find('.', start, true)
        local part = remaining:sub(start, dot and dot - 1)
        if part == '' then
            return nil
        end
        path[#path+1] = part
        if not dot then
            break
        end
        start = dot + 1
    end
    return root, path
end

---@param param Feature.Definition.Param
---@param source integer
---@param uri Uri
---@param target integer
---@return Location?
local function typeLocation(param, source, uri, target)
    local ast = param.vm.files[uri]
    if not ast then
        return nil
    end
    if ast.kind[target] == 'cat-alias' then
        target = ast.first[target]
        if ast.kind[target] == 'cat-attributes' then
            target = ast.next[target]
        end
        if not target then
            return nil
        end
    end
    local start, finish = definitionRange(ast, target)
    local originStart, originFinish = definitionRange(param.snapshot, source)
    return {
        uri = uri,
        range = { start, finish },
        originUri = param.uri,
        originRange = { originStart, originFinish },
    }
end

---@async
---@param param Feature.Definition.Param
---@param name string
---@param source integer
---@return Location[]
local function typeDefinitions(param, name, source)
    local applied = ls.feature.helper.typeExpression(param.snapshot, param.sources, source) ~= source
    local declarations
    local kind = param.snapshot.kind[source]
    if kind == 'cat-import-source' or kind == 'cat-import-name' or kind == 'cat-import-as' then
        local origin, item = param.vm:findTypeImportNode(param.uri, source)
        if not origin or not item then return {} end
        if kind == 'cat-import-source' then
            if not origin.file or not param.vm.files[origin.file] then return {} end
            return { { uri = origin.file, range = { 0, 0 }, originRange = { guide.getRange(param.snapshot, source) } } }
        end
        declarations = param.vm:getImportedDeclarations(param.uri, origin, param.snapshot.data[item], true)
    else
        declarations = param.vm:getTypeDeclarations(param.uri, name, applied)
    end
    local results = {}
    for _, declaration in ipairs(declarations) do
        results[#results+1] = typeLocation(param, source, declaration.uri, declaration.node)
    end
    return results
end

---@param param Feature.Definition.Param
---@param classes VM.TypeDeclaration[]
---@param source integer
---@return Location[]
local function classBaseDefinitions(param, classes, source)
    local seen = {}
    local results = {}
    local originStart, originFinish = guide.getRange(param.snapshot, source)
    for _, declaration in ipairs(classes) do
        local uri = declaration.uri
        local node = declaration.node
        local key = '{}:{}' % { uri, node }
        local ast = param.vm.files[uri]
        if ast and not seen[key] and ast.kind[node] == 'class' then
            seen[key] = true
            local base = ast.first[node]
            while base do
                if ast.kind[base] == 'cat-table' then
                    local start, finish = guide.getRange(ast, base)
                    results[#results+1] = {
                        uri = uri,
                        range = { start, finish },
                        originUri = param.uri,
                        originRange = { originStart, originFinish },
                    }
                end
                base = ast.next[base]
            end
        end
    end
    return results
end

---@async
---@param param Feature.Definition.Param
---@param typeNode? integer
---@param source integer
---@return Location[]
local function classBaseTypeDefinitions(param, typeNode, source)
    if not typeNode or param.snapshot.kind[typeNode] ~= 'cat-name' then
        return {}
    end
    local classes, isClass = param.vm:getTypeDeclarations(param.uri, param.snapshot.data[typeNode])
    if not isClass then
        return {}
    end
    return classBaseDefinitions(param, classes, source)
end

---@async
---@param param Feature.Definition.Param
---@param value? VM.Value
---@param source integer
---@return Location[]
local function classValueBaseDefinitions(param, value, source)
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then
        return {}
    end
    local members = ls.vm.asUnion(expanded) or { expanded, n = 1 }
    local classes = {}
    for index = 1, members.n do
        local abstract = ls.vm.asType(members[index])
        for _, declaration in ipairs(abstract?.classes or {}) do
            classes[#classes+1] = declaration
        end
    end
    return classBaseDefinitions(param, classes, source)
end

---@param param Feature.Definition.Param
---@param uri Uri
---@param target integer
---@param source integer
---@return Location[]
local function overloadTypeDefinitions(param, uri, target, source)
    local ast = param.vm.files[uri]
    local graph = param.vm:getGraph(uri)
    if not ast or not graph then
        return {}
    end
    local functionNode = graph.initializers[target]
        or graph.declaredInitializers[target]
    if not functionNode then
        local write = graph.globalWrites?[target]
        if write and type(write.initializer) == 'number' then
            functionNode = write.initializer
        end
    end
    if not functionNode or ast.kind[functionNode] ~= 'function' then
        return {}
    end
    local signature = graph.signatures[functionNode]
    local group = signature and ast.annotationGroups[signature]
    local annotation = signature
    local results = {}
    local originStart, originFinish = guide.getRange(param.snapshot, source)
    while group and annotation
    and ast.annotationGroups[annotation] == group do
        if ast.kind[annotation] == 'cat-overload' then
            local typeNode = ast.first[annotation]
            if typeNode and ast.kind[typeNode] == 'cat-function' then
                local start, finish = guide.getRange(ast, typeNode)
                results[#results+1] = {
                    uri = uri,
                    range = { start, finish },
                    originUri = param.uri,
                    originRange = { originStart, originFinish },
                }
            end
        end
        annotation = ast.next[annotation]
    end
    return results
end

---@async
---@param uri Uri
---@param offset integer
---@return Feature.Definition.Param?
local function definitionParam(uri, offset)
    local snapshot, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not snapshot or not document or not scope then
        return nil
    end
    ---@type Feature.Definition.Param
    local param = {
        uri = uri,
        offset = offset,
        scope = scope,
        vm = scope.vm,
        snapshot = snapshot,
        document = document,
        sources = ls.feature.helper.collectSources(snapshot, offset),
        customOrder = {},
    }
    param.lexicalNode = findLexicalNode(param)
    return param
end

---查询定义位置。
---@async
---@param uri Uri
---@param offset integer # 从零开始的字节偏移
---@return Location[]
function ls.feature.definition(uri, offset)
    local param = definitionParam(uri, offset)
    if not param then
        return {}
    end
    param.lexicalNode = guide.unpackFieldAt(param.snapshot, offset) or param.lexicalNode
    local results = providers.runner(param)
    local symbol, from, to = require 'metaprogram.editor'.symbol(param)
    if symbol and symbol.start then
        results[#results+1] = { uri = symbol.uri or uri, range = { symbol.start, symbol.finish },
            originUri = uri, originRange = { from, to } }
    end
    require 'metaprogram.providers'.definition(param, results)
    return ls.feature.helper.organizeResultsByRange(results, param.customOrder)
end

---@param callback async fun(param: Feature.Definition.Param, action: Feature.ProviderActions<Location>)
---@param priority integer?
---@return fun() disposable
function ls.feature.provider.definition(callback, priority)
    providers.queue:insert(callback, priority)
    return function ()
        providers.queue:remove(callback)
    end
end

ls.feature.provider.definition(require 'feature.symbol-link'.definition)

ls.feature.provider.definition(function (param, action) ---@async
    local node, callback = ls.feature.helper.customArgument(
        param.scope, param.uri, param.snapshot, param.sources, param.offset, 'definition'
    )
    local text
    local aliasUri, aliasNode
    if node and callback then
        text = param.snapshot.data[node]
    else
        node = param.document:findSnapshotNode(param.offset, 'read')
        if node then
            text, callback, aliasUri, aliasNode = ls.feature.helper.customLocalDefinition(param.vm, param.uri, node)
        end
    end
    if not node or not callback then
        return
    end
    local start, finish = guide.getRange(param.snapshot, node)
    if aliasUri and aliasNode then
        local ast = assert(param.vm.files[aliasUri])
        local name = ast.first[aliasNode]
        if ast.kind[name] == 'cat-attributes' then
            name = ast.next[name]
        end
        if name then
            local targetStart, targetFinish = guide.getRange(ast, name)
            action.push {
                uri = aliasUri,
                range = { targetStart, targetFinish },
                originUri = param.uri,
                originRange = { start, finish },
            }
        end
    end
    if type(text) ~= 'string' then
        return
    end
    local source = ls.feature.sourceNode(param.snapshot, param.document.text, node)
    local result = callback(ls.feature.helper.customArgumentContext(param.scope, param.uri, text, nil, source))
    if not result then
        return
    end
    if (result.uri or #result > 0) and param.snapshot.kind[node] == 'string'
    and classMemberKinds[param.snapshot.kind[param.lexicalNode]] then
        param.lexicalNode = nil
    end
    for index, location in ipairs(result.uri and { result } or result) do
        location.originUri = param.uri
        location.originRange = { start, finish }
        param.customOrder[location] = index
        action.push(location)
    end
end)

local lexicalKinds = {
    'read', 'name', 'field', 'safe-field', 'method', 'safe-method', 'label-name',
    'cat-name', 'cat-see-name', 'cat-import-name', 'cat-import-as', 'cat-import-source', 'param', 'vararg-param',
}

findLexicalNode = function (param)
    local member = navigation.symbolNode(param, {})
    if member and classMemberKinds[param.snapshot.kind[member]] then
        return member
    end
    local nodeId
    for _, kind in ipairs(lexicalKinds) do
        nodeId = param.document:findSnapshotNode(param.offset, kind)
        if nodeId then
            return nodeId
        end
    end
    if not nodeId then
        local classNode = param.document:findSnapshotNode(param.offset, 'class')
        if classNode then
            local start = guide.getRange(param.snapshot, classNode)
            local finish = start + #param.snapshot.data[classNode]
            if start <= param.offset and param.offset <= finish then
                nodeId = classNode
            end
        end
    end
    if not nodeId then
        local aliasNode = param.document:findSnapshotNode(param.offset, 'cat-alias')
        if aliasNode then
            local nameNode = param.snapshot.first[aliasNode]
            if param.snapshot.kind[nameNode] == 'cat-attributes' then
                nameNode = param.snapshot.next[nameNode]
            end
            if nameNode and param.snapshot.kind[nameNode] == 'cat-entry-name' then
                local start, finish = guide.getRange(param.snapshot, nameNode)
                if start <= param.offset and param.offset <= finish then
                    nodeId = nameNode
                end
            end
        end
    end
    return nodeId
end

local typeKinds = {
    ['cat-import-name'] = true,
    ['cat-import-as'] = true,
    ['cat-import-source'] = true,
    ['cat-name'] = true,
    ['cat-see-name'] = true,
    ['class'] = true,
    ['cat-entry-name'] = true,
}

--- 查询局部变量、形参或类成员的声明位置。
---@async
---@param uri Uri
---@param offset integer
---@return Location[]
function ls.feature.declaration(uri, offset)
    local snapshot, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not snapshot or not document or not scope then
        return {}
    end
    for _, node in ipairs(ls.feature.helper.collectSources(snapshot, offset)) do
        local kind = snapshot.kind[node]
        if kind == 'read' or declarationKinds[kind] then
            local graph = scope.vm:getBindings(uri)
            local binding = declarationKinds[kind] and node or graph?.definitions[node]
            if binding and graph?.localOwners[binding] then
                return { {
                    uri = uri,
                    range = { guide.getRange(snapshot, binding) },
                    originRange = { guide.getRange(snapshot, node) },
                } }
            end
        elseif classMemberKinds[kind] then
            local key = navigation.numericKey(snapshot, node)
            if key then
                local start, finish = guide.getRange(snapshot, key)
                if offset < start or offset > finish then return {} end
            end
            local declarations = scope.vm:getClassFieldNavigation(uri, node)
            local results = {}
            ls.feature.helper.pushNavigationSources(scope.vm, uri, key or node, declarations, function (location)
                results[#results+1] = location
            end)
            return ls.feature.helper.organizeResultsByRange(results)
        end
    end
    return {}
end

ls.feature.provider.definition(function (param, action) ---@async
    local node = param.lexicalNode
    if not node or not classMemberKinds[param.snapshot.kind[node]] then
        return
    end
    local declarations, implementations = param.vm:getClassFieldNavigation(param.uri, node)
    if declarations and not implementations then
        local ast = param.snapshot
        local receiver = ast.first[node]
        local graph = param.vm:getBindings(param.uri)
        if receiver and graph and ls.vm.sharedGlobalName(graph, ast, receiver) then
            local sources = param.vm:getDefinitions(param.uri, receiver)
            if sources and next(sources, next(sources)) then
                param.classMemberWithImplementation = node
                if graph.globalFieldWritesByNode?[node] and not graph.declaredTypes[node] and not graph.classTypes[node] then
                    param.declaredGlobalWrite = node
                end
            end
        end
    elseif declarations and implementations then
        param.classMemberWithImplementation = node
    end
    ls.feature.helper.pushNavigationSources(param.vm, param.uri, node, declarations, action.push)
    ls.feature.helper.pushNavigationSources(param.vm, param.uri, node, implementations, action.push)
end)

ls.feature.provider.definition(function (param, action) ---@async
    local nodeId = param.lexicalNode
    if not nodeId then
        return
    end
    local kind = param.snapshot.kind[nodeId]
    if not typeKinds[kind] then
        return
    end
    do
        local name = param.snapshot.data[nodeId]
        local definitions = typeDefinitions(param, name, nodeId)
        for _, location in ipairs(definitions) do
            action.push(location)
        end
        if kind == 'cat-see-name' and #definitions == 0 then
            local root, path = seeFieldPath(name)
            if root and path then
                local fields = param.vm:getSharedEnvironmentFieldDefinitions(param.uri, nodeId, root, path)
                if not fields and #path == 1 then
                    fields = param.vm:getClassFieldDefinitions(param.uri, root, path[1])
                end
                local originStart, originFinish = guide.getRange(param.snapshot, nodeId)
                for uri, locations in pairs(fields or {}) do
                    local ast = assert(param.vm.files[uri], 'definition target snapshot missing')
                    for _, location in ipairs(locations) do
                        local start, finish = definitionRange(ast, location)
                        action.push {
                            uri = uri,
                            range = { start, finish },
                            originRange = { originStart, originFinish },
                        }
                    end
                end
                if not fields then
                    for target, kind in ipairs(param.snapshot.kind) do
                        if kind == 'field' or kind == 'safe-field'
                        or kind == 'method' or kind == 'safe-method' then
                            local targetRoot, targetPath = ls.vm.fieldPathRoot(param.snapshot, target)
                            if targetRoot
                            and param.snapshot.data[targetRoot] == root
                            and ls.vm.fieldPathsEqual(targetPath or {}, path) then
                                local receiver = param.snapshot.first[target]
                                local nameNode = receiver and param.snapshot.next[receiver]
                                if nameNode then
                                    local start, finish = guide.getRange(param.snapshot, nameNode)
                                    action.push {
                                        uri = param.uri,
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

ls.feature.provider.definition(function (param, action) ---@async
    local nodeId = param.lexicalNode
    if not nodeId then
        return
    end
    local kind = param.snapshot.kind[nodeId]
    if kind == 'vararg-param' or typeKinds[kind] or param.declaredGlobalWrite == nodeId then
        return
    end
    if kind == 'name' or kind == 'param' then
        local start, finish = guide.getRange(param.snapshot, nodeId)
        action.push {
            uri = param.uri,
            range = { start, finish },
            originRange = { start, finish },
        }
        local graph = param.vm:getGraph(param.uri)
        local declaredType = graph?.declaredTypes[nodeId] or graph?.parameters[nodeId]?.typeNode
        for _, location in ipairs(classBaseTypeDefinitions(param, declaredType, nodeId)) do
            action.push(location)
        end
        return
    end
    local declarations = param.vm:getDefinitions(param.uri, nodeId)
    local graph = param.vm:getGraph(param.uri)
    local target = graph?.definitions?[nodeId]
    local originStart, originFinish = guide.getRange(param.snapshot, nodeId)
    if declarations then
        if param.snapshot.environment and graph?.environmentBindings[nodeId] == param.snapshot.environment then
            param.classMemberWithImplementation = nodeId
        end
        for uri, locations in pairs(declarations) do
            local targetSnapshot = assert(param.vm.files[uri], 'definition target snapshot missing')
            for _, location in ipairs(locations) do
                local targetStart, targetFinish = definitionRange(targetSnapshot, location)
                action.push {
                    uri = uri,
                    range = { targetStart, targetFinish },
                    originRange = { originStart, originFinish },
                }
                for _, overload in ipairs(overloadTypeDefinitions(param, uri, location, nodeId)) do
                    action.push(overload)
                end
            end
        end
        if param.snapshot.kind[nodeId] == 'field' or param.snapshot.kind[nodeId] == 'safe-field' then
            local value, complete = param.vm:evaluate(param.uri, nodeId)
            if complete then
                for _, location in ipairs(classValueBaseDefinitions(param, value, nodeId)) do
                    action.push(location)
                end
            end
        end
        return
    end
    if target and target ~= param.snapshot.environment then
        local targetStart, targetFinish = guide.getRange(param.snapshot, target)
        action.push {
            uri = param.uri,
            range = { targetStart, targetFinish },
            originRange = { originStart, originFinish },
        }
        for _, overload in ipairs(overloadTypeDefinitions(param, param.uri, target, nodeId)) do
            action.push(overload)
        end
    end
end)

---@async
---@param value? VM.Value
---@param includeTypeSources boolean
---@param callback fun(uri: Uri, node: integer)
---@param namedTypes? boolean
local function eachValueSource(value, includeTypeSources, callback, namedTypes)
    if namedTypes then
        local abstract = ls.vm.asType(value)
        local declarations = abstract?.classes or abstract?.aliases
        if declarations then
            for _, declaration in ipairs(declarations) do
                callback(declaration.uri, declaration.node)
            end
            return
        end
    end
    local expanded = value
    if not namedTypes then
        expanded = ls.vm.expandAliases(value)
    end
    local union = ls.vm.asUnion(expanded)
    if union then
        for _, member in union:each() do
            eachValueSource(member, includeTypeSources, callback, namedTypes)
        end
    elseif ls.vm.isSignature(expanded) then
        if expanded.uri and expanded.node then
            callback(expanded.uri, expanded.node)
        end
    elseif ls.vm.isOverloadSet(expanded) then
        for _, signature in ipairs(expanded.signatures) do
            eachValueSource(signature, includeTypeSources, callback, namedTypes)
        end
    elseif includeTypeSources then
        local abstract = ls.vm.asType(expanded)
        for uri, nodes in pairs(abstract?.typeSources or {}) do
            for _, node in ipairs(nodes) do
                callback(uri, node)
            end
        end
    end
end

--- 查询读点的类型声明，保留普通别名，透明模块沿导出类型跳转。
---@async
---@param uri Uri
---@param offset integer
---@return Location[]
function ls.feature.typeDefinition(uri, offset)
    local param = definitionParam(uri, offset)
    if not param then
        return {}
    end
    local ast, vm = param.snapshot, param.vm
    local node = param.lexicalNode
    if not node then
        if param.document:findSnapshotNode(offset, 'string') then
            return ls.feature.definition(uri, offset)
        end
        return {}
    end
    local kind = ast.kind[node]
    if typeKinds[kind] then
        return typeDefinitions(param, ast.data[node], node)
    end
    local graph = assert(vm:getBindings(uri))
    local value
    if declarationKinds[kind] or graph.globalWrites?[node] or graph.localWriteTargets[node] then
        value = vm:evaluateDeclaration(uri, node)
    elseif classMemberKinds[kind] and graph.fieldWritesByNode[node] then
        value = vm:evaluateFieldWrite(uri, node)
    elseif kind == 'read' or classMemberKinds[kind] then
        value = vm:evaluateForNavigation(uri, node)
    else
        return {}
    end
    local results = {}
    local function push(targetUri, target)
        results[#results+1] = typeLocation(param, node, targetUri, target)
    end
    local source = type(value) == 'table' and vm.tableSources[value]
    if source then
        local bindings = vm:getBindings(source.uri)
        local binding = bindings?.tableClassBindings[source.node]
        local class = binding and bindings?.classTypes[binding]
        if class then
            push(source.uri, class)
        end
    end
    if #results == 0 then
        eachValueSource(ls.vm.typeDefinitionValue(value), true, push, true)
    end
    if #results == 0 and not graph.definitions[node] then
        local targetUri, class = vm:getClassTypeDeclaration(uri, node)
        if targetUri and class then
            push(targetUri, class)
        end
    end
    return ls.feature.helper.organizeResultsByRange(results)
end

local expressionKinds = { 'read', 'name', 'field', 'safe-field', 'method', 'safe-method', 'param', 'vararg-param', 'table-name' }

---@async
---@param param Feature.Definition.Param
---@param nodeId integer
---@return VM.Declarations?
local function tableAssignmentFieldDefinitions(param, nodeId)
    local ast = param.snapshot
    for _, source in ipairs(param.sources) do
        if ast.kind[source] == 'table' then
            local expected, complete = ls.feature.helper.getTableAssignmentType(param.vm, param.uri, ast, param.sources, source)
            if complete then
                for _, field in ipairs(constructorFields(param.vm, expected) or {}) do
                    if field.name == ast.data[nodeId] then
                        return ls.vm.fieldSources(field)
                    end
                end
            end
            return nil
        end
    end
    return nil
end

---@param param Feature.Definition.Param
---@return integer?
local function expressionNode(param)
    if param.snapshot.kind[param.sources[1]] == 'string' then
        local node = navigation.symbolNode(param, {})
        if node and param.snapshot.kind[node] == 'table-index' then return node end
    end
    local member = param.lexicalNode
    if member and classMemberKinds[param.snapshot.kind[member]] then
        return member
    end
    for _, kind in ipairs(expressionKinds) do
        local node = param.document:findSnapshotNode(param.offset, kind)
        if node then return node end
    end
end

--- 内置语义定义跳转：取光标处的值，定位创建该值的源码节点。
ls.feature.provider.definition(function (param, action) ---@async
    local nodeId = expressionNode(param)
    if not nodeId then
        return
    end
    local keyKind = param.snapshot.kind[nodeId]
    if keyKind == 'table-name' or keyKind == 'table-index' then
        local key = keyKind == 'table-index' and param.snapshot.first[nodeId] or nodeId
        local originStart, originFinish = guide.getRange(param.snapshot, key)
        local definitions = tableAssignmentFieldDefinitions(param, key)
        if definitions then
            originStart, originFinish = definitionRange(param.snapshot, key)
            if param.offset > originFinish then
                return
            end
        else
            definitions = param.vm:getTableArgumentFieldDefinitions(param.uri, nodeId)
        end
        if not definitions then
            return
        end
        ---@type Range
        local originRange = { originStart, originFinish }
        for uri, nodes in pairs(definitions) do
            local ast = param.vm.files[uri]
            if ast then
                for _, source in ipairs(nodes) do
                    local start, finish = guide.getRange(ast, source)
                    action.push {
                        uri = uri,
                        range = { start, finish },
                        originRange = originRange,
                    }
                end
            end
        end
        return
    end
    local graph = param.vm:getGraph(param.uri)
    local write = graph?.fieldWritesByNode?[nodeId]
    local value
    if declarationKinds[param.snapshot.kind[nodeId]] or graph?.globalWrites?[nodeId] then
        value = param.vm:evaluateDeclaration(param.uri, nodeId)
    elseif write and not write.methodVisibility and param.snapshot.kind[write.initializer] == 'function' then
        value = param.vm:evaluateFieldWrite(param.uri, nodeId)
    else
        value = param.vm:evaluate(param.uri, nodeId)
    end
    local originStart, originFinish = guide.getRange(param.snapshot, nodeId)
    ---@type Range
    local originRange = { originStart, originFinish }
    local kind = param.snapshot.kind[nodeId]
    local binding = kind == 'read' and graph?.definitions[nodeId] or kind == 'name' and nodeId or nil
    local writeIndex
    if classMemberKinds[kind] or kind == 'index' or kind == 'safe-index' then
        local key = param.snapshot.data[param.snapshot.next[param.snapshot.first[nodeId]]]
        if type(key) == 'string' then writeIndex = 'field-write:' .. key end
    end
    local function hasName(uri, ast, name)
        local left, right = guide.getRange(ast, name)
        return action.has(function (location)
            return location.uri == uri and location.range[1] == left and location.range[2] == right
        end)
    end
    eachValueSource(value, kind == 'read' or declarationKinds[kind] == true, function (uri, source)
        local ast = param.vm.files[uri]
        if not ast then
            return
        end
        if param.classMemberWithImplementation == nodeId and ast.kind[source] == 'cat-function' then
            return
        end
        if ast.kind[source] == 'function' then
            if binding and uri == param.uri and graph?.declaredInitializers[binding] == source
            and hasName(uri, ast, binding) then return end
            local writes = writeIndex and param.vm.fileDeclarations[uri]?[writeIndex]
            if writes then
                local targets = param.vm:getBindings(uri)
                for _, target in ipairs(writes) do
                    if targets?.fieldWritesByNode[target]?.initializer == source
                    or targets?.globalFieldWritesByNode?[target]?.initializer == source then
                        local name = ast.next[ast.first[target]]
                        if name and hasName(uri, ast, name) then return end
                    end
                end
            end
        end
        local start, finish = guide.getRange(ast, source)
        action.push {
            uri = uri,
            range = { start, finish },
            originRange = originRange,
        }
    end)
end)
