local sourceFlow = require 'vm.flow-sources'

---@class VM.Signature
---@field reader? { receiver: string, key: string }
---@alias VM.FlowReader { call: integer, target: VM.FlowPoint }
---@alias VM.ReadProof { owner: integer|string, key: VM.FlowKey, calls: integer[][], nonNilDefaults: integer[], nonNilEffects?: VM.FieldWrite[] }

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

---@param vm VM
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param callee integer
---@param signature VM.Signature
---@param proof VM.ReadProof
---@return boolean
local function matches(vm, ast, graph, callee, signature, proof)
    local reader = signature.reader
    if not reader or signature.effects then return false end
    local kind = ast.kind[callee]
    local method = kind == 'method' or kind == 'safe-method'
    local argument = method and ast.first[callee] or ast.next[callee]
    local owner
    local key = reader.key
    for _, parameter in ipairs(ls.vm.signatureForCall(vm, signature, false).parameters) do
        if parameter.name == reader.receiver then
            owner = ownerOf(ast, graph, argument)
        elseif parameter.name == reader.key then
            while ast.kind[argument] == 'paren' do argument = ast.first[argument] end
            local literal = ast.kind[argument]
            if literal ~= 'string' and literal ~= 'integer' and literal ~= 'float' and literal ~= 'boolean' then
                return false
            end
            key = ast.data[argument]
        end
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
                ---@cast value VM.Signature
                if matches(vm, ast, graph, callee, value, proof) then
                    found = true
                    break
                end
            end
        end
        if not found then return false end
    end
    return true
end
