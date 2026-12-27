local generic = require 'vm.generic'
local M = {}

--- 取得条件调用的被检验对象和可选标签，方法的接收者也是第一个实参。
---@param ast LuaParser.Ast
---@param call integer
---@return integer? argument
---@return integer? selector
function M.arguments(ast, call)
    local callee = ast.first[call]
    local first = ast.next[callee]
    if ast.kind[callee] == 'method' then
        return ast.first[callee], first
    end
    return first, first and ast.next[first]
end

---@async
---@param vm VM
---@param uri Uri
---@param signature VM.Signature
---@param argument? VM.Value
---@param label? string
---@return table<string, VM.ValuePack?>?
---@return string? root
local function bindArguments(vm, uri, signature, argument, label)
    local subject = signature.receiver or signature.parameters[1]
    local count = label and 2 or 1
    if #signature.parameters ~= count - (signature.receiver and 1 or 0)
    or not subject?.generic or subject.variadic or subject.optional then
        return nil
    end
    local selector = label and signature.parameters[#signature.parameters]
    if selector then
        if selector.variadic or selector.optional or selector.type == subject.type then return nil end
        if not selector.typeNameExpression and (not selector.generic or signature.generics[selector.type] == true) then
            return nil
        end
    end
    local inference = New 'VM.SignatureInference' (vm, signature)
    local bindings = inference:inferTypeArguments({ argument, label, n = count }, {})
    if not bindings then return nil end
    local bound = inference.constraints[subject.type]
    if bound and ls.vm.isSubtype(argument, bound[1]) ~= true then return nil end
    if not selector then return bindings, subject.type end
    local byName = selector.typeNameExpression
    if byName then
        local ast = vm.files[uri]
        if not ast or ast.kind[byName] ~= 'cat-name' then return nil end
        local name = ast.data[byName]?:match('^`([^`]+)`$')
        local target = name and ls.vm.asType(bindings[name]?[1])
        if not target?.classes or target.type ~= label or name == subject.type then return nil end
    else
        local keys = inference.constraints[selector.type]
        if not keys or ls.vm.isSubtype(label, keys[1]) ~= true then return nil end
    end
    return bindings, subject.type
end

---@async
---@param vm VM
---@param uri Uri
---@param callUri Uri
---@param node integer
---@param root string
---@param bindings table<string, VM.ValuePack?>
---@return VM.Type?
local function indexMap(vm, uri, callUri, node, root, bindings)
    local ast = vm.files[uri]
    if not ast then return nil end
    if ast.kind[node] == 'cat-generic' then
        local first = ast.next[ast.first[node]]
        if ast.kind[first] ~= 'cat-name' or ast.data[first] ~= root then return nil end
        local alias, ready = ls.vm.evaluateType(vm, uri, node, nil, bindings, callUri)
        if not ready then return nil end
        local typed = ls.vm.asType(alias)
        if not typed then return nil end
        local declarations, arguments = typed.aliases, typed.arguments
        if not declarations or #declarations ~= 1 or not arguments then return nil end
        local declaration = declarations[1]
        local names = generic.genericAliasParameters(vm, declaration)
        if not names or #names ~= arguments.n then return nil end
        uri = declaration.uri
        ast = vm.files[uri]
        if not ast then return nil end
        local _, body = generic.genericAliasBody(ast, declaration.node)
        if not body then return nil end
        node = body
        root = names[1]
        bindings = {}
        for i, name in ipairs(names) do
            bindings[name] = { arguments[i], n = 1 }
        end
    end
    if not ast or ast.kind[node] ~= 'cat-index' then return nil end
    local base = ast.first[node]
    local key = ast.next[base]
    if ast.kind[key] ~= 'cat-name' or ast.data[key] ~= root or ast.kind[base] ~= 'cat-table' then
        return nil
    end
    local field, count = ast.first[base], 0
    while field do
        count = count + 1
        if count > 64 or ast.data[field] ~= 'index'
        or ast.kind[ast.next[ast.first[field]]] ~= 'cat-boolean' then
            return nil
        end
        field = ast.next[field]
    end
    if count < 2 then return nil end
    local value, complete = ls.vm.evaluateType(vm, uri, base, nil, bindings, callUri)
    if complete then return ls.vm.asType(value) end
    return nil
end

---@param key? VM.Value
---@return boolean
local function isClassTarget(key)
    local members = ls.vm.asUnion(key)
    if not members then return ls.vm.asType(key)?.classes ~= nil end
    if members.n > 64 then return false end
    for _, member in members:each() do
        if not ls.vm.asType(member)?.classes then return false end
    end
    return members.n > 0
end

--- 用被检验对象和可选标签实例化布尔索引表，从判断结果反查对象的类型。
---@async
---@param vm VM
---@param uri Uri
---@param signature VM.Signature
---@param argument? VM.Value
---@param label? string
---@param result boolean
---@return VM.Value? constraint
---@return boolean matched
function M.constraint(vm, uri, signature, argument, label, result)
    local source = signature.uri
    local ret = signature.returns[1]
    if not source or signature.variadic or signature.variadicReturns or #signature.returns ~= 1
    or not ret?.expression or ret.optional or ret.spread or ret.variadic then
        return nil, false
    end
    local kind = vm.files[source]?.kind[ret.expression]
    if kind ~= 'cat-index' and kind ~= 'cat-generic' then return nil, false end
    if (ls.vm.asUnion(argument)?.n or 1) > 64 then return nil, false end
    local bindings, root = bindArguments(vm, source, signature, argument, label)
    if not bindings or not root then return nil, false end
    local map = indexMap(vm, source, uri, ret.expression, root, bindings)
    if not map?.indexers then return nil, false end
    local allowed, matched = ls.vm.createUnion(), ls.vm.createUnion()
    local hasTrue, hasFalse = false, false
    for _, entry in ipairs(map.indexers) do
        if entry.value == true then
            if not isClassTarget(entry.key) then return nil, false end
            hasTrue = true
        elseif entry.value == false then
            hasFalse = true
        else
            return nil, false
        end
        allowed:add(entry.key)
        if entry.value == result then matched:add(entry.key) end
    end
    if not hasTrue or not hasFalse or ls.vm.isSubtype(argument, allowed:result()) ~= true then
        return nil, false
    end
    return matched:result(), true
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param param integer
---@param argument? VM.Value
---@param budget integer
---@return VM.Value? constraint
---@return boolean matched
---@return integer remaining
local function truthConstraint(vm, uri, ast, graph, node, param, argument, budget)
    if budget == 0 then return nil, false, 0 end
    budget = budget - 1
    local kind, first = ast.kind[node], ast.first[node]
    if not first then return nil, false, budget end
    if kind == 'paren' then
        return truthConstraint(vm, uri, ast, graph, first, param, argument, budget)
    end
    if kind == 'binary' and ast.data[node] == 'and' then
        local right = ast.next[first]
        if not right then return nil, false, budget end
        local constraint, matched
        constraint, matched, budget = truthConstraint(vm, uri, ast, graph, first, param, argument, budget)
        if matched then return constraint, true, budget end
        return truthConstraint(vm, uri, ast, graph, right, param, argument, budget)
    end
    if kind ~= 'call' then return nil, false, budget end
    local subject, extra = M.arguments(ast, node)
    if extra or ast.kind[subject] ~= 'read' or graph.definitions[subject] ~= param or graph.castReads[subject] then
        return nil, false, budget
    end
    local callee, ready = vm:evaluate(uri, first)
    if not ready then return nil, false, budget end
    local constraint, matched
    if ls.vm.isOverloadSet(callee) then
        constraint, matched = ls.vm.comparedCallParameter(callee, argument, true, true, true, ast.jit)
    elseif ls.vm.isSignature(callee) then
        constraint, matched = M.constraint(vm, uri, callee, argument, nil, true)
    else
        return nil, false, budget
    end
    return constraint, matched, budget
end

--- 从稳定局部函数直接返回的合取条件中提取一层真值守卫。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param call integer
---@param signature VM.Signature
---@param argument? VM.Value
---@return VM.Value? constraint
---@return boolean matched
function M.wrappedConstraint(vm, uri, graph, call, signature, argument)
    local fn = signature.node
    if not fn or signature.uri ~= uri or graph.signatures[fn] then return nil, false end
    local ast = assert(vm.files[uri])
    local callee = ast.first[call]
    if ast.kind[callee] ~= 'read' or ast.kind[fn] ~= 'function' then return nil, false end
    local binding = graph.definitions[callee]
    if not binding or graph.declaredInitializers[binding] ~= fn or graph.reassignedLocals[binding]
    or graph.capturedWrites[binding] or graph.castReads[callee] then
        return nil, false
    end
    local params = ast.first[fn]
    local param = ast.first[params]
    if not param or ast.kind[param] ~= 'param' or ast.next[param] or graph.capturedWrites[param] then
        return nil, false
    end
    local statement = ast.first[ast.next[params]]
    if ast.kind[statement] ~= 'return' or ast.next[statement] then return nil, false end
    local expr = ast.first[statement]
    if not expr or ast.next[expr] then return nil, false end
    local constraint, matched = truthConstraint(vm, uri, ast, graph, expr, param, argument, 16)
    return constraint, matched
end

return M
