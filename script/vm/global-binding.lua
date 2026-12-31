local guide = require 'parser.guide'
local snapshots = require 'parser.shared-snapshot'
local classInitializer = require 'vm.class-initializer'
local globalPreference = require 'vm.global-preference'
local globalSource = require 'vm.global-source'

local VM = Class 'VM'
local M = {}

---@param ast LuaParser.Ast
---@param name string
---@return boolean
local function needsGlobalBinding(ast, name)
    if name == 'self' or name == '_ENV' or #ast.errors > 0 then return true end
    for node, value in pairs(ast.data) do
        if value == '_ENV' or value == name and ast.kind[node] ~= 'read' then return true end
    end
    return false
end

--- 按文件访问共享全局名。快照只在本次回调内有效，输入或语义变化时终止扫描。
---@param name string
---@param includeDeclaration boolean
---@async
---@param visit async fun(uri: Uri, ast: LuaParser.Ast, nodes: integer[]): boolean?
---@return boolean complete
function VM:visitSharedGlobalReferences(name, includeDeclaration, visit)
    local revision, generation = self.inputRevision, self.generation
    ---@async
    local function emit(uri, ast, nodes)
        return visit(uri, ast, nodes) ~= false
           and revision == self.inputRevision and generation == self.generation
    end
    if includeDeclaration then
        for uri, nodes in pairs(ls.vm.signatureGlobals(self, name, '') or {}) do
            if not emit(uri, assert(self.files[uri]), nodes) then return false end
        end
    end
    local writes = self:getDeclarations('global:' .. name)
    for uri, candidates in pairs(self:getDeclarations('name-use:' .. name) or {}) do
        local ast = assert(self.files[uri])
        if not self.graphs[uri] and not writes?[uri] then
            local view = snapshots.inspect(ast)
            if not needsGlobalBinding(view, name) then
                if not emit(uri, view, candidates) then return false end
                goto continue
            end
        end
        local graph = assert(self:getBindings(uri))
        local nodes = {}
        for _, nodeId in ipairs(candidates) do
            if  ls.vm.sharedGlobalName(graph, ast, nodeId) == name
            and (includeDeclaration or not graph.globalWrites?[nodeId]) then
                nodes[#nodes+1] = nodeId
            end
        end
        if not emit(uri, ast, nodes) then return false end
        ::continue::
    end
    return true
end

--- 查询已发布快照中绑定到共享环境的裸名称位置。
---@async
---@param name string
---@param includeDeclaration boolean
---@return VM.Declarations
function VM:getSharedGlobalReferences(name, includeDeclaration)
    local results = {}
    self:visitSharedGlobalReferences(name, includeDeclaration, function (uri, _, matches)
        if #matches > 0 then
            local nodes = results[uri] or {}
            results[uri] = table.move(matches, 1, #matches, #nodes + 1, nodes)
        end
    end)
    return results
end

---@param vm VM
---@param source Uri
---@param target integer
---@return string?
local function sharedClassName(vm, source, target)
    local graph = assert(vm:getBindings(source))
    local class = classInitializer.globalTableClass(vm.files[source], graph, target)
    if class then
        local name = vm.files[source].data[class]
        if name and not graph.localTypes?[name] then
            return name
        end
    end
end

--- 按读点选择直接绑定。相容的多处类声明只共享类型。
---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@param name string
---@param forClass? boolean
---@return Uri? source
---@return integer? target
---@return boolean? multiple
function M.direct(vm, uri, nodeId, name, forClass)
    local writes = globalSource.directWrites(vm, name)
    if not writes then
        return nil
    end
    local shared = forClass and globalPreference.get(vm, uri, name)
    if shared and shared.class then
        return shared.source, shared.target, true
    end
    local ast = assert(vm.files[uri])
    local offset = guide.getRange(ast, nodeId)
    local selectedUri, selectedTarget
    local ambiguous = false
    local multiple
    for source, candidates in pairs(writes) do
        local sourceGraph = assert(vm:getBindings(source))
        local latest, latestTarget = globalSource.latestDirect(sourceGraph, candidates, source == uri and offset or nil)
        if not latest and source == uri then
            local target = vm:getLaterGlobalWrite(uri, nodeId, name, offset)
            if target then return uri, target end
        end
        if latest then
            if source == uri then
                return source, latestTarget
            elseif selectedUri and selectedTarget and latestTarget then
                local class = forClass and sharedClassName(vm, selectedUri, selectedTarget)
                if not class or class ~= sharedClassName(vm, source, latestTarget) then
                    ambiguous = true
                else
                    multiple = true
                    if source < selectedUri then
                        selectedUri, selectedTarget = source, latestTarget
                    end
                end
            else
                selectedUri, selectedTarget = source, latestTarget
            end
        end
    end
    if not ambiguous then
        return selectedUri, selectedTarget, multiple
    end
end

--- 求隐式词法环境在指定读点的值。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateImplicitEnvironment(context, uri, nodeId)
    local vm = context.vm
    local graph = assert(vm:getNodeGraph(uri, nodeId))
    local sources = graph.implicitEnvironmentReads[nodeId]
    if sources == false then
        return nil, false
    end
    local members = ls.vm.createUnion()
    for _, source in ipairs(sources or { 0 }) do
        local value, complete
        if source == 0 then
            value, complete = vm.environment, true
        else
            local slot = graph.declaredReturnSlots[source]
            local initializer = graph.declaredInitializers[source]
            if slot then
                value, complete = ls.vm.evaluateNode(context, uri, slot.call, slot.index)
            elseif initializer then
                value, complete = ls.vm.evaluateNode(context, uri, initializer)
            else
                value, complete = nil, true
            end
        end
        if not complete then
            return nil, false
        end
        members:add(value)
    end
    return members:result(), true
end

--- 查询读取点的实际词法环境。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateReadEnvironment(context, uri, nodeId)
    local vm = context.vm
    local graph = assert(vm:getNodeGraph(uri, nodeId))
    local binding = graph.environmentBindings[nodeId]
    if not binding then
        return ls.vm.evaluateImplicitEnvironment(context, uri, nodeId)
    end
    local sources = graph.valueReads[nodeId]
    if sources == false then
        return nil, false
    end
    if sources then
        local members = ls.vm.createUnion()
        for _, source in ipairs(sources) do
            local slot = graph.declaredReturnSlots[source]
            local initializer = graph.declaredInitializers[source]
            local value, complete
            if slot then
                value, complete = ls.vm.evaluateNode(context, uri, slot.call, slot.index)
            elseif initializer then
                value, complete = ls.vm.evaluateNode(context, uri, initializer)
            else
                value, complete = nil, true
            end
            if not complete then
                return nil, false
            end
            members:add(value)
        end
        return members:result(), true
    end
    local environment = graph.environments[nodeId]
    if type(environment) == 'number' then
        return ls.vm.evaluateNode(context, uri, environment)
    end
    return nil, false
end

--- 共享环境只能沿名称或括号传递。所有可能来源都不符合时，无需计算读点可达性。
---@param graph VM.Graph
---@param ast LuaParser.Ast
---@param declaration integer
---@return boolean
function ls.vm.mayAliasEnvironment(graph, ast, declaration)
    local function possible(target)
        local node = graph.declaredInitializers[target]
        while ast.kind[node] == 'paren' do
            node = ast.first[node]
        end
        if ast.kind[node] ~= 'read' then
            return false
        end
        local source = graph.definitions[node]
        if not source or graph.reassignedLocals[source] or graph.capturedWrites[source] then
            return true
        end
        local kind = ast.kind[graph.declaredInitializers[source]]
        return kind == 'read' or kind == 'paren'
    end
    if possible(declaration) then
        return true
    end
    if graph.reassignedLocals[declaration] or graph.capturedWrites[declaration] then
        for target in pairs(graph.localWriteTargets) do
            if graph.definitions[target] == declaration and possible(target) then
                return true
            end
        end
    end
    return false
end

---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@param visited table<Uri, table<integer, true>>
---@return boolean
local function isSharedEnvironment(vm, uri, nodeId, visited)
    local ast = assert(vm.files[uri])
    local nodes = visited[uri] or {}
    if nodes[nodeId] then
        return false
    end
    visited[uri] = nodes
    nodes[nodeId] = true
    local result = false
    local kind = ast.kind[nodeId]
    if kind == 'paren' then
        local inner = ast.first[nodeId]
        result = inner ~= nil and isSharedEnvironment(vm, uri, inner, visited)
    elseif kind == 'read' then
        local graph = assert(vm:getBindings(uri))
        local declaration = graph.definitions[nodeId]
        local environment = graph.environments[nodeId]
        local name = ast.data[nodeId]
        if declaration then
            if not ls.vm.mayAliasEnvironment(graph, ast, declaration) then
                nodes[nodeId] = nil
                return false
            end
            graph = assert(vm:getNodeGraph(uri, nodeId))
            local sources = graph.valueReads[nodeId]
            if sources then
                result = #sources > 0
                for _, source in ipairs(sources) do
                    local initializer = graph.declaredInitializers[source]
                    if  graph.declaredReturnSlots[source]
                    or  type(initializer) ~= 'number'
                    or  not isSharedEnvironment(vm, uri, initializer, visited) then
                        result = false
                        break
                    end
                end
            elseif sources == nil and not graph.reassignedLocals[declaration]
            and not graph.capturedWrites[declaration] and not graph.declaredReturnSlots[declaration] then
                local initializer = graph.declaredInitializers[declaration]
                result = type(initializer) == 'number' and isSharedEnvironment(vm, uri, initializer, visited)
            end
        elseif name == '_ENV' then
            graph = assert(vm:getNodeGraph(uri, nodeId))
            local sources = graph.implicitEnvironmentReads[nodeId]
            if sources == false then
                result = false
            elseif sources then
                result = #sources > 0
                for _, source in ipairs(sources) do
                    local initializer = graph.declaredInitializers[source]
                    if source ~= 0 and (graph.declaredReturnSlots[source]
                    or type(initializer) ~= 'number'
                    or not isSharedEnvironment(vm, uri, initializer, visited)) then
                        result = false
                        break
                    end
                end
            else
                result = environment == true
                    or type(environment) == 'number' and isSharedEnvironment(vm, uri, environment, visited)
            end
        elseif environment == true then
            local source, target = M.direct(vm, uri, nodeId, name)
            if source and target then
                local write = vm:getBindings(source)?.globalWrites?[target]
                if write and not write.returnIndex and not write.conditional then
                    local initializer = write.initializer
                    result = type(initializer) == 'number'
                        and isSharedEnvironment(vm, source, initializer, visited)
                end
            end
        end
    end
    nodes[nodeId] = nil
    return result
end

--- 检查所有可达来源是否都指向共享环境。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return boolean
function M.isSharedEnvironment(vm, uri, node)
    return isSharedEnvironment(vm, uri, node, {})
end

--- 返回在当前读点已经生效的前向类初始化。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding? integer
---@param node integer
---@return integer?
function M.forwardClass(ast, graph, binding, node)
    local target = graph.forwardClassWrites?[binding]
    local initial = target and graph.declaredInitializers[target]
    if not initial then return nil end
    local _, finish = guide.getRange(ast, initial)
    if node == target or guide.getRange(ast, node) >= finish then
        return target
    end
    return nil
end

---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@param name string
---@return Uri? source
---@return integer? classNode
---@return integer? binding
local function globalClassDeclaration(vm, uri, nodeId, name)
    local source, target, multiple = M.direct(vm, uri, nodeId, name, true)
    if not source or not target then return nil end
    local graph = assert(vm:getBindings(source))
    local class, binding = classInitializer.globalTableClass(vm.files[source], graph, target)
    class = class or graph.classTypes[target]
    if class then
        local instance = not multiple and classInitializer.globalInstance(vm, source, graph, target)
        if instance and instance.type ~= vm.files[source].data[class] then return nil end
        return source, class, not multiple and (binding or target) or nil
    end
end

--- 查询读点或共享全局绑定上的类注解声明。
---@async
---@param uri Uri
---@param nodeId integer
---@return Uri? source
---@return integer? classNode
---@return integer? binding
function VM:getClassTypeDeclaration(uri, nodeId)
    local ast = self.files[uri]
    local graph = self:getBindings(uri)
    if not ast or not graph then
        return nil
    end
    local declaration = graph.definitions[nodeId] or nodeId
    declaration = M.forwardClass(ast, graph, declaration, nodeId) or declaration
    local classNode = graph.classTypes[declaration]
    if classNode then
        return uri, classNode, declaration
    end
    if graph.globalWrites?[nodeId] then
        local class, binding = classInitializer.globalTableClass(ast, graph, nodeId)
        if class then return uri, class, binding end
        return nil
    end
    if ast.kind[nodeId] == 'read' and graph.environments[nodeId] == true then
        local name = ast.data[nodeId]
        if type(name) == 'string' then
            return globalClassDeclaration(self, uri, nodeId, name)
        end
    end
    if ast.kind[nodeId] == 'field' or ast.kind[nodeId] == 'index' then
        local receiver = ast.first[nodeId]
        local key = receiver and ast.next[receiver]
        if receiver and key
        and (ast.kind[key] == 'field-name' or ast.kind[key] == 'string')
        and M.isSharedEnvironment(self, uri, receiver) then
            return globalClassDeclaration(self, uri, nodeId, ast.data[key])
        else
            local binding = classInitializer.sameFileFieldBinding(ast, graph, nodeId)
            if binding then return uri, graph.classTypes[binding], binding end
            local source, target, field = self:getGlobalFieldSource(uri, nodeId)
            if source and target and not field then
                local class = self:getBindings(source)?.classTypes[target]
                if class then
                    return source, class, target
                end
            end
        end
    end
    return nil
end

--- 查询已归入共享环境的直接字段写入。
---@async
---@param uri Uri
---@param nodeId integer
---@return VM.FieldWrite?
function VM:getSharedEnvironmentDirectWrite(uri, nodeId)
    local graph = self:getBindings(uri)
    local write = graph?.fieldWritesByNode[nodeId]
    local receiver = self.files[uri]?.first[nodeId]
    if write and receiver and M.isSharedEnvironment(self, uri, receiver) then
        return write
    end
end

--- 核对环境别名的直接赋值，查声明时允许晚写，查值时遵守读点顺序。
---@async
---@param uri Uri
---@param receiver integer
---@param node integer
---@param name string
---@param queryStatus? boolean
---@return boolean
function VM:hasEnvironmentMemberValue(uri, receiver, node, name, queryStatus)
    if not M.isSharedEnvironment(self, uri, receiver) then return false end
    local offset
    if not queryStatus then
        offset = guide.getRange(assert(self.files[uri]), node)
    end
    return globalSource.hasRoot(self, uri, offset, name)
end

--- 查询指定读取点可见的共享环境字段名。
---@async
---@param uri Uri
---@param offset integer
---@param prefix string
---@param accept fun(name: string): boolean
---@return table<string, true>
function VM:getSharedEnvironmentFieldCompletionNames(uri, offset, prefix, accept)
    local names = {}
    local namespace = 'field-write:'
    local keyPrefix = namespace .. prefix
    for key, sources in pairs(self.declarations) do
        if key:sub(1, 10) == 'write-key:' then
            local name = key:sub(11)
            if name:sub(1, #prefix) == prefix and accept(name) and ls.vm.signatureGlobals(self, name, uri, offset) then
                names[name] = true
            end
        end
        if key:sub(1, #keyPrefix) == keyPrefix then
            local name = key:sub(#namespace + 1)
            if accept(name) then
                for source, targets in pairs(sources) do
                    for _, target in ipairs(targets) do
                        local write = self:getSharedEnvironmentDirectWrite(source, target)
                        if write and (source ~= uri or write.finish <= offset) then
                            names[name] = true
                            break
                        end
                    end
                    if names[name] then
                        break
                    end
                end
            end
        end
    end
    return names
end

--- 判断全局名是否由唯一可见写入绑定到共享环境。
---@async
---@param uri Uri
---@param offset integer
---@param name string
---@return boolean
function VM:isSharedEnvironmentGlobal(uri, offset, name)
    local writes = globalSource.collectAt(self, uri, offset, name)
    local confirmed = false
    for source, targets in pairs(writes or {}) do
        local ast = assert(self.files[source])
        local graph = assert(self:getGraph(source))
        local seen = {}
        for _, target in ipairs(targets) do
            if not seen[target] then
                seen[target] = true
                ---@type VM.GlobalWrite|VM.FieldWrite|nil
                local write = graph.globalWrites?[target]
                local receiver = ast.first[target]
                if not write and receiver and ast.data[ast.next[receiver]] == name then
                    write = self:getSharedEnvironmentDirectWrite(source, target)
                end
                if write then
                    local initializer = write.initializer
                    if confirmed or write.conditional or write.returnIndex or type(initializer) ~= 'number'
                    or not M.isSharedEnvironment(self, source, initializer) then
                        return false
                    end
                    confirmed = true
                end
            end
        end
    end
    return confirmed
end

return M
