local sourceFlow = require 'vm.flow-sources'

---@class VM.Signature
---@field reader? { receiver: integer, expression: integer, generic: boolean, infer?: true }
---@alias VM.FlowReader { call: integer, target: VM.FlowPoint }
---@alias VM.ReadProof { owner: integer|string, key: VM.FlowKey, calls: integer[][], nonNilDefaults: integer[], nonNilEffects?: VM.FieldWrite[] }

---@async
---@param vm VM
---@param uri Uri
---@param base VM.Value
---@param key VM.Value
---@return VM.SignatureEntry[]?
local function readReturns(vm, uri, base, key)
    local value, complete = ls.vm.annotationIndex(vm, uri, base, key)
    if complete then
        return { { type = ls.vm.valueType(value), value = value } }
    end
end

---@async
---@param vm VM
---@param signature VM.Signature
---@param expression integer
---@param bindings? table<string, VM.ValuePack?>
---@param callUri? Uri
---@return VM.Value?
local function readKey(vm, signature, expression, bindings, callUri)
    local key, complete = ls.vm.evaluateType(vm, assert(signature.uri), expression, nil, bindings, callUri)
    if not complete then return nil end
    local expanded, ready = ls.vm.expandAliases(key)
    if not ready or ls.vm.hasUnboundType(expanded) then return nil end
    local kind = ls.vm.asType(expanded)?.type
    if kind ~= 'any' and kind ~= 'unknown' and kind ~= 'never' then return expanded end
    return nil
end

--- 按包含隐式接收者的完整参数列表绑定读取来源。
---@async
---@param vm VM
---@param signature VM.Signature
---@param ast LuaParser.Ast
---@param node integer
---@param hasReturn boolean
---@param generic boolean
function ls.vm.bindSignatureReader(vm, signature, ast, node, hasReturn, generic)
    local target = ast.first[node]
    local key = ast.next[target]
    if ast.kind[target] ~= 'cat-entry-name' or not key then return end
    local receiver
    local parameters = ls.vm.signatureForCall(vm, signature, false).parameters
    for index, param in ipairs(parameters) do
        if param.name == ast.data[target] then receiver = index end
    end
    if not receiver then return end
    signature.reader = {
        receiver = receiver,
        expression = key,
        generic = generic,
        infer = not hasReturn and signature.canInferReturns or nil,
    }
    if not signature.reader.infer then return end
    signature.canInferReturns = nil
    local base = parameters[receiver].value
    if not signature.uri or base == nil or generic then return end
    local field = readKey(vm, signature, key, signature.outerBindings)
    if field ~= nil then
        signature.returns = readReturns(vm, signature.uri, base, field) or signature.returns
    end
end

--- 在当前调用的读点求读取字段的类型，保留原声明供其他调用复用。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param signature VM.Signature
---@param call VM.CallArguments
---@param bindings? table<string, VM.ValuePack?>
---@return VM.Signature
function ls.vm.readReturnSignature(context, uri, ast, signature, call, bindings)
    local reader = signature.reader
    if not reader or not reader.infer then return signature end
    local key = readKey(context.vm, signature, reader.expression, bindings or signature.outerBindings, uri)
    local source = ls.vm.selectPackValue(call.arguments, reader.receiver)
    if source == nil or key == nil then return signature end
    local base, ready = ls.vm.evaluateTableValue(context, uri, ast, source, call.tableValueNodes)
    if not ready then
        local node = call.tableValueNodes?[source]
        if not node or type(source) ~= 'table' or getmetatable(source)
        or type(key) == 'table' or key ~= key then return signature end
        base, ready = ls.vm.evaluateArgumentIndexes(context, uri, ast, source, node, { [key] = true })
        if not ready then return signature end
    end
    if base == nil then return signature end
    local returns = readReturns(context.vm, uri, base, key)
    if not returns then return signature end
    local copy = ls.util.tableMerge({}, signature)
    copy.returns = returns
    return copy
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node? integer
---@return integer|string?
local function ownerOf(ast, graph, node)
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    if ast.kind[node] ~= 'read' then return nil end
    return graph.definitions[node] or sourceFlow.globalName(ast, graph, node)
end

--- 仅在调用结果确定非空的分支，按实参绑定记录可能的字段读取。
---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param call? integer
---@param target VM.FlowPoint
function ls.vm.recordReadTest(build, point, call, target)
    local ast = build.ast
    while ast.kind[call] == 'paren' do call = ast.first[call] end
    if build.unreachable or not call or not ls.vm.isCall(ast.kind[call]) then return end
    local callee = ast.first[call]
    local kind = ast.kind[callee]
    local method = kind == 'method' or kind == 'safe-method'
    local argument = method and ast.first[callee] or ast.next[callee]
    local reader
    while argument do
        local owner = ownerOf(ast, build.graph, argument)
        if owner then
            reader = reader or { call = call, target = target }
            local readers = build.readers or {}
            local tests = readers[owner] or {}
            tests[point] = reader
            readers[owner] = tests
            build.readers = readers
        end
        argument = ast.next[method and callee or argument]
        method = false
    end
end

--- 查找可能在条件中被读取过的一级字段接收者。
---@param build VM.FlowBuild
---@param read integer
---@return table<VM.FlowPoint, VM.FlowReader>?
function ls.vm.fieldReaders(build, read)
    local ast = build.ast
    if ast.kind[read] ~= 'field' and ast.kind[read] ~= 'method' then return nil end
    return build.readers?[ownerOf(ast, build.graph, ast.first[read])]
end

--- 沿每条路径收集待核实的读取签名和非空补值。
---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param subject VM.FlowKeyedSubject
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param entry VM.FlowPoint
---@param guardedPath fun(graph: VM.Graph, from: VM.FlowPoint, target: VM.FlowPoint, subject: VM.FlowValueSubject): boolean, boolean?
---@param order integer
---@param readers table<VM.FlowPoint, VM.FlowReader>
---@return VM.ReadProof?
function ls.vm.fieldReadProof(build, point, subject, predecessors, entry, guardedPath, order, readers)
    if build.graph.capturedWrites[subject.root] then return nil end
    local calls = {}
    local _, defaults, effects = sourceFlow.writeSources(build, point, subject, predecessors, entry, guardedPath, order, readers, calls)
    if not defaults or #calls == 0 then return nil end
    return {
        owner = subject.global or subject.root, key = subject.key, calls = calls,
        nonNilDefaults = defaults, nonNilEffects = effects,
    }
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param callee integer
---@param signature VM.Signature
---@param proof VM.ReadProof
---@return boolean
local function matches(vm, uri, ast, graph, callee, signature, proof)
    local reader = signature.reader
    if not reader or signature.effects then return false end
    local kind = ast.kind[callee]
    local method = kind == 'method' or kind == 'safe-method'
    local argument = method and ast.first[callee] or ast.next[callee]
    for _ = 2, reader.receiver do
        if not argument then return false end
        argument = ast.next[method and callee or argument]
        method = false
    end
    if ownerOf(ast, graph, argument) ~= proof.owner then return false end
    local bindings = signature.outerBindings
    if reader.generic then
        local ready
        bindings, ready = vm:withEvaluation(ls.vm.effectBindings, uri, ast, callee, signature)
        if not ready then return false end
    end
    return readKey(vm, signature, reader.expression, bindings, uri) == proof.key
end

--- 依据调用点实际绑定的签名确认首个返回值来自同一张表的同一个键。
---@async
---@param vm VM
---@param uri Uri
---@param proof VM.ReadProof
---@return boolean
function ls.vm.confirmFieldReads(vm, uri, proof)
    local ast = assert(vm.files[uri])
    local graph = assert(vm:getBindings(uri))
    for _, path in ipairs(proof.calls) do
        local found = false
        for _, call in ipairs(path) do
            local callee = ast.first[call]
            if not callee then return false end
            local value, complete = vm:evaluate(uri, callee)
            if complete and ls.vm.isSignature(value) then
                if matches(vm, uri, ast, graph, callee, value, proof) then
                    found = true
                    break
                end
            end
        end
        if not found then return false end
    end
    return true
end
