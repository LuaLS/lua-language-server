local guide = require 'parser.guide'

---@class Feature.Implementation.Param
---@field uri Uri
---@field offset integer
---@field scope Scope
---@field vm VM
---@field snapshot LuaParser.Ast
---@field document Document
---@field sources integer[] # 覆盖位置的快照节点，内层在前

---@type Feature.Provider<Feature.Implementation.Param>
local providers = ls.feature.helper.providers()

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

local symbolKinds = { 'read', 'name', 'param', 'vararg-param', 'field', 'safe-field', 'method', 'safe-method', 'table-name' }

--- 查找光标处最内层的符号节点。
---@param param Feature.Implementation.Param
---@return integer?
local function findSymbolNode(param)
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

--- 内置实现位置：变量的声明与写入、同接收者字段/方法的写入。
ls.feature.provider.implementation(function (param, action)
    local nodeId = findSymbolNode(param)
    if not nodeId then
        return
    end
    local ast = param.snapshot
    local kind = ast.kind[nodeId]
    local graph = param.vm:getGraph(param.uri)
    local originStart, originFinish = guide.getRange(ast, nodeId)
    local originRange = { originStart, originFinish }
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

    ---@param key VM.Value
    ---@param receiverDeclaration? integer
    ---@param receiverName? string
    local function collectFields(key, receiverDeclaration, receiverName)
        for node, nodeKind in ipairs(ast.kind) do
            if fieldKinds[nodeKind] then
                local otherReceiver = ast.first[node]
                local otherName = otherReceiver and ast.next[otherReceiver]
                if otherName and ast.data[otherName] == key then
                    local sameReceiver
                    if receiverDeclaration then
                        sameReceiver = graph?.definitions?[otherReceiver] == receiverDeclaration
                        if  not sameReceiver
                        and ast.kind[otherReceiver] == 'read'
                        and not graph?.definitions?[otherReceiver]
                        then
                            local tableNode = enclosingTable(ast, guide.getRange(ast, node))
                            sameReceiver = tableNode ~= nil and tableOwner(ast, tableNode) == receiverDeclaration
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
                    if tableNode and tableOwner(ast, tableNode) == receiverDeclaration then
                        local start = guide.getRange(ast, node)
                        push(start, start + #key)
                        local value = ast.first[node]
                        if value and ast.kind[value] == 'function' then
                            push(guide.getRange(ast, value))
                        end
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
        local receiverDeclaration = graph?.definitions?[receiver]
        local receiverName = receiver and ast.kind[receiver] == 'read' and ast.data[receiver] or nil
        collectFields(key, receiverDeclaration, receiverName)
        return
    end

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
