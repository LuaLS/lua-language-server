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

---@type Feature.Provider<Feature.References.Param>
local providers = ls.feature.helper.providers()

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

--- 内置词法引用：局部、形参、全局与同接收者的字段/方法。
ls.feature.provider.references(function (param, action)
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
    if not nodeId then
        return
    end
    local kind = ast.kind[nodeId]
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
        return
    end

    local targets = writeTargets(ast)

    ---@param start integer
    ---@param finish integer
    local function push(start, finish)
        action.push {
            uri = param.uri,
            range = { start, finish },
            originRange = originRange,
        }
    end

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
                for _, key in ipairs(nextPath or {}) do combined[#combined+1] = key end
                for _, key in ipairs(path or {}) do combined[#combined+1] = key end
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
                    local fields = param.vm:getSharedEnvironmentFieldDefinitions(param.uri, nodeId, sharedName, path or {})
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
                                            for _, target in ipairs(param.vm:getDeclarations('global:' .. targetSharedName) and param.vm:getDeclarations('global:' .. targetSharedName)[source] or {}) do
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
                                                originRange = { originStart, originFinish },
                                            }
                                        end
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

    if kind == 'function' then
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
        return
    end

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
