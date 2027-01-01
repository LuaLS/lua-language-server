local guide = require 'parser.guide'
local environmentName = require 'vm.declarations'.environmentName
local valueCache = require 'vm.value-cache'

local VM = Class 'VM'
local M = {}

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

--- 只缓存直接赋给全局名的节点，成员写入仍从原始声明索引查询。
---@param vm VM
---@param name string
---@return VM.Declarations?
function M.directWrites(vm, name)
    local indexed = vm.directGlobalWrites[name]
    if indexed then return indexed end
    local candidates = vm:getDeclarations('global:' .. name)
    if not candidates then return nil end
    indexed = {}
    for source, nodes in pairs(candidates) do
        local ast = assert(vm.files[source])
        local writes
        for _, node in ipairs(nodes) do
            if ast.kind[node] == 'name' or environmentName(ast, node) == name then
                writes = writes or assert(vm:getBindings(source)).globalWrites
            end
            if writes?[node] then
                local direct = indexed[source] or {}
                direct[#direct+1] = node
                indexed[source] = direct
            end
        end
    end
    vm.directGlobalWrites[name] = indexed
    return indexed
end

--- 查询当前文件是否拥有共享名称唯一的直接赋值，排除成员写入。
---@param uri Uri
---@param name string
---@return integer?
function VM:getSoleGlobalWrite(uri, name)
    if not self:getDeclarations('global:' .. name)?[uri] then return nil end
    local writes = M.directWrites(self, name)
    if not writes then return nil end
    local targets = writes[uri]
    if targets and #targets == 1 and next(writes) == uri and not next(writes, uri) then
        return targets[1]
    end
end

--- 判断候选是否只写入当前名称下的成员。
---@param graph? VM.Graph
---@param target integer
---@param name string
---@return boolean
function M.isMember(graph, target, name)
    return graph?.globalFieldWritesByNode?[target]?.name == name
end

--- 取得已确认的写入记录，包括通过签名写入的全局名。
---@param graph? VM.Graph
---@param target integer
---@return VM.GlobalWrite|VM.FieldWrite|nil
function M.valueWrite(graph, target)
    return graph?.globalWrites?[target] or graph?.fieldWritesByNode[target] or graph?.confirmedGlobals?[target]
end

--- 选取一个文件内截至读点的最后一次直接赋值，同时区分重复赋值。
---@param graph VM.Graph
---@param nodes? integer[]
---@param offset? integer
---@param excludeMembersOf? string
---@return VM.GlobalWrite? write
---@return integer? target
---@return boolean multiple
function M.latestDirect(graph, nodes, offset, excludeMembersOf)
    local latest, target
    local multiple = false
    for _, node in ipairs(nodes or {}) do
        local write = graph.globalWrites?[node]
        if write and (not offset or write.finish <= offset)
        and (not excludeMembersOf or not M.isMember(graph, node, excludeMembersOf)) then
            if latest then multiple = true end
            if not latest or latest.finish <= write.finish then
                latest, target = write, node
            end
        end
    end
    return latest, target, multiple
end

--- 最近写入为成员时向前找根对象，也考虑经共享环境别名写入的对象。
---@async
---@param vm VM
---@param source Uri
---@param graph VM.Graph
---@param name string
---@param nodes? integer[]
---@param target? integer
---@param offset? integer
---@return VM.GlobalWrite|VM.FieldWrite|nil base
---@return integer? node
---@return boolean direct
function M.rootAt(vm, source, graph, name, nodes, target, offset)
    local base, baseNode = M.latestDirect(graph, nodes, offset, name)
    if not target then return base, baseNode, true end
    if not M.isMember(graph, target, name) then
        if graph.globalWrites?[target] then return base, baseNode, true end
        local write = graph.fieldWritesByNode[target]
        if not base or write and write.finish > base.finish then return write, target, false end
        return base, baseNode, false
    end
    local direct = true
    for _, node in ipairs(vm:getDeclarations('field-write:' .. name)?[source] or {}) do
        local write = graph.fieldWritesByNode[node]
        if write and (not offset or write.finish <= offset)
        and (not base or base.finish < write.finish)
        and vm:getSharedEnvironmentDirectWrite(source, node) then
            base, baseNode, direct = write, node, false
        end
    end
    return base, baseNode, direct
end

--- 收集读点可见的共享写入。省略位置时保留所有声明。
---@async
---@param vm VM
---@param uri Uri
---@param offset? integer
---@param name string
---@return table<Uri, integer[]>?
---@return boolean? reusable
function M.collectAt(vm, uri, offset, name)
    local candidates = vm:getDeclarations('global:' .. name) or {}
    local fields = vm:getDeclarations('field-write:' .. name) or {}
    local effects = ls.vm.signatureGlobals(vm, name, uri, offset)
    if not next(candidates) and not next(fields) and not effects then
        return nil
    end
    local writes = effects or {}
    local reusable = not effects and not candidates[uri] and not next(fields)
    for source, nodes in pairs(candidates) do
        local sourceAst = assert(vm.files[source])
        local graph = assert(vm:getBindings(source))
        if next(graph.implicitEnvironmentWrites) then
            graph = assert(vm:getGraph(source))
        end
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
                reusable = false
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
    if next(writes) then
        local members = vm:getDeclarations('global-member:' .. name)
        for source, nodes in pairs(members or {}) do
            if not writes[source] then
                local graph = assert(vm:getBindings(source))
                for _, node in ipairs(nodes) do
                    local entry = graph.globalFieldWritesByNode?[node]
                    if entry and (not offset or source ~= uri or entry.finish <= offset) then
                        writes[source] = { node }
                        break
                    end
                end
            end
        end
        reusable = reusable and not members?[uri]
    end
    return writes, reusable
end

--- 查询唯一的共享环境根赋值，忽略成员写入并保留来源文件。
---@async
---@param vm VM
---@param uri Uri
---@param name string
---@return Uri?
---@return integer?
function M.soleRoot(vm, uri, name)
    local writes = M.collectAt(vm, uri, nil, name)
    local origin, target
    for source, nodes in pairs(writes or {}) do
        local graph = assert(vm:getBindings(source))
        for _, node in ipairs(nodes) do
            if not M.isMember(graph, node, name) then
                if origin and (source ~= origin or target ~= node) then return nil end
                origin, target = source, node
            end
        end
    end
    return origin, target
end

--- 查找包含共享环境别名在内的唯一直接赋值，忽略其成员写入。
---@async
---@param uri Uri
---@param name string
---@return integer?
function VM:getSoleEnvironmentWrite(uri, name)
    local source, target = M.soleRoot(self, uri, name)
    if source == uri then return target end
    return nil
end

--- 工厂初始化只有在写入来源唯一时才能保留实例身份。
---@async
---@param vm VM
---@param uri Uri
---@param name string
---@param target integer
---@param direct boolean
---@return boolean
function M.isSoleInitializer(vm, uri, name, target, direct)
    if direct and not vm:getDeclarations('field-write:' .. name) then
        return vm:getSoleGlobalWrite(uri, name) == target
    end
    return vm:getSoleEnvironmentWrite(uri, name) == target
end

--- 检查共享名称本身是否已有可见的赋值，排除仅对成员的写入。
---@async
---@param vm VM
---@param uri Uri
---@param offset? integer
---@param name string
---@return boolean
function M.hasRoot(vm, uri, offset, name)
    local writes = M.collectAt(vm, uri, offset, name)
    for source, targets in pairs(writes or {}) do
        local graph = assert(vm:getBindings(source))
        for _, target in ipairs(targets) do
            if not M.isMember(graph, target, name) then return true end
        end
    end
    return false
end

--- 查询函数可沿用的唯一全局赋值，排除顶层读点和赋值自身。
---@async
---@param uri Uri
---@param nodeId integer
---@param name string
---@param offset integer
---@return integer?
function VM:getLaterGlobalWrite(uri, nodeId, name, offset)
    local target = self:getSoleGlobalWrite(uri, name)
    if not target then return nil end
    local ast = assert(self.files[uri])
    if guide.getRange(ast, target) <= offset then return nil end
    local graph = assert(self:getBindings(uri))
    local read = nodeId
    if ast.kind[read] == 'field' or ast.kind[read] == 'index' then
        read = ast.first[read]
        if ast.data[read] ~= '_ENV' then return nil end
    end
    local owner = graph.readOwners[read]
    if not owner or owner == ast.root or graph.environments[read] ~= true then return nil end
    if M.hasRoot(self, uri, offset, name) then return nil end
    return target
end

--- 判断全局名是否有共享环境中的声明来源，不受当前读点限制。
---@async
---@param uri Uri
---@param name string
---@return boolean
function VM:hasSharedEnvironmentDeclaration(uri, name)
    local writes = M.collectAt(self, uri, nil, name)
    return writes ~= nil and next(writes) ~= nil or ls.vm.environmentDeclaration(self, uri, name) ~= nil
end

--- 取得定义与求值共用的候选，按需补入函数可见的晚写。
---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@param name string
---@param offset? integer
---@return table<Uri, integer[]>?
---@return boolean? reusable
function M.visibleWrites(vm, uri, nodeId, name, offset)
    if not offset then
        local ast = vm.files[uri]
        if not ast then
            return nil
        end
        offset = guide.getRange(ast, nodeId)
    end
    local writes, reusable = M.collectAt(vm, uri, offset, name)
    if writes and not reusable and not writes[uri] then
        local target = vm:getLaterGlobalWrite(uri, nodeId, name, offset)
        if target then writes[uri] = { target } end
    end
    return writes, reusable
end

--- 查询各文件在读取点可见的最近共享环境写入。结果只读，可能在同一代内共享。
---@async
---@param uri Uri
---@param nodeId integer
---@param name string
---@param offset? integer
---@return table<Uri, integer>?
function VM:getSharedEnvironmentWrites(uri, nodeId, name, offset)
    -- 仅静态写入可跨文件复用。来源文件自身还要按读点过滤后续写入。
    local store = valueCache.current(self)
    local cached = store.latestGlobalWrites[name]
    if cached and (offset or self.files[uri]) and not self:getDeclarations('global:' .. name)?[uri]
    and not self:getDeclarations('global-member:' .. name)?[uri] then
        return cached
    end
    local candidates, reusable = M.visibleWrites(self, uri, nodeId, name, offset)
    if not candidates then
        return nil
    end
    local writes = {}
    for source, targets in pairs(candidates) do
        local graph = self:getBindings(source)
        local lastFinish = -1
        for _, target in ipairs(targets) do
            local write = M.valueWrite(graph, target)
            local fieldWrite = graph?.globalFieldWritesByNode?[target]
            local finish = write and write.finish or fieldWrite and fieldWrite.finish
            if finish and finish >= lastFinish then
                writes[source] = target
                lastFinish = finish
            end
        end
    end
    if reusable then
        store.latestGlobalWrites[name] = writes
    end
    return writes
end

return M
