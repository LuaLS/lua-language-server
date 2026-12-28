local sourceFlow = require 'vm.flow-sources'

---@class VM.Signature
---@field reader? { receiver: integer, key?: integer, fixed?: string, infer?: true }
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

--- 按包含隐式接收者的完整参数列表绑定读取来源。
---@async
---@param vm VM
---@param signature VM.Signature
---@param ast LuaParser.Ast
---@param node integer
---@param hasReturn boolean
function ls.vm.bindSignatureReader(vm, signature, ast, node, hasReturn)
    local target = ast.first[node]
    local key = ast.next[target]
    if ast.kind[target] ~= 'cat-entry-name' then return end
    local fixed = ast.kind[key] == 'cat-string'
    if not fixed and ast.kind[key] ~= 'cat-entry-name' then return end
    local receiver, argument
    local parameters = ls.vm.signatureForCall(vm, signature, false).parameters
    for index, param in ipairs(parameters) do
        if param.name == ast.data[target] then receiver = index end
        if not fixed and param.name == ast.data[key] then argument = index end
    end
    if not receiver or not fixed and not argument then return end
    signature.reader = {
        receiver = receiver,
        key = argument,
        fixed = fixed and ast.data[key] or nil,
        infer = not hasReturn and signature.canInferReturns or nil,
    }
    if not signature.reader.infer then return end
    signature.canInferReturns = nil
    local base = parameters[receiver].value
    local field = signature.reader.fixed
    if argument then field = parameters[argument].value end
    if signature.uri and base ~= nil and field ~= nil then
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
---@return VM.Signature
function ls.vm.readReturnSignature(context, uri, ast, signature, call)
    local reader = signature.reader
    if not reader or not reader.infer then return signature end
    local args = call.arguments
    local key = reader.fixed
    if reader.key then key = ls.vm.selectPackValue(args, reader.key) end
    local source = ls.vm.selectPackValue(args, reader.receiver)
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
---@param guardedPath fun(graph: VM.Graph, from: VM.FlowPoint, target: VM.FlowPoint, subject: VM.FlowValueSubject): boolean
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

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param callee integer
---@param signature VM.Signature
---@param proof VM.ReadProof
---@return boolean
local function matches(ast, graph, callee, signature, proof)
    local reader = signature.reader
    if not reader or signature.effects then return false end
    local kind = ast.kind[callee]
    local method = kind == 'method' or kind == 'safe-method'
    local argument = method and ast.first[callee] or ast.next[callee]
    local owner
    local key = reader.fixed
    local index = 1
    while argument do
        if index == reader.receiver then
            owner = ownerOf(ast, graph, argument)
        end
        if index == reader.key then
            local node = argument
            while ast.kind[node] == 'paren' do node = ast.first[node] end
            local literal = ast.kind[node]
            if literal ~= 'string' and literal ~= 'integer' and literal ~= 'float' and literal ~= 'boolean' then
                return false
            end
            key = ast.data[node]
        end
        if owner and key ~= nil then break end
        index = index + 1
        argument = ast.next[method and callee or argument]
        method = false
    end
    return owner == proof.owner and key == proof.key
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
                if matches(ast, graph, callee, value, proof) then
                    found = true
                    break
                end
            end
        end
        if not found then return false end
    end
    return true
end
