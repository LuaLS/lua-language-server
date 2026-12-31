local archive = require 'vm.declaration-archive'
local fieldKey = require 'vm.field-key'
local M = {}

---@alias VM.FactoryRegistry { uri: Uri, functions: table<VM.FlowKey, integer> }

---@class VM
---@field factoryRegistries? table<Uri, table<integer, VM.FactoryRegistry>>

---@class VM.Graph
---@field keyedGetters? table<integer, integer|false>

local function bindingOf(ast, graph, read)
    if ast.kind[read] ~= 'read' then return nil end
    return graph.definitions[read]
end

local function indexedBy(ast, graph, field, key)
    if ast.kind[field] ~= 'field' then return nil end
    local base = ast.first[field]
    if bindingOf(ast, graph, ast.next[base]) ~= key then return nil end
    return base
end

local function singleLocal(ast, statement)
    if ast.kind[statement] ~= 'local' then return nil end
    local name = ast.first[statement]
    local value = ast.next[name]
    if ast.kind[name] ~= 'name' or not value or ast.next[value] then return nil end
    return name, value
end

local function assignment(ast, statement)
    if ast.kind[statement] ~= 'assign' or ast.data[statement] ~= 1 then return nil end
    local target = ast.first[statement]
    local value = ast.next[target]
    if not value or ast.next[value] then return nil end
    return target, value
end

local function factoryCall(ast, graph, call, key, alias, initializer)
    if ast.kind[call] ~= 'call' then return nil end
    local callee = ast.first[call]
    if alias then
        if bindingOf(ast, graph, callee) ~= alias or graph.declaredTypes[alias]
        or graph.castTargets[alias] or graph.reassignedLocals[alias] then return nil end
        callee = initializer
    end
    return indexedBy(ast, graph, callee, key)
end

local function onMiss(ast, graph, test, result)
    local condition = ast.first[test]
    if ast.kind[test] == 'unary' and ast.data[test] == 'not' then
        return bindingOf(ast, graph, condition) == result
    end
    if ast.kind[test] ~= 'binary' or ast.data[test] ~= '==' then return false end
    local right = ast.next[condition]
    return ast.kind[right] == 'nil' and bindingOf(ast, graph, condition) == result
        or ast.kind[condition] == 'nil' and bindingOf(ast, graph, right) == result
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@return integer?
local function getterSource(ast, graph, fn)
    local params = ast.first[fn]
    local key = ast.first[params]
    if ast.kind[key] ~= 'param' or ast.next[key] or graph.reassignedLocals[key]
    or graph.castTargets[key] then return nil end
    local first = ast.first[ast.next[params]]
    if not first then return nil end
    if ast.kind[first] == 'return' and not ast.next[first] and not ast.next[ast.first[first]] then
        return factoryCall(ast, graph, ast.first[first], key)
    end
    local result, initial = singleLocal(ast, first)
    if not result or graph.declaredTypes[result] or graph.castTargets[result]
    or graph.capturedWrites[result] then return nil end
    local cache = indexedBy(ast, graph, initial, key)
    local guard = ast.next[first]
    if not cache or ast.kind[guard] ~= 'if' then return nil end
    local tail = ast.next[guard]
    if ast.kind[tail] ~= 'return' or ast.next[tail] or ast.next[ast.first[tail]]
    or bindingOf(ast, graph, ast.first[tail]) ~= result then return nil end
    local branch = ast.first[guard]
    local test = ast.first[branch]
    if ast.next[branch] or not onMiss(ast, graph, test, result) then return nil end
    local create = ast.first[ast.next[test]]
    local alias, lookup = singleLocal(ast, create)
    if alias then create = ast.next[create] end
    local target, call = assignment(ast, create)
    if bindingOf(ast, graph, target) ~= result then return nil end
    local update = ast.next[create]
    local field, value = assignment(ast, update)
    if ast.next[update] or bindingOf(ast, graph, value) ~= result then return nil end
    local destination = indexedBy(ast, graph, field, key)
    if not destination or not fieldKey.samePath(ast, graph, cache, destination) then return nil end
    return factoryCall(ast, graph, call, key, alias, lookup)
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return integer?
local function localTable(ast, graph, node)
    local binding = graph.definitions[node]
    local init = graph.declaredInitializers[binding]
    if ast.kind[init] ~= 'table' or graph.reassignedLocals[binding] or graph.castTargets[binding]
    or graph.declaredTypes[binding] or graph.classTypes[binding] then return nil end
    for read, declaration in pairs(graph.definitions) do
        if declaration == binding and read ~= node then return nil end
    end
    return init or nil
end

---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return VM.TypeDeclaration[]?
local function ownerOf(vm, uri, node)
    local graph = assert(vm:getNodeGraph(uri, node))
    local binding = graph.definitions[node]
    if binding and (graph.reassignedLocals[binding] or graph.castTargets[binding]) then return nil end
    if binding and graph.implicitMethodReads[node] then
        local source, class = vm:getClassTypeDeclaration(uri, node)
        if not class then source, class = vm:getClassTypeDeclaration(uri, binding) end
        if source and class then return vm:getBoundClasses(uri, source, class) end
    end
    local value, complete = vm:evaluate(uri, node)
    if not complete or ls.vm.isSpeculative(value) then return nil end
    value, complete = ls.vm.expandAliases(value)
    if not complete or ls.vm.isSpeculative(value) then return nil end
    return ls.vm.asType(value)?.classes
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@return Uri?
---@return integer?
local function fieldTable(vm, uri, ast, node)
    local owner = ast.first[node]
    local name = ls.vm.getFixedFieldKey(ast, owner)
    if not owner or type(name) ~= 'string' or vm.declarations['nested-write:' .. name] then return nil end
    local writes, count = archive.limited(vm.declarations[fieldKey.writeIndex(name)], 1)
    if not writes or count ~= 1 then return nil end
    local source, nodes = next(writes)
    if not source or not nodes then return nil end
    local target = nodes[1]
    local sourceAst = assert(vm.files[source])
    local bindings = assert(vm:getNodeGraph(source, target))
    local write = bindings.fieldWritesByNode[target]
    local receiver = sourceAst.first[target]
    if not write or write.conditional or write.loop or not receiver then return nil end
    local init = write.initializer
    if type(init) ~= 'number' or sourceAst.kind[init] ~= 'table' then return nil end
    local expected = ownerOf(vm, uri, owner)
    if not expected or #expected == 0 then return nil end
    local actual = ownerOf(vm, source, receiver)
    if not actual or not ls.vm.sameTypeDeclarations(expected, actual) then return nil end
    return source, init
end

---@param ast LuaParser.Ast
---@param node integer
---@return table<VM.FlowKey, integer>?
local function factoryEntries(ast, node)
    local entries = {}
    local seen = {}
    local field = ast.first[node]
    local position = 0
    while field do
        local key
        local value = ast.first[field]
        if ast.kind[field] == 'table-name' then
            key = ast.data[field]
        elseif ast.kind[field] == 'table-index' then
            key = fieldKey.literalOf(ast, value)
            value = ast.next[value]
        elseif ast.kind[field] == 'table-item' then
            position = position + 1
            key = position
        end
        if key == nil or seen[key] then return nil end
        seen[key] = true
        if ast.kind[value] == 'function' then entries[key] = value end
        field = ast.next[field]
    end
    return entries
end

---@async
---@param vm VM
---@param uri Uri
---@param fn integer
---@return VM.FactoryRegistry?
local function registry(vm, uri, fn)
    local cached = vm.factoryRegistries?[uri]?[fn]
    if cached then return cached end
    local ast = vm.files[uri]
    if not ast or ast.kind[fn] ~= 'function' then return nil end
    local graph = assert(vm:getNodeGraph(uri, fn))
    graph.keyedGetters = graph.keyedGetters or {}
    local node = graph.keyedGetters[fn]
    if node == nil then
        node = getterSource(ast, graph, fn) or false
        graph.keyedGetters[fn] = node
    end
    if not node then return nil end
    local source, init
    if ast.kind[node] == 'read' then
        source, init = uri, localTable(ast, graph, node)
    elseif ast.kind[node] == 'field' then
        source, init = fieldTable(vm, uri, ast, node)
    end
    if not source or not init then return nil end
    local entries = factoryEntries(assert(vm.files[source]), init)
    if not entries then return nil end
    local result = { uri = source, functions = entries }
    vm.factoryRegistries = vm.factoryRegistries or {}
    local byFunction = vm.factoryRegistries[uri] or {}
    byFunction[fn] = result
    vm.factoryRegistries[uri] = byFunction
    return result
end

--- 按本次调用的字面量键查询唯一工厂，只补充宽泛首返回值的推测类型。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param signature VM.Signature
---@return VM.Value?
function M.infer(context, uri, ast, callee, signature)
    local arg = ast.next[callee]
    local sourceUri, node = signature.uri, signature.node
    if not arg or ast.next[arg] or not sourceUri or not node
    or signature.returns[1]?.type ~= 'any' or next(signature.generics) then return nil end
    local key = fieldKey.literalOf(ast, arg)
    if key == nil then return nil end
    local vm = context.vm
    if (ast.kind[callee] == 'method') ~= ls.vm.hasImplicitReceiver(vm, signature) then return nil end
    local found = registry(vm, sourceUri, node)
    if not found then return nil end
    local source = found.uri
    vm:observeFile(uri, sourceUri)
    vm:observeFile(uri, source)
    local fn = found.functions[key]
    if not fn then return nil end
    local factory, ready = vm:evaluate(source, fn)
    if not ready or not ls.vm.isSignature(factory) or #factory.parameters > 0
    or factory.variadic or next(factory.generics) then return nil end
    if factory.canInferReturns and not factory.returnsInferred then
        ls.vm.inferFunctionReturns(context, source, assert(vm.files[source]), assert(vm:getNodeGraph(source, fn)), fn, factory)
    end
    local value = factory.returns[1]?.value
    if ls.vm.isSpeculative(value) then return nil end
    value, ready = ls.vm.expandAliases(value)
    local classes = ls.vm.asType(value)?.classes
    if not ready or not classes or #classes == 0 or ls.vm.isSpeculative(value) then return nil end
    return ls.vm.speculate(value)
end

return M
