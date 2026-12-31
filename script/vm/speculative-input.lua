local generic = require 'vm.generic'

local M = {}

---@async
---@param vm VM
---@param owner VM.Type
---@param name string
---@return VM.Declarations?
local function parentWrites(vm, owner, name)
    if not owner.classes or owner.arguments then return nil end
    local result
    for _, declaration in ipairs(owner.classes) do
        local ast, base, source = generic.classBody(vm, declaration)
        while base and ast.kind[base] ~= 'cat-tail' do
            if ast.kind[base] ~= 'cat-name' then return nil end
            local value, ready = ls.vm.evaluateClassBase(vm, declaration, source, base)
            local parent = ls.vm.asType(value)
            if not ready or not parent?.classes or parent.arguments then return nil end
            for _, class in ipairs(parent.classes) do
                local writes = vm:getClassFieldWrites(class, name)
                if writes then result = ls.vm.mergeFieldSources(result, writes) end
            end
            base = ast.next[base]
        end
    end
    return result
end

---@async
---@param vm VM
---@param owner VM.Type
---@param name string
---@return VM.Signature?
local function inheritedMethod(vm, owner, name)
    local writes = parentWrites(vm, owner, name)
    if not writes then return nil end
    local uri, nodes = next(writes)
    if not uri or not nodes or nodes[2] or next(writes, uri) then return nil end
    local graph = assert(vm:getBindings(uri))
    local write = graph.fieldWritesByNode[nodes[1]]
    if not write or write.scope ~= vm.files[uri]?.root or write.conditional or write.loop
    or write.declaredType or write.methodVisibility ~= 'public' and write.methodVisibility ~= 'protected'
    or type(write.initializer) ~= 'number' then return nil end
    local value, ready = ls.vm.evaluateFunction(vm, uri, assert(vm.files[uri]), graph, write.initializer)
    if not ready or not ls.vm.isSignature(value) or ls.vm.isSpeculative(value)
    or value.variadic or value.parameterAlternatives or next(value.generics) then return nil end
    return value
end

---@param ast LuaParser.Ast
---@param fn integer
---@param index integer
---@param signature VM.Signature
---@return integer?
local function matchingParameter(ast, fn, index, signature)
    local node = ast.first[ast.first[fn]]
    local binding
    for position, entry in ipairs(signature.parameters) do
        if ast.kind[node] ~= 'param' or entry.variadic or entry.spread then return nil end
        if position == index then
            if entry.name == '_' or entry.name ~= ast.data[node] then return nil end
            binding = node
        end
        node = ast.next[node]
    end
    if node then return nil end
    return binding
end

---@async
---@param vm VM
---@param uri Uri
---@param source Uri
---@param value? VM.Value
---@param optional? boolean
---@param methods? VM.ReceiverMethods
---@return VM.Value?
local function inputHint(vm, uri, source, value, optional, methods)
    local base, present, nullable, ready = ls.vm.splitNil(value)
    if not ready or not present or ls.vm.isSpeculative(base) then return nil end
    local actual = ls.vm.asType(base)
    if not actual then return nil end
    local hint
    if not methods and (actual.type == 'string' or actual.type == 'boolean'
    or actual.type == 'integer' or actual.type == 'number' or actual.type == 'table') then
        hint = ls.vm.speculate(actual)
    else
        hint = ls.vm.argumentClassHint(vm, uri, source, actual, methods)
    end
    if not hint or not (optional or nullable) then return hint end
    local union = ls.vm.createUnion()
    union:add(hint)
    union:add(ls.vm.speculate(nil))
    return union:result()
end

--- 从唯一父类同形方法的显式参数为重写方法提供编辑提示。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@param index integer
---@param owner VM.Type
---@param methods? VM.ReceiverMethods
---@return VM.Value?
function M.override(vm, uri, ast, graph, fn, index, owner, methods)
    local name = ast.data[ast.next[graph.methodOwners[fn]]]
    if type(name) ~= 'string' then return nil end
    local signature = inheritedMethod(vm, owner, name)
    if not signature or not signature.uri or not signature.node
    or signature.uri == uri and signature.node == fn
    or ls.vm.hasImplicitReceiver(vm, signature) ~= (graph.methodSignatures[fn] ~= nil) then return nil end
    local binding = matchingParameter(ast, fn, index, signature)
    if not binding or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
    or graph.castTargets[binding] or graph.parameters[binding]?.typeNode then return nil end
    local entry = signature.parameters[index]
    if not entry or not entry.sourceType or entry.expression or entry.generic
    or vm.files[signature.uri]?.kind[entry.sourceType] ~= 'cat-name' then return nil end
    local value = entry.inputValue or entry.value or ls.vm.typeValue(entry.type)
    return inputHint(vm, uri, signature.uri, value, entry.optional, methods)
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return VM.UniqueCall?
---@return integer?
local function callbackSource(ast, graph, node)
    for _ = 1, 32 do
        while ast.kind[node] == 'paren' do node = ast.first[node] end
        if ast.kind[node] ~= 'read' or graph.castReads[node] then return nil end
        local binding = graph.definitions[node]
        if not binding or graph.declaredTypes[binding] or graph.castTargets[binding]
        or graph.capturedWrites[binding] or graph.reassignedLocals[binding] then return nil end
        local slot = graph.parameters[binding]
        if slot then
            if slot.typeNode or slot.index == 0 then return nil end
            local sites = graph.uniqueCalls or ls.vm.indexCallUses(ast, graph)
            return sites[slot.functionNode], slot.index
        end
        local source = graph.declaredInitializers[binding]
        if not source then return nil end
        node = source
    end
    return nil
end

--- 沿稳定别名核对被转发的回调形参，保留源签名的可选位置。
---@async
---@param vm VM
---@param uri Uri
---@param source Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param value? VM.Value
---@param methods? VM.ReceiverMethods
---@return VM.Value?
function M.forwarded(vm, uri, source, ast, graph, node, value, methods)
    local site, index = callbackSource(ast, graph, node)
    if not site or not index or site.position == 0 then return nil end
    local target, ready = vm:evaluate(source, site.callee)
    if not ready or not ls.vm.isSignature(target) or ls.vm.isSpeculative(target)
    or target.forwarding or target.parameterAlternatives or next(target.generics) then return nil end
    local kind = ast.kind[site.callee]
    local signature = ls.vm.signatureForCall(vm, target, kind == 'method' or kind == 'safe-method')
    local callback = ls.vm.callbackBranch(signature.parameters[site.position]?.value)
    if not callback or ls.vm.isSpeculative(callback) or next(callback.generics) then return nil end
    local entry = callback.parameters[index]
    if not entry or entry.generic or entry.expression or entry.variadic or entry.spread
    or entry.type == 'any' or entry.type == 'unknown' then return nil end
    return inputHint(vm, uri, source, value, entry.optional, methods)
end

return M
