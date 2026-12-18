local guide = require 'parser.guide'
local blocks = require 'feature.diagnostic.block-scope'
local signatures = require 'feature.diagnostic.signature-info'

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return integer?
local function literalSource(ast, graph, node)
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    if ast.kind[node] == 'read' then
        local binding = graph.definitions[node]
        if not binding or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
        or graph.declaredReturnSlots[binding] or graph.castTargets[binding] then
            return nil
        end
        local initial = graph.declaredInitializers[binding]
        if type(initial) ~= 'number' then
            return nil
        end
        node = initial
    end
    local kind = ast.kind[node]
    if kind == 'nil' or kind == 'boolean' or kind == 'integer' or kind == 'float' or kind == 'string' then
        return node
    end
    return nil
end

---@async
---@param param Feature.Diagnostic.Param
---@param graph VM.Graph
---@param signature VM.Signature
---@param call integer
---@return boolean
local function excludesReturn(param, graph, signature, call)
    if signature.noReturn then
        return true
    end
    local narrow = signature.narrowArguments
    if not narrow or not signature.uri then
        return false
    end
    local vm, ast = param.scope.vm, param.ast
    local offset = signatures.parameterOffset(vm, signature, signatures.isMethodCall(ast, call))
    for index, node in ipairs(signatures.arguments(ast, call)) do
        local assertion = narrow[index + offset]
        local source = assertion and literalSource(ast, graph, node)
        if assertion and source then
            local value, complete = vm:evaluate(param.uri, source)
            if not complete then
                return false
            end
            if assertion.truthy then
                local _, matches = ls.vm.filterTruth(value, true)
                if matches == false then
                    return true
                end
            end
            for _, typeNode in ipairs(assertion.types or {}) do
                local target, resolved = ls.vm.evaluateType(vm, signature.uri, typeNode)
                if resolved then
                    local common, known = ls.vm.intersectTypes(value, target)
                    if known and ls.vm.asType(common)?.type == 'never' then
                        return true
                    end
                end
            end
        end
    end
    return false
end

---@param param Feature.Diagnostic.Param
---@param graph VM.Graph
---@param callee integer
---@return boolean
local function hasReplacement(param, graph, callee)
    local ast = param.ast
    if ast.kind[callee] ~= 'field' then return false end
    local receiver = ast.first[callee]
    local binding = graph.definitions[receiver]
    local key = ls.vm.getFixedFieldKey(ast, receiver)
    if not binding or type(key) ~= 'string' then return false end
    local targets = param.scope.vm:getDeclarations('field-write:' .. key)?[param.uri]
    for _, target in ipairs(targets or {}) do
        local write = graph.fieldWritesByNode[target]
        if  write and write.scope ~= ast.root and write.scope ~= graph.fieldReadScopes[callee]
        and graph.definitions[ast.first[target]] == binding and not write.castActions then
            return true
        end
    end
    return false
end

---@async
---@param param Feature.Diagnostic.Param
---@param accept fun(diag: Feature.Diagnostic)
local function provide(param, accept)
    local ast = param.ast
    local graph = param.scope.vm:getGraph(param.uri)
    if not graph then
        return
    end
    local checkpoint = ls.await.step(500)
    ---@async
    ---@param call integer
    ---@return boolean
    local function terminates(call)
        local callee = ast.first[call]
        if not callee then
            return false
        end
        local callable = param.getCallable(callee)
        local terminal = true
        local found = signatures.each(callable, function (signature)
            if not excludesReturn(param, graph, signature, call) then
                terminal = false
            end
        end)
        if not found or not terminal then
            return false
        end
        return not hasReplacement(param, graph, callee)
    end
    local scope = blocks.get(param)
    local unreachable = {}
    for root in pairs(scope.boundary) do
        checkpoint()
        ls.vm.findUnreachable(ast, graph, root, unreachable, terminates)
    end
    local ranges = {}
    for _, block in ipairs(scope.list) do
        checkpoint()
        local node = ast.first[block.node]
        while node do
            checkpoint()
            if unreachable[node] and not ast.annotationGroups[node] then
                local first, last = node, node
                while ast.next[node] and unreachable[ast.next[node]] do
                    node = ast.next[node]
                    if not ast.annotationGroups[node] then
                        last = node
                    end
                end
                local start = guide.getRange(ast, first)
                local _, finish = guide.getRange(ast, last)
                ranges[#ranges+1] = { start, finish }
            end
            node = ast.next[node]
        end
    end
    table.sort(ranges, function (a, b)
        return a[1] < b[1] or a[1] == b[1] and a[2] > b[2]
    end)
    local covered = -1
    for _, range in ipairs(ranges) do
        if range[2] > covered then
            accept {
                code = 'unreachable-code', level = 0,
                start = range[1], finish = range[2],
                message = ~'This code is unreachable.',
                tags = { ls.spec.DiagnosticTag.Unnecessary },
            }
            covered = range[2]
        end
    end
end

ls.feature.provider.diagnostic(provide, 'unreachable-code')
