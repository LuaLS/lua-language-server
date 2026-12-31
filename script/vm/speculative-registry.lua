local archive = require 'vm.declaration-archive'
local classTable = require 'vm.class-table'
local fieldKey = require 'vm.field-key'

local M = {}

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@return integer? map
---@return integer? read
local function lookup(ast, graph, fn)
    local params = ast.first[fn]
    local key = ast.first[params]
    if ast.kind[key] ~= 'param' or ast.next[key] or graph.castTargets[key] then return nil end
    local statement = ast.first[ast.next[params]]
    if ast.kind[statement] ~= 'return' or ast.next[statement] then return nil end
    local read = ast.first[statement]
    if ast.kind[read] ~= 'field' or ast.next[read] then return nil end
    local map = ast.first[read]
    local index = ast.next[map]
    if ast.kind[map] ~= 'field' or ast.kind[index] ~= 'read' or graph.definitions[index] ~= key then return nil end
    local receiver = ast.first[map]
    if not graph.implicitMethodReads[receiver] then return nil end
    return map, read
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param write VM.FieldWrite
---@return string?
local function registrationMethod(ast, graph, write)
    local value = write.initializer
    if type(value) ~= 'number' or ast.kind[value] ~= 'read' or write.declaredType
    or write.conditional or write.loop or write.returnIndex then return nil end
    local parameter = graph.definitions[value]
    local binding = graph.parameters[parameter]
    if not binding or binding.functionNode ~= write.scope or binding.typeNode or graph.castTargets[parameter]
    or graph.capturedWrites[parameter] or graph.reassignedLocals[parameter] then return nil end
    local map = ast.first[write.target]
    local call = ast.next[map]
    if ast.kind[map] ~= 'field' or ast.kind[call] ~= 'call' then return nil end
    local method = ast.first[call]
    if ast.kind[method] ~= 'method' or ast.next[method] then return nil end
    local root = ast.first[method]
    if ast.kind[root] ~= 'read' or graph.definitions[root] ~= parameter then return nil end
    local name = ls.vm.getFixedFieldKey(ast, root)
    if type(name) == 'string' then return name end
end

---@async
---@param context VM.Evaluation
---@param source Uri
---@param node integer
---@return string?
local function registryMethod(context, source, node)
    local vm = context.vm
    local ast = assert(vm.files[source])
    local graph = assert(vm:getBindings(source))
    local map, read = lookup(ast, graph, node)
    if not map or not read then return nil end
    local receiver = ast.first[map]
    local name = ls.vm.getFixedFieldKey(ast, receiver)
    if type(name) ~= 'string' then return nil end
    local origins = archive.limited(vm.declarations[fieldKey.writeIndex(name)], 1)
    local children = archive.limited(vm.declarations['nested-write:' .. name], 1)
    local target = origins?[source]?[1]
    if not target or not children?[source] then return nil end
    local init = graph.fieldWritesByNode[target]
    if not init or init.loop or init.conditional or init.declaredType then return nil end
    local base, ready = ls.vm.evaluateNode(context, source, map)
    if not ready or type(base) ~= 'table' or vm.tableSources[base]?.node ~= init.initializer then return nil end
    local writes, _, origin = classTable.indexUpdates(context, source, read, base)
    if origin ~= source or not writes or #writes ~= 1 then return nil end
    local update = writes[1]
    if update.target ~= children[source][1] then return nil end
    local method = registrationMethod(ast, graph, update)
    if not method then return nil end
    local binding = graph.definitions[receiver]
    local setter = ast.first[ast.first[update.target]]
    local initializer = ast.first[target]
    if not binding or graph.castTargets[binding] or graph.reassignedLocals[binding]
    or graph.definitions[setter] ~= binding or graph.definitions[initializer] ~= binding then return nil end
    for root in pairs(graph.implicitMethodReads) do
        if root ~= receiver and root ~= initializer and root ~= setter and graph.definitions[root] == binding
        and ls.vm.getFixedFieldKey(ast, root) == name then return nil end
    end
    return method
end

--- 核实实例字典的登记和查找来源，返回本次查找的名称和登记方法。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param signature VM.Signature
---@return string? name
---@return string? method
---@return Uri? source
function M.match(context, uri, ast, node, signature)
    local callee = ast.first[node]
    local argument = ast.next[callee]
    if ast.kind[node] ~= 'call' or ast.kind[callee] ~= 'method' or ast.kind[argument] ~= 'string'
    or ast.next[argument] or ls.vm.hasSafeChain(ast, callee) then return nil end
    local source, fn = signature.uri, signature.node
    local vm = context.vm
    if not source or not fn or not signature.canInferReturns or next(signature.generics)
    or not ls.vm.hasImplicitReceiver(vm, signature) then return nil end
    local name = ast.data[argument]
    if type(name) ~= 'string' then return nil end
    local method = registryMethod(context, source, fn)
    if not method then return nil end
    vm:observeFile(uri, source)
    return name, method, source
end

--- 取得调用方和登记方均可见的唯一公开类。
---@async
---@param vm VM
---@param uri Uri
---@param source Uri
---@param name string
---@return VM.Type?
function M.candidate(vm, uri, source, name)
    if ls.vm.isBasicType(name) then return nil end
    local classes, isClass, pending = vm:getTypeDeclarations(uri, name)
    if pending or not isClass or #classes == 0 then return nil end
    local owner = classes[1].uri
    local declared = vm.fileDeclarations[owner]?['class:' .. name]
    if not declared or #declared ~= 1 then return nil end
    local binding
    for _, declaration in ipairs(classes) do
        if declaration.uri ~= owner then return nil end
        if not declaration.factory then
            if declaration.node ~= declared[1] then return nil end
        elseif declaration.binding then
            if binding or vm:getBindings(owner)?.classTypes[declaration.binding] ~= declared[1] then return nil end
            binding = declaration.binding
        end
    end
    if source ~= uri then
        local other, visible, unresolved = vm:getTypeDeclarations(source, name)
        if not visible or unresolved or not ls.vm.sameTypeDeclarations(classes, other) then return nil end
    end
    local value, ready = ls.vm.evaluateNamedType(vm, uri, name)
    local candidate = ls.vm.asType(value)
    if not ready or not candidate?.classes or candidate.arguments
    or not ls.vm.sameTypeDeclarations(classes, candidate.classes) then return nil end
    return candidate
end

return M
