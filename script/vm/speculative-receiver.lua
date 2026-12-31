local classField = require 'vm.class-field'

local M = {}

---@class VM.Graph
---@field chainedMethods? table<integer, string>

---@async
---@param vm VM
---@param signature VM.Signature
---@param index integer
---@return boolean
local function genericResult(vm, signature, index)
    local entry = signature.returns[index]
    if not entry then return false end
    if entry.generic or entry.genericPack then return true end
    if not entry.expression or not signature.uri then return false end
    local ast = vm.files[signature.uri]
    if not ast then return false end
    for name in pairs(signature.generics) do
        if ls.vm.signatureUsesGeneric(ast, entry.expression, name) then return true end
    end
    return false
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param expression integer
---@return integer?
local function guardedCall(ast, graph, expression)
    if ast.kind[expression] ~= 'binary' or ast.data[expression] ~= 'and' then return nil end
    local guard = ast.first[expression]
    local call = ast.next[guard]
    if ast.kind[guard] ~= 'read' or ast.kind[call] ~= 'call' then return nil end
    local callee = ast.first[call]
    local owner = ast.first[callee]
    if ast.kind[callee] ~= 'method' or ast.kind[owner] ~= 'read' then return nil end
    local binding = graph.definitions[guard]
    if binding and graph.definitions[owner] == binding then return call end
end

--- 检查局部变量对应的调用返回槽是否依赖泛型。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param declaration integer
---@return boolean
---@return VM.Value? callee
---@return integer? firstCall
function M.localCallResult(vm, uri, graph, declaration)
    local slot = graph.declaredReturnSlots[declaration]
    local expression = slot?.call or graph.declaredInitializers[declaration]
    if not expression then return false end
    local ast = assert(vm.files[uri])
    while ast.kind[expression] == 'paren' do expression = ast.first[expression] end
    if not ls.vm.isCall(ast.kind[expression]) then
        return false, nil, guardedCall(ast, graph, expression)
    end
    local callee = vm:evaluate(uri, ast.first[expression])
    local index = slot?.index or 1
    if ls.vm.isSignature(callee) then
        return genericResult(vm, callee, index), callee, index == 1 and expression or nil
    end
    if ls.vm.isOverloadSet(callee) then
        for _, signature in ipairs(callee.signatures) do
            if genericResult(vm, signature, index) then return true end
        end
    end
    return false
end

--- 在宽泛类型或仅附带空值与假值的联合中定位可推测的成员。
---@param value? VM.Value
---@return integer?
function M.slot(value)
    local members = ls.vm.asUnion(value)
    if not members then
        local broad = ls.vm.asType(value)
        if broad?.type == 'any' or broad?.truthyOrigin == 'any' then return 0 end
        return nil
    end
    if members.n > 3 then return nil end
    local replace
    for i, member in members:each() do
        if ls.vm.asType(member)?.type == 'any' then
            replace = i
        elseif not ls.vm.isNilMember(member) and ls.vm.speculativeBase(member) ~= false then
            return nil
        end
    end
    return replace
end

--- 仅替换宽泛成员，保留其他分支及其推测标记。
---@param value? VM.Value
---@param replace integer
---@param inferred VM.Value
---@return VM.Value?
function M.replace(value, replace, inferred)
    if replace == 0 then return inferred end
    local result = ls.vm.createUnion()
    for i, member in assert(ls.vm.asUnion(value)):each() do
        result:add(i == replace and inferred or member)
    end
    return result:result()
end

--- 根据紧随调用的普通冒号方法推测本次调用的首个返回值。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param signature VM.Signature
---@param results VM.ValuePack
---@return VM.ValuePack
function M.chained(context, uri, ast, node, signature, results)
    if results.n == 0 or results.variadic or results.alternatives then return results end
    local slot = M.slot(results[1])
    if not slot then return results end
    local vm = context.vm
    local graph = assert(vm:getBindings(uri))
    if not graph.uniqueCalls then ls.vm.indexCallUses(ast, graph) end
    local method = graph.chainedMethods?[node]
    if not method or genericResult(vm, signature, 1) then return results end
    local recursion = context.recursionCount
    local hint, matched
    if slot == 0 and results.n == 1 then
        hint, matched = ls.vm.speculateNamedInstance(context, uri, ast, node, signature, method)
    end
    if not matched then hint = ls.vm.speculateReceiver(vm, uri, method) end
    if not hint or recursion ~= context.recursionCount then return results end
    local copy = ls.util.tableMerge({}, results)
    copy[1] = M.replace(results[1], slot, hint)
    return copy
end

---@type VM.ClassFieldOptions
local publicMembers = { hideNonPublic = true }

--- 在可空对象普通读取失败时，保留非空分支中已确定的公开成员提示。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param receiver integer
---@param base? VM.Value
---@param key string
---@return VM.Value?
function M.nullableField(context, uri, ast, receiver, base, key)
    local union = ls.vm.asUnion(base)
    if not union or union.n ~= 2 or ls.vm.getFixedFieldKey(ast, receiver) ~= key then return nil end
    local other, present, nullable, ready = ls.vm.splitNil(union)
    if not ready or not present or not nullable then return nil end
    local owner = ls.vm.asType(other)
    if not owner or not (owner.classes or owner.fields)
    or owner.prototype or owner.refinement or owner.fallback then return nil end
    local vm = context.vm
    if classField.basicTypeClasses(vm, uri, nil) then return nil end
    local recursion = context.recursionCount
    local value, complete, status
    if owner.classes then
        value, complete, status = classField.evaluateClassField(vm, owner.classes, key, false,
            owner.arguments, publicMembers, uri)
    elseif owner.fields then
        value, complete, status = ls.vm.evaluateTypeField(vm, owner, key, uri)
    end
    if not complete or status ~= 'found' or value == nil or recursion ~= context.recursionCount then return nil end
    local kind = ls.vm.asType(value)?.type
    if kind == 'any' or kind == 'unknown' or kind == 'never' then return nil end
    return ls.vm.speculate(value)
end

---@param graph VM.Graph
---@param binding? integer
---@param owner integer
---@return boolean
local function stableLocal(graph, binding, owner)
    return binding ~= nil and graph.localOwners[binding] == owner
       and not graph.reassignedLocals[binding] and not graph.capturedWrites[binding]
       and not graph.declaredTypes[binding] and not graph.castTargets[binding]
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param iterator integer
---@param owner integer
---@return integer?
local function iteratorInput(context, uri, ast, graph, iterator, owner)
    if ast.kind[iterator] ~= 'call' or ast.kind[ast.next[iterator]] ~= 'block' then return nil end
    local callee = ast.first[iterator]
    if ast.kind[callee] ~= 'read' and ast.kind[callee] ~= 'field' then return nil end
    local source = ast.next[callee]
    if not source or ast.next[source] then return nil end
    local factory, ready = ls.vm.evaluateNode(context, uri, callee)
    if not ready or not ls.vm.isSignature(factory) or ls.vm.isSpeculative(factory)
    or not factory.parameters[1] or factory.returnsInferred or factory.canInferReturns
    or factory.returnAlternatives or factory.parameterAlternatives or factory.forwarding then return nil end
    for i = 2, #factory.parameters do
        if not factory.parameters[i].optional then return nil end
    end
    local step = ls.vm.declaredReturnAt(context.vm, factory, 1)
    if not ls.vm.isSignature(step) or step.returnAlternatives or step.returnCases then return nil end
    local key = ls.vm.returnEntries(step)[1]
    if not key or key.variadic or key.spread then return nil end
    local value = ls.vm.declaredReturnAt(context.vm, step, 1)
    if ls.vm.asType(value)?.type ~= 'any' then return nil end
    if ast.kind[source] == 'read' then
        local binding = graph.definitions[source]
        if not stableLocal(graph, binding, owner) then return nil end
        local initializer = graph.declaredInitializers[binding]
        if not initializer then return nil end
        source = initializer
    end
    if ast.kind[source] == 'binary' and ast.data[source] == 'and' then
        local guard = ast.first[source]
        local field = ast.next[guard]
        if ast.kind[guard] ~= 'read' or ast.kind[field] ~= 'field'
        or graph.definitions[guard] ~= graph.definitions[ast.first[field]] then return nil end
        source = field
    end
    return source
end

--- 下标来自宽泛对象的未定字段时，按明确声明的容器提示可能存在的元素。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param base? VM.Value
---@return VM.Value?
function M.indexedElement(context, uri, ast, node, base)
    local container = ls.vm.asType(base)
    if not container?.declaredContainer or container.fields or container.indexers
    or container.classes or container.fallback or ls.vm.hasSafeChain(ast, ast.first[node]) then return nil end
    local key = ast.next[ast.first[node]]
    local graph = assert(context.vm:getBindings(uri))
    if ast.kind[key] == 'read' then
        local binding = graph.definitions[key]
        local owner = graph.fieldReadScopes[node] or ast.root
        if not binding or not stableLocal(graph, binding, owner) then return nil end
        local loop = graph.loopVariables[binding]
        if loop then
            if loop.index ~= 1 or not loop.iterator then return nil end
            key = iteratorInput(context, uri, ast, graph, loop.iterator, owner)
        else
            key = graph.declaredInitializers[binding]
        end
    end
    if ast.kind[key] ~= 'field' then return nil end
    local object = ast.first[key]
    local field = ls.vm.getFixedFieldKey(ast, object)
    if ast.kind[object] ~= 'read' or not graph.definitions[object]
    or type(field) ~= 'string' or field == '' then return nil end
    local receiver, ready = ls.vm.evaluateNode(context, uri, object)
    if not ready or M.slot(receiver) ~= 0 then return nil end
    local element
    if container.array then
        element = container.array[1]
    elseif container.indexer then
        element = container.indexer[2]
    end
    local kind = ls.vm.asType(element)?.type
    if element == nil or kind == 'any' or kind == 'unknown' or kind == 'never' then return nil end
    local values = ls.vm.createUnion()
    values:add(ls.vm.speculate(element))
    values:add(ls.vm.speculate(nil))
    return values:result()
end

return M
