local fieldKey = require 'vm.field-key'

local basicTypeClasses = require 'vm.class-field'.basicTypeClasses
local classInitializer = require 'vm.class-initializer'
local classCall = require 'vm.generic-class-call'

---@class VM
local M = Class 'VM'

--- 检查共享全局接收者是否来自确定的类表声明。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver? integer
---@return VM.TypeDeclaration[]?
local function globalReceiverClasses(context, uri, ast, receiver)
    if not receiver then
        return nil
    end
    local vm = context.vm
    local kind = ast.kind[receiver]
    if kind == 'read' then
        local graph = vm:getBindings(uri)
        if graph?.definitions?[receiver] or graph?.environments?[receiver] ~= true then
            return nil
        end
    elseif kind == 'field' or kind == 'index' then
        local environment = ast.first[receiver]
        if not environment then
            return nil
        end
        local value, complete = ls.vm.evaluateNode(context, uri, environment)
        if not complete or value ~= vm.environment then
            return nil
        end
    else
        return nil
    end
    local source, node, origin = vm:getClassTypeDeclaration(uri, receiver)
    if not source or not node then
        return nil
    end
    local graph = vm:getBindings(source)
    if origin and graph?.localOwners[origin] then
        return vm:getBoundClasses(uri, source, node)
    end
    local certain
    for binding, classNode in pairs(graph?.classTypes or {}) do
        local write = graph?.globalWrites?[binding]
        if classNode == node and write then
            if write.conditional then
                return nil
            end
            certain = true
        end
    end
    if not certain then
        return nil
    end
    return vm:getBoundClasses(uri, source, node)
end

--- 核对局部绑定和原表身份，区分稳定类表与别名。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver? integer
---@param base? VM.Value
---@return VM.TypeDeclaration?
---@return boolean? stable
---@return integer? origin
local function localReceiverClass(context, uri, ast, receiver, base)
    if not receiver or type(base) ~= 'table' then
        return nil
    end
    local graph = context.vm:getBindings(uri)
    if not graph then
        return nil
    end
    local binding = ast.kind[receiver] == 'read' and graph.definitions[receiver]
    local source = context.vm.tableSources[base]
    if binding then
        local class = graph.classTypes[binding]
        local initializer = graph.declaredInitializers[binding]
        if class and (ast.kind[initializer] == 'table' or source?.uri == uri) then
            local original, complete = ls.vm.evaluateLocalSource(context, uri, graph, binding)
            if complete and rawequal(base, original) then
                return { uri = uri, node = class, filename = uri:match('[^/\\]+$') or uri },
                       not graph.reassignedLocals[binding], binding
            end
        end
    end
    if not source or source.uri ~= uri then
        return nil
    end
    local origin = graph.tableClassBindings[source.node]
    if origin and (origin ~= binding or source.partialFields) then
        local classNode = graph.classTypes[origin]
        return { uri = uri, node = classNode, filename = uri:match('[^/\\]+$') or uri }, false, origin
    end
end

--- 对同名全局变量的多个直接赋值，只有各处声明一致才有共同的展示类型。
---@async
---@param vm VM
---@param uri Uri
---@param nodeId integer
---@return VM.Value?
---@return boolean
local function commonGlobalType(vm, uri, nodeId)
    local graph = assert(vm:getBindings(uri))
    local ast = assert(vm.files[uri])
    if not ls.vm.sharedGlobalName(graph, ast, nodeId) then
        return nil, false
    end
    local common
    for source, targets in pairs(vm:getDefinitions(uri, nodeId) or {}) do
        local sourceGraph = assert(vm:getBindings(source))
        for _, target in ipairs(targets) do
            local value, resolved = vm:evaluateDeclaration(source, target)
            if not sourceGraph.declaredTypes[target] then
                -- 模块表可能还有后续字段写入。只沿各入口共同导出的类提供导航。
                value = ls.vm.typeDefinitionValue(value)
                if not ls.vm.asType(value)?.classes then
                    return nil, false
                end
            end
            if not resolved or not ls.vm.asType(value) or common and not ls.vm.sameTypeMember(common, value) then
                return nil, false
            end
            common = value
        end
    end
    return common, common ~= nil
end

--- 从尚未求出的局部工厂结果恢复未重绑的类声明。
---@async
---@param vm VM
---@param uri Uri
---@param receiver? integer
---@param base? VM.Value
---@param complete? boolean
---@return VM.TypeDeclaration[]?
local function unresolvedLocalClasses(vm, uri, receiver, base, complete)
    if complete and ls.vm.asType(base)?.type ~= 'any' then return nil end
    local ast = vm.files[uri]
    if not ast or not receiver or ast.kind[receiver] ~= 'read' then return nil end
    local graph = vm:getBindings(uri)
    if not graph then return nil end
    local binding = graph.definitions[receiver]
    if not binding then return nil end
    local class = graph.classTypes[binding]
    if not class or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
    or graph.castTargets[binding] or ast.kind[graph.declaredInitializers[binding]] ~= 'call' then
        return nil
    end
    return vm:getBoundClasses(uri, uri, class)
end

--- 只对没有本地写入和环境重绑的外部全局类表跳过读点流分析。
--- 声明和扩展字段仍通过共享环境查询，保留跨文件的写入顺序和签名。
---@param vm VM
---@param uri Uri
---@param receiverId integer
---@return string?
local function externalClassReceiver(vm, uri, receiverId)
    local ast = vm.files[uri]
    if not ast or ast.kind[receiverId] ~= 'read' then
        return nil
    end
    local graph = assert(vm:getBindings(uri))
    local name = ls.vm.sharedGlobalName(graph, ast, receiverId)
    if not name or graph.flowReady or graph.environmentBindings[receiverId]
    or next(graph.implicitEnvironmentWrites) then
        return nil
    end
    local declarations = vm:getDeclarations('global:' .. name)
    if not declarations then
        return nil
    end
    local source, targets = next(declarations)
    if not source or source == uri or next(declarations, source) or not targets or #targets ~= 1 then
        return nil
    end
    local binding = assert(vm:getBindings(source))
    local target = targets[1]
    if not classInitializer.globalTableClass(vm.files[source], binding, target) then
        return nil
    end
    for _, entry in ipairs(graph.fieldWrites or {}) do
        local node = entry.target
        local receiver = ast.first[node]
        if receiver and ast.data[ast.next[receiver]] == name then
            return nil
        end
        -- 动态下标也可能写入当前接收者，只检查根名，不要求整条路径静态可解。
        while ast.kind[node] == 'field' or ast.kind[node] == 'index' or ast.kind[node] == 'method'
        or ast.kind[node] == 'paren' do
            node = ast.first[node]
        end
        if ast.kind[node] == 'read' and ast.data[node] == name then
            return nil
        end
    end
    return name
end

--- 新输入的裸名还没有读点，只能使用不依赖读点位置的绑定。
---@param uri Uri
---@param offset integer
---@param name string
---@return integer?
function M:getStableCompletionReceiver(uri, offset, name)
    local locals = self:getVisibleLocals(uri, offset)
    local declaration = locals[name]
    if declaration then
        local graph = self:getBindings(uri)
        if graph and graph.classTypes[declaration] and not graph.reassignedLocals[declaration]
        and not graph.capturedWrites[declaration] and not graph.castTargets[declaration] then
            return declaration
        end
        return nil
    end
    if locals._ENV then
        return nil
    end
    -- 只有外部唯一类表且文件内没有相关写入时，所有共享环境引用才等价。
    -- 此时 evaluateCompletionReceiver 直接查全局字段，不使用其他读点的流事实。
    local references = self:getDeclarations('name-use:' .. name)
    for _, node in ipairs(references?[uri] or {}) do
        if externalClassReceiver(self, uri, node) == name then
            return node
        end
    end
    return nil
end

--- 从声明、唯一外部类表或当前读点取得补全的基础接收者。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param receiverId integer
---@return VM.Value?
---@return boolean
local function evaluateCompletionReceiver(context, uri, receiverId)
    if context.vm.files[uri]?.kind[receiverId] == 'name' then
        return ls.vm.evaluateDeclaration(context, uri, receiverId)
    end
    local name = externalClassReceiver(context.vm, uri, receiverId)
    if name then
        return ls.vm.evaluateEnvironmentField(context, uri, receiverId, name)
    end
    return ls.vm.evaluateFieldReceiver(context, uri, receiverId)
end

--- 取补全可见的声明类，并在使用方重新绑定跨文件类名。
---@async
---@param vm VM
---@param uri Uri
---@param receiverId integer
---@param receiver? VM.Value
---@return VM.Value?
local function completionClass(vm, uri, receiverId, receiver)
    local source, node = vm:getClassTypeDeclaration(uri, receiverId)
    if not node then source, node = classCall.owner(vm, receiver) end
    local name = source and node and vm.files[source]?.data[node]
    if source and node and type(name) == 'string' then
        local value, complete = ls.vm.evaluateNamedType(vm, source, name)
        local instance = ls.vm.asType(value)
        if complete and instance?.classes and source ~= uri then
            instance.classes = vm:getBoundClasses(uri, source, node)
        end
        if complete then
            return value
        end
    end
    return nil
end

--- 根据查询用途取得接收者，只有编辑器查询可以用静态来源补足未完成的值。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer # 补全传接收者，其他查询传字段或环境读取节点。
---@param mode 'read'|'definition'|'navigation'|'environment'|'completion'
---@return VM.Value? value
---@return boolean complete
---@return string? key
---@return boolean? projected
local function resolve(context, uri, ast, node, mode)
    local vm = context.vm
    local receiver = mode == 'completion' and node or ast.first[node]
    if mode == 'read' then
        local key = fieldKey.sharedReceiverKey(vm, uri, ast, receiver)
        local restore <close> = fieldKey.requestMember(context, uri, ast, node)
        local value, complete = ls.vm.evaluateFieldReceiver(context, uri, receiver, key)
        return value, complete, key, restore and context.fieldProjection?.receivers ~= nil
    end

    local value, complete
    if mode == 'completion' then
        value, complete = evaluateCompletionReceiver(context, uri, node)
        -- 共享表的其他字段可能无法求值。仅为补全沿导航路径查找当前字段的唯一静态来源。
        if not complete then
            if ast.kind[node] == 'field' then
                value, complete = vm:evaluateForNavigation(uri, node)
            elseif ast.kind[node] == 'read' then
                value, complete = commonGlobalType(vm, uri, node)
            end
        end
    elseif mode == 'environment' then
        value, complete = ls.vm.evaluateReadEnvironment(context, uri, node)
    elseif mode == 'navigation' and receiver then
        value, complete = vm:evaluateForNavigation(uri, receiver)
    else
        value, complete = ls.vm.evaluateFieldReceiver(context, uri, receiver)
    end
    if not complete and receiver and (mode == 'environment' or mode == 'navigation') then
        value, complete = ls.vm.partialTable(context, uri, ast, receiver)
    end
    if complete then value = ls.vm.declaredTableLiteral(context, uri, ast, receiver, value) or value end
    return value, complete
end

--- 优先采用值自身的类声明，缺省时查询基础类型扩展。
---@async
---@param vm VM
---@param uri? Uri
---@param value? VM.Value
---@return VM.TypeDeclaration[]?
local function classes(vm, uri, value)
    return ls.vm.asType(value)?.classes or basicTypeClasses(vm, uri, value)
end

--- 提取上一次函数返回的表及其返回点。
---@param vm VM
---@param base table
---@return Uri? origin
---@return integer[]? returns
---@return table? literal
local function previousReturn(vm, base)
    local source = vm.tableSources[base]
    return source?.instance?.uri, source?.returns, source?.returnedBase
end

--- 查找跨作用域返回的原表，屏蔽构造函数内部的自身返回点。
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param base table
---@return Uri? origin
---@return integer[]? returns
---@return table? literal
local function returnedTablePoints(context, uri, ast, nodeId, base)
    local source = context.vm.tableSources[base]
    local returns = source?.returns
    local instance = source?.instance
    if not instance or not returns then return nil end
    if instance.uri == uri and returns[1] then
        local graph = assert(context.vm:getBindings(uri))
        local origin = instance.owner
        local scope = graph.fieldReadScopes[nodeId] or graph.localOwners[nodeId] or ast.root
        while scope do
            if scope == origin then
                return nil
            end
            scope = graph.fieldScopeParents[scope]
        end
    end
    return instance.uri, returns, source?.returnedBase
end

return {
    resolve                = resolve,
    classes                = classes,
    globalClasses          = globalReceiverClasses,
    localClass             = localReceiverClass,
    completionValue        = evaluateCompletionReceiver,
    completionClass        = completionClass,
    commonGlobalType       = commonGlobalType,
    unresolvedLocalClasses = unresolvedLocalClasses,
    previousReturn         = previousReturn,
    returnedTablePoints    = returnedTablePoints,
}
