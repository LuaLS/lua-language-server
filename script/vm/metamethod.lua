local M = {}

---@async
---@param vm VM
---@param uri? Uri
---@param operand? VM.Value
---@param name string
---@return VM.Value?
---@return boolean
local function lookup(vm, uri, operand, name)
    local mt = ls.vm.asType(operand)?.metatable
    if not mt then return nil, true end
    local concrete = ls.vm.asType(mt)
    if not concrete then return nil, false end
    if not concrete.classes and not concrete.fields and not concrete.indexer
    and not concrete.indexers and not concrete.exportRecord then return nil, false end
    local value, complete, status = ls.vm.evaluateTypeField(vm, concrete.original or concrete, '__' .. name, uri)
    if status == 'missing' then return nil, true end
    if not complete or status ~= 'found' then return nil, false end
    return ls.vm.expandAliases(value)
end

---@class VM.Signature
---@field boundCall? true

---@async
---@param vm VM
---@param method VM.Signature
---@return VM.Signature
local function bindCall(vm, method)
    local uri, node = method.uri, method.node
    if method.canInferReturns and not method.returnsInferred and uri and node and vm.files[uri]?.kind[node] == 'function' then
        local graph = vm:getNodeGraph(uri, node)
        if graph then vm:withEvaluation(ls.vm.inferFunctionReturns, uri, vm.files[uri], graph, node, method) end
    end
    local signature = ls.vm.signatureForCall(vm, method, true)
    if signature == method then
        signature = ls.util.tableMerge({}, method)
    elseif method.passthrough then
        local positions = {}
        for index, slot in pairs(method.passthrough) do
            if slot > 1 then positions[index] = slot - 1 end
        end
        signature.passthrough = positions
        if method.inferredParams then
            signature.inferredParams = table.move(method.inferredParams, 2, #method.parameters, 1, {})
        end
    end
    signature.boundCall = true
    signature.receiver = nil
    signature.name = nil
    return signature
end

--- 从实际元表读取调用元方法，隐藏由 Lua 自动传入的表。
---@async
---@param vm VM
---@param operand VM.Type
---@return VM.Signature|VM.OverloadSet?
function M.call(vm, operand)
    local method, known = lookup(vm, nil, operand, 'call')
    if not known or ls.vm.isSpeculative(method) then return nil end
    if ls.vm.isSignature(method) then return bindCall(vm, method) end
    if not ls.vm.isOverloadSet(method) then return nil end
    local signatures = {}
    for index, candidate in ipairs(method.signatures) do
        signatures[index] = bindCall(vm, candidate)
    end
    return ls.vm.createOverloadSet(signatures)
end

--- 按 Lua 的左右操作数顺序选取元方法，实参保持原序。
---@async
---@param vm VM
---@param uri Uri
---@param name string
---@param left? VM.Value
---@param right? VM.Value
---@return VM.Signature|VM.OverloadSet?
---@return boolean?
function M.resolve(vm, uri, name, left, right)
    local method, known = lookup(vm, uri, left, name)
    if known and method == nil and right ~= nil then
        method, known = lookup(vm, uri, right, name)
    end
    if not known then return nil, true end
    if method == nil then return nil, nil end
    local signature = ls.vm.resolveCallable(vm, method)
    if signature then return signature, true end
    local kind = ls.vm.valueType(method)
    return nil, kind ~= 'boolean' and kind ~= 'integer' and kind ~= 'float' and kind ~= 'string'
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param fn integer
---@param operands VM.ValuePack
---@param values table<integer, VM.Value>
---@param depth integer
---@return boolean
local function bindReads(ast, graph, node, fn, operands, values, depth)
    if depth > 16 then return false end
    local kind = ast.kind[node]
    if kind == 'read' then
        local binding = graph.definitions[node]
        local slot = graph.parameters[binding]
        if not slot or slot.functionNode ~= fn or graph.reassignedLocals[binding]
        or graph.capturedWrites[binding] or graph.castTargets[binding] then return false end
        local value = operands[slot.index]
        if value == nil then return false end
        values[node] = value
        return true
    end
    if kind == 'integer' or kind == 'float' or kind == 'string' or kind == 'field-name' or kind == 'boolean' or kind == 'nil' then
        return true
    end
    if kind ~= 'field' and kind ~= 'binary' and kind ~= 'unary' and kind ~= 'paren' then return false end
    local child = ast.first[node]
    while child do
        if not bindReads(ast, graph, child, fn, operands, values, depth + 1) then return false end
        child = ast.next[child]
    end
    return true
end

---@async
---@param context VM.Evaluation
---@param signature VM.Signature
---@param operands VM.ValuePack
---@return VM.Value?
---@return boolean
local function simpleReturn(context, signature, operands)
    local fn, uri = signature.node, signature.uri
    if context.inMetamethod or not signature.canInferReturns or type(fn) ~= 'number' or not uri
    or next(signature.generics) then return nil, false end
    local vm = context.vm
    local ast = vm.files[uri]
    local graph = vm:getNodeGraph(uri, fn)
    local flow = graph?.returnFlows[fn]
    if not ast or not graph or not flow or flow.fallsThrough or #flow.returns ~= 1 then return nil, false end
    local body = ast.next[ast.first[fn]]
    if not body or ast.first[body] ~= flow.returns[1] then return nil, false end
    local expression = ast.first[flow.returns[1]]
    if not expression or context.active[uri]?[expression] then return nil, false end
    local values = {}
    if not bindReads(ast, graph, expression, fn, operands, values, 1) then return nil, false end
    ---@type VM.FieldQuery
    local query = { uri = uri, values = { [uri] = values }, literals = {} }
    local nested = setmetatable({ fieldQuery = query, inMetamethod = true }, { __index = context })
    return ls.vm.evaluateNode(nested, uri, expression)
end

--- 求元方法的首个返回值，单表达式使用本次运算的局部参数。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param name string
---@param operands VM.ValuePack
---@return VM.Value?
---@return boolean
function M.evaluate(context, uri, name, operands)
    local method = M.resolve(context.vm, uri, name, operands[1], operands[2])
    if not method then return nil, false end
    local ast = assert(context.vm.files[uri])
    ---@type VM.CallArguments
    local call = { arguments = operands, tableLiterals = {}, tableValueNodes = {} }
    local signatures
    if ls.vm.isOverloadSet(method) then
        signatures = ls.vm.selectCallOverloadSignatures(context, uri, ast, nil, method.signatures, call, true)
        if not signatures or #signatures == 0 then return nil, false end
    else
        local value, ready = simpleReturn(context, method, operands)
        if ready then return value, true end
        signatures = { method }
    end
    local results = ls.vm.createUnion()
    for _, signature in ipairs(signatures) do
        local pack, complete = ls.vm.evaluateSignatureCall(context, uri, ast, nil, signature, call)
        if not complete or not pack then return nil, false end
        results:add(pack[1])
    end
    return results:result(), true
end

return M
