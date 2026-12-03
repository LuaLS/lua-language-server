local guide = require 'parser.guide'

---@class Feature.Definition.Param
---@field uri Uri
---@field offset integer
---@field scope Scope
---@field vm VM
---@field snapshot LuaParser.Ast
---@field document Document
---@field sources integer[] # 覆盖位置的快照节点，内层在前

---@type Feature.Provider<Feature.Definition.Param>
local providers = ls.feature.helper.providers()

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
    if kind == 'table-name' then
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
---@param name string
---@param source integer
---@return Location[]
local function typeDefinitions(param, name, source)
    local graph = param.vm:getGraph(param.uri)
    ---@type VM.TypeDeclaration[]
    local classes = {}
    ---@type VM.TypeDeclaration[]
    local aliases = {}
    ---@type table<string, true>
    local seen = {}
    ---@param uri Uri
    ---@param declarations integer[]
    local function collect(uri, declarations)
        local ast = param.vm.files[uri]
        if not ast then
            return
        end
        for _, declaration in ipairs(declarations) do
            local key = '{}:{}' % { uri, declaration }
            if not seen[key] then
                seen[key] = true
                local kind = ast.kind[declaration]
                local target = kind == 'class' and classes or kind == 'cat-alias' and aliases
                if target then
                    target[#target+1] = {
                        uri = uri,
                        node = declaration,
                        filename = uri:match('[^/\\]+$') or uri,
                    }
                end
            end
        end
    end
    collect(param.uri, graph?.localTypes?[name] or {})
    for uri, declarations in pairs(param.vm:getClassDeclarations(name) or {}) do
        collect(uri, declarations)
    end
    if #classes == 0 then
        for uri, declarations in pairs(param.vm:getAliasDeclarations(name) or {}) do
            collect(uri, declarations)
        end
        classes = aliases
    end

    local results = {}
    for _, declaration in ipairs(classes) do
        local ast = assert(param.vm.files[declaration.uri])
        local kind = ast.kind[declaration.node]
        local nameNode = kind == 'class' and declaration.node or ast.first[declaration.node]
        if kind ~= 'class' and ast.kind[nameNode] == 'cat-attributes' then
            nameNode = ast.next[nameNode]
        end
        if nameNode then
            local start, finish = guide.getRange(ast, nameNode)
            if kind == 'class' then
                finish = start + #ast.data[nameNode]
            end
            local originStart, originFinish = guide.getRange(param.snapshot, source)
            if param.snapshot.kind[source] == 'class' then
                originFinish = originStart + #param.snapshot.data[source]
            end
            results[#results+1] = {
                uri = declaration.uri,
                range = { start, finish },
                originUri = param.uri,
                originRange = { originStart, originFinish },
            }
        end
    end
    return results
end

---@param param Feature.Definition.Param
---@param typeNode? integer
---@param source integer
---@return Location[]
local function functionTypeDefinitions(param, typeNode, source)
    if not typeNode then
        return {}
    end
    local snapshot = param.snapshot
    local results = {}
    local sourceStart, sourceFinish = guide.getRange(snapshot, source)
    ---@param uri Uri
    ---@param ast LuaParser.Ast
    ---@param node integer
    local function add(uri, ast, node)
        local start, finish = guide.getRange(ast, node)
        results[#results+1] = {
            uri = uri,
            range = { start, finish },
            originUri = param.uri,
            originRange = { sourceStart, sourceFinish },
        }
    end
    if snapshot.kind[typeNode] == 'cat-function' then
        add(param.uri, snapshot, typeNode)
    elseif snapshot.kind[typeNode] == 'cat-name' then
        local name = snapshot.data[typeNode]
        local graph = param.vm:getGraph(param.uri)
        local seen = {}
        ---@param uri Uri
        ---@param declarations integer[]
        local function collect(uri, declarations)
            local ast = param.vm.files[uri]
            if not ast then
                return
            end
            for _, declaration in ipairs(declarations) do
                local key = '{}:{}' % { uri, declaration }
                if not seen[key] and ast.kind[declaration] == 'cat-alias' then
                    seen[key] = true
                    local nameNode = ast.first[declaration]
                    if ast.kind[nameNode] == 'cat-attributes' then
                        nameNode = ast.next[nameNode]
                    end
                    local aliasType = ast.next[nameNode]
                    if ast.kind[aliasType] == 'cat-generics' then
                        aliasType = ast.next[aliasType]
                    end
                    if aliasType and ast.kind[aliasType] == 'cat-function' then
                        add(uri, ast, aliasType)
                    end
                end
            end
        end
        collect(param.uri, graph?.localTypes?[name] or {})
        for uri, declarations in pairs(param.vm:getAliasDeclarations(name) or {}) do
            collect(uri, declarations)
        end
    end
    return results
end

---@param param Feature.Definition.Param
---@param typeNode? integer
---@param source integer
---@return Location[]
local function classBaseTypeDefinitions(param, typeNode, source)
    if not typeNode or param.snapshot.kind[typeNode] ~= 'cat-name' then
        return {}
    end
    local graph = param.vm:getGraph(param.uri)
    local name = param.snapshot.data[typeNode]
    local seen = {}
    local results = {}
    local originStart, originFinish = guide.getRange(param.snapshot, source)
    ---@param uri Uri
    ---@param declarations integer[]
    local function collect(uri, declarations)
        local ast = param.vm.files[uri]
        if not ast then
            return
        end
        for _, declaration in ipairs(declarations) do
            local key = '{}:{}' % { uri, declaration }
            if not seen[key] and ast.kind[declaration] == 'class' then
                seen[key] = true
                local base = ast.first[declaration]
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
    end
    collect(param.uri, graph?.localTypes?[name] or {})
    for uri, declarations in pairs(param.vm:getClassDeclarations(name) or {}) do
        collect(uri, declarations)
    end
    return results
end

---@param param Feature.Definition.Param
---@param source integer
---@return integer?
local function callReturnType(param, source)
    local graph = param.vm:getGraph(param.uri)
    local slot = graph?.returnSlots[source] or graph?.declaredReturnSlots[source]
    if not slot then
        return nil
    end
    local ast = param.snapshot
    local call = slot.call
    if not ls.vm.isCall(ast.kind[call]) then
        return nil
    end
    local callee = ast.first[call]
    while ast.kind[callee] == 'paren' do
        callee = ast.first[callee]
    end
    local functionNode
    local declaration
    if ast.kind[callee] == 'function' then
        functionNode = callee
    elseif ast.kind[callee] == 'read' then
        declaration = graph.definitions[callee]
        functionNode = graph.initializers[callee]
        if not functionNode and declaration then
            functionNode = graph.initializers[declaration] or graph.declaredInitializers[declaration]
        end
    end
    local functionType = declaration and graph.declaredTypes[declaration]
    if functionType and ast.kind[functionType] == 'cat-function' then
        local returns = ast.first[functionType]
        while returns and ast.kind[returns] ~= 'cat-returns' do
            returns = ast.next[returns]
        end
        local returnNode = returns and ast.first[returns]
        local returnIndex = 0
        while ast.kind[returnNode] == 'cat-return' do
            local returnTypes = ast.first[returnNode]
            if ast.kind[returnTypes] == 'cat-tuple' then
                local typeNode = ast.first[returnTypes]
                while typeNode do
                    returnIndex = returnIndex + 1
                    if returnIndex == slot.index then
                        return typeNode
                    end
                    typeNode = ast.next[typeNode]
                end
            else
                returnIndex = returnIndex + 1
                if returnIndex == slot.index then
                    return returnTypes
                end
            end
            returnNode = ast.next[returnNode]
        end
        return nil
    end
    local signature = functionNode and graph.signatures[functionNode]
    local group = signature and ast.annotationGroups[signature]
    local annotation = signature
    local returnIndex = 0
    while group and annotation
    and ast.annotationGroups[annotation] == group do
        if ast.kind[annotation] == 'cat-return' then
            local entry = ast.first[annotation]
            while ast.kind[entry] == 'cat-return-entry' do
                if not ast.data[entry] then
                    returnIndex = returnIndex + 1
                    if returnIndex == slot.index then
                        local typeNode = ast.first[entry]
                        if ast.kind[typeNode] == 'cat-entry-name' then
                            typeNode = ast.next[typeNode]
                        end
                        return typeNode
                    end
                end
                entry = ast.next[entry]
            end
        end
        annotation = ast.next[annotation]
    end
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

---查询定义位置。
---@async
---@param uri Uri
---@param offset integer # 从零开始的字节偏移
---@return Location[]
function ls.feature.definition(uri, offset)
    local snapshot, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not snapshot or not document or not scope then
        return {}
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
    }
    local results = providers.runner(param)
    return ls.feature.helper.organizeResultsByRange(results)
end

---@param callback fun(param: Feature.Definition.Param, action: Feature.ProviderActions<Location>)
---@param priority integer?
---@return fun() disposable
function ls.feature.provider.definition(callback, priority)
    providers.queue:insert(callback, priority)
    return function ()
        providers.queue:remove(callback)
    end
end

--- 内置词法定义跳转。
ls.feature.provider.definition(function (param, action)
    local nodeId = param.document:findSnapshotNode(param.offset, 'read')
    if not nodeId then
        nodeId = param.document:findSnapshotNode(param.offset, 'name')
    end
    if not nodeId then
        nodeId = param.document:findSnapshotNode(param.offset, 'field')
    end
    if not nodeId then
        nodeId = param.document:findSnapshotNode(param.offset, 'safe-field')
    end
    if not nodeId then
        nodeId = param.document:findSnapshotNode(param.offset, 'method')
    end
    if not nodeId then
        nodeId = param.document:findSnapshotNode(param.offset, 'safe-method')
    end
    if not nodeId then
        nodeId = param.document:findSnapshotNode(param.offset, 'label-name')
    end
    if not nodeId then
        nodeId = param.document:findSnapshotNode(param.offset, 'cat-name')
    end
    if not nodeId then
        nodeId = param.document:findSnapshotNode(param.offset, 'cat-see-name')
    end
    if not nodeId then
        nodeId = param.document:findSnapshotNode(param.offset, 'param')
    end
    if not nodeId then
        nodeId = param.document:findSnapshotNode(param.offset, 'vararg-param')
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
    if not nodeId then
        return
    end
    local kind = param.snapshot.kind[nodeId]
    if kind == 'vararg-param' then
        local graph = param.vm:getGraph(param.uri)
        local functionNode = graph?.varargParameters[nodeId]
        local typeNode = functionNode and graph?.varargTypeSources[functionNode]
        for _, location in ipairs(functionTypeDefinitions(param, typeNode, nodeId)) do
            action.push(location)
        end
        return
    end
    if kind == 'cat-name' or kind == 'cat-see-name'
    or kind == 'class' or kind == 'cat-entry-name' then
        local name = param.snapshot.data[nodeId]
        local definitions = typeDefinitions(param, name, nodeId)
        for _, location in ipairs(definitions) do
            action.push(location)
        end
        if kind == 'cat-see-name' and #definitions == 0 then
            local root, path = seeFieldPath(name)
            if root and path then
                local fields = param.vm:getSharedEnvironmentFieldDefinitions(param.uri, nodeId, root, path)
                for uri, locations in pairs(fields or {}) do
                    local ast = assert(param.vm.files[uri], 'definition target snapshot missing')
                    for _, location in ipairs(locations) do
                        local start, finish = definitionRange(ast, location)
                        action.push {
                            uri = uri,
                            range = { start, finish },
                            originRange = { guide.getRange(param.snapshot, nodeId) },
                        }
                    end
                end
            end
        end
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
                             or callReturnType(param, nodeId)
        for _, location in ipairs(functionTypeDefinitions(param, declaredType, nodeId)) do
            action.push(location)
        end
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
        return
    end
    if target then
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
